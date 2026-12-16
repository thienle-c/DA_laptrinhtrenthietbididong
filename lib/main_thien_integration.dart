import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app/unified_shell.dart';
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
import 'features/viet/repositories/itinerary_repository.dart';
import 'features/viet/screens/itinerary_screen.dart';
import 'features/viet/services/itinerary_local_db.dart';
import 'features/viet/services/offline_itinerary_access.dart';
import 'ui_preview/theme/preview_theme.dart';

/// Điểm khởi chạy kiểm thử tích hợp với backend PHP REST + MySQL + WebSocket thật.
/// Không hard-code token hoặc mật khẩu; người dùng nhập token ở màn hình truy cập
/// hoặc truyền qua `--dart-define=CMP177_TEST_TOKEN=...` khi chạy test tự động.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ThienIntegrationApp());
}

class ThienIntegrationApp extends StatefulWidget {
  const ThienIntegrationApp({super.key, this.unified = false});

  final bool unified;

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
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final ItineraryLocalDb _itineraryDb = ItineraryLocalDb();
  static const _offlineAccess = OfflineItineraryAccess();

  _IntegrationScope? _scope;
  ItineraryRepository? _offlineRepository;
  Map<int, String> _offlineGroups = const {};
  int? _offlineGroup;
  Timer? _accessTimer;
  Timer? _clockCheck;
  bool _dark = false;
  bool _endingSession = false;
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

