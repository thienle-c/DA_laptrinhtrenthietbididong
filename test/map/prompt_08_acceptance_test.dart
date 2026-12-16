import 'dart:async';

import 'package:android_project1/features/map/controllers/group_locations_controller.dart';
import 'package:android_project1/features/map/controllers/location_sharing_controller.dart';
import 'package:android_project1/features/map/models/group_member_location.dart';
import 'package:android_project1/features/map/models/location_sharing_models.dart';
import 'package:android_project1/features/map/models/personal_location.dart';
import 'package:android_project1/features/map/services/location_api_service.dart';
import 'package:android_project1/features/map/services/personal_gps_service.dart';
import 'package:android_project1/features/map/widgets/location_sharing_panel.dart';
import 'package:android_project1/features/map/widgets/member_location_sheet.dart';
import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/services/chat_websocket_client.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeGps implements PersonalGpsService {
  _FakeGps(this.location);
  final PersonalLocation location;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  }) async => LocationResult.success(location);

  @override
  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5}) =>
      const Stream.empty();

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class _FakeWs implements ChatRealtimeTransport {
  final _states = StreamController<WsConnectionState>.broadcast();
  final _events = StreamController<WsIncomingEvent>.broadcast();
  WsConnectionState _state = WsConnectionState.disconnected;

  @override
  Stream<WsConnectionState> get connectionStates => _states.stream;

  @override
  Stream<WsIncomingEvent> get events => _events.stream;

  @override
  WsConnectionState get currentState => _state;

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {
    _state = WsConnectionState.connecting;
    if (!_states.isClosed) _states.add(_state);
  }

  @override
  Future<void> joinGroup(int groupId) async {}

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {}

  @override
  Future<void> disconnect() async {
    _state = WsConnectionState.disconnected;
    if (!_states.isClosed) _states.add(_state);
  }

  void simulateJoined(int groupId) {
    _state = WsConnectionState.connected;
    if (!_states.isClosed) _states.add(_state);
    if (!_events.isClosed) {
      _events.add(
        WsIncomingEvent(
          type: 'joined_group',
          payload: {'type': 'joined_group', 'group_id': groupId},
        ),
      );
    }
  }

  void simulateReconnecting() {
    _state = WsConnectionState.reconnecting;
    if (!_states.isClosed) _states.add(_state);
  }

  void simulateEvent(String type, Map<String, dynamic> payload) {
    if (!_events.isClosed) {
      _events.add(WsIncomingEvent(type: type, payload: payload));
    }
  }

  Future<void> close() async {
    await _states.close();
    await _events.close();
  }
}

class _FakeApi implements LocationApiService {
  Future<GroupLocationsSnapshot> Function(int groupId, int call)? onFetch;
  Future<LocationSharingState> Function(int groupId)? onGetSharing;
  Future<LocationSharingState> Function(
    int groupId,
    bool isEnabled,
    int? expectedRev,
  )?
  onSetSharing;

  int fetchCount = 0;
  int enableCalls = 0;
  int? lastExpectedRevision;

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    final c = ++fetchCount;
    if (onFetch != null) return onFetch!(groupId, c);
    return GroupLocationsSnapshot(
      groupId: groupId,
      serverTimeUtc: DateTime.utc(2026, 12, 16, 6, 0, 0),
      locationTtlSeconds: 180,
      locations: const [],
    );
  }

  @override
  Future<LocationSharingState> getSharingState({required int groupId}) async {
    if (onGetSharing != null) return onGetSharing!(groupId);
    return LocationSharingState(
      groupId: groupId,
      isEnabled: false,
      consentVersion: 0,
      stateRevision: 0,
      consentUpdatedAtUtc: null,
    );
  }

  @override
  Future<LocationSharingState> setSharingEnabled({
    required int groupId,
    required bool isEnabled,
    int? expectedStateRevision,
    String? overrideAccessToken,
    Duration? timeout,
  }) async {
    if (isEnabled) enableCalls++;
    lastExpectedRevision = expectedStateRevision;
    if (onSetSharing != null) {
      return onSetSharing!(groupId, isEnabled, expectedStateRevision);
    }
    return LocationSharingState(
      groupId: groupId,
      isEnabled: isEnabled,
      consentVersion: isEnabled ? 1 : 0,
      stateRevision: 1,
      consentUpdatedAtUtc: DateTime.utc(2026, 12, 16, 6, 0, 0),
    );
  }

  @override
  Future<LocationUpdateResult> updateMyLocation(
    LocationUpdateRequest request,
  ) async => throw UnimplementedError();
}

