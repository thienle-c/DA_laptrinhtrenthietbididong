import 'dart:async';
import 'dart:convert';

import 'package:android_project1/features/map/controllers/location_sharing_controller.dart';
import 'package:android_project1/features/map/models/group_member_location.dart';
import 'package:android_project1/features/map/models/location_sharing_models.dart';
import 'package:android_project1/features/map/models/personal_location.dart';
import 'package:android_project1/features/map/services/location_api_service.dart';
import 'package:android_project1/features/map/services/pending_revoke_store.dart';
import 'package:android_project1/features/map/services/personal_gps_service.dart';
import 'package:android_project1/features/map/widgets/location_sharing_panel.dart';
import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeGpsService implements PersonalGpsService {
  _FakeGpsService({required this.onGetCurrent});

  Future<LocationResult> Function() onGetCurrent;
  final StreamController<PersonalLocation> _stream =
      StreamController<PersonalLocation>.broadcast();
  int watchCalls = 0;
  int activeListeners = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  }) => onGetCurrent();

  @override
  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5}) {
    watchCalls++;
    late StreamController<PersonalLocation> proxy;
    StreamSubscription<PersonalLocation>? inner;
    proxy = StreamController<PersonalLocation>(
      onListen: () {
        activeListeners++;
        inner = _stream.stream.listen(proxy.add, onError: proxy.addError);
      },
      onCancel: () async {
        activeListeners--;
        await inner?.cancel();
      },
    );
    return proxy.stream;
  }

  void emitPosition(PersonalLocation loc) {
    if (!_stream.isClosed) {
      _stream.add(loc);
    }
  }

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;

  Future<void> dispose() => _stream.close();
}

class _FakeLocationApiService implements LocationApiService {
  Future<LocationSharingState> Function(int groupId)? onGetSharingState;
  Future<LocationSharingState> Function(int groupId, bool isEnabled)?
  onSetSharingEnabled;
  Future<LocationUpdateResult> Function(LocationUpdateRequest request)?
  onUpdateMyLocation;

  final List<LocationUpdateRequest> sentUpdates = <LocationUpdateRequest>[];
  final List<bool> toggleCalls = <bool>[];
  final List<String?> toggleTokens = <String?>[];
  final List<int> toggleGroupIds = <int>[];

  @override
  Future<LocationSharingState> getSharingState({required int groupId}) async {
    if (onGetSharingState != null) {
      return onGetSharingState!(groupId);
    }
    return LocationSharingState(
      groupId: groupId,
      isEnabled: false,
      consentVersion: 0,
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
    toggleCalls.add(isEnabled);
    toggleTokens.add(overrideAccessToken);
    toggleGroupIds.add(groupId);
    if (onSetSharingEnabled != null) {
      return onSetSharingEnabled!(groupId, isEnabled);
    }
    return LocationSharingState(
      groupId: groupId,
      isEnabled: isEnabled,
      consentVersion: isEnabled ? 1 : 0,
      consentUpdatedAtUtc: DateTime.now().toUtc(),
    );
  }

  @override
  Future<LocationUpdateResult> updateMyLocation(
    LocationUpdateRequest request,
  ) async {
    sentUpdates.add(request);
    if (onUpdateMyLocation != null) {
      return onUpdateMyLocation!(request);
    }
    return LocationUpdateResult(
      status: LocationUpdateStatus.updated,
      groupId: request.groupId,
      userId: 10,
      consentVersion: request.consentVersion,
      latitude: request.latitude,
      longitude: request.longitude,
      accuracyM: request.accuracyM,
      capturedAtUtc: request.capturedAtUtc,
      receivedAtUtc: DateTime.now().toUtc(),
    );
  }

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    return GroupLocationsSnapshot(
      groupId: groupId,
      serverTimeUtc: DateTime.now().toUtc(),
      locationTtlSeconds: 180,
      locations: const <GroupMemberLocation>[],
    );
  }
}

