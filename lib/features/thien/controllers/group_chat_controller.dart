import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../contracts/thien_integrations.dart';
import '../models/chat_message.dart';
import '../repositories/chat_repository.dart';
import '../services/chat_websocket_client.dart';
import '../services/thien_api_exception.dart';

enum ChatScreenState { initial, loading, ready, unauthorized, forbidden, error }

class GroupChatController extends ChangeNotifier {
  GroupChatController({
    required this.groupId,
    required this.initialGroupName,
    required this.authProvider,
    required this.chatRepository,
  });

  final int groupId;
  final String initialGroupName;
  final AuthSessionProvider authProvider;
  final ChatRepository chatRepository;

  final List<ChatMessage> _messages = [];
  StreamSubscription<WsConnectionState>? _wsStateSub;
  StreamSubscription<WsIncomingEvent>? _wsEventSub;
  final Map<String, Timer> _ackTimeouts = {};

  ChatScreenState _screenState = ChatScreenState.initial;
  WsConnectionState _connectionState = WsConnectionState.disconnected;
  String _groupName = '';
  String? _errorMessage;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _disposed = false;
  int _clientMsgSeq = 0;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  ChatScreenState get screenState => _screenState;
  WsConnectionState get connectionState => _connectionState;
  String get groupName => _groupName.isEmpty ? initialGroupName : _groupName;
  String? get errorMessage => _errorMessage;
  bool get hasMore => _hasMore;
  bool get loadingMore => _loadingMore;
  int? get currentUserId => authProvider.currentSession?.userId;

  Future<void> initialize() async {
    final session = authProvider.currentSession;
    if (session == null) {
      _screenState = ChatScreenState.unauthorized;
      _errorMessage = 'Phiên đăng nhập chưa sẵn sàng. Vui lòng đăng nhập lại.';
      _notify();
      return;
    }

    _groupName = initialGroupName;
    if (groupId <= 0) {
      _screenState = ChatScreenState.forbidden;
      _errorMessage = 'Bạn chưa được xếp vào đoàn.';
      _notify();
      return;
    }
    _screenState = ChatScreenState.loading;
    _errorMessage = null;
    _notify();

    _bindRealtimeStreams();
    await _loadInitialHistory();

    if (_screenState == ChatScreenState.ready) {
      await chatRepository.connectRealtime(
        accessToken: session.accessToken,
        groupId: groupId,
      );
    }
  }

  void _bindRealtimeStreams() {
    _wsStateSub?.cancel();
    _wsEventSub?.cancel();

    _wsStateSub = chatRepository.connectionStates.listen((state) {
      final previous = _connectionState;
      _connectionState = state;
      _notify();

      // Khi vừa kết nối lại sau mất mạng, tải bù các tin nhắn bị bỏ lỡ
      if (state == WsConnectionState.connected &&
          previous == WsConnectionState.reconnecting &&
          _screenState == ChatScreenState.ready) {
        syncMissedMessages();
      }
    });

    _wsEventSub = chatRepository.events.listen(_handleWsEvent);
  }

  Future<void> _loadInitialHistory() async {
    try {
      final page = await chatRepository.fetchMessages(groupId: groupId);
      _groupName = page.groupName;
      _hasMore = page.hasMore;
      _messages
        ..clear()
        ..addAll(page.items);
      _sortAndDeduplicate();
      _screenState = ChatScreenState.ready;
      _errorMessage = null;
    } on ThienApiException catch (e) {
      _applyApiException(e);
    } catch (e) {
      _screenState = ChatScreenState.error;
      _errorMessage = 'Không thể tải lịch sử chat: $e';
    }
    _notify();
  }

  Future<void> loadOlderMessages() async {
    if (_loadingMore || !_hasMore) return;
    final confirmedIds = _messages
        .where((m) => m.serverId != null)
        .map((m) => m.serverId!);
    if (confirmedIds.isEmpty) return;

    final oldestId = confirmedIds.reduce(min);
    _loadingMore = true;
    _notify();

    try {
      final page = await chatRepository.fetchMessages(
        groupId: groupId,
        beforeId: oldestId,
      );
      _hasMore = page.hasMore;
      _mergeServerMessages(page.items);
    } on ThienApiException catch (e) {
      if (e.isAuthFailure || e.isForbidden) {
        _applyApiException(e);
      } else {
        _errorMessage = e.message;
      }
    } finally {
      _loadingMore = false;
      _notify();
    }
  }

