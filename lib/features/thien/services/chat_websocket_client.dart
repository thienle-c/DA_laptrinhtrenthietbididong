import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

enum WsConnectionState { disconnected, connecting, connected, reconnecting }

class WsIncomingEvent {
  const WsIncomingEvent({required this.type, required this.payload});

  final String type;
  final Map<String, dynamic> payload;
}

/// Giao diện WebSocket trừu tượng để dễ kiểm thử với giả lập không cần socket thật.
abstract class ChatRealtimeTransport {
  Stream<WsConnectionState> get connectionStates;
  Stream<WsIncomingEvent> get events;
  WsConnectionState get currentState;

  Future<void> connect({required String accessToken, int? groupId});

  Future<void> joinGroup(int groupId);

  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  });

  Future<void> disconnect();
}

class ChatWebSocketClient implements ChatRealtimeTransport {
  ChatWebSocketClient({
    required this.wsUrl,
    WebSocketChannel Function(Uri uri)? channelFactory,
    this.connectTimeout = const Duration(seconds: 5),
  }) : _channelFactory = channelFactory ?? WebSocketChannel.connect;

  final String wsUrl;
  final Duration connectTimeout;
  final WebSocketChannel Function(Uri uri) _channelFactory;

  final _stateController = StreamController<WsConnectionState>.broadcast();
  final _eventController = StreamController<WsIncomingEvent>.broadcast();

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _pingTimer;

  WsConnectionState _state = WsConnectionState.disconnected;
  String? _accessToken;
  int? _activeGroupId;
  bool _manualDisconnect = false;
  int _reconnectAttempt = 0;

  @override
  Stream<WsConnectionState> get connectionStates => _stateController.stream;

  @override
  Stream<WsIncomingEvent> get events => _eventController.stream;

  @override
  WsConnectionState get currentState => _state;

  void _setState(WsConnectionState next) {
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {
    _manualDisconnect = false;
    _accessToken = accessToken;
    _activeGroupId = groupId;
    _reconnectTimer?.cancel();
    await _openSocket(isReconnect: false);
  }

  Future<void> _openSocket({required bool isReconnect}) async {
    final token = _accessToken;
    if (token == null || token.isEmpty) {
      _setState(WsConnectionState.disconnected);
      return;
    }

    // Detach the old socket immediately. A lost network can stall its close.
    unawaited(_closeSocketOnly());
    if (_manualDisconnect || _accessToken != token) return;
    _setState(
      isReconnect
          ? WsConnectionState.reconnecting
          : WsConnectionState.connecting,
    );

    WebSocketChannel? channel;
    try {
      channel = _channelFactory(Uri.parse(wsUrl));
      _channel = channel;
      await channel.ready.timeout(connectTimeout);
      if (_manualDisconnect || _channel != channel) return;

      _subscription = channel.stream.listen(
        _handleRawMessage,
        onError: (_) {
          if (_channel == channel) _scheduleReconnect();
        },
        onDone: () {
          if (_channel == channel) _scheduleReconnect();
        },
      );

      // Gửi khung xác thực ngay khi mở kết nối
      _sendRawJson({'type': 'auth', 'token': token});
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_state == WsConnectionState.connected) {
          _sendRawJson({'type': 'ping'});
        }
      });
    } catch (_) {
      if (_channel == channel) _scheduleReconnect();
    }
  }

  void _handleRawMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String? ?? '';
      if (type == 'auth_ok') {
        if (_activeGroupId == null) {
          _markConnected();
        } else {
          _sendRawJson({'type': 'join_group', 'group_id': _activeGroupId});
        }
      } else if (type == 'joined_group' &&
          decoded['group_id'] == _activeGroupId) {
        _markConnected();
      }
      if (!_eventController.isClosed) {
        _eventController.add(WsIncomingEvent(type: type, payload: decoded));
      }
      if (type == 'error' &&
          (decoded['code'] == 'SESSION_EXPIRED' ||
              (decoded['code'] == 'FORBIDDEN_GROUP' &&
                  decoded['group_id'] == _activeGroupId &&
                  _state != WsConnectionState.connected))) {
        unawaited(disconnect());
      }
    } catch (_) {
      // Bỏ qua khung JSON lỗi định dạng
    }
  }

  void _markConnected() {
    if (_state != WsConnectionState.connected) {
      _reconnectAttempt = 0;
      _setState(WsConnectionState.connected);
    }
  }

  void _scheduleReconnect() {
    if (_manualDisconnect) {
      _setState(WsConnectionState.disconnected);
      return;
    }
    unawaited(_closeSocketOnly());
    _setState(WsConnectionState.reconnecting);
    _reconnectTimer?.cancel();

    final seconds = (_reconnectAttempt + 1) * 2;
    final capped = seconds > 12 ? 12 : seconds;
    _reconnectAttempt++;

    _reconnectTimer = Timer(Duration(seconds: capped), () {
      if (!_manualDisconnect) {
        _openSocket(isReconnect: true);
      }
    });
  }

  @override
  Future<void> joinGroup(int groupId) async {
    _activeGroupId = groupId;
    if (_state == WsConnectionState.connected) {
      _sendRawJson({'type': 'join_group', 'group_id': groupId});
    }
  }

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    if (_state != WsConnectionState.connected || _channel == null) {
      throw StateError('WebSocket chưa kết nối.');
    }
    _sendRawJson({
      'type': 'send_message',
      'group_id': groupId,
      'client_msg_id': clientMsgId,
      'content': content,
    });
  }

  void _sendRawJson(Map<String, dynamic> data) {
    _channel?.sink.add(jsonEncode(data));
  }

  Future<void> _closeSocketOnly() async {
    _pingTimer?.cancel();
    final subscription = _subscription;
    final channel = _channel;
    _subscription = null;
    _channel = null;
    try {
      await Future.wait([
        if (subscription != null) subscription.cancel(),
        if (channel != null) channel.sink.close(),
      ]).timeout(const Duration(seconds: 2));
    } catch (_) {
      // A detached socket cannot prevent another connection or logout.
    }
  }

  @override
  Future<void> disconnect() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    await _closeSocketOnly();
    _setState(WsConnectionState.disconnected);
  }

  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _eventController.close();
  }
}
