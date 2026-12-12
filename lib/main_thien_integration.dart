import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'features/thien/contracts/thien_integrations.dart';
import 'features/thien/controllers/announcement_controller.dart';
import 'features/thien/controllers/departure_reminder_controller.dart';
import 'features/thien/controllers/group_chat_controller.dart';
import 'features/thien/models/auth_session.dart';
import 'features/thien/models/notification_payload.dart';
import 'features/thien/repositories/announcement_repository.dart';
import 'features/thien/repositories/chat_repository.dart';
import 'features/thien/repositories/reminder_repository.dart';
import 'features/thien/screens/integration_login_screen.dart';
import 'features/thien/screens/thien_hub_screen.dart';
import 'features/thien/services/chat_websocket_client.dart';
import 'features/thien/services/local_notification_gateway.dart';
import 'features/thien/services/reminder_local_db.dart';
import 'features/thien/services/thien_api_config.dart';
import 'features/thien/services/thien_api_exception.dart';
import 'features/thien/services/thien_http_client.dart';
import 'features/thien/theme/thien_theme.dart';

/// Điểm khởi chạy kiểm thử tích hợp với backend PHP REST + MySQL + WebSocket thật.
/// Không hard-code token hoặc mật khẩu; người dùng nhập token ở màn hình truy cập
/// hoặc truyền qua `--dart-define=CMP177_TEST_TOKEN=...` khi chạy test tự động.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ThienIntegrationApp());
}

class ThienIntegrationApp extends StatefulWidget {
  const ThienIntegrationApp({super.key});

  @override
  State<ThienIntegrationApp> createState() => _ThienIntegrationAppState();
}

class _ThienIntegrationAppState extends State<ThienIntegrationApp> {
  static const String _defaultApiBase = String.fromEnvironment(
    'CMP177_API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8080',
  );
  static const String _defaultWsUrl = String.fromEnvironment(
    'CMP177_WS_URL',
    defaultValue: 'ws://10.0.2.2:8081',
  );
  static const String _initialToken = String.fromEnvironment(
    'CMP177_TEST_TOKEN',
  );
  static const _testReminderId = 99001;
  static const _testScheduledReminderId = 99002;
  static const _testAnnouncementId = 99003;

  final FlutterLocalNotificationGateway _notificationGateway =
      FlutterLocalNotificationGateway();
  final ReminderLocalDb _localDb = ReminderLocalDb();
  final _MutableSessionProvider _authProvider = _MutableSessionProvider();

  _IntegrationScope? _scope;
  NotificationRoutePayload? _pendingRoute;
  int _pendingRouteSeq = 0;
  String? _loginError;
  bool _bootstrapping = true;

  @override
  void initState() {
    super.initState();
    _bootstrapNotificationsAndSession();
  }

  Future<void> _bootstrapNotificationsAndSession() async {
    await _notificationGateway.initialize(
      onNotificationTap: _handleNotificationTapPayload,
    );
    final launchPayload = await _notificationGateway
        .getLaunchNotificationPayload();
    if (mounted && launchPayload != null) {
      final parsed = NotificationRoutePayload.tryParse(launchPayload);
      if (parsed != null) {
        debugPrint(
          '[CMP177-NOTIF] launch_payload type=${parsed.type.wireValue} group_id=${parsed.groupId} ann=${parsed.announcementId} it=${parsed.itineraryItemId}',
        );
        // Android can deliver the same launch via both plugin entry points.
        if (_pendingRoute == null) {
          _pendingRoute = parsed;
          _pendingRouteSeq++;
        }
      }
    }

    if (_initialToken.trim().isNotEmpty) {
      final err = await _authenticateWithToken(
        token: _initialToken.trim(),
        apiBaseUrl: _defaultApiBase,
        wsUrl: _defaultWsUrl,
      );
      if (err != null) {
        _loginError = err;
      }
    }

    if (mounted) {
      setState(() => _bootstrapping = false);
    }
  }

