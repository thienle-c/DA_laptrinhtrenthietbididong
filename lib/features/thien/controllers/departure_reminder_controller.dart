import 'package:flutter/foundation.dart';

import '../contracts/thien_integrations.dart';
import '../models/departure_reminder.dart';
import '../repositories/reminder_repository.dart';

class DepartureReminderController extends ChangeNotifier {
  DepartureReminderController({
    required this.authProvider,
    required this.repository,
  });

  final AuthSessionProvider authProvider;
  final ReminderRepository repository;

  final List<DepartureReminderRecord> _records = [];
  bool _loading = false;
  bool _fromOfflineCache = false;
  bool _permissionDenied = false;
  DateTime? _lastSyncedAtUtc;
  String? _statusMessage;
  bool _disposed = false;
  Future<void>? _activeSync;

  List<DepartureReminderRecord> get records => List.unmodifiable(_records);
  bool get loading => _loading;
  bool get fromOfflineCache => _fromOfflineCache;
  bool get permissionDenied => _permissionDenied;
  DateTime? get lastSyncedAtUtc => _lastSyncedAtUtc;
  String? get statusMessage => _statusMessage;
  bool get hasSession => authProvider.currentSession != null;

  Future<void> initializeAndSync() async {
    final current = _activeSync;
    if (current != null) return current;
    final future = _sync();
    _activeSync = future;
    try {
      await future;
    } finally {
      _activeSync = null;
    }
  }

  Future<void> waitForSync() async {
    await _activeSync;
  }

  Future<void> _sync() async {
    final session = authProvider.currentSession;
    if (session == null) {
      _records.clear();
      _statusMessage = 'Chưa đăng nhập nên không thể hiển thị lịch khởi hành.';
      _notify();
      return;
    }

    _loading = true;
    _statusMessage = null;
    _notify();

    // Đọc bản lưu SQLite trước để người dùng thấy dữ liệu ngay cả khi offline
    final cached = await repository.loadCachedReminders(session.userId);
    if (cached.isNotEmpty) {
      _records
        ..clear()
        ..addAll(cached);
      _lastSyncedAtUtc = cached
          .map((r) => r.lastSyncedAtUtc)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      _notify();
    }

    final report = await repository.syncFromItinerary(session.userId);
    _records
      ..clear()
      ..addAll(report.records);
    _lastSyncedAtUtc = report.syncedAtUtc;
    _fromOfflineCache = report.fromOfflineCache;
    _permissionDenied = report.permissionDenied;
    _statusMessage = report.warningMessage;
    _loading = false;
    _notify();
  }

  Future<String?> toggleReminder(
    DepartureReminderRecord record,
    bool enabled,
  ) async {
    final session = authProvider.currentSession;
    if (session == null) return 'Phiên đăng nhập đã hết hạn.';

    final outcome = await repository.updateReminderSettings(
      userId: session.userId,
      itineraryItemId: record.itineraryItemId,
      enabled: enabled,
      leadMinutes: record.leadMinutes,
    );

    _replaceRecord(outcome.record);
    _permissionDenied = outcome.permissionDenied;
    _statusMessage = outcome.message;
    _notify();
    return outcome.message;
  }

  Future<String?> changeLeadMinutes(
    DepartureReminderRecord record,
    int leadMinutes,
  ) async {
    final session = authProvider.currentSession;
    if (session == null) return 'Phiên đăng nhập đã hết hạn.';

    final outcome = await repository.updateReminderSettings(
      userId: session.userId,
      itineraryItemId: record.itineraryItemId,
      enabled: record.enabled,
      leadMinutes: leadMinutes,
    );

    _replaceRecord(outcome.record);
    _permissionDenied = outcome.permissionDenied;
    _statusMessage = outcome.message;
    _notify();
    return outcome.message;
  }

  Future<void> clearForAccount(int userId) async {
    await repository.clearRemindersOnLogoutOrAccountSwitch(userId);
    _records.clear();
    _lastSyncedAtUtc = null;
    _statusMessage = null;
    _notify();
  }

  void _replaceRecord(DepartureReminderRecord next) {
    final idx = _records.indexWhere(
      (r) => r.itineraryItemId == next.itineraryItemId,
    );
    if (idx != -1) {
      _records[idx] = next;
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
