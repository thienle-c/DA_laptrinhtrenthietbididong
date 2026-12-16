import 'dart:async';
import 'dart:convert';

import 'package:android_project1/features/map/controllers/location_sharing_controller.dart';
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
    String? overrideAccessToken,
    Duration? timeout,
  }) async {
    toggleCalls.add(isEnabled);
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

      // Người dùng bấm tắt trong lúc request bật chưa trả về.
      await controller.disableSharing();
      expect(controller.phase, LocationSharingPhase.disabled);

      // Response bật cũ đến muộn -> phải bị bỏ qua.
      enableCompleter.complete(
        LocationSharingState(
          groupId: 10,
          isEnabled: true,
          consentVersion: 2,
          consentUpdatedAtUtc: nowUtc,
        ),
      );
      await enableFuture;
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
}
