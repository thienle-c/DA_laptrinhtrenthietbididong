import 'package:material_ui/material_ui.dart';

import '../models/preview_models.dart';
import 'preview_repository.dart';

/// Session-scoped UI state. Replace this boundary with API-backed adapters later.
/// No persistence, network, device permissions or platform services are used.
class PreviewStore extends ChangeNotifier {
  PreviewStore({PreviewRepository repository = const MockPreviewRepository()})
    : repository = repository {
    user = repository.users.first;
    notices = repository.notices();
    if (tours.isNotEmpty && departures.isNotEmpty) {
      bookings.add(
        Booking(
          'MOCK-B001',
          tours.first,
          departures.first,
          1,
          status: 'Đã xác nhận',
        ),
      );
    }
    if (activities.isNotEmpty) {
      final first = activities.first;
      reminders.add(
        PreviewReminder(first.id, first.name, '${first.time} · 20/12/2026'),
      );
    }
  }
  final PreviewRepository repository;
  List<PreviewUser> get users => repository.users;
  List<Tour> get tours => repository.tours;
  List<TravelGroup> get groups => repository.groups;
  List<Activity> get activities => repository.activities;
  List<String> get departures => repository.departures;
  late PreviewUser user;
  ThemeMode themeMode = ThemeMode.light;
  bool offline = false;
  bool downloaded = false;
  bool sharing = false;
  bool locationPermission = false;
  bool gps = true;
  DateTime? lastSync;
  int cachedVersion = 0;
  final int serverVersion = 2;
  final bookings = <Booking>[];
  late final List<PreviewNotice> notices;
  final reminders = <PreviewReminder>[];
  final attendance = <AttendanceRecord>[];
  final Map<String, List<PreviewMessage>> _messages = {};
  List<PreviewMessage> messages(String group) =>
      _messages.putIfAbsent(group, () => repository.messages(group));
  bool get isLeader => user.role == PreviewRole.leader;
  void recordAttendance(String groupId, String result) => update(() {
    attendance.add(AttendanceRecord(groupId, result, 'Vừa xong · Mock'));
  });
  void update(VoidCallback action) {
    action();
    notifyListeners();
  }

  void resetSession() {
    user = users.first;
    offline = downloaded = sharing = locationPermission = false;
    gps = true;
    lastSync = null;
    cachedVersion = 0;
    bookings.clear();
    notices
      ..clear()
      ..addAll(repository.notices());
    reminders.clear();
    attendance.clear();
    _messages.clear();
    notifyListeners();
  }
}