  void _handleNotificationTapPayload(String? rawPayload) {
    final parsed = NotificationRoutePayload.tryParse(rawPayload);
    if (parsed == null || !mounted) return;
    if (_pendingRoute?.toJsonString() == parsed.toJsonString()) return;
    debugPrint(
      '[CMP177-NOTIF] tap_payload type=${parsed.type.wireValue} group_id=${parsed.groupId} ann=${parsed.announcementId} it=${parsed.itineraryItemId}',
    );
    setState(() {
      _pendingRoute = parsed;
      _pendingRouteSeq++;
    });
  }

  Future<String?> _authenticateWithToken({
    required String token,
    required String apiBaseUrl,
    required String wsUrl,
  }) async {
    final previousUserId = _authProvider.currentSession?.userId;
    final tempSession = AuthSession(
      userId: 0,
      fullName: '',
      role: 'user',
      accessToken: token,
    );
    _authProvider.setSession(tempSession);

    final config = ThienApiConfig(apiBaseUrl: apiBaseUrl, wsUrl: wsUrl);
    final httpClient = ThienHttpClient(
      config: config,
      authProvider: _authProvider,
    );

    try {
      final data = await httpClient.getJson('/thien/session_context.php');
      final userMap = data['user'] as Map<String, dynamic>;
      final verifiedSession = AuthSession(
        userId: (userMap['id'] as num).toInt(),
        fullName: (userMap['full_name'] as String?) ?? 'Thành viên',
        role: (userMap['role'] as String?) ?? 'user',
        accessToken: token,
      );

      final rawGroups = (data['groups'] as List<dynamic>? ?? []);
      final groups = rawGroups.whereType<Map<String, dynamic>>().map((g) {
        return TourGroupSummary(
          groupId: (g['group_id'] as num).toInt(),
          groupName: (g['group_name'] as String?) ?? 'Đoàn',
          memberRole: (g['member_role'] as String?) ?? 'member',
          isActiveMember: (g['is_active_member'] as bool?) ?? false,
        );
      }).toList();

      final rawItineraries = (data['itinerary_items'] as List<dynamic>? ?? []);
      final itineraries = rawItineraries.whereType<Map<String, dynamic>>().map((
        it,
      ) {
        return ItineraryDepartureItem(
          itineraryItemId: it['itinerary_item_id'].toString(),
          groupId: (it['group_id'] as num).toInt(),
          groupName: (it['group_name'] as String?) ?? 'Đoàn',
          title: (it['title'] as String?) ?? 'Khởi hành',
          departureAtUtc: DateTime.parse(it['starts_at_utc'] as String).toUtc(),
          meetingPoint: it['meeting_point'] as String?,
          isCancelled: (it['is_cancelled'] as bool?) ?? false,
        );
      }).toList();

      // Nếu đổi sang tài khoản khác, hủy nhắc cục bộ của tài khoản cũ trên thiết bị
      if (previousUserId != null && previousUserId != verifiedSession.userId) {
        await _clearUserReminders(previousUserId);
      }

      await _disposeCurrentScope();
      _authProvider.setSession(verifiedSession);

      final primaryGroup = groups.firstOrNull;
      final wsClient = ChatWebSocketClient(wsUrl: wsUrl);
      final chatRepo = ChatRepository(
        httpClient: httpClient,
        realtimeTransport: wsClient,
      );
      final annRepo = AnnouncementRepository(
        httpClient: httpClient,
        realtimeTransport: wsClient,
      );
      final reminderRepo = ReminderRepository(
        localDb: _localDb,
        notificationGateway: _notificationGateway,
        groupAccessProvider: _ServerGroupAdapter(groups),
        itinerarySourceProvider: _ServerItineraryAdapter(itineraries),
      );

      final scope = _IntegrationScope(
        session: verifiedSession,
        groups: groups,
        wsClient: wsClient,
        chatController: GroupChatController(
          groupId: primaryGroup?.groupId ?? 0,
          initialGroupName: primaryGroup?.groupName ?? 'Chưa được xếp vào đoàn',
          authProvider: _authProvider,
          chatRepository: chatRepo,
        ),
        announcementController: AnnouncementController(
          authProvider: _authProvider,
          repository: annRepo,
          filterGroupId: primaryGroup?.groupId,
        ),
        reminderController: DepartureReminderController(
          authProvider: _authProvider,
          repository: reminderRepo,
        ),
      );

      if (mounted) {
        setState(() {
          _scope = scope;
          _loginError = null;
        });
      }
      return null;
    } on ThienApiException catch (e) {
      _authProvider.setSession(null);
      return e.message;
    } catch (e) {
      _authProvider.setSession(null);
      return 'Không thể kết nối máy chủ kiểm thử: $e';
    }
  }