void main() {
  const testSession = AuthSession(
    userId: 10,
    fullName: 'Thành viên kiểm thử',
    role: 'user',
    accessToken: 'test_token_only',
  );

  const testConfig = ThienApiConfig(
    apiBaseUrl: 'http://127.0.0.1:8080',
    wsUrl: 'ws://127.0.0.1:8081',
  );

  group('Flutter Unit Tests (API Service & Models)', () {
    test('Parse response trạng thái chia sẻ & consent_version', () async {
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final mockHttp = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/locations/sharing.php');
        expect(request.url.queryParameters['group_id'], '10');
        expect(request.headers['Authorization'], 'Bearer test_token_only');
        return http.Response(
          jsonEncode({
            'ok': true,
            'data': {
              'group_id': 10,
              'is_enabled': true,
              'consent_version': 3,
              'state_revision': 3,
              'consent_updated_at_utc': '2026-12-16T05:30:00.123Z',
            },
          }),
          200,
        );
      });

      final api = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: mockHttp,
      );
      final state = await api.getSharingState(groupId: 10);
      expect(state.groupId, 10);
      expect(state.isEnabled, isTrue);
      expect(state.consentVersion, 3);
      expect(state.consentUpdatedAtUtc, isNotNull);
    });

    test('Tạo payload GPS hợp lệ (UTC Z, không gửi user_id/role)', () {
      final req = LocationUpdateRequest(
        groupId: 10,
        latitude: 10.80123456,
        longitude: 106.71234567,
        accuracyM: 8.543,
        capturedAtUtc: DateTime.utc(2026, 12, 16, 5, 30, 0, 123),
        consentVersion: 2,
      );
      final json = req.toJson();
      expect(json['latitude'], 10.8012346);
      expect(json['longitude'], 106.7123457);
      expect(json['accuracy_m'], 8.54);
      expect(json['captured_at_utc'], '2026-12-16T05:30:00.123Z');
      expect(json['consent_version'], 2);
      expect(json.containsKey('user_id'), isFalse);
      expect(json.containsKey('role'), isFalse);
    });

    test('Xử lý JSON không hợp lệ từ máy chủ', () async {
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final api = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: MockClient((_) async => http.Response('NOT_JSON', 500)),
      );
      await expectLater(
        () => api.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.code,
            'code',
            'INVALID_JSON_RESPONSE',
          ),
        ),
      );
    });

    test('Xử lý API timeout', () async {
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final api = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        requestTimeout: const Duration(milliseconds: 20),
        httpClient: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          return http.Response('{}', 200);
        }),
      );
      await expectLater(
        () => api.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.kind,
            'kind',
            LocationApiErrorKind.timeout,
          ),
        ),
      );
    });

    test(
      'Xử lý lỗi 401, 403, 429 Retry-After và 409 consent_version',
      () async {
        final auth = DevMockAuthSessionProvider(initialSession: testSession);
        final cases =
            <(int, String, Map<String, String>, LocationApiErrorKind)>[
              (
                401,
                'SESSION_EXPIRED',
                const {},
                LocationApiErrorKind.unauthorized,
              ),
              (
                403,
                'GROUP_ACCESS_DENIED',
                const {},
                LocationApiErrorKind.forbidden,
              ),
              (
                429,
                'RATE_LIMIT_EXCEEDED',
                const {'retry-after': '12'},
                LocationApiErrorKind.rateLimited,
              ),
              (
                409,
                'CONSENT_VERSION_MISMATCH',
                const {},
                LocationApiErrorKind.consentVersionMismatch,
              ),
            ];

        for (final (status, code, headers, expectedKind) in cases) {
          final api = HttpLocationApiService(
            config: testConfig,
            authProvider: auth,
            httpClient: MockClient(
              (_) async => http.Response(
                jsonEncode({
                  'ok': false,
                  'error': {'code': code, 'message': 'err'},
                }),
                status,
                headers: headers,
              ),
            ),
          );
          try {
            await api.getSharingState(groupId: 10);
            fail('Expected LocationApiException for HTTP $status');
          } on LocationApiException catch (e) {
            expect(e.kind, expectedKind);
            if (status == 429) {
              expect(e.retryAfterSeconds, 12);
            }
          }
        }
      },
    );
  });

  group('Controller & Widget Tests (LocationSharingController)', () {
    test('Trạng thái mặc định, đồng bộ backend, bật/tắt thành công và 1 timer/subscription', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      final api = _FakeLocationApiService()
        ..onSetSharingEnabled = (gid, enabled) async => LocationSharingState(
          groupId: gid,
          isEnabled: enabled,
          consentVersion: enabled ? 1 : 1,
          consentUpdatedAtUtc: nowUtc,
        );

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        initialGroupId: 10,
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(api.sentUpdates, isEmpty);

      await controller.enableSharing();
      expect(controller.phase, LocationSharingPhase.activeSharing);
      expect(controller.consentVersion, 1);
      expect(api.sentUpdates.length, 1);
      expect(api.sentUpdates.first.consentVersion, 1);
      expect(controller.hasActiveTimer, isTrue);
      expect(controller.hasActiveSubscription, isTrue);
      expect(gps.activeListeners, 1);

      await controller.disableSharing();
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(controller.hasActiveTimer, isFalse);
      expect(controller.hasActiveSubscription, isFalse);
      expect(gps.activeListeners, 0);
    });

    test('Response bật chia sẻ đến muộn sau khi đã tắt không ghi đè trạng thái mới', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc,
          ),
        ),
      );
      addTearDown(gps.dispose);

      final enableCompleter = Completer<LocationSharingState>();
      final api = _FakeLocationApiService()
        ..onSetSharingEnabled = (gid, enabled) {
          if (enabled) return enableCompleter.future;
          return Future.value(
            LocationSharingState(
              groupId: gid,
              isEnabled: false,
              consentVersion: 1,
              consentUpdatedAtUtc: nowUtc,
            ),
          );
        };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        initialGroupId: 10,
        clockUtc: () => nowUtc,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      final enableFuture = controller.enableSharing();
      await Future<void>.delayed(Duration.zero);

      // Người dùng bấm tắt trong lúc request bật chưa trả về -> tuần tự hóa chạy tắt SAU bật.
      final disableFuture = controller.disableSharing();

      // Response bật cũ hoàn tất -> bị bỏ qua ở UI và ngay sau đó request tắt được gửi lên server.
      enableCompleter.complete(
        LocationSharingState(
          groupId: 10,
          isEnabled: true,
          consentVersion: 2,
          consentUpdatedAtUtc: nowUtc,
        ),
      );
      await Future.wait([enableFuture, disableFuture]);
      expect(api.toggleCalls, [true, false]);
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(controller.hasActiveSubscription, isFalse);
      expect(api.sentUpdates, isEmpty);
    });

    test('Tắt chia sẻ khi mất mạng -> lưu pending revoke và không tự bật lại khi có mạng', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final revokeStore = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      var offline = false;
      final api = _FakeLocationApiService()
        ..onSetSharingEnabled = (gid, enabled) async {
          if (offline) {
            throw const LocationApiException(
              kind: LocationApiErrorKind.network,
              code: 'NETWORK_ERROR',
              message: 'Mất kết nối mạng',
            );
          }
          return LocationSharingState(
            groupId: gid,
            isEnabled: enabled,
            consentVersion: 1,
            consentUpdatedAtUtc: nowUtc,
          );
        };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: revokeStore,
        initialGroupId: 10,
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.enableSharing();
      expect(controller.phase, LocationSharingPhase.activeSharing);

      // Mất mạng khi bấm tắt.
      offline = true;
      await controller.disableSharing();
      expect(controller.phase, LocationSharingPhase.pendingServerDisable);
      expect(controller.hasActiveSubscription, isFalse);
      expect(controller.hasActiveTimer, isFalse);
      expect(
        await revokeStore.hasPendingRevoke(userId: 10, groupId: 10),
        isTrue,
      );

      // Có mạng lại và đồng bộ -> đẩy xác nhận tắt, giữ trạng thái disabled (không tự bật lại).
      offline = false;
      await controller.initialize();
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(
        await revokeStore.hasPendingRevoke(userId: 10, groupId: 10),
        isFalse,
      );
    });

    test(
      'Không gửi tọa độ offline đã quá hạn TTL và hủy sạch tác vụ khi dispose',
      () async {
        final nowUtc = DateTime.utc(2026, 12, 16, 6, 10, 0);
        final auth = DevMockAuthSessionProvider(initialSession: testSession);
        final gps = _FakeGpsService(
          onGetCurrent: () async => LocationResult.success(
            PersonalLocation(
              latitude: 10.8017,
              longitude: 106.7145,
              accuracyMeters: 8.0,
              // Mẫu quá hạn 400s (> TTL 180s)
              capturedAt: nowUtc.subtract(const Duration(seconds: 400)),
            ),
          ),
        );
        addTearDown(gps.dispose);

        final api = _FakeLocationApiService()
          ..onSetSharingEnabled = (gid, enabled) async => LocationSharingState(
            groupId: gid,
            isEnabled: enabled,
            consentVersion: 1,
            consentUpdatedAtUtc: nowUtc.subtract(const Duration(seconds: 500)),
          );

        final controller = LocationSharingController(
          authProvider: auth,
          apiService: api,
          gpsService: gps,
          initialGroupId: 10,
          clockUtc: () => nowUtc,
        );

        await controller.initialize();
        await controller.enableSharing();
        // Mẫu GPS quá hạn bị loại bỏ cục bộ, không gửi lên API.
        expect(api.sentUpdates, isEmpty);
        expect(controller.hasActiveTimer, isTrue);

        controller.dispose();
        await Future<void>.delayed(Duration.zero);
        expect(controller.hasActiveTimer, isFalse);
        expect(gps.activeListeners, 0);
      },
    );

    testWidgets(
      'LocationSharingPanel hiển thị dialog đồng ý và trạng thái chờ xác nhận tắt',
      (tester) async {
        final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
        final auth = DevMockAuthSessionProvider(initialSession: testSession);
        final gps = _FakeGpsService(
          onGetCurrent: () async => LocationResult.success(
            PersonalLocation(
              latitude: 10.8017,
              longitude: 106.7145,
              accuracyMeters: 8.0,
              capturedAt: nowUtc.add(const Duration(seconds: 1)),
            ),
          ),
        );
        addTearDown(gps.dispose);

        var failDisable = false;
        final api = _FakeLocationApiService()
          ..onSetSharingEnabled = (gid, enabled) async {
            if (!enabled && failDisable) {
              throw const LocationApiException(
                kind: LocationApiErrorKind.network,
                code: 'NETWORK_ERROR',
                message: 'Mất mạng',
              );
            }
            return LocationSharingState(
              groupId: gid,
              isEnabled: enabled,
              consentVersion: 1,
              consentUpdatedAtUtc: nowUtc,
            );
          };

        final controller = LocationSharingController(
          authProvider: auth,
          apiService: api,
          gpsService: gps,
          initialGroupId: 10,
          clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
        );
        addTearDown(controller.dispose);
        await controller.initialize();

        await tester.pumpWidget(
          MaterialApp(
            theme: previewTheme(Brightness.light),
            home: Scaffold(
              body: LocationSharingPanel(
                controller: controller,
                groupName: 'Đoàn Đà Lạt',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chia sẻ vị trí'), findsOneWidget);
        expect(find.text('Chưa chia sẻ vị trí'), findsOneWidget);

        // Bật công tắc -> hiện dialog đồng ý chia sẻ.
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(find.text('Bật chia sẻ vị trí'), findsOneWidget);
        await tester.tap(find.text('Đồng ý chia sẻ'));
        await tester.pumpAndSettle();

        expect(find.text('Đang chia sẻ vị trí với đoàn'), findsOneWidget);

        // Tắt khi mất mạng -> hiện trạng thái đang chờ xác nhận tắt.
        failDisable = true;
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(
          find.text('Đã dừng gửi vị trí, đang chờ xác nhận tắt'),
          findsOneWidget,
        );
        expect(find.text('Thử xác nhận tắt'), findsOneWidget);
      },
    );
  });

  group('Prompt 04.1 Final Review Fixes (FIX 01 - FIX 07)', () {
    test('[FIX 07] Xử lý 401/403 non-JSON, error sai kiểu và JSON thiếu/sai trường', () async {
      final auth = DevMockAuthSessionProvider(initialSession: testSession);

      final api401 = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: MockClient(
          (_) async => http.Response('<html>401</html>', 401),
        ),
      );
      await expectLater(
        () => api401.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.kind,
            'kind',
            LocationApiErrorKind.unauthorized,
          ),
        ),
      );

      final api403 = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: MockClient((_) async => http.Response('Forbidden', 403)),
      );
      await expectLater(
        () => api403.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.kind,
            'kind',
            LocationApiErrorKind.forbidden,
          ),
        ),
      );

      final apiBadErr = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'ok': false,
              'error': {
                'code': 12345,
                'message': ['not_string'],
              },
            }),
            500,
          ),
        ),
      );
      await expectLater(
        () => apiBadErr.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having((e) => e.code, 'code', 'HTTP_500'),
        ),
      );

      final apiBadConsent = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'group_id': 10,
                'is_enabled': true,
                'consent_version': 0,
                'consent_updated_at_utc': null,
              },
            }),
            200,
          ),
        ),
      );
      await expectLater(
        () => apiBadConsent.getSharingState(groupId: 10),
        throwsA(
          isA<LocationApiException>().having(
            (e) => e.code,
            'code',
            'INVALID_RESPONSE_FORMAT',
          ),
        ),
      );
    });

    test('[FIX 01/06] Tắt khi HTTP 500/503 giữ pending revoke và tự retry theo backoff thành công', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final store = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      var disableAttempts = 0;
      final api = _FakeLocationApiService()
        ..onSetSharingEnabled = (gid, enabled) async {
          if (!enabled) {
            disableAttempts++;
            if (disableAttempts == 1) {
              throw const LocationApiException(
                kind: LocationApiErrorKind.server,
                code: 'INTERNAL_SERVER_ERROR',
                message: 'HTTP 500',
                statusCode: 500,
              );
            }
          }
          return LocationSharingState(
            groupId: gid,
            isEnabled: enabled,
            consentVersion: 1,
            consentUpdatedAtUtc: nowUtc,
          );
        };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: store,
        initialGroupId: 10,
        pendingRevokeRetryDelays: const [Duration(milliseconds: 30)],
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.enableSharing();
      await controller.disableSharing();

      // Lần 1 gặp HTTP 500 -> giữ pending revoke và lên lịch backoff retry.
      expect(controller.phase, LocationSharingPhase.pendingServerDisable);
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isTrue);
      expect(controller.hasPendingRevokeRetryTimer, isTrue);

      // Chờ backoff retry tự động chạy ở foreground -> máy chủ xác nhận tắt.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.phase, LocationSharingPhase.disabled);
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isFalse);
      expect(disableAttempts, 2);
    });

    test('[FIX 01] Đóng app khi đang tắt + khởi động lại đọc pending revoke từ SQLite thật (FFI)', () async {
      sqfliteFfiInit();
      final sqliteStore = SqlitePendingRevokeStore(
        databaseFactoryOverride: databaseFactoryFfi,
      );
      addTearDown(sqliteStore.close);
      await sqliteStore.clearPendingRevoke(userId: 77, groupId: 55);

      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      const session77 = AuthSession(
        userId: 77,
        fullName: 'SQLite User',
        role: 'user',
        accessToken: 'tok_77',
      );
      final auth = DevMockAuthSessionProvider(initialSession: session77);
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc,
          ),
        ),
      );
      addTearDown(gps.dispose);

      final stuckDisable = Completer<LocationSharingState>();
      final api1 = _FakeLocationApiService()
        ..onSetSharingEnabled = (_, _) => stuckDisable.future;

      final c1 = LocationSharingController(
        authProvider: auth,
        apiService: api1,
        gpsService: gps,
        pendingRevokeStore: sqliteStore,
        initialGroupId: 55,
      );
      final disableFut = c1.disableSharing();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Đóng app (dispose) trước khi API tắt hoàn tất -> SQLite đã lưu pending revoke trước đó!
      c1.dispose();
      expect(
        await sqliteStore.hasPendingRevoke(userId: 77, groupId: 55),
        isTrue,
      );
      stuckDisable.completeError(
        const LocationApiException(
          kind: LocationApiErrorKind.network,
          code: 'ABORTED',
          message: 'aborted',
        ),
      );
      await disableFut;

      // Mở lại ứng dụng với controller mới -> đọc SQLite thật và đẩy tắt lên máy chủ.
      final api2 = _FakeLocationApiService();
      final c2 = LocationSharingController(
        authProvider: auth,
        apiService: api2,
        gpsService: gps,
        pendingRevokeStore: sqliteStore,
        initialGroupId: 55,
      );
      addTearDown(c2.dispose);
      await c2.initialize();

      expect(api2.toggleCalls, [false]);
      expect(c2.phase, LocationSharingPhase.disabled);
      expect(
        await sqliteStore.hasPendingRevoke(userId: 77, groupId: 55),
        isFalse,
      );
    });

    test('[FIX 05] ignored_stale_or_duplicate không làm mới thời điểm cập nhật & kiểm tra TTL', () async {
      var nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      final firstConfirmedAt = nowUtc.add(const Duration(seconds: 2));
      var updateCalls = 0;
      final api = _FakeLocationApiService();
      api.onSetSharingEnabled = (gid, enabled) async => LocationSharingState(
        groupId: gid,
        isEnabled: enabled,
        consentVersion: 1,
        consentUpdatedAtUtc: nowUtc,
      );
      api.onUpdateMyLocation = (req) async {
        updateCalls++;
        return LocationUpdateResult(
          status: updateCalls == 1
              ? LocationUpdateStatus.updated
              : LocationUpdateStatus.ignoredStaleOrDuplicate,
          groupId: req.groupId,
          userId: testSession.userId,
          consentVersion: req.consentVersion,
          latitude: req.latitude,
          longitude: req.longitude,
          accuracyM: req.accuracyM,
          capturedAtUtc: req.capturedAtUtc,
          receivedAtUtc: updateCalls == 1
              ? firstConfirmedAt
              : firstConfirmedAt.add(const Duration(seconds: 30)),
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        initialGroupId: 10,
        updateInterval: const Duration(seconds: 5),
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.enableSharing();
      expect(controller.lastConfirmedServerAtUtc, firstConfirmedAt);

      // Gửi mẫu trùng -> backend trả ignored_stale_or_duplicate -> không làm mới lastConfirmedServerAtUtc.
      nowUtc = nowUtc.add(const Duration(seconds: 10));
      gps.emitPosition(
        PersonalLocation(
          latitude: 10.8050,
          longitude: 106.7190,
          accuracyMeters: 6.0,
          capturedAt: nowUtc,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.lastConfirmedServerAtUtc, firstConfirmedAt);
    });

    test('[FIX 03] Đổi đoàn dừng GPS đoàn cũ & Logout online/offline hoạt động an toàn', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final store = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      var offline = false;
      final api = _FakeLocationApiService();
      api.onGetSharingState = (gid) async => LocationSharingState(
        groupId: gid,
        isEnabled: false,
        consentVersion: 0,
        consentUpdatedAtUtc: null,
      );
      api.onSetSharingEnabled = (gid, enabled) async {
        if (offline) {
          throw const LocationApiException(
            kind: LocationApiErrorKind.network,
            code: 'NETWORK_ERROR',
            message: 'offline',
          );
        }
        return LocationSharingState(
          groupId: gid,
          isEnabled: enabled,
          consentVersion: enabled ? 2 : 2,
          consentUpdatedAtUtc: nowUtc,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: store,
        initialGroupId: 10,
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.enableSharing();
      expect(controller.groupId, 10);
      expect(controller.consentVersion, 2);

      // Đổi sang đoàn 20 -> dừng GPS đoàn 10, xóa consent_version cũ.
      await controller.switchGroup(20);
      expect(controller.groupId, 20);
      expect(controller.consentVersion, 0);
      expect(controller.hasActiveSubscription, isFalse);

      // Bật ở đoàn 20 rồi logout khi offline -> không chặn logout và lưu pending revoke cho (10, 20).
      await controller.enableSharing();
      offline = true;
      final revokedOk = await controller.revokeBeforeLogout();
      expect(revokedOk, isFalse);
      expect(controller.hasActiveSubscription, isFalse);
      expect(await store.hasPendingRevoke(userId: 10, groupId: 20), isTrue);
    });

    test('[FIX 04/06] Background/resume nhiều lần không rò rỉ timer hay subscription', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      var serverEnabled = false;
      final api = _FakeLocationApiService();
      api.onGetSharingState = (gid) async => LocationSharingState(
        groupId: gid,
        isEnabled: serverEnabled,
        consentVersion: serverEnabled ? 1 : 0,
        consentUpdatedAtUtc: serverEnabled ? nowUtc : null,
      );
      api.onSetSharingEnabled = (gid, enabled) async {
        serverEnabled = enabled;
        return LocationSharingState(
          groupId: gid,
          isEnabled: enabled,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        initialGroupId: 10,
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await controller.enableSharing();
      expect(gps.activeListeners, 1);

      for (var i = 0; i < 3; i++) {
        controller.onAppPaused();
        expect(controller.hasActiveSubscription, isFalse);
        expect(controller.hasActiveTimer, isFalse);
        expect(gps.activeListeners, 0);

        await controller.onAppResumed();
        expect(controller.hasActiveSubscription, isTrue);
        expect(controller.hasActiveTimer, isTrue);
        expect(gps.activeListeners, 1);
      }
    });

    test('[PROMPT 05 FIX 01] Tắt chia sẻ rồi lập tức chuyển đoàn không làm mất pending revoke khi generation đổi', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final store = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      final pendingEnable = Completer<LocationSharingState>();
      var disableShouldFail = true;
      final api = _FakeLocationApiService();
      api.onSetSharingEnabled = (gid, enabled) async {
        if (enabled) return pendingEnable.future;
        if (disableShouldFail) {
          throw const LocationApiException(
            kind: LocationApiErrorKind.network,
            code: 'NETWORK_ERROR',
            message: 'offline',
          );
        }
        return LocationSharingState(
          groupId: gid,
          isEnabled: false,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: store,
        initialGroupId: 10,
        clockUtc: () => nowUtc.add(const Duration(seconds: 2)),
      );
      addTearDown(controller.dispose);

      // 1) Bật chia sẻ đang chờ response -> chiếm stateQueue.
      final enableFut = controller.enableSharing();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // 2) Người dùng bấm tắt chia sẻ (xếp sau trong stateQueue) rồi LẬP TỨC chuyển sang đoàn 20.
      final disableFut = controller.disableSharing();
      final switchFut = controller.switchGroup(20);

      // 3) Response enable cũ hoàn tất muộn.
      pendingEnable.complete(
        LocationSharingState(
          groupId: 10,
          isEnabled: true,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        ),
      );
      await Future.wait([enableFut, disableFut, switchFut]);

      // Pending revoke cho (userId=10, groupId=10) PHẢI được lưu bền vững dù generation đã đổi!
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isTrue);
      // Không gửi GPS cá nhân sau khi người dùng yêu cầu tắt.
      expect(api.sentUpdates, isEmpty);
      expect(controller.groupId, 20);
      expect(controller.phase, LocationSharingPhase.disabled);

      // Khi quay lại đoàn 10 và mạng có lại -> tự động đẩy tắt lên máy chủ.
      disableShouldFail = false;
      await controller.switchGroup(10);
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isFalse);
      expect(controller.phase, LocationSharingPhase.disabled);
    });

    test('[PROMPT 05 FIX 01] Tắt chia sẻ rồi lập tức đổi tài khoản không dùng token tài khoản mới', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      const userB = AuthSession(
        userId: 20,
        fullName: 'Tài khoản B',
        role: 'user',
        accessToken: 'token_user_B',
      );
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final store = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      final pendingEnable = Completer<LocationSharingState>();
      final api = _FakeLocationApiService();
      api.onSetSharingEnabled = (gid, enabled) async {
        if (enabled) return pendingEnable.future;
        return LocationSharingState(
          groupId: gid,
          isEnabled: false,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: store,
        initialGroupId: 10,
      );
      addTearDown(controller.dispose);

      final enableFut = controller.enableSharing();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Tắt chia sẻ rồi lập tức đổi sang tài khoản B trước khi stateQueue chạy tới disable.
      final disableFut = controller.disableSharing();
      auth.updateMockSession(userB);

      pendingEnable.complete(
        LocationSharingState(
          groupId: 10,
          isEnabled: true,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        ),
      );
      await Future.wait([enableFut, disableFut]);

      // Pending revoke được lưu đúng cho tài khoản cũ (userId=10, groupId=10), KHÔNG cho userB (20).
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isTrue);
      expect(await store.hasPendingRevoke(userId: 20, groupId: 10), isFalse);
      // Tuyệt đối không gọi API tắt bằng token của tài khoản B.
      expect(api.toggleCalls, [true]);
      expect(api.toggleTokens.contains('token_user_B'), isFalse);
    });

    test('[PROMPT 05 FIX 02] Đăng xuất trong khi yêu cầu bật chia sẻ đang chờ response vẫn gửi thu hồi đúng thứ tự', () async {
      final nowUtc = DateTime.utc(2026, 12, 16, 6, 0, 0);
      final auth = DevMockAuthSessionProvider(initialSession: testSession);
      final store = InMemoryPendingRevokeStore();
      final gps = _FakeGpsService(
        onGetCurrent: () async => LocationResult.success(
          PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 8.0,
            capturedAt: nowUtc.add(const Duration(seconds: 1)),
          ),
        ),
      );
      addTearDown(gps.dispose);

      final enableCompleter = Completer<LocationSharingState>();
      var serverEnabled = false;
      final api = _FakeLocationApiService();
      api.onSetSharingEnabled = (gid, enabled) async {
        if (enabled) {
          serverEnabled = true;
          return enableCompleter.future;
        }
        serverEnabled = false;
        return LocationSharingState(
          groupId: gid,
          isEnabled: false,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        );
      };

      final controller = LocationSharingController(
        authProvider: auth,
        apiService: api,
        gpsService: gps,
        pendingRevokeStore: store,
        initialGroupId: 10,
      );
      addTearDown(controller.dispose);

      // 1) Bật chia sẻ đã gửi HTTP lên máy chủ (serverEnabled=true), chưa có response.
      final enableFut = controller.enableSharing();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(serverEnabled, isTrue);
      expect(controller.isServerSharingEnabled, isFalse);

      // 2) Người dùng lập tức đăng xuất.
      final logoutFut = controller.revokeBeforeLogout();

      // 3) Không cho phép bật mới sau khi bắt đầu logout.
      await controller.enableSharing();

      // 4) Response bật cũ về tới Flutter -> sau đó lệnh tắt của logout phải chạy nối tiếp.
      enableCompleter.complete(
        LocationSharingState(
          groupId: 10,
          isEnabled: true,
          consentVersion: 1,
          consentUpdatedAtUtc: nowUtc,
        ),
      );
      await enableFut;
      final revokedOk = await logoutFut;

      expect(revokedOk, isTrue);
      expect(api.toggleCalls, [true, false]);
      expect(api.toggleTokens.last, 'test_token_only');
      expect(serverEnabled, isFalse);
      expect(await store.hasPendingRevoke(userId: 10, groupId: 10), isFalse);
      expect(api.sentUpdates, isEmpty);
    });
  });
}
