import 'dart:async';
import 'dart:convert';

import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/controllers/group_chat_controller.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/models/chat_message.dart';
import 'package:android_project1/features/thien/repositories/chat_repository.dart';
import 'package:android_project1/features/thien/services/chat_websocket_client.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/features/thien/services/thien_http_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('GroupChatController & Backend Contract', () {
    test(
      'Tài khoản chưa có đoàn không gọi API chat hoặc mở WebSocket',
      () async {
        final auth = DevMockAuthSessionProvider(
          initialSession: const AuthSession(
            userId: 5,
            fullName: 'Khách đã đặt tour',
            role: 'customer',
            accessToken: 'fixture',
          ),
        );
        const config = ThienApiConfig(
          apiBaseUrl: 'https://example.test/api',
          wsUrl: 'wss://example.test/ws',
        );
        var socketOpens = 0;
        final socket = ChatWebSocketClient(
          wsUrl: config.wsUrl,
          channelFactory: (_) {
            socketOpens++;
            throw StateError('Unexpected WebSocket request');
          },
        );
        var httpCalls = 0;
        final controller = GroupChatController(
          groupId: 0,
          initialGroupName: 'Chưa được xếp vào đoàn',
          authProvider: auth,
          chatRepository: ChatRepository(
            httpClient: ThienHttpClient(
              config: config,
              authProvider: auth,
              httpClient: MockClient((_) async {
                httpCalls++;
                return http.Response('{}', 400);
              }),
            ),
            realtimeTransport: socket,
          ),
        );
        addTearDown(socket.dispose);
        addTearDown(controller.dispose);

        await controller.initialize();
        expect(httpCalls, 0);
        expect(socketOpens, 0);
        expect(controller.screenState, ChatScreenState.forbidden);
        expect(controller.connectionState, WsConnectionState.disconnected);
      },
    );

    test('Hai thành viên cùng đoàn gửi/nhận, idempotency khi retry và tải lại lịch sử', () async {
      final server = _FakeChatServer();
      final authA = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Thành viên A',
          role: 'customer',
          accessToken: 'token-a',
        ),
      );
      final authB = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 2,
          fullName: 'Thành viên B',
          role: 'customer',
          accessToken: 'token-b',
        ),
      );

      final ctrlA = GroupChatController(
        groupId: 10,
        initialGroupName: 'Đoàn Hạ Long',
        authProvider: authA,
        chatRepository: ChatRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: authA,
            httpClient: server.createHttpClient(),
          ),
          realtimeTransport: server.connectTransport(userId: 1),
        ),
      );

      final ctrlB = GroupChatController(
        groupId: 10,
        initialGroupName: 'Đoàn Hạ Long',
        authProvider: authB,
        chatRepository: ChatRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: authB,
            httpClient: server.createHttpClient(),
          ),
          realtimeTransport: server.connectTransport(userId: 2),
        ),
      );

      await ctrlA.initialize();
      await ctrlB.initialize();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Thành viên A gửi tin
      await ctrlA.sendMessage('Xin chào cả đoàn');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(ctrlA.messages.length, 1);
      expect(ctrlA.messages.first.status, ChatDeliveryStatus.sent);
      expect(ctrlB.messages.length, 1);
      expect(ctrlB.messages.first.content, 'Xin chào cả đoàn');

      // Giả lập mất mạng: A gửi tin -> chuyển sang failed, giữ nguyên clientMsgId
      server.dropConnection(userId: 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await ctrlA.sendMessage('Tin khi mất mạng');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final failedMsg = ctrlA.messages.last;
      expect(failedMsg.status, ChatDeliveryStatus.failed);
      final savedClientMsgId = failedMsg.clientMsgId;

      // Trong lúc A mất mạng, B gửi 1 tin mới
      await ctrlB.sendMessage('Tin lúc A ngoại tuyến');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // A kết nối lại -> tự tải bù tin bị bỏ lỡ và retry tin lỗi cùng clientMsgId
      await server.reconnect(userId: 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await ctrlA.retryMessage(savedClientMsgId);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Retry lặp lại không tạo tin trùng trên server
      await server.sendDuplicateFromClient(
        userId: 1,
        groupId: 10,
        clientMsgId: savedClientMsgId,
        content: 'Tin khi mất mạng',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        server
            .messagesInGroup(10)
            .where((m) => m['client_msg_id'] == savedClientMsgId)
            .length,
        1,
      );
      expect(ctrlA.messages.length, 3);
      expect(ctrlA.messages.map((m) => m.content).toList(), [
        'Xin chào cả đoàn',
        'Tin lúc A ngoại tuyến',
        'Tin khi mất mạng',
      ]);

      ctrlA.dispose();
      ctrlB.dispose();
    });

    test('Người ngoài đoàn bị từ chối 403 trên REST và FORBIDDEN_GROUP trên WebSocket', () async {
      final server = _FakeChatServer();
      final outsiderAuth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 99,
          fullName: 'Người ngoài đoàn',
          role: 'customer',
          accessToken: 'token-outsider',
        ),
      );

      final ctrl = GroupChatController(
        groupId: 10,
        initialGroupName: 'Đoàn Hạ Long',
        authProvider: outsiderAuth,
        chatRepository: ChatRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: outsiderAuth,
            httpClient: server.createHttpClient(),
          ),
          realtimeTransport: server.connectTransport(userId: 99),
        ),
      );

      await ctrl.initialize();
      expect(ctrl.screenState, ChatScreenState.forbidden);
      ctrl.dispose();
    });

    test('Token hết hạn hoặc bị thu hồi trả 401 unauthorized', () async {
      final server = _FakeChatServer();
      final expiredAuth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Thành viên A',
          role: 'customer',
          accessToken: 'expired-token',
        ),
      );

      final ctrl = GroupChatController(
        groupId: 10,
        initialGroupName: 'Đoàn Hạ Long',
        authProvider: expiredAuth,
        chatRepository: ChatRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: expiredAuth,
            httpClient: server.createHttpClient(),
          ),
          realtimeTransport: server.connectTransport(userId: 1),
        ),
      );

      await ctrl.initialize();
      expect(ctrl.screenState, ChatScreenState.unauthorized);
      ctrl.dispose();
    });
  });
}