    if (!widget.unified && _initialToken.trim().isNotEmpty) {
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
      if (!mounted) {
        httpClient.close();
        return null;
      }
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

      ItineraryRepository? viet;
      if (widget.unified) {
        final server = _serverKey(apiBaseUrl);
        final expires = DateTime.tryParse(
          userMap['expires_at_utc'] as String? ?? '',
        );
        final serverTime = DateTime.tryParse(
          data['server_time_utc'] as String? ?? '',
        );
        final issued = serverTime ?? DateTime.now().toUtc();
        final validUntil = OfflineItineraryAccess.deadline(
          issued,
          expires ?? issued.add(OfflineItineraryAccess.maxAge),
        );
        var canDownload = false;
        try {
          final previousGrant = await _offlineAccess.read();
          if (previousGrant != null &&
              (previousGrant.userId != verifiedSession.userId ||
                  previousGrant.server != server)) {
            await _offlineAccess.clear();
            await _itineraryDb.remove((
              server: previousGrant.server,
              userId: previousGrant.userId,
            ));
            await _clearUserReminders(previousGrant.userId);
          }
          // Only high-entropy fixture tokens may unlock offline downloads.
          if (serverTime != null &&
              expires != null &&
              DateTime.now().toUtc().difference(issued).abs() <=
                  const Duration(seconds: 60) &&
              RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(token)) {
            final clock = await _offlineAccess.clock();
            await _offlineAccess.write(
              OfflineItineraryGrant(
                issued: issued,
                elapsed: clock.first,
                boot: clock.last,
                server: server,
                userId: verifiedSession.userId,
                fingerprint: OfflineItineraryAccess.fingerprint(token),
                expiresAtUtc: validUntil,
              ),
            );
            canDownload = true;
          } else {
            await _offlineAccess.clear();
          }
        } catch (_) {
          // Online use remains available when the platform store is unavailable.
        }
        viet = ItineraryRepository(
          account: (server: server, userId: verifiedSession.userId),
          localDb: _itineraryDb,
          offlineUntil: canDownload ? validUntil : null,
          http: httpClient,
          onSessionInvalid: () async {
            await _offlineAccess.clear();
            if (mounted) unawaited(_logoutOrSwitchAccount(keepPending: true));
          },
        );
        await viet.retainGroups(groups.map((group) => group.groupId).toSet());
        if (canDownload) _limitAccess(validUntil);
      }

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
        groupAccessProvider: viet ?? _ServerGroupAdapter(groups),
        itinerarySourceProvider: viet ?? _ServerItineraryAdapter(itineraries),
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
        http: httpClient,
        itineraryRepository: viet,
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
      httpClient.close();
      if (widget.unified && mounted) {
        if (e.kind == ThienApiErrorKind.network &&
            await _openOffline(token, apiBaseUrl)) {
          return null;
        }
        if (e.isAuthFailure ||
            e.isForbidden ||
            e.statusCode == 401 ||
            e.statusCode == 403) {
          await _invalidateOfflineToken(token, apiBaseUrl);
        }
      }
      return e.message;
    } catch (e) {
      _authProvider.setSession(null);
      httpClient.close();
      return 'Không thể kết nối máy chủ kiểm thử: $e';
    }
  }

  String _serverKey(String apiBaseUrl) =>
      Uri.parse(apiBaseUrl.trim())
          .normalizePath()
          .toString()
          .replaceFirst(RegExp(r'/+$'), '');

  Future<void> _invalidateOfflineToken(String token, String server) async {
    try {
      final grant = await _offlineAccess.read();
      if (grant == null || !grant.matches(_serverKey(server), token)) return;
      await _offlineAccess.clear();
      await _itineraryDb.remove((server: grant.server, userId: grant.userId));
      await _clearUserReminders(grant.userId);
    } catch (_) {
      // The server denial remains authoritative.
    }
  }

  Future<bool> _openOffline(String token, String server) async {
    try {
      final grant = await _offlineAccess.read();
      if (grant == null || !grant.matches(_serverKey(server), token)) {
        return false;
      }
      if (!grant.accepts(
        DateTime.now().toUtc(),
        await _offlineAccess.clock(),
      )) {
        await _offlineAccess.clear();
        return false;
      }
      final repo = ItineraryRepository(
        account: (server: grant.server, userId: grant.userId),
        localDb: _itineraryDb,
        offlineUntil: grant.expiresAtUtc,
      );
      final groups = await repo.savedGroups();
      if (!mounted || !grant.validAt(DateTime.now().toUtc())) return false;
      _limitAccess(grant.expiresAtUtc);
      setState(() {
        _offlineRepository = repo;
        _offlineGroups = groups;
        _offlineGroup = groups.keys.firstOrNull;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  void _limitAccess(DateTime expiresAtUtc) {
    _accessTimer?.cancel();
    _clockCheck?.cancel();
    _accessTimer = Timer(
      expiresAtUtc.difference(DateTime.now().toUtc()),
      _expireAccess,
    );
    _clockCheck = Timer.periodic(const Duration(seconds: 2), (timer) async {
      try {
        final grant = await _offlineAccess.read();
        final clock = await _offlineAccess.clock();
        if (grant != null && grant.accepts(DateTime.now().toUtc(), clock)) {
          return;
        }
      } catch (_) {
        // A failed device clock or Keystore check requires online authentication.
      }
      if (timer.isActive) _expireAccess();
    });
  }

  void _expireAccess() {
    if (!mounted || _endingSession) return;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() => _bootstrapping = true);
    unawaited(
      _logoutOrSwitchAccount(keepPending: true).whenComplete(() {
        if (mounted) setState(() => _bootstrapping = false);
      }),
    );
  }

  Future<void> _logoutOrSwitchAccount({bool keepPending = false}) async {
    if (_endingSession) return;
    _endingSession = true;
    try {
      await _clearSession(keepPending: keepPending);
    } finally {
      _endingSession = false;
    }
  }

  Future<void> _clearSession({required bool keepPending}) async {
    _clockCheck?.cancel();
    _accessTimer?.cancel();
    if (widget.unified) await _offlineAccess.clear();
    if (widget.unified) {
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    }
    final itineraryAccount =
        _scope?.itineraryRepository?.account ?? _offlineRepository?.account;
    final currentUserId = _scope?.session.userId ?? itineraryAccount?.userId;
    if (currentUserId != null) {
      await _scope?.reminderController.waitForSync();
      await _clearUserReminders(currentUserId);
      for (final id in [
        _testReminderId,
        _testScheduledReminderId,
        _testAnnouncementId,
        99004,
      ]) {
        await _notificationGateway.cancelReminder(id);
      }
    }
    if (itineraryAccount != null) {
      await _itineraryDb.remove(itineraryAccount);
    }
    await _disposeCurrentScope();
    _authProvider.setSession(null);
    if (mounted) {
      setState(() {
        _scope = null;
        _loginError = null;
        if (!keepPending) _pendingRoute = null;
        _offlineRepository = null;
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
    old.http.close();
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
    _clockCheck?.cancel();
    _accessTimer?.cancel();
    _disposeCurrentScope();
    _authProvider.dispose();
    _localDb.close();
    if (widget.unified) unawaited(_itineraryDb.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    return MaterialApp(
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'CMP177 - Tích hợp kiểm thử',
      theme: widget.unified
          ? previewTheme(Brightness.light)
          : ThienTheme.buildTheme(),
      darkTheme: widget.unified ? previewTheme(Brightness.dark) : null,
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      home: _bootstrapping
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _offlineRepository != null
          ? Scaffold(
              appBar: AppBar(
                title: const Text('Lịch trình ngoại tuyến'),
                actions: [
                  IconButton(
                    tooltip: 'Kết nối và đăng nhập lại',
                    icon: const Icon(Icons.cloud_sync_outlined),
                    onPressed: () {
                      _accessTimer?.cancel();
                      _clockCheck?.cancel();
                      setState(() => _offlineRepository = null);
                    },
                  ),
                  IconButton(
                    tooltip: 'Đổi tài khoản',
                    icon: const Icon(Icons.logout),
                    onPressed: _logoutOrSwitchAccount,
                  ),
                ],
              ),
              body: ItineraryScreen(
                repository: _offlineRepository!,
                groups: _offlineGroups,
                groupId: _offlineGroup,
                onGroupSelected: (group) =>
                    setState(() => _offlineGroup = group),
              ),
            )
          : scope == null
          ? IntegrationLoginScreen(
              initialApiBaseUrl: _defaultApiBase,
              initialWsUrl: _defaultWsUrl,
              initialError: _loginError,
              hasPendingNotification: _pendingRoute != null,
              onAuthenticate: _authenticateWithToken,
            )
          : widget.unified
          ? UnifiedShell(
              key: ValueKey(scope.session.userId),
              session: scope.session,
              auth: _authProvider,
              groups: scope.groups,
              http: scope.http,
              itineraries: scope.itineraryRepository!,
              reminders: scope.reminderController,
              notifications: _notificationGateway,
              onLogout: _logoutOrSwitchAccount,
              onSessionExpired: () => _logoutOrSwitchAccount(keepPending: true),
              dark: _dark,
              onDarkChanged: (value) => setState(() => _dark = value),
              pending: _pendingRoute,
              routeSequence: _pendingRouteSeq,
              onRouteConsumed: (sequence) {
                if (mounted && sequence == _pendingRouteSeq) {
                  setState(() => _pendingRoute = null);
                }
              },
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
    required this.http,
    required this.itineraryRepository,
  });

  final AuthSession session;
  final List<TourGroupSummary> groups;
  final ChatWebSocketClient wsClient;
  final GroupChatController chatController;
  final AnnouncementController announcementController;
  final DepartureReminderController reminderController;
  final ThienHttpClient http;
  final ItineraryRepository? itineraryRepository;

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
