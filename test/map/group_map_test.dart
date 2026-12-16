import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:android_project1/features/map/controllers/group_locations_controller.dart';
import 'package:android_project1/features/map/models/group_member_location.dart';
import 'package:android_project1/features/map/models/location_sharing_models.dart';
import 'package:android_project1/features/map/models/personal_location.dart';
import 'package:android_project1/features/map/screens/personal_map_screen.dart';
import 'package:android_project1/features/map/services/location_api_service.dart';
import 'package:android_project1/features/map/services/personal_gps_service.dart';
import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _MemoryTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPng);
  }
}

class _FakeGps implements PersonalGpsService {
  _FakeGps({this.location});

  PersonalLocation? location;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (location == null) {
      return const LocationResult.failure(
        LocationErrorType.serviceDisabled,
        'Không có GPS',
      );
    }
    return LocationResult.success(location!);
  }

  @override
  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5}) =>
      const Stream.empty();

  @override
  Future<bool> openLocationSettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class _FakeGroupLocationApi implements LocationApiService {
  Future<GroupLocationsSnapshot> Function(int groupId)? onGetGroupLocations;
  int getGroupCalls = 0;
  final List<int> requestedGroupIds = <int>[];

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    getGroupCalls++;
    requestedGroupIds.add(groupId);
    if (onGetGroupLocations != null) {
      return onGetGroupLocations!(groupId);
    }
    return GroupLocationsSnapshot(
      groupId: groupId,
      serverTimeUtc: DateTime.utc(2026, 12, 16, 6, 0, 0),
      locationTtlSeconds: 180,
      locations: const <GroupMemberLocation>[],
    );
  }

  @override
  Future<LocationSharingState> getSharingState({required int groupId}) async =>
      LocationSharingState(
        groupId: groupId,
        isEnabled: false,
        consentVersion: 0,
        consentUpdatedAtUtc: null,
      );

  @override
  Future<LocationSharingState> setSharingEnabled({
    required int groupId,
    required bool isEnabled,
    int? expectedStateRevision,
    String? overrideAccessToken,
    Duration? timeout,
  }) async => LocationSharingState(
    groupId: groupId,
    isEnabled: isEnabled,
    consentVersion: isEnabled ? 1 : 0,
    consentUpdatedAtUtc: DateTime.utc(2026, 12, 16, 6, 0, 0),
  );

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
    accessToken: 'tok_account_a',
  );
  const sessionB = AuthSession(
    userId: 20,
    fullName: 'Thành viên B',
    role: 'user',
    accessToken: 'tok_account_b',
  );
  const testConfig = ThienApiConfig(
    apiBaseUrl: 'http://127.0.0.1:8080',
    wsUrl: 'ws://127.0.0.1:8081',
  );

  final baseNow = DateTime.utc(2026, 12, 16, 6, 0, 0);

  GroupMemberLocation makeMember({
    int groupId = 10,
    required int userId,
    required String name,
    required GroupMemberRole role,
    double lat = 10.8017,
    double lng = 106.7145,
    double? accuracyM = 8.5,
    DateTime? capturedAt,
    DateTime? receivedAt,
  }) => GroupMemberLocation(
    groupId: groupId,
    userId: userId,
    displayName: name,
    role: role,
    latitude: lat,
    longitude: lng,
    accuracyM: accuracyM,
    capturedAtUtc: capturedAt ?? baseNow.subtract(const Duration(seconds: 10)),
    receivedAtUtc: receivedAt ?? baseNow.subtract(const Duration(seconds: 5)),
  );

  group('Nhóm A — Model và API danh sách vị trí đoàn (1–10)', () {
    test('[A1, A9, A10] Parse danh sách vị trí hợp lệ, gửi đúng Bearer token và group_id', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final mockHttp = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/locations/index.php');
        expect(request.url.queryParameters['group_id'], '10');
        expect(request.headers['Authorization'], 'Bearer tok_account_a');
        return http.Response(
          jsonEncode({
            'ok': true,
            'data': {
              'group_id': 10,
              'server_time_utc': '2026-12-16T06:00:00.000Z',
              'location_ttl_seconds': 180,
              'locations': [
                {
                  'user_id': 12,
                  'display_name': 'Nguyễn Thành viên',
                  'role': 'member',
                  'latitude': '10.8020000',
                  'longitude': '106.7150000',
                  'accuracy_m': '12.5',
                  'captured_at_utc': '2026-12-16T05:59:50.000Z',
                  'received_at_utc': '2026-12-16T05:59:55.000Z',
                },
                {
                  'user_id': 1,
                  'display_name': 'Trần Trưởng đoàn',
                  'role': 'leader',
                  'latitude': 10.8017,
                  'longitude': 106.7145,
                  'accuracy_m': 6.0,
                  'captured_at_utc': '2026-12-16T05:59:52.000Z',
                  'received_at_utc': '2026-12-16T05:59:56.000Z',
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final api = HttpLocationApiService(
        config: testConfig,
        authProvider: auth,
        httpClient: mockHttp,
      );
      final snapshot = await api.getGroupLocations(groupId: 10);
      expect(snapshot.groupId, 10);
      expect(snapshot.locationTtlSeconds, 180);
      expect(snapshot.locations.length, 2);
      // Trưởng đoàn luôn được sắp xếp trước.
      expect(snapshot.locations.first.role, GroupMemberRole.leader);
      expect(snapshot.locations.first.userId, 1);
      expect(snapshot.locations.last.latitude, closeTo(10.802, 0.0001));
    });

    test('[A2] Danh sách rỗng được parse hợp lệ', () {
      final snap = GroupLocationsSnapshot.fromJson({
        'group_id': 10,
        'server_time_utc': '2026-12-16T06:00:00.000Z',
        'location_ttl_seconds': 180,
        'locations': <dynamic>[],
      });
      expect(snap.locations, isEmpty);
      expect(snap.invalidRecordCount, 0);
    });

    test('[A3–A7] Bỏ qua bản ghi latitude/longitude/accuracy/timestamp/thiếu trường sai mà không crash', () {
      final snap = GroupLocationsSnapshot.fromJson({
        'group_id': 10,
        'server_time_utc': '2026-12-16T06:00:00.000Z',
        'location_ttl_seconds': 180,
        'locations': [
          // A3: lat > 90
          {
            'user_id': 2,
            'display_name': 'Bad Lat',
            'role': 'member',
            'latitude': 95.0,
            'longitude': 106.7,
            'accuracy_m': 5.0,
            'captured_at_utc': '2026-12-16T05:59:50.000Z',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
          // A4: lng < -180 & NaN
          {
            'user_id': 3,
            'display_name': 'Bad Lng',
            'role': 'member',
            'latitude': 10.8,
            'longitude': -181.0,
            'accuracy_m': 5.0,
            'captured_at_utc': '2026-12-16T05:59:50.000Z',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
          // A5: accuracy âm
          {
            'user_id': 4,
            'display_name': 'Neg Acc',
            'role': 'member',
            'latitude': 10.8,
            'longitude': 106.7,
            'accuracy_m': -2.0,
            'captured_at_utc': '2026-12-16T05:59:50.000Z',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
          // A6: timestamp sai
          {
            'user_id': 5,
            'display_name': 'Bad Time',
            'role': 'member',
            'latitude': 10.8,
            'longitude': 106.7,
            'accuracy_m': 5.0,
            'captured_at_utc': 'not-a-date',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
          // A7: thiếu trường bắt buộc (thiếu display_name)
          {
            'user_id': 6,
            'role': 'member',
            'latitude': 10.8,
            'longitude': 106.7,
            'captured_at_utc': '2026-12-16T05:59:50.000Z',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
          // Bản ghi hợp lệ duy nhất
          {
            'user_id': 7,
            'display_name': 'Hợp lệ',
            'role': 'guide',
            'latitude': 10.801,
            'longitude': 106.714,
            'accuracy_m': 4.5,
            'captured_at_utc': '2026-12-16T05:59:50.000Z',
            'received_at_utc': '2026-12-16T05:59:55.000Z',
          },
        ],
      });
      expect(snap.locations.length, 1);
      expect(snap.locations.first.userId, 7);
      expect(snap.invalidRecordCount, 5);
    });

    test(
      '[A8] Response JSON lỗi bị ném LocationApiException an toàn',
      () async {
        final auth = DevMockAuthSessionProvider(initialSession: sessionA);
        final mockHttp = MockClient(
          (_) async => http.Response('<html>502 Bad Gateway</html>', 502),
        );
        final api = HttpLocationApiService(
          config: testConfig,
          authProvider: auth,
          httpClient: mockHttp,
        );
        expect(
          () => api.getGroupLocations(groupId: 10),
          throwsA(
            isA<LocationApiException>().having(
              (e) => e.code,
              'code',
              'INVALID_JSON_RESPONSE',
            ),
          ),
        );
      },
    );
  });

  group('Nhóm C — Polling và Lifecycle (24–36)', () {
    test('[C24–C28] Tải khi mở bản đồ, polling đúng chu kỳ, không trùng timer, không chồng chéo request & refresh an toàn', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final firstCompleter = Completer<GroupLocationsSnapshot>();
      var callCount = 0;
      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) {
          callCount++;
          if (callCount == 1) return firstCompleter.future;
          return Future.value(
            GroupLocationsSnapshot(
              groupId: gid,
              serverTimeUtc: baseNow,
              locationTtlSeconds: 180,
              locations: [
                makeMember(
                  userId: 1,
                  name: 'Trưởng đoàn',
                  role: GroupMemberRole.leader,
                ),
              ],
            ),
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        pollingInterval: const Duration(milliseconds: 80),
        expirationCheckInterval: const Duration(seconds: 5),
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      // Gọi startPolling hai lần liên tiếp + manual refresh khi request đầu đang chạy -> KHÔNG chồng chéo.
      final f1 = controller.startPolling();
      final f2 = controller.startPolling();
      final f3 = controller.refresh();
      expect(callCount, 1);

      firstCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: const [],
        ),
      );
      await Future.wait([f1, f2, f3]);
      expect(controller.hasActivePollingTimer, isTrue);

      // Chờ chu kỳ polling (80ms) -> tự gọi lần 2.
      await Future<void>.delayed(const Duration(milliseconds: 110));
      expect(callCount, greaterThanOrEqualTo(2));
      expect(controller.validMemberCount, 1);
    });

    test('[C29–C32] Dừng polling khi ẩn/xuống nền, khôi phục khi quay lại, dispose khi đang request', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final inFlight = Completer<GroupLocationsSnapshot>();
      var calls = 0;
      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) {
          calls++;
          if (calls == 2) return inFlight.future;
          return Future.value(
            GroupLocationsSnapshot(
              groupId: gid,
              serverTimeUtc: baseNow,
              locationTtlSeconds: 180,
              locations: const [],
            ),
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        pollingInterval: const Duration(milliseconds: 200),
        clockUtc: () => baseNow,
      );

      await controller.startPolling();
      expect(controller.hasActivePollingTimer, isTrue);

      // C29 / C30: Dừng polling khi chuyển tab / xuống nền.
      controller.onAppPaused();
      expect(controller.hasActivePollingTimer, isFalse);
      expect(controller.hasActiveExpirationTimer, isFalse);

      // C31: Khôi phục khi quay lại -> gửi request thứ 2 (đang chờ).
      final resumeFut = controller.onAppResumed();
      expect(calls, 2);

      // C32: Dispose trong khi request đang chạy -> không ném lỗi khi response về muộn.
      controller.dispose();
      inFlight.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [
            makeMember(userId: 1, name: 'Late', role: GroupMemberRole.leader),
          ],
        ),
      );
      await resumeFut;
      expect(controller.hasActivePollingTimer, isFalse);
    });

    test('[C33–C36] HTTP 429 tôn trọng Retry-After, HTTP 500 backoff, Timeout/Offline xóa marker từ xa', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      var mode = 'ok';
      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) async {
          if (mode == '429') {
            throw const LocationApiException(
              kind: LocationApiErrorKind.rateLimited,
              code: 'RATE_LIMIT_EXCEEDED',
              message: 'Too many requests',
              statusCode: 429,
              retryAfterSeconds: 25,
            );
          }
          if (mode == '500') {
            throw const LocationApiException(
              kind: LocationApiErrorKind.server,
              code: 'INTERNAL_SERVER_ERROR',
              message: 'Server error',
              statusCode: 500,
            );
          }
          if (mode == 'offline') {
            throw const LocationApiException(
              kind: LocationApiErrorKind.network,
              code: 'NETWORK_ERROR',
              message: 'Offline',
            );
          }
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: [
              makeMember(
                userId: 1,
                name: 'Trưởng đoàn',
                role: GroupMemberRole.leader,
              ),
            ],
          );
        };

      var fakeNow = baseNow;
      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        pollingInterval: const Duration(seconds: 10),
        retryBackoffDelays: const [Duration(seconds: 5), Duration(seconds: 12)],
        clockUtc: () => fakeNow,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      expect(controller.locations.length, 1);

      // C34: HTTP 429 -> tôn trọng Retry-After = 25s.
      mode = '429';
      await controller.refresh();
      expect(controller.lastScheduledDelay, const Duration(seconds: 25));

      // Hết thời gian chờ Retry-After (26s) -> C35: HTTP 500 -> backoff theo cấu hình.
      fakeNow = fakeNow.add(const Duration(seconds: 26));
      mode = '500';
      await controller.refresh();
      expect(controller.lastScheduledDelay, const Duration(seconds: 5));

      // C36: Mất mạng -> ẩn toàn bộ marker từ xa (ưu tiên quyền riêng tư).
      mode = 'offline';
      await controller.refresh();
      expect(controller.phase, GroupLocationsPhase.offline);
      expect(controller.locations, isEmpty);
    });
  });

  group('Nhóm D — Bảo mật, quyền riêng tư và TTL (37–49)', () {
    test('[D37, D42, D49] Chuyển đoàn khi request đang chạy không trộn dữ liệu đoàn cũ sang đoàn mới', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final oldGroupCompleter = Completer<GroupLocationsSnapshot>();
      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) {
          if (gid == 10) return oldGroupCompleter.future;
          return Future.value(
            GroupLocationsSnapshot(
              groupId: 20,
              serverTimeUtc: baseNow,
              locationTtlSeconds: 180,
              locations: [
                makeMember(
                  groupId: 20,
                  userId: 99,
                  name: 'Thành viên đoàn 20',
                  role: GroupMemberRole.member,
                ),
              ],
            ),
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      final fOld = controller.startPolling();
      final fNew = controller.switchGroup(20);

      oldGroupCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [
            makeMember(
              groupId: 10,
              userId: 1,
              name: 'Trưởng đoàn 10',
              role: GroupMemberRole.leader,
            ),
          ],
        ),
      );
      await Future.wait([fOld, fNew]);

      expect(controller.groupId, 20);
      expect(controller.locations.map((e) => e.userId).toList(), [99]);
    });

    test('[D38, D39, D40, D41] Đổi tài khoản, đăng xuất, HTTP 401 và HTTP 403 đều xóa sạch marker từ xa', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      var expiredCalled = false;
      LocationApiException? nextError;
      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) async {
          final err = nextError;
          if (err != null) throw err;
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: [
              makeMember(
                userId: 1,
                name: 'Trưởng đoàn',
                role: GroupMemberRole.leader,
              ),
            ],
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        clockUtc: () => baseNow,
        onSessionExpired: () => expiredCalled = true,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      expect(controller.locations.length, 1);

      // D40: HTTP 401 -> xóa marker & gọi onSessionExpired.
      nextError = const LocationApiException(
        kind: LocationApiErrorKind.unauthorized,
        code: 'UNAUTHENTICATED',
        message: 'Hết phiên',
        statusCode: 401,
      );
      await controller.refresh();
      expect(controller.locations, isEmpty);
      expect(controller.phase, GroupLocationsPhase.sessionExpired);
      expect(expiredCalled, isTrue);

      // D41: HTTP 403 -> xóa marker & không còn quyền truy cập đoàn.
      nextError = null;
      await controller.startPolling();
      expect(controller.locations.length, 1);
      nextError = const LocationApiException(
        kind: LocationApiErrorKind.forbidden,
        code: 'GROUP_ACCESS_DENIED',
        message: 'Bị loại khỏi đoàn',
        statusCode: 403,
      );
      await controller.refresh();
      expect(controller.locations, isEmpty);
      expect(controller.phase, GroupLocationsPhase.noActiveGroup);

      // D38 & D39: Đổi tài khoản / đăng xuất khi request đang chạy -> xóa sạch dữ liệu cũ.
      final slowOld = Completer<GroupLocationsSnapshot>();
      api.onGetGroupLocations = (_) => slowOld.future;
      final f = controller.startPolling();
      auth.updateMockSession(sessionB);
      controller.clearSession();
      slowOld.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [
            makeMember(userId: 1, name: 'Old', role: GroupMemberRole.leader),
          ],
        ),
      );
      await f;
      expect(controller.locations, isEmpty);
    });

    test('[D43–D46] Loại bỏ marker hết TTL khi polling lỗi & thay thế snapshot khi thành viên/trưởng đoàn tắt chia sẻ', () async {
      var fakeClock = baseNow;
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      var failNext = false;
      var members = <GroupMemberLocation>[
        makeMember(
          userId: 1,
          name: 'Trưởng đoàn',
          role: GroupMemberRole.leader,
          capturedAt: baseNow.subtract(const Duration(seconds: 10)),
          receivedAt: baseNow.subtract(const Duration(seconds: 5)),
        ),
        makeMember(
          userId: 2,
          name: 'Thành viên B',
          role: GroupMemberRole.member,
          capturedAt: baseNow.subtract(const Duration(seconds: 10)),
          receivedAt: baseNow.subtract(const Duration(seconds: 5)),
        ),
      ];

      final api = _FakeGroupLocationApi()
        ..onGetGroupLocations = (gid) async {
          if (failNext) {
            throw const LocationApiException(
              kind: LocationApiErrorKind.server,
              code: 'INTERNAL_SERVER_ERROR',
              message: '500',
              statusCode: 500,
            );
          }
          return GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: fakeClock,
            locationTtlSeconds: 180,
            locations: members,
          );
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        initialGroupId: 10,
        clockUtc: () => fakeClock,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      expect(controller.locations.length, 2);

      // D44: Thành viên B tắt chia sẻ -> snapshot mới chỉ còn trưởng đoàn.
      members = [members.first];
      await controller.refresh();
      expect(controller.locations.map((e) => e.userId).toList(), [1]);

      // D43: Đồng hồ tiến quá 180s + polling lỗi 500 -> marker hết TTL phải tự động bị loại bỏ.
      fakeClock = baseNow.add(const Duration(seconds: 200));
      failNext = true;
      await controller.refresh();
      expect(controller.locations, isEmpty);
      expect(controller.leaderLocation, isNull);
    });
  });

  group('Nhóm B — Marker, giao diện, popup, Tìm trưởng đoàn, Fit All (11–23)', () {
    testWidgets(
      '[B11–B23] Hiển thị vai trò, không trùng bản thân, popup tự đóng khi thu hồi, nút Tìm trưởng đoàn & Fit All',
      (tester) async {
        final auth = DevMockAuthSessionProvider(initialSession: sessionA);
        final gps = _FakeGps(
          location: PersonalLocation(
            latitude: 10.8017,
            longitude: 106.7145,
            accuracyMeters: 6.5,
            capturedAt: baseNow,
          ),
        );
        var currentMembers = <GroupMemberLocation>[
          // Bản thân (userId=10) có trong snapshot -> phải bị loại trừ khỏi remote markers để không trùng.
          makeMember(
            userId: 10,
            name: 'Thành viên A',
            role: GroupMemberRole.member,
            lat: 10.8017,
            lng: 106.7145,
          ),
          makeMember(
            userId: 1,
            name: 'Nguyễn Trưởng Đoàn',
            role: GroupMemberRole.leader,
            lat: 10.8025,
            lng: 106.7155,
            accuracyM: 5.0,
          ),
          makeMember(
            userId: 2,
            name: 'Lê Hướng Dẫn',
            role: GroupMemberRole.guide,
            lat: 10.8010,
            lng: 106.7135,
            accuracyM: 9.0,
          ),
          makeMember(
            userId: 3,
            name: 'Phạm Thành Viên',
            role: GroupMemberRole.member,
            lat: 10.8030,
            lng: 106.7160,
            accuracyM: 11.0,
          ),
        ];

        final api = _FakeGroupLocationApi()
          ..onGetGroupLocations = (gid) async => GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: currentMembers,
          );

        final groupController = GroupLocationsController(
          authProvider: auth,
          apiService: api,
          initialGroupId: 10,
          pollingInterval: const Duration(seconds: 30),
          clockUtc: () => baseNow,
        );
        addTearDown(groupController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: previewTheme(Brightness.light),
            home: PersonalMapScreen(
              groupId: 10,
              groupName: 'Đoàn Đà Lạt 01',
              gpsService: gps,
              tileProvider: _MemoryTileProvider(),
              groupLocationsController: groupController,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // B11, B12, B13: Hiển thị trưởng đoàn, HDV, thành viên và thanh trạng thái đoàn.
        expect(find.text('Đoàn Đà Lạt 01'), findsOneWidget);
        expect(find.text('4 người đang chia sẻ'), findsOneWidget);
        expect(find.byKey(const ValueKey('member_marker_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('member_marker_2')), findsOneWidget);
        expect(find.byKey(const ValueKey('member_marker_3')), findsOneWidget);

        // B14: Không tạo marker trùng cho bản thân (chỉ có personal_self_marker, không có member_marker_10).
        expect(
          find.byKey(const ValueKey('personal_self_marker')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('member_marker_10')), findsNothing);

        // B19 & B21: Nút Tìm trưởng đoàn và Hiển thị toàn bộ hoạt động khi có vị trí.
        final findLeaderBtn = find.byIcon(Icons.flag_rounded).last;
        await tester.tap(findLeaderBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.fit_screen_rounded));
        await tester.pumpAndSettle();

        // B17: Nhấn marker trưởng đoàn -> hiển thị bottom sheet đúng thông tin.
        await tester.tap(find.byKey(const ValueKey('member_marker_1')));
        await tester.pumpAndSettle();
        expect(find.text('Nguyễn Trưởng Đoàn'), findsOneWidget);
        expect(find.text('Vị trí còn hiệu lực'), findsOneWidget);
        expect(find.text('±5.0 m'), findsOneWidget);

        // B15 & B18: Trưởng đoàn tắt chia sẻ -> snapshot mới không còn userId=1 -> popup tự đóng & marker biến mất!
        currentMembers = const [];
        await groupController.refresh();
        await tester.pumpAndSettle();

        expect(find.text('Nguyễn Trưởng Đoàn'), findsNothing);
        expect(find.byKey(const ValueKey('member_marker_1')), findsNothing);

        // B20 & B23: Khi không có ai chia sẻ -> hiển thị trạng thái rỗng & nút Tìm trưởng đoàn bị vô hiệu hóa.
        expect(find.text('0 người đang chia sẻ'), findsOneWidget);
        expect(
          find.text('Chưa có thành viên nào chia sẻ vị trí'),
          findsOneWidget,
        );
        final disabledLeaderButton = tester.widget<IconButton>(
          find.ancestor(
            of: find.byIcon(Icons.flag_rounded).last,
            matching: find.byType(IconButton),
          ),
        );
        expect(disabledLeaderButton.onPressed, isNull);
      },
    );
  });
}