http.Response _jsonRes(Object data, int statusCode) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

class _FakeChatServer {
  final Set<int> _activeMembersGroup10 = {1, 2};
  final Map<String, int> _tokens = {
    'token-a': 1,
    'token-b': 2,
    'token-outsider': 99,
  };
  final List<Map<String, dynamic>> _dbMessages = [];
  final Map<int, _FakeTransport> _transports = {};
  int _nextId = 1;

  List<Map<String, dynamic>> messagesInGroup(int groupId) =>
      _dbMessages.where((m) => m['group_id'] == groupId).toList();

  http.Client createHttpClient() {
    return MockClient((request) async {
      final authHeader = request.headers['Authorization'] ?? '';
      final token = authHeader.replaceFirst('Bearer ', '').trim();
      final userId = _tokens[token];
      if (userId == null) {
        return _jsonRes({
          'ok': false,
          'error': {'code': 'SESSION_EXPIRED', 'message': 'Token hết hạn.'},
        }, 401);
      }

      final groupId =
          int.tryParse(request.url.queryParameters['group_id'] ?? '') ?? 0;
      if (!_activeMembersGroup10.contains(userId) || groupId != 10) {
        return _jsonRes({
          'ok': false,
          'error': {'code': 'FORBIDDEN_GROUP', 'message': 'Không thuộc đoàn.'},
        }, 403);
      }

      final afterId = int.tryParse(
        request.url.queryParameters['after_id'] ?? '',
      );
      final items = _dbMessages
          .where((m) => afterId == null || (m['id'] as int) > afterId)
          .toList();

      return _jsonRes({
        'ok': true,
        'data': {
          'group_id': 10,
          'group_name': 'Đoàn Hạ Long',
          'items': items,
          'has_more': false,
        },
      }, 200);
    });
  }

  _FakeTransport connectTransport({required int userId}) {
    final transport = _FakeTransport(server: this, userId: userId);
    _transports[userId] = transport;
    return transport;
  }

  void dropConnection({required int userId}) {
    _transports[userId]?.setState(WsConnectionState.reconnecting);
  }

  Future<void> reconnect({required int userId}) async {
    _transports[userId]?.setState(WsConnectionState.connected);
  }

  Future<void> sendDuplicateFromClient({
    required int userId,
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    handleWsSend(
      userId: userId,
      groupId: groupId,
      clientMsgId: clientMsgId,
      content: content,
    );
  }

  void handleWsSend({
    required int userId,
    required int groupId,
    required String clientMsgId,
    required String content,
  }) {
    if (!_activeMembersGroup10.contains(userId) || groupId != 10) {
      _transports[userId]?.emitEvent(
        WsIncomingEvent(
          type: 'error',
          payload: {
            'code': 'FORBIDDEN_GROUP',
            'client_msg_id': clientMsgId,
            'message': 'Không có quyền gửi tin.',
          },
        ),
      );
      return;
    }

    final existing = _dbMessages.where(
      (m) => m['sender_id'] == userId && m['client_msg_id'] == clientMsgId,
    );
    if (existing.isNotEmpty) {
      _transports[userId]?.emitEvent(
        WsIncomingEvent(
          type: 'message_ack',
          payload: {'group_id': groupId, 'message': existing.first},
        ),
      );
      return;
    }

    final msg = {
      'id': _nextId++,
      'group_id': groupId,
      'sender_id': userId,
      'sender_name': userId == 1 ? 'Thành viên A' : 'Thành viên B',
      'client_msg_id': clientMsgId,
      'content': content,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    _dbMessages.add(msg);

    _transports[userId]?.emitEvent(
      WsIncomingEvent(
        type: 'message_ack',
        payload: {'group_id': groupId, 'message': msg},
      ),
    );
    for (final entry in _transports.entries) {
      if (_activeMembersGroup10.contains(entry.key) &&
          entry.value.currentState == WsConnectionState.connected) {
        entry.value.emitEvent(
          WsIncomingEvent(
            type: 'chat_message',
            payload: {'group_id': groupId, 'message': msg},
          ),
        );
      }
    }
  }
}

class _FakeTransport implements ChatRealtimeTransport {
  _FakeTransport({required this.server, required this.userId});

  final _FakeChatServer server;
  final int userId;

  final _stateCtrl = StreamController<WsConnectionState>.broadcast();
  final _eventCtrl = StreamController<WsIncomingEvent>.broadcast();
  WsConnectionState _state = WsConnectionState.disconnected;

  @override
  Stream<WsConnectionState> get connectionStates => _stateCtrl.stream;

  @override
  Stream<WsIncomingEvent> get events => _eventCtrl.stream;

  @override
  WsConnectionState get currentState => _state;

  void setState(WsConnectionState next) {
    _state = next;
    _stateCtrl.add(next);
  }

  void emitEvent(WsIncomingEvent event) {
    _eventCtrl.add(event);
  }

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {
    setState(WsConnectionState.connected);
  }

  @override
  Future<void> joinGroup(int groupId) async {}

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    server.handleWsSend(
      userId: userId,
      groupId: groupId,
      clientMsgId: clientMsgId,
      content: content,
    );
  }

  @override
  Future<void> disconnect() async {
    setState(WsConnectionState.disconnected);
  }
}