  Future<void> _logoutOrSwitchAccount() async {
    final currentUserId = _scope?.session.userId;
    if (currentUserId != null) {
      await _clearUserReminders(currentUserId);
      for (final id in [
        _testReminderId,
        _testScheduledReminderId,
        _testAnnouncementId,
      ]) {
        await _notificationGateway.cancelReminder(id);
      }
    }
    await _disposeCurrentScope();
    _authProvider.setSession(null);
    if (mounted) {
      setState(() {
        _scope = null;
        _loginError = null;
        _pendingRoute = null;
      });
    }
  }

  Future<void> _clearUserReminders(int userId) async {
    final existing = await _localDb.getRemindersForUser(userId);
    for (final item in existing) {
      await _notificationGateway.cancelReminder(item.notificationId);
    }
    await _localDb.deleteAllForUser(userId);
  }

  Future<void> _disposeCurrentScope() async {
    final old = _scope;
    _scope = null;
    if (old == null) return;
    old.chatController.dispose();
    old.announcementController.dispose();
    old.reminderController.dispose();
    await old.wsClient.dispose();
  }

  Future<void> _sendTestReminderNotification() async {
    final scope = _scope;
    if (scope == null) return;
    final firstRecord = scope.reminderController.records.firstOrNull;
    final groupId = firstRecord?.groupId ?? scope.groups.firstOrNull?.groupId;
    final itineraryId = firstRecord?.itineraryItemId ?? '1';
    if (groupId == null) return;

    final payload = NotificationRoutePayload.departureReminder(
      groupId: groupId,
      itineraryItemId: itineraryId,
      recipientUserId: scope.session.userId,
    ).toJsonString();

    await _notificationGateway.showImmediateNotification(
      notificationId: _testReminderId,
      title: 'Kiểm thử bấm nhắc khởi hành',
      body: firstRecord != null
          ? '${firstRecord.title} (${firstRecord.groupName})'
          : 'Bấm để mở màn hình Nhắc lịch khởi hành',
      payload: payload,
    );
  }

  Future<void> _scheduleShortTestReminder() async {
    final scope = _scope;
    if (scope == null) return;
    final firstRecord = scope.reminderController.records.firstOrNull;
    final groupId = firstRecord?.groupId ?? scope.groups.firstOrNull?.groupId;
    final itineraryId = firstRecord?.itineraryItemId ?? '1';
    if (groupId == null) return;

    final payload = NotificationRoutePayload.departureReminder(
      groupId: groupId,
      itineraryItemId: itineraryId,
      recipientUserId: scope.session.userId,
    ).toJsonString();

    final scheduledUtc = DateTime.now().toUtc();
    final targetUtc = scheduledUtc.add(const Duration(seconds: 15));
    final res = await _notificationGateway.scheduleDepartureReminder(
      notificationId: _testScheduledReminderId,
      title: 'Nhắc lịch thử nghiệm (+15s)',
      body: firstRecord != null
          ? '${firstRecord.title} • Kiểm thử hẹn giờ thực tế'
          : 'Thông báo hẹn giờ kiểm thử (+15s)',
      scheduledAtUtc: targetUtc,
      payload: payload,
    );
    debugPrint(
      '[CMP177-NOTIF] scheduled_15s start=${scheduledUtc.toIso8601String()} target=${targetUtc.toIso8601String()} success=${res.success} denied=${res.permissionDenied} err=${res.errorMessage}',
    );
  }

