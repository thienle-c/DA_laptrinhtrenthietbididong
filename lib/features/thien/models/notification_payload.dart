import 'dart:convert';

enum NotificationRouteType {
  departureReminder('departure_reminder'),
  announcement('announcement'),
  chatMessage('chat_message');

  const NotificationRouteType(this.wireValue);
  final String wireValue;

  static NotificationRouteType? fromWire(String? raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    return null;
  }
}

/// Payload định tuyến tối thiểu gắn với thông báo cục bộ.
/// Tuyệt đối không chứa token, mật khẩu hoặc dữ liệu nhạy cảm.
class NotificationRoutePayload {
  const NotificationRoutePayload({
    required this.type,
    required this.groupId,
    this.announcementId,
    this.itineraryItemId,
    this.messageId,
    this.recipientUserId,
  });

  factory NotificationRoutePayload.departureReminder({
    required int groupId,
    required String itineraryItemId,
    int? recipientUserId,
  }) {
    return NotificationRoutePayload(
      type: NotificationRouteType.departureReminder,
      groupId: groupId,
      itineraryItemId: itineraryItemId,
      recipientUserId: recipientUserId,
    );
  }

  factory NotificationRoutePayload.announcement({
    required int groupId,
    required int announcementId,
    int? recipientUserId,
  }) {
    return NotificationRoutePayload(
      type: NotificationRouteType.announcement,
      groupId: groupId,
      announcementId: announcementId,
      recipientUserId: recipientUserId,
    );
  }

  factory NotificationRoutePayload.chatMessage({
    required int groupId,
    int? messageId,
    int? recipientUserId,
  }) {
    return NotificationRoutePayload(
      type: NotificationRouteType.chatMessage,
      groupId: groupId,
      messageId: messageId,
      recipientUserId: recipientUserId,
    );
  }

  final NotificationRouteType type;
  final int groupId;
  final int? announcementId;
  final String? itineraryItemId;
  final int? messageId;
  final int? recipientUserId;

  String toJsonString() {
    final map = <String, Object>{
      'type': type.wireValue,
      'group_id': groupId,
      'announcement_id': ?announcementId,
      if (itineraryItemId != null && itineraryItemId!.isNotEmpty)
        'itinerary_item_id': itineraryItemId!,
      'message_id': ?messageId,
      'recipient_user_id': ?recipientUserId,
    };
    return jsonEncode(map);
  }

  static NotificationRoutePayload? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final type = NotificationRouteType.fromWire(decoded['type'] as String?);
      final groupId = (decoded['group_id'] as num?)?.toInt();
      if (type == null || groupId == null || groupId <= 0) return null;
      final recipient = decoded['recipient_user_id'];
      if (recipient != null && (recipient is! int || recipient <= 0)) {
        return null;
      }
      final recipientUserId = recipient as int?;

      switch (type) {
        case NotificationRouteType.departureReminder:
          final rawIt = decoded['itinerary_item_id'];
          final itId = rawIt?.toString().trim() ?? '';
          if (itId.isEmpty) return null;
          return NotificationRoutePayload.departureReminder(
            groupId: groupId,
            itineraryItemId: itId,
            recipientUserId: recipientUserId,
          );
        case NotificationRouteType.announcement:
          final annId = (decoded['announcement_id'] as num?)?.toInt();
          if (annId == null || annId <= 0) return null;
          return NotificationRoutePayload.announcement(
            groupId: groupId,
            announcementId: annId,
            recipientUserId: recipientUserId,
          );
        case NotificationRouteType.chatMessage:
          final msgId = (decoded['message_id'] as num?)?.toInt();
          return NotificationRoutePayload.chatMessage(
            groupId: groupId,
            messageId: msgId,
            recipientUserId: recipientUserId,
          );
      }
    } catch (_) {
      return null;
    }
  }
}
