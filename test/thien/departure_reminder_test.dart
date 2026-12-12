import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/controllers/departure_reminder_controller.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/repositories/reminder_repository.dart';
import 'package:android_project1/features/thien/services/local_notification_gateway.dart';
import 'package:android_project1/features/thien/services/reminder_local_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('DepartureReminderRepository & SQLite', () {
    late ReminderLocalDb localDb;
    late _FakeNotificationGateway gateway;

    setUp(() {
      localDb = ReminderLocalDb(
        databaseFactoryOverride: databaseFactoryFfi,
        dbPathOverride: inMemoryDatabasePath,
      );
      gateway = _FakeNotificationGateway();
    });

    tearDown(() async {
      await localDb.close();
    });

    test('Bật/tắt nhắc với ID ổn định, tự cập nhật/hủy khi đổi giờ hoặc hủy lịch, logout hủy hết nhắc', () async {
      final now = DateTime.utc(2026, 12, 11, 6, 0);
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 10,
          fullName: 'Khách A',
          role: 'customer',
          accessToken: 'tok-10',
        ),
      );
      final groups = _MutableGroupProvider([
        const TourGroupSummary(
          groupId: 5,
          groupName: 'Đoàn Phú Quốc',
          memberRole: 'member',
          isActiveMember: true,
        ),
      ]);
      final itinerary = _MutableItineraryProvider([
        ItineraryDepartureItem(
          itineraryItemId: 'it_pq_1',
          groupId: 5,
          groupName: 'Đoàn Phú Quốc',
          title: 'Lên tàu ra đảo',
          departureAtUtc: now.add(const Duration(hours: 3)),
          meetingPoint: 'Cảng An Thới',
        ),
      ]);

      final repo = ReminderRepository(
        localDb: localDb,
        notificationGateway: gateway,
        groupAccessProvider: groups,
        itinerarySourceProvider: itinerary,
        nowUtc: () => now,
      );
      final ctrl = DepartureReminderController(
        authProvider: auth,
        repository: repo,
      );

      await ctrl.initializeAndSync();
      expect(ctrl.records.length, 1);
      final firstId = ctrl.records.first.notificationId;
      expect(gateway.scheduledById.containsKey(firstId), isTrue);

      // Đổi giờ khởi hành -> giữ cùng notificationId để ghi đè đúng nhắc
      itinerary.items = [
        ItineraryDepartureItem(
          itineraryItemId: 'it_pq_1',
          groupId: 5,
          groupName: 'Đoàn Phú Quốc',
          title: 'Lên tàu ra đảo',
          departureAtUtc: now.add(const Duration(hours: 5)),
          meetingPoint: 'Cảng An Thới',
        ),
      ];
      await ctrl.initializeAndSync();
      expect(ctrl.records.first.notificationId, firstId);
      expect(
        gateway.scheduledById[firstId],
        now.add(const Duration(hours: 5)).subtract(const Duration(minutes: 30)),
      );

      // Hủy lịch -> tự hủy nhắc trên OS và tắt công tắc
      itinerary.items = [
        ItineraryDepartureItem(
          itineraryItemId: 'it_pq_1',
          groupId: 5,
          groupName: 'Đoàn Phú Quốc',
          title: 'Lên tàu ra đảo',
          departureAtUtc: now.add(const Duration(hours: 5)),
          isCancelled: true,
        ),
      ];
      await ctrl.initializeAndSync();
      expect(ctrl.records.first.enabled, isFalse);
      expect(gateway.scheduledById.containsKey(firstId), isFalse);

      // Đăng xuất -> xóa sạch nhắc của user
      await ctrl.clearForAccount(10);
      expect(ctrl.records, isEmpty);
      ctrl.dispose();
    });

    test('Từ chối quyền thông báo không báo đã đặt nhắc giả', () async {
      gateway.allowPermission = false;
      final now = DateTime.utc(2026, 12, 11, 6, 0);
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 11,
          fullName: 'Khách B',
          role: 'customer',
          accessToken: 'tok-11',
        ),
      );
      final repo = ReminderRepository(
        localDb: localDb,
        notificationGateway: gateway,
        groupAccessProvider: _MutableGroupProvider([
          const TourGroupSummary(
            groupId: 6,
            groupName: 'Đoàn Sa Pa',
            memberRole: 'member',
            isActiveMember: true,
          ),
        ]),
        itinerarySourceProvider: _MutableItineraryProvider([
          ItineraryDepartureItem(
            itineraryItemId: 'it_sp_1',
            groupId: 6,
            groupName: 'Đoàn Sa Pa',
            title: 'Xe xuất phát đi Fansipan',
            departureAtUtc: now.add(const Duration(hours: 4)),
          ),
        ]),
        nowUtc: () => now,
      );

      final ctrl = DepartureReminderController(
        authProvider: auth,
        repository: repo,
      );
      await ctrl.initializeAndSync();

      expect(ctrl.permissionDenied, isTrue);
      expect(ctrl.records.first.enabled, isFalse);
      expect(ctrl.records.first.lastScheduledAtUtc, isNull);
      ctrl.dispose();
    });
  });
}

class _MutableGroupProvider implements GroupAccessProvider {
  _MutableGroupProvider(this.groups);
  List<TourGroupSummary> groups;

  @override
  Future<List<TourGroupSummary>> fetchMyActiveGroups() async =>
      groups.where((g) => g.isActiveMember).toList();
}

class _MutableItineraryProvider implements ItinerarySourceProvider {
  _MutableItineraryProvider(this.items);
  List<ItineraryDepartureItem> items;

  @override
  Future<List<ItineraryDepartureItem>> fetchDeparturesForUser({
    required int userId,
    required List<int> activeGroupIds,
  }) async {
    return items.where((i) => activeGroupIds.contains(i.groupId)).toList();
  }
}

class _FakeNotificationGateway implements LocalNotificationGateway {
  bool allowPermission = true;
  final Map<int, DateTime> scheduledById = {};

  @override
  Future<void> initialize({
    void Function(String? payload)? onNotificationTap,
  }) async {}

  @override
  Future<String?> getLaunchNotificationPayload() async => null;

  @override
  Future<bool> hasOrRequestPermission() async => allowPermission;

  @override
  Future<ScheduleNotificationResult> scheduleDepartureReminder({
    required int notificationId,
    required String title,
    required String body,
    required DateTime scheduledAtUtc,
    String? payload,
  }) async {
    if (!allowPermission) {
      return const ScheduleNotificationResult(
        success: false,
        permissionDenied: true,
        errorMessage: 'Người dùng từ chối quyền thông báo.',
      );
    }
    scheduledById[notificationId] = scheduledAtUtc;
    return const ScheduleNotificationResult(
      success: true,
      permissionDenied: false,
    );
  }

  @override
  Future<bool> showImmediateNotification({
    required int notificationId,
    required String title,
    required String body,
    String? payload,
  }) async => allowPermission;

  @override
  Future<void> cancelReminder(int notificationId) async {
    scheduledById.remove(notificationId);
  }
}