void main() {
  const sessionA = AuthSession(
    userId: 10,
    fullName: 'Thành viên A',
    role: 'user',
    accessToken: 'tok_a',
  );
  const sessionB = AuthSession(
    userId: 20,
    fullName: 'Thành viên B',
    role: 'user',
    accessToken: 'tok_b',
  );
  final baseNow = DateTime.utc(2026, 12, 16, 6, 0, 0);

  group('PROMPT 08 — Nhóm H & I (FIX 08.1, 08.3, 08.4, 08.5, 08.6)', () {
    test('[FIX 08.1 — H01, H02, H05] Conflict SHARING_STATE_CONFLICT khiến Flutter đồng bộ lại trạng thái tắt thay vì tự bật', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final gps = _FakeGps(
        PersonalLocation(
          latitude: 10.8017,
          longitude: 106.7145,
          accuracyMeters: 6.0,
          capturedAt: baseNow,
        ),
      );
      var serverRev = 2;
      final api = _FakeApi();
      api.onGetSharing = (gid) async => LocationSharingState(
        groupId: gid,
        isEnabled: false,
        consentVersion: 1,
        stateRevision: serverRev,
        consentUpdatedAtUtc: baseNow,
      );
      api.onSetSharing = (gid, enabled, expectedRev) async {
        if (enabled && expectedRev != serverRev) {
          throw const LocationApiException(
            kind: LocationApiErrorKind.sharingStateConflict,
            code: 'SHARING_STATE_CONFLICT',
            message: 'State changed',
            statusCode: 409,
          );
        }
        serverRev++;
        return LocationSharingState(
          groupId: gid,
          isEnabled: enabled,
          consentVersion: enabled ? 2 : 1,
          stateRevision: serverRev,
          consentUpdatedAtUtc: baseNow,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        initialGroupId: 10,
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.serverState?.stateRevision, 2);

      // Giả lập thiết bị khác vừa tắt chia sẻ -> serverRev tăng lên 3 trước khi enable gửi tới.
      serverRev = 3;
      await controller.enableSharing();

      expect(api.lastExpectedRevision, 2);
      // Không tự bật chia sẻ, tự đồng bộ lại đúng trạng thái tắt & revision 3!
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(controller.isServerSharingEnabled, isFalse);
      expect(controller.serverState?.stateRevision, 3);
    });

    test('[FIX 08.3 — I01, I02, I03] Retry-After chặn tập trung mọi đường gọi (joined_group, reconnect, app resume)', () async {
      var monoMs = 1000;
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      var fail429 = true;
      final api = _FakeApi()
        ..onFetch = (gid, call) async {
          if (fail429) {
            throw const LocationApiException(
              kind: LocationApiErrorKind.rateLimited,
              code: 'RATE_LIMIT_EXCEEDED',
              message: '429',
              statusCode: 429,
              retryAfterSeconds: 30,
            );
          }
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: const [],
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        clockUtc: () => baseNow,
        monotonicMs: () => monoMs,
      );
      addTearDown(controller.dispose);

      // Lần đầu gặp HTTP 429 -> kích hoạt cooldown 30s.
      await controller.startPolling();
      final countAfter429 = api.fetchCount;
      expect(controller.isRateLimitedCooldownActive, isTrue);

      // Thử cả 3 đường gọi trong lúc đang cooldown -> KHÔNG gửi thêm HTTP nào!
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      ws.simulateReconnecting();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await controller.onAppResumed();
      expect(api.fetchCount, countAfter429);

      // Qua 31s -> hết cooldown -> fetch hoạt động lại bình thường.
      monoMs += 31 * 1000;
      fail429 = false;
      await controller.refresh();
      expect(api.fetchCount, countAfter429 + 1);
    });

    test('[FIX 08.4 — I04, I05, I06] Snapshot sau join gặp HTTP 500 -> không bật Live, retry chu kỳ post-join và khôi phục Live khi phục hồi', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      var failSecondCall = true;
      final api = _FakeApi()
        ..onFetch = (gid, call) async {
          if (call == 2 && failSecondCall) {
            throw const LocationApiException(
              kind: LocationApiErrorKind.server,
              code: 'INTERNAL_SERVER_ERROR',
              message: '500',
              statusCode: 500,
            );
          }
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: const [],
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        retryBackoffDelays: const [Duration(milliseconds: 40)],
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      // WS join -> gọi snapshot #2 (gặp HTTP 500).
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 15));

      // Tuyệt đối không hiển thị Live khi snapshot lỗi.
      expect(controller.realtimeMode, GroupRealtimeMode.synchronizing);

      // Sau 40ms backoff -> tự retry chu kỳ post-join mới (#3) -> khôi phục Live thành công!
      await Future<void>.delayed(const Duration(milliseconds: 65));
      expect(api.fetchCount, 3);
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
    });

    testWidgets(
      '[FIX 08.5 — H09, H10] Hộp thoại đồng ý bị hủy nếu đổi đoàn hoặc đổi tài khoản trong lúc dialog đang mở',
      (tester) async {
        final auth = DevMockAuthSessionProvider(initialSession: sessionA);
        final api = _FakeApi();
        final gps = _FakeGps(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 6.0,
            capturedAt: baseNow,
          ),
        );
        final sharingCtrl = LocationSharingController(
          authProvider: auth,
          apiService: api,
          gpsService: gps,
          initialGroupId: 10,
          clockUtc: () => baseNow,
        );
        addTearDown(sharingCtrl.dispose);
        await sharingCtrl.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: previewTheme(Brightness.light),
            home: Scaffold(
              body: LocationSharingPanel(
                controller: sharingCtrl,
                groupName: 'Đoàn A',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Mở dialog ở Đoàn 10 (User 10).
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(find.text('Bật chia sẻ vị trí'), findsOneWidget);

        // Trong lúc dialog đang mở: đổi sang Đoàn 20 (và đổi sang User B)!
        unawaited(sharingCtrl.switchGroup(20));
        auth.updateMockSession(sessionB);
        await tester.pumpAndSettle();

        // Người dùng bấm "Đồng ý chia sẻ" -> PHẢI bị chặn, không gọi API enable!
        await tester.tap(find.text('Đồng ý chia sẻ'));
        await tester.pumpAndSettle();
        expect(api.enableCalls, 0);
        expect(find.textContaining('đã thay đổi'), findsOneWidget);
      },
    );

    testWidgets(
      '[FIX 08.6] MemberLocationSheet tự đóng ngay khi chuyển đoàn (ràng buộc theo cả groupId & userId)',
      (tester) async {
        final auth = DevMockAuthSessionProvider(initialSession: sessionA);
        final member10 = GroupMemberLocation(
          groupId: 10,
          userId: 1,
          displayName: 'Trưởng đoàn A',
          role: GroupMemberRole.leader,
          latitude: 10.802,
          longitude: 106.715,
          accuracyM: 5.0,
          capturedAtUtc: baseNow,
          receivedAtUtc: baseNow,
          consentVersion: 1,
        );
        final api = _FakeApi()
          ..onFetch = (gid, _) async => GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: gid == 10 ? [member10] : const [],
          );

        final groupCtrl = GroupLocationsController(
          authProvider: auth,
          apiService: api,
          initialGroupId: 10,
          clockUtc: () => baseNow,
        );
        addTearDown(groupCtrl.dispose);
        await groupCtrl.startPolling();

        await tester.pumpWidget(
          MaterialApp(
            theme: previewTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      builder: (_) => MemberLocationSheet(
                        controller: groupCtrl,
                        userId: 1,
                        initialMember: member10,
                      ),
                    );
                  },
                  child: const Text('Mở sheet'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Mở sheet'));
        await tester.pumpAndSettle();
        expect(find.text('Trưởng đoàn A'), findsOneWidget);

        // Chuyển sang đoàn 20 -> bottom sheet phải tự đóng ngay!
        await groupCtrl.switchGroup(20);
        await tester.pumpAndSettle();
        expect(find.text('Trưởng đoàn A'), findsNothing);
      },
    );

    test('[08.1.2] Strict state_revision parsing, auto-sync before enable & HTTP guard', () async {
      // 1. LocationSharingState.fromJson phải từ chối thiếu / null / double / string / âm.
      expect(
        () => LocationSharingState.fromJson({
          'group_id': 10,
          'is_enabled': false,
          'consent_version': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => LocationSharingState.fromJson({
          'group_id': 10,
          'is_enabled': false,
          'consent_version': 0,
          'state_revision': null,
        }),
        throwsFormatException,
      );
      expect(
        () => LocationSharingState.fromJson({
          'group_id': 10,
          'is_enabled': false,
          'consent_version': 0,
          'state_revision': 1.5,
        }),
        throwsFormatException,
      );
      expect(
        () => LocationSharingState.fromJson({
          'group_id': 10,
          'is_enabled': false,
          'consent_version': 0,
          'state_revision': '3',
        }),
        throwsFormatException,
      );
      expect(
        () => LocationSharingState.fromJson({
          'group_id': 10,
          'is_enabled': false,
          'consent_version': 0,
          'state_revision': -1,
        }),
        throwsFormatException,
      );

      // 2. HttpLocationApiService bắt buộc expectedStateRevision >= 0 khi bật.
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final httpApi = HttpLocationApiService(
        config: const ThienApiConfig(
          apiBaseUrl: 'http://127.0.0.1:1',
          wsUrl: 'ws://127.0.0.1:1',
        ),
        authProvider: auth,
      );
      await expectLater(
        () => httpApi.setSharingEnabled(
          groupId: 10,
          isEnabled: true,
          expectedStateRevision: null,
        ),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.code,
            'code',
            'MISSING_STATE_REVISION',
          ),
        ),
      );

      // 3. LocationSharingController tự đồng bộ state_revision trước khi bật nếu _serverState == null.
      var getCalls = 0;
      final api = _FakeApi()
        ..onGetSharing = (gid) async {
          getCalls++;
          return LocationSharingState(
            groupId: gid,
            isEnabled: false,
            consentVersion: 2,
            stateRevision: 7,
            consentUpdatedAtUtc: baseNow,
          );
        }
        ..onSetSharing = (gid, enabled, expectedRev) async {
          return LocationSharingState(
            groupId: gid,
            isEnabled: enabled,
            consentVersion: 3,
            stateRevision: (expectedRev ?? 0) + 1,
            consentUpdatedAtUtc: baseNow,
          );
        };

      final ctrl = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: _FakeGps(
          PersonalLocation(
            latitude: 10.8,
            longitude: 106.7,
            accuracyMeters: 6,
            capturedAt: baseNow,
          ),
        ),
        initialGroupId: 10,
      );
      addTearDown(ctrl.dispose);

      await ctrl.enableSharing();
      expect(getCalls, 1);
      expect(api.lastExpectedRevision, 7);
      expect(ctrl.serverState?.isEnabled, isTrue);
      expect(ctrl.serverState?.stateRevision, 8);
    });

    test('[08.1.3] Bounded location.snapshot_required storm falls back to pollingFallback', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      final api = _FakeApi()
        ..onFetch = (gid, call) async {
          // Mỗi lần đang tải snapshot lại có sự kiện location.snapshot_required mới đến.
          ws.simulateEvent('location.snapshot_required', {
            'type': 'location.snapshot_required',
            'group_id': gid,
            'server_time_utc': baseNow
                .add(Duration(seconds: call))
                .toIso8601String(),
          });
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow.add(Duration(seconds: call)),
            locationTtlSeconds: 180,
            locations: const [],
          );
        };

      final ctrl = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        pollingInterval: const Duration(minutes: 10),
        retryBackoffDelays: const [
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ],
        maxSyncRetries: 3,
        clockUtc: () => baseNow,
      );
      addTearDown(ctrl.dispose);

      await ctrl.startPolling();
      ws.simulateJoined(10);

      // Chờ đủ lâu để toàn bộ vòng retry có giới hạn hoàn tất.
      await Future<void>.delayed(const Duration(milliseconds: 250));

      expect(ctrl.realtimeMode, GroupRealtimeMode.pollingFallback);
      // 1 lần fetch initial polling + tối đa 1 initial join sync + 3 bounded retries (<= 6).
      expect(api.fetchCount, lessThanOrEqualTo(6));
    });
  });
}