  Future<void> syncMissedMessages() async {
    final confirmedIds = _messages
        .where((m) => m.serverId != null)
        .map((m) => m.serverId!);
    final latestId = confirmedIds.isEmpty ? null : confirmedIds.reduce(max);

    try {
      final page = await chatRepository.fetchMessages(
        groupId: groupId,
        afterId: latestId,
      );
      if (page.items.isNotEmpty) {
        _mergeServerMessages(page.items);
        _notify();
      }
    } on ThienApiException catch (e) {
      if (e.isAuthFailure || e.isForbidden) {
        _applyApiException(e);
        _notify();
      }
    } catch (_) {
      // Bỏ qua lỗi tạm thời khi tải bù, người dùng có thể kéo làm mới
    }
  }

  Future<void> sendMessage(String rawContent) async {
    final session = authProvider.currentSession;
    if (session == null) {
      _screenState = ChatScreenState.unauthorized;
      _errorMessage = 'Phiên đăng nhập đã hết hạn.';
      _notify();
      return;
    }

    final trimmed = rawContent.trim();
    if (trimmed.isEmpty) return;
    if (trimmed.length > 1000) {
      _errorMessage = 'Tin nhắn tối đa 1000 ký tự.';
      _notify();
      return;
    }

    final clientMsgId = _generateClientMsgId(session.userId);
    final pending = ChatMessage(
      groupId: groupId,
      senderId: session.userId,
      senderName: session.fullName,
      clientMsgId: clientMsgId,
      content: trimmed,
      createdAtUtc: DateTime.now().toUtc(),
      status: ChatDeliveryStatus.sending,
    );

    _messages.add(pending);
    _errorMessage = null;
    _notify();

    await _dispatchMessage(pending);
  }

  Future<void> retryMessage(String clientMsgId) async {
    final index = _messages.indexWhere((m) => m.clientMsgId == clientMsgId);
    if (index == -1) return;

    final existing = _messages[index];
    if (existing.status == ChatDeliveryStatus.sent) return;

    final retrying = existing.copyWith(
      status: ChatDeliveryStatus.sending,
      clearError: true,
    );
    _messages[index] = retrying;
    _notify();

    await _dispatchMessage(retrying);
  }

  Future<void> _dispatchMessage(ChatMessage msg) async {
    // Không giả vờ gửi chat offline: nếu WebSocket chưa kết nối thì báo lỗi ngay
    if (_connectionState != WsConnectionState.connected) {
      _markMessageFailed(
        msg.clientMsgId,
        'Chưa có kết nối thời gian thực. Kiểm tra mạng rồi nhấn Thử lại.',
      );
      return;
    }

    _ackTimeouts[msg.clientMsgId]?.cancel();
    _ackTimeouts[msg.clientMsgId] = Timer(const Duration(seconds: 8), () {
      _markMessageFailed(
        msg.clientMsgId,
        'Máy chủ chưa xác nhận tin nhắn. Nhấn Thử lại.',
      );
    });

    try {
      await chatRepository.sendRealtime(
        groupId: groupId,
        clientMsgId: msg.clientMsgId,
        content: msg.content,
      );
    } catch (_) {
      _markMessageFailed(
        msg.clientMsgId,
        'Không thể gửi tin nhắn qua WebSocket. Nhấn Thử lại.',
      );
    }
  }

