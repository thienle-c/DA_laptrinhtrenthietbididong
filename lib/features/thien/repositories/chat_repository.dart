import '../models/chat_message.dart';
import '../services/chat_websocket_client.dart';
import '../services/thien_http_client.dart';

class ChatRepository {
  ChatRepository({required this.httpClient, required this.realtimeTransport});

  final ThienHttpClient httpClient;
  final ChatRealtimeTransport realtimeTransport;

  Stream<WsConnectionState> get connectionStates =>
      realtimeTransport.connectionStates;

  Stream<WsIncomingEvent> get events => realtimeTransport.events;

  WsConnectionState get currentConnectionState =>
      realtimeTransport.currentState;

  Future<ChatMessagesPage> fetchMessages({
    required int groupId,
    int? beforeId,
    int? afterId,
    int limit = 30,
  }) async {
    final query = <String, String>{
      'group_id': groupId.toString(),
      'limit': limit.toString(),
      if (beforeId != null) 'before_id': beforeId.toString(),
      if (afterId != null) 'after_id': afterId.toString(),
    };

    final data = await httpClient.getJson(
      '/chat/messages.php',
      queryParameters: query,
    );
    final rawItems = (data['items'] as List<dynamic>? ?? []);
    final items = rawItems
        .whereType<Map<String, dynamic>>()
        .map(ChatMessage.fromJson)
        .toList();

    return ChatMessagesPage(
      groupId: (data['group_id'] as num?)?.toInt() ?? groupId,
      groupName: (data['group_name'] as String?) ?? 'Đoàn #$groupId',
      items: items,
      hasMore: (data['has_more'] as bool?) ?? false,
    );
  }

  Future<void> connectRealtime({
    required String accessToken,
    required int groupId,
  }) async {
    await realtimeTransport.connect(accessToken: accessToken, groupId: groupId);
  }

  Future<void> joinGroup(int groupId) async {
    await realtimeTransport.joinGroup(groupId);
  }

  Future<void> sendRealtime({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    await realtimeTransport.sendChatMessage(
      groupId: groupId,
      clientMsgId: clientMsgId,
      content: content,
    );
  }

  /// Dự phòng qua REST trong trường hợp WebSocket chưa sẵn sàng nhưng mạng vẫn thông.
  Future<ChatMessage> sendViaRest({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    final data = await httpClient.postJson(
      '/chat/messages.php',
      body: {
        'group_id': groupId,
        'client_msg_id': clientMsgId,
        'content': content,
      },
    );
    return ChatMessage.fromJson(data['message'] as Map<String, dynamic>);
  }

  Future<void> disconnectRealtime() async {
    await realtimeTransport.disconnect();
  }
}
