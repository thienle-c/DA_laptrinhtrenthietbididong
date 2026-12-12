import 'package:intl/intl.dart';

import '../contracts/thien_integrations.dart';
import '../models/departure_reminder.dart';
import '../models/notification_payload.dart';
import '../services/local_notification_gateway.dart';
import '../services/reminder_local_db.dart';

class ReminderSyncReport {
  const ReminderSyncReport({
    required this.records,
    required this.syncedAtUtc,
    required this.fromOfflineCache,
    this.permissionDenied = false,
    this.warningMessage,
  });

  final List<DepartureReminderRecord> records;
  final DateTime? syncedAtUtc;
  final bool fromOfflineCache;
  final bool permissionDenied;
  final String? warningMessage;
}

class ToggleReminderOutcome {
  const ToggleReminderOutcome({
    required this.record,
    required this.osScheduled,
    required this.permissionDenied,
    this.message,
  });

  final DepartureReminderRecord record;
  final bool osScheduled;
  final bool permissionDenied;
  final String? message;
}

class ReminderRepository {
  ReminderRepository({
    required this.localDb,
    required this.notificationGateway,
    required this.groupAccessProvider,
    required this.itinerarySourceProvider,
    DateTime Function()? nowUtc,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  final ReminderLocalDb localDb;
  final LocalNotificationGateway notificationGateway;
  final GroupAccessProvider groupAccessProvider;
  final ItinerarySourceProvider itinerarySourceProvider;
  final DateTime Function() _nowUtc;

  Future<List<DepartureReminderRecord>> loadCachedReminders(int userId) {
    return localDb.getRemindersForUser(userId);
  }

  /// Đồng bộ dữ liệu lịch trình của Việt với cấu hình nhắc SQLite cục bộ:
  /// - Giữ nguyên lựa chọn `enabled` và `leadMinutes` của user nếu lịch còn hợp lệ.
  /// - Hủy nhắc OS nếu lịch bị hủy, đã qua giờ, hoặc user mất quyền thành viên đoàn.
  /// - Cập nhật nhắc OS nếu giờ khởi hành thay đổi.
  Future<ReminderSyncReport> syncFromItinerary(int userId) async {
    final nowUtc = _nowUtc();
    try {
      final activeGroups = await groupAccessProvider.fetchMyActiveGroups();
      final activeGroupIds = activeGroups
          .where((g) => g.isActiveMember)
          .map((g) => g.groupId)
          .toList();

      final latestItems = await itinerarySourceProvider.fetchDeparturesForUser(
        userId: userId,
        activeGroupIds: activeGroupIds,
      );

      final existingList = await localDb.getRemindersForUser(userId);
      final existingMap = {
        for (final item in existingList) item.itineraryItemId: item,
      };
      final incomingIds = {
        for (final item in latestItems) item.itineraryItemId,
      };

      // Hủy nhắc cho các lịch không còn thuộc đoàn hoạt động hoặc đã bị gỡ khỏi lịch trình
      for (final old in existingList) {
        final stillInActiveGroup = activeGroupIds.contains(old.groupId);
        final stillInItinerary = incomingIds.contains(old.itineraryItemId);
        if (!stillInActiveGroup || !stillInItinerary) {
          await notificationGateway.cancelReminder(old.notificationId);
          await localDb.deleteReminder(userId, old.itineraryItemId);
        }
      }

      var anyPermissionDenied = false;
      String? warning;

      for (final item in latestItems) {
        final prev = existingMap[item.itineraryItemId];
        final notificationId =
            prev?.notificationId ??
            ReminderLocalDb.buildStableNotificationId(
              userId,
              item.itineraryItemId,
            );

        final enabled = prev?.enabled ?? !item.isCancelled;
        final leadMinutes =
            prev?.leadMinutes ?? DepartureReminderRecord.defaultLeadMinutes;

        var nextRecord = DepartureReminderRecord(
          userId: userId,
          itineraryItemId: item.itineraryItemId,
          groupId: item.groupId,
          groupName: item.groupName,
          title: item.title,
          departureAtUtc: item.departureAtUtc.toUtc(),
          meetingPoint: item.meetingPoint,
          enabled: item.isCancelled ? false : enabled,
          leadMinutes: leadMinutes,
          notificationId: notificationId,
          isCancelled: item.isCancelled,
          lastSyncedAtUtc: nowUtc,
          lastScheduledAtUtc: prev?.lastScheduledAtUtc,
        );

        final shouldSchedule =
            nextRecord.enabled &&
            !nextRecord.isCancelled &&
            !nextRecord.isPast(nowUtc) &&
            !nextRecord.isTriggerPast(nowUtc);

        if (!shouldSchedule) {
          await notificationGateway.cancelReminder(notificationId);
          nextRecord = nextRecord.copyWith(clearLastScheduled: true);
        } else {
          final scheduleResult = await _scheduleOnOs(nextRecord);
          if (scheduleResult.success) {
            nextRecord = nextRecord.copyWith(lastScheduledAtUtc: nowUtc);
          } else {
            // Không đánh dấu đã đặt nhắc nếu thao tác thực tế thất bại
            nextRecord = nextRecord.copyWith(
              enabled: false,
              clearLastScheduled: true,
            );
            if (scheduleResult.permissionDenied) {
              anyPermissionDenied = true;
            }
            warning ??= scheduleResult.errorMessage;
          }
        }

        await localDb.upsertReminder(nextRecord);
      }

      final updated = await localDb.getRemindersForUser(userId);
      return ReminderSyncReport(
        records: updated,
        syncedAtUtc: nowUtc,
        fromOfflineCache: false,
        permissionDenied: anyPermissionDenied,
        warningMessage: warning,
      );
    } catch (e) {
      final cached = await localDb.getRemindersForUser(userId);
      final latestSync = cached.isNotEmpty
          ? cached
                .map((r) => r.lastSyncedAtUtc)
                .reduce((a, b) => a.isAfter(b) ? a : b)
          : null;

      return ReminderSyncReport(
        records: cached,
        syncedAtUtc: latestSync,
        fromOfflineCache: true,
        warningMessage:
            'Không thể đồng bộ lịch mới từ máy chủ ($e). Dữ liệu bên dưới là bản đã lưu cục bộ.',
      );
    }
  }

  Future<ToggleReminderOutcome> updateReminderSettings({
    required int userId,
    required String itineraryItemId,
    required bool enabled,
    required int leadMinutes,
  }) async {
    final nowUtc = _nowUtc();
    final current = await localDb.getReminder(userId, itineraryItemId);
    if (current == null) {
      throw StateError('Không tìm thấy lịch khởi hành $itineraryItemId.');
    }

    if (current.isCancelled) {
      await notificationGateway.cancelReminder(current.notificationId);
      final updated = current.copyWith(
        enabled: false,
        leadMinutes: leadMinutes,
        clearLastScheduled: true,
      );
      await localDb.upsertReminder(updated);
      return ToggleReminderOutcome(
        record: updated,
        osScheduled: false,
        permissionDenied: false,
        message: 'Lịch khởi hành này đã bị hủy, không thể bật nhắc.',
      );
    }

    if (!enabled) {
      await notificationGateway.cancelReminder(current.notificationId);
      final updated = current.copyWith(
        enabled: false,
        leadMinutes: leadMinutes,
        clearLastScheduled: true,
      );
      await localDb.upsertReminder(updated);
      return ToggleReminderOutcome(
        record: updated,
        osScheduled: false,
        permissionDenied: false,
        message: 'Đã tắt nhắc lịch khởi hành.',
      );
    }

    final candidate = current.copyWith(enabled: true, leadMinutes: leadMinutes);

    if (candidate.isPast(nowUtc)) {
      await notificationGateway.cancelReminder(candidate.notificationId);
      final updated = candidate.copyWith(
        enabled: false,
        clearLastScheduled: true,
      );
      await localDb.upsertReminder(updated);
      return ToggleReminderOutcome(
        record: updated,
        osScheduled: false,
        permissionDenied: false,
        message: 'Giờ khởi hành đã qua nên không thể đặt nhắc.',
      );
    }

    if (candidate.isTriggerPast(nowUtc)) {
      await notificationGateway.cancelReminder(candidate.notificationId);
      final updated = candidate.copyWith(
        enabled: false,
        clearLastScheduled: true,
      );
      await localDb.upsertReminder(updated);
      return ToggleReminderOutcome(
        record: updated,
        osScheduled: false,
        permissionDenied: false,
        message:
            'Thời điểm nhắc (trước $leadMinutes phút) đã qua. Hãy chọn mốc thời gian ngắn hơn.',
      );
    }

    final result = await _scheduleOnOs(candidate);
    if (!result.success) {
      final reverted = candidate.copyWith(
        enabled: false,
        clearLastScheduled: true,
      );
      await localDb.upsertReminder(reverted);
      return ToggleReminderOutcome(
        record: reverted,
        osScheduled: false,
        permissionDenied: result.permissionDenied,
        message:
            result.errorMessage ??
            'Không thể đặt nhắc trên thiết bị. Trạng thái nhắc chưa được bật.',
      );
    }

    final saved = candidate.copyWith(lastScheduledAtUtc: nowUtc);
    await localDb.upsertReminder(saved);
    return ToggleReminderOutcome(
      record: saved,
      osScheduled: true,
      permissionDenied: false,
      message: 'Đã đặt nhắc cục bộ trước $leadMinutes phút.',
    );
  }

  /// Hủy toàn bộ nhắc trên OS khi đăng xuất hoặc chuyển tài khoản.
  Future<void> clearRemindersOnLogoutOrAccountSwitch(int userId) async {
    final existing = await localDb.getRemindersForUser(userId);
    for (final item in existing) {
      await notificationGateway.cancelReminder(item.notificationId);
    }
    await localDb.deleteAllForUser(userId);
  }

  Future<ScheduleNotificationResult> _scheduleOnOs(
    DepartureReminderRecord record,
  ) {
    final localDeparture = record.departureAtUtc.toLocal();
    final timeStr = DateFormat('HH:mm dd/MM').format(localDeparture);
    final meetingSuffix =
        (record.meetingPoint != null && record.meetingPoint!.trim().isNotEmpty)
        ? ' • Điểm hẹn: ${record.meetingPoint}'
        : '';

    final payload = NotificationRoutePayload.departureReminder(
      groupId: record.groupId,
      itineraryItemId: record.itineraryItemId,
      recipientUserId: record.userId,
    ).toJsonString();

    return notificationGateway.scheduleDepartureReminder(
      notificationId: record.notificationId,
      title: 'Sắp khởi hành (${record.groupName})',
      body: '${record.title} lúc $timeStr$meetingSuffix',
      scheduledAtUtc: record.triggerAtUtc,
      payload: payload,
    );
  }
}
