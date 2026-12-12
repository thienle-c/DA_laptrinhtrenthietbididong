enum ChatDeliveryStatus { sending, sent, failed }

class ChatMessage {
  const ChatMessage({
    this.serverId,
    required this.groupId,
    required this.senderId,
    required this.senderName,
    required this.clientMsgId,
    required this.content,
    required this.createdAtUtc,
    required this.status,
    this.errorMessage,
  });

  final int? serverId;
  final int groupId;
  final int senderId;
  final String senderName;
  final String clientMsgId;
  final String content;
  final DateTime createdAtUtc;
  final ChatDeliveryStatus status;
  final String? errorMessage;

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      serverId: (json['id'] as num?)?.toInt(),
      groupId: (json['group_id'] as num).toInt(),
      senderId: (json['sender_id'] as num).toInt(),
      senderName: (json['sender_name'] as String?) ?? 'Thành viên',
      clientMsgId: (json['client_msg_id'] as String?) ?? '',
      content: (json['content'] as String?) ?? '',
      createdAtUtc: DateTime.parse(json['created_at'] as String).toUtc(),
      status: ChatDeliveryStatus.sent,
    );
  }

  ChatMessage copyWith({
    int? serverId,
    ChatDeliveryStatus? status,
    DateTime? createdAtUtc,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ChatMessage(
      serverId: serverId ?? this.serverId,
      groupId: groupId,
      senderId: senderId,
      senderName: senderName,
      clientMsgId: clientMsgId,
      content: content,
      createdAtUtc: createdAtUtc ?? this.createdAtUtc,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ChatMessagesPage {
  const ChatMessagesPage({
    required this.groupId,
    required this.groupName,
    required this.items,
    required this.hasMore,
  });

  final int groupId;
  final String groupName;
  final List<ChatMessage> items;
  final bool hasMore;
}
