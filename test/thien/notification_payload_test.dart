import 'package:android_project1/features/thien/models/notification_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NotificationRoutePayload', () {
    test('Serialize và parse đúng payload departure_reminder', () {
      final raw = NotificationRoutePayload.departureReminder(
        groupId: 1,
        itineraryItemId: '12',
        recipientUserId: 7,
      ).toJsonString();

      final parsed = NotificationRoutePayload.tryParse(raw);
      expect(parsed, isNotNull);
      expect(parsed!.type, NotificationRouteType.departureReminder);
      expect(parsed.groupId, 1);
      expect(parsed.itineraryItemId, '12');
      expect(parsed.recipientUserId, 7);
      expect(raw.contains('token'), isFalse);
      expect(raw.contains('password'), isFalse);
    });

    test('Serialize và parse đúng payload announcement và chat_message', () {
      final annRaw = NotificationRoutePayload.announcement(
        groupId: 2,
        announcementId: 5,
      ).toJsonString();
      final annParsed = NotificationRoutePayload.tryParse(annRaw);
      expect(annParsed?.type, NotificationRouteType.announcement);
      expect(annParsed?.groupId, 2);
      expect(annParsed?.announcementId, 5);
      expect(annParsed?.recipientUserId, isNull);

      final chatRaw = NotificationRoutePayload.chatMessage(
        groupId: 3,
        messageId: 77,
      ).toJsonString();
      final chatParsed = NotificationRoutePayload.tryParse(chatRaw);
      expect(chatParsed?.type, NotificationRouteType.chatMessage);
      expect(chatParsed?.groupId, 3);
      expect(chatParsed?.messageId, 77);
    });

    test('Từ chối payload rỗng, sai JSON hoặc thiếu ID định tuyến', () {
      expect(NotificationRoutePayload.tryParse(null), isNull);
      expect(NotificationRoutePayload.tryParse(''), isNull);
      expect(NotificationRoutePayload.tryParse('{bad json'), isNull);
      expect(
        NotificationRoutePayload.tryParse(
          '{"type":"announcement","group_id":1,"announcement_id":2,"recipient_user_id":0}',
        ),
        isNull,
      );
      expect(
        NotificationRoutePayload.tryParse(
          '{"type":"announcement","group_id":1}',
        ),
        isNull,
      );
      expect(
        NotificationRoutePayload.tryParse(
          '{"type":"departure_reminder","group_id":0,"itinerary_item_id":"1"}',
        ),
        isNull,
      );
    });
  });
}