  Future<void> _sendTestAnnouncementNotification() async {
    final scope = _scope;
    if (scope == null) return;
    final ann = scope.announcementController.items.firstOrNull;
    final groupId = ann?.groupId ?? scope.groups.firstOrNull?.groupId;
    if (groupId == null || ann == null) return;

    final payload = NotificationRoutePayload.announcement(
      groupId: groupId,
      announcementId: ann.id,
      recipientUserId: scope.session.userId,
    ).toJsonString();

    await _notificationGateway.showImmediateNotification(
      notificationId: _testAnnouncementId,
      title: 'Thông báo đoàn: ${ann.title}',
      body: ann.body,
      payload: payload,
    );
  }

  @override
  void dispose() {
    _disposeCurrentScope();
    _authProvider.dispose();
    _localDb.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CMP177 - Tích hợp kiểm thử',
      theme: ThienTheme.buildTheme(),
      home: _bootstrapping
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : scope == null
          ? IntegrationLoginScreen(
              initialApiBaseUrl: _defaultApiBase,
              initialWsUrl: _defaultWsUrl,
              initialError: _loginError,
              hasPendingNotification: _pendingRoute != null,
              onAuthenticate: _authenticateWithToken,
            )
          : ThienHubScreen(
              key: ValueKey(scope.session.userId),
              chatController: scope.chatController,
              announcementController: scope.announcementController,
              reminderController: scope.reminderController,
              availableGroups: scope.groups,
              isIntegrationTestMode: true,
              currentUserLabel: scope.userRoleLabel,
              currentUserId: scope.session.userId,
              onLogoutOrSwitchAccount: _logoutOrSwitchAccount,
              onSendTestReminderNotification: _sendTestReminderNotification,
              onScheduleShortTestReminder: _scheduleShortTestReminder,
              onSendTestAnnouncementNotification:
                  _sendTestAnnouncementNotification,
              pendingNotificationRoute: _pendingRoute,
              pendingRouteSeq: _pendingRouteSeq,
              onPendingRouteConsumed: () {
                if (_pendingRoute != null && mounted) {
                  setState(() => _pendingRoute = null);
                }
              },
            ),
    );
  }
}

class _IntegrationScope {
  _IntegrationScope({
    required this.session,
    required this.groups,
    required this.wsClient,
    required this.chatController,
    required this.announcementController,
    required this.reminderController,
  });

  final AuthSession session;
  final List<TourGroupSummary> groups;
  final ChatWebSocketClient wsClient;
  final GroupChatController chatController;
  final AnnouncementController announcementController;
  final DepartureReminderController reminderController;

  String get userRoleLabel {
    final firstGroup = groups.firstOrNull;
    if (firstGroup == null) {
      return '${session.fullName} (chưa thuộc đoàn nào)';
    }
    return '${session.fullName} (${firstGroup.memberRole} • ${firstGroup.groupName})';
  }
}

class _MutableSessionProvider implements AuthSessionProvider {
  final _changes = StreamController<AuthSession?>.broadcast();
  AuthSession? _current;

  @override
  AuthSession? get currentSession => _current;

  @override
  Stream<AuthSession?> get sessionChanges => _changes.stream;

  void setSession(AuthSession? next) {
    _current = next;
    if (!_changes.isClosed) {
      _changes.add(next);
    }
  }

  void dispose() {
    _changes.close();
  }
}

class _ServerGroupAdapter implements GroupAccessProvider {
  _ServerGroupAdapter(this._groups);
  final List<TourGroupSummary> _groups;

  @override
  Future<List<TourGroupSummary>> fetchMyActiveGroups() async => _groups;
}

class _ServerItineraryAdapter implements ItinerarySourceProvider {
  _ServerItineraryAdapter(this._items);
  final List<ItineraryDepartureItem> _items;

  @override
  Future<List<ItineraryDepartureItem>> fetchDeparturesForUser({
    required int userId,
    required List<int> activeGroupIds,
  }) async {
    return _items.where((i) => activeGroupIds.contains(i.groupId)).toList();
  }
}