  void _handleWsEvent(WsIncomingEvent event) {
    switch (event.type) {
      case 'message_ack':
        final payloadGroupId = (event.payload['group_id'] as num?)?.toInt();
        if (payloadGroupId != null && payloadGroupId != groupId) return;
        final rawMsg = event.payload['message'];
        if (rawMsg is Map<String, dynamic>) {
          final confirmed = ChatMessage.fromJson(rawMsg);
          _ackTimeouts.remove(confirmed.clientMsgId)?.cancel();
          _upsertConfirmedMessage(confirmed);
          _notify();
        }
        break;

      case 'chat_message':
        final payloadGroupId = (event.payload['group_id'] as num?)?.toInt();
        if (payloadGroupId != null && payloadGroupId != groupId) return;
        final rawMsg = event.payload['message'];
        if (rawMsg is Map<String, dynamic>) {
          final incoming = ChatMessage.fromJson(rawMsg);
          _ackTimeouts.remove(incoming.clientMsgId)?.cancel();
          _upsertConfirmedMessage(incoming);
          _notify();
        }
        break;

      case 'error':
        final code = event.payload['code'] as String? ?? '';
        final message =
            event.payload['message'] as String? ?? 'Lỗi kết nối WebSocket.';
        final clientMsgId = event.payload['client_msg_id'] as String?;

        if (code == 'SESSION_EXPIRED' || code == 'UNAUTHORIZED') {
          _screenState = ChatScreenState.unauthorized;
          _errorMessage = message;
          _cancelAllAckTimeouts();
          _notify();
          return;
        }
        if (code == 'FORBIDDEN_GROUP') {
          _screenState = ChatScreenState.forbidden;
          _errorMessage = message;
          if (clientMsgId != null) {
            _markMessageFailed(clientMsgId, message);
          }
          _notify();
          return;
        }
        if (clientMsgId != null) {
          _markMessageFailed(clientMsgId, message);
        }
        break;
    }
  }

  void _markMessageFailed(String clientMsgId, String reason) {
    _ackTimeouts.remove(clientMsgId)?.cancel();
    final idx = _messages.indexWhere((m) => m.clientMsgId == clientMsgId);
    if (idx == -1) return;
    if (_messages[idx].status == ChatDeliveryStatus.sent) return;
    _messages[idx] = _messages[idx].copyWith(
      status: ChatDeliveryStatus.failed,
      errorMessage: reason,
    );
    _notify();
  }

  void _upsertConfirmedMessage(ChatMessage confirmed) {
    final idxByClient = _messages.indexWhere(
      (m) => m.clientMsgId.isNotEmpty && m.clientMsgId == confirmed.clientMsgId,
    );
    final idxByServer = confirmed.serverId == null
        ? -1
        : _messages.indexWhere((m) => m.serverId == confirmed.serverId);

    if (idxByClient != -1) {
      _messages[idxByClient] = confirmed;
    } else if (idxByServer != -1) {
      _messages[idxByServer] = confirmed;
    } else {
      _messages.add(confirmed);
    }
    _sortAndDeduplicate();
  }

  void _mergeServerMessages(List<ChatMessage> incoming) {
    for (final item in incoming) {
      _upsertConfirmedMessage(item);
    }
  }

  void _sortAndDeduplicate() {
    final seenServerIds = <int>{};
    final seenClientIds = <String>{};
    final deduped = <ChatMessage>[];

    for (final m in _messages) {
      if (m.serverId != null) {
        if (!seenServerIds.add(m.serverId!)) continue;
      }
      if (m.clientMsgId.isNotEmpty) {
        if (!seenClientIds.add(m.clientMsgId)) continue;
      }
      deduped.add(m);
    }

    deduped.sort((a, b) {
      if (a.serverId != null && b.serverId != null) {
        return a.serverId!.compareTo(b.serverId!);
      }
      if (a.serverId != null && b.serverId == null) return -1;
      if (a.serverId == null && b.serverId != null) return 1;
      return a.createdAtUtc.compareTo(b.createdAtUtc);
    });

    _messages
      ..clear()
      ..addAll(deduped);
  }

  void _applyApiException(ThienApiException e) {
    if (e.isAuthFailure) {
      _screenState = ChatScreenState.unauthorized;
    } else if (e.isForbidden) {
      _screenState = ChatScreenState.forbidden;
    } else {
      _screenState = ChatScreenState.error;
    }
    _errorMessage = e.message;
  }

  String _generateClientMsgId(int userId) {
    _clientMsgSeq++;
    final ts = DateTime.now().microsecondsSinceEpoch;
    return 'u${userId}_${ts}_$_clientMsgSeq';
  }

  void _cancelAllAckTimeouts() {
    for (final timer in _ackTimeouts.values) {
      timer.cancel();
    }
    _ackTimeouts.clear();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelAllAckTimeouts();
    _wsStateSub?.cancel();
    _wsEventSub?.cancel();
    super.dispose();
  }
}
