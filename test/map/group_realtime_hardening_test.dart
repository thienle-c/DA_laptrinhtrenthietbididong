import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:android_project1/features/map/controllers/group_locations_controller.dart';
import 'package:android_project1/features/map/controllers/location_sharing_controller.dart';
import 'package:android_project1/features/map/models/group_member_location.dart';
import 'package:android_project1/features/map/models/location_sharing_models.dart';
import 'package:android_project1/features/map/models/personal_location.dart';
import 'package:android_project1/features/map/screens/personal_map_screen.dart';
import 'package:android_project1/features/map/services/location_api_service.dart';
import 'package:android_project1/features/map/services/personal_gps_service.dart';
import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/services/chat_websocket_client.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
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

  void simulateEvent(Map<String, dynamic> payload) {
    if (!_events.isClosed) {
      _events.add(
        WsIncomingEvent(
          type: (payload['type'] as String?) ?? '',
          payload: payload,
        ),
      );
    }
  }

  Future<void> close() async {
    await _states.close();
    await _events.close();
  }
}

class _FakeApi implements LocationApiService {
  Future<GroupLocationsSnapshot> Function(int groupId, int callNumber)? onFetch;
  int fetchCount = 0;

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    final call = ++fetchCount;
    if (onFetch != null) return onFetch!(groupId, call);
    return GroupLocationsSnapshot(
      groupId: groupId,
      serverTimeUtc: DateTime.utc(2026, 12, 16, 6, 0, 0),
      locationTtlSeconds: 180,
      locations: const [],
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
    accessToken: 'tok_a',
  );
  final baseNow = DateTime.utc(2026, 12, 16, 6, 0, 0);

  GroupMemberLocation member({
    required int userId,
    int consentVersion = 1,
    double lat = 10.8020,
    DateTime? capturedAt,
    DateTime? receivedAt,
  }) => GroupMemberLocation(
    groupId: 10,
    userId: userId,
    displayName: 'Thành viên $userId',
    role: userId == 1 ? GroupMemberRole.leader : GroupMemberRole.member,
    latitude: lat,
    longitude: 106.7150,
    accuracyM: 6.0,
    capturedAtUtc: capturedAt ?? baseNow.subtract(const Duration(seconds: 2)),
    receivedAtUtc: receivedAt ?? baseNow.subtract(const Duration(seconds: 1)),
    consentVersion: consentVersion,
  );

  group('PROMPT 07 — Hardening Realtime & Fallback (FIX 07.1 – FIX 07.4)', () {
    test('[FIX 07.1 — A01, A02, A10] Snapshot trước join trả về sau join KHÔNG xác nhận Live và KHÔNG ghi đè snapshot sau join', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      final preJoinCompleter = Completer<GroupLocationsSnapshot>();
      final postJoinCompleter = Completer<GroupLocationsSnapshot>();
      final api = _FakeApi()
        ..onFetch = (gid, call) {
          if (call == 1) return preJoinCompleter.future;
          return postJoinCompleter.future;
        };

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      // 1) Mở bản đồ -> gửi snapshot #1 (tiền-join, chưa xong).
      final startFut = controller.startPolling();
      expect(api.fetchCount, 1);

      // 2) WebSocket join thành công -> BẮT BUỘC mở chu kỳ đồng bộ mới với snapshot #2 (hậu-join)!
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(api.fetchCount, 2);
      expect(controller.realtimeMode, GroupRealtimeMode.synchronizing);

      // 3) Snapshot #1 (tiền-join) trả về muộn -> KHÔNG được chuyển sang Live và KHÔNG hiển thị dữ liệu cũ!
      preJoinCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [member(userId: 99, lat: 10.8099)],
        ),
      );
      await startFut;
      expect(controller.realtimeMode, GroupRealtimeMode.synchronizing);
      expect(controller.findByUserId(99), isNull);

      // 4) Snapshot #2 (hậu-join) trả về -> chuyển sang Live với đúng dữ liệu hậu-join!
      postJoinCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [member(userId: 1, lat: 10.8025)],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
      expect(controller.locations.map((e) => e.userId).toList(), [1]);
    });

    test('[FIX 07.2 — A07, A08] Buffer overflow làm mất location.revoked KHÔNG hiển thị tạm marker từ snapshot cũ', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      final postJoinCompleter = Completer<GroupLocationsSnapshot>();
      final api = _FakeApi()
        ..onFetch = (gid, call) {
          if (call == 1) {
            return Future.value(
              GroupLocationsSnapshot(
                groupId: gid,
                serverTimeUtc: baseNow,
                locationTtlSeconds: 180,
                locations: const [],
              ),
            );
          }
          if (call == 2) return postJoinCompleter.future;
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
        realtimeTransport: ws,
        initialGroupId: 10,
        maxSyncBufferSize: 2,
        retryBackoffDelays: const [Duration(milliseconds: 40)],
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Đổ đầy buffer (2 event) rồi event thứ 3 (location.revoked của user 1) bị tràn!
      for (var i = 1; i <= 2; i++) {
        ws.simulateEvent({
          'type': 'location.updated',
          'event_id': 'ov-$i',
          'group_id': 10,
          'user_id': 2,
          'consent_version': 1,
          'server_time_utc': baseNow.toIso8601String(),
          'data': {
            'display_name': 'TV 2',
            'role': 'member',
            'latitude': 10.801 + i * 0.001,
            'longitude': 106.714,
            'accuracy_m': 5.0,
            'captured_at_utc': baseNow.toIso8601String(),
            'received_at_utc': baseNow.toIso8601String(),
          },
        });
      }
      ws.simulateEvent({
        'type': 'location.revoked',
        'event_id': 'ov-rev-1',
        'group_id': 10,
        'user_id': 1,
        'consent_version': 1,
        'server_time_utc': baseNow.toIso8601String(),
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Snapshot #2 cũ vẫn chứa user 1 -> vì buffer overflow nên KHÔNG được áp dụng!
      postJoinCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [member(userId: 1)],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(controller.locations, isEmpty);
      expect(controller.realtimeMode, GroupRealtimeMode.synchronizing);

      // Chờ backoff resync (40ms) -> snapshot #3 (trống) xác nhận Live sạch sẽ!
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(api.fetchCount, 3);
      expect(controller.locations, isEmpty);
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
    });

    test('[FIX 07.3 — B01, B04, B05, B06] Sự kiện đến muộn KHÔNG kéo lùi estimatedServerNowUtc và KHÔNG kéo dài TTL', () async {
      var monoMs = 10000;
      var wallClock = baseNow;
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);
      final api = _FakeApi()
        ..onFetch = (gid, _) async => GroupLocationsSnapshot(
          groupId: gid,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [member(userId: 1)],
        );

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        clockUtc: () => wallClock,
        monotonicMs: () => monoMs,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(controller.estimatedServerNowUtc, baseNow);

      // Thời gian đơn điệu trôi 50 giây -> serverNow ước tính là baseNow + 50s.
      monoMs += 50 * 1000;
      expect(
        controller.estimatedServerNowUtc,
        baseNow.add(const Duration(seconds: 50)),
      );

      // Sự kiện đến muộn mang server_time_utc = baseNow + 10s (sau anchor cũ nhưng trước estimatedNow!).
      ws.simulateEvent({
        'type': 'location.updated',
        'event_id': 'late-clock-1',
        'group_id': 10,
        'user_id': 2,
        'consent_version': 1,
        'server_time_utc': baseNow
            .add(const Duration(seconds: 10))
            .toIso8601String(),
        'data': {
          'display_name': 'TV 2',
          'role': 'member',
          'latitude': 10.803,
          'longitude': 106.716,
          'accuracy_m': 5.0,
          'captured_at_utc': baseNow
              .add(const Duration(seconds: 9))
              .toIso8601String(),
          'received_at_utc': baseNow
              .add(const Duration(seconds: 10))
              .toIso8601String(),
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // estimatedServerNowUtc KHÔNG được chạy lùi về +10s, vẫn giữ đúng +50s!
      expect(
        controller.estimatedServerNowUtc,
        baseNow.add(const Duration(seconds: 50)),
      );
    });

    test('[FIX 07.4 — C02, C03, C09] Mất WS xóa ngay marker từ xa chưa xác minh & refresh thủ công tôn trọng Retry-After', () async {
      var monoMs = 1000;
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeWs();
      addTearDown(ws.close);

      final fallbackCompleter = Completer<GroupLocationsSnapshot>();
      var mode = 'ok';
      final api = _FakeApi()
        ..onFetch = (gid, call) {
          if (mode == 'hang_fallback') return fallbackCompleter.future;
          if (mode == '429') {
            return Future.error(
              const LocationApiException(
                kind: LocationApiErrorKind.rateLimited,
                code: 'RATE_LIMIT_EXCEEDED',
                message: 'Too fast',
                statusCode: 429,
                retryAfterSeconds: 30,
              ),
            );
          }
          return Future.value(
            GroupLocationsSnapshot(
              groupId: gid,
              serverTimeUtc: baseNow,
              locationTtlSeconds: 180,
              locations: [member(userId: 1)],
            ),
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

      await controller.startPolling();
      ws.simulateJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(controller.locations.length, 1);

      // C02 & C03: WebSocket ngắt -> xóa ngay marker từ xa trước khi REST fallback xác minh xong!
      mode = 'hang_fallback';
      ws.simulateReconnecting();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations, isEmpty);
      expect(controller.realtimeMode, GroupRealtimeMode.reconnecting);

      // REST fallback hoàn tất -> hiển thị lại marker hợp lệ.
      fallbackCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [member(userId: 1)],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      expect(controller.locations.length, 1);

      // C09: Nhận HTTP 429 (Retry-After=30s) -> gọi refresh() thủ công trong lúc cooldown bị chặn!
      mode = '429';
      await controller.refresh();
      final countAfter429 = api.fetchCount;
      expect(controller.isRateLimitedCooldownActive, isTrue);

      await controller.refresh();
      expect(api.fetchCount, countAfter429);

      // Sau 31s -> hết cooldown -> refresh() hoạt động trở lại.
      monoMs += 31 * 1000;
      mode = 'ok';
      await controller.refresh();
      expect(api.fetchCount, countAfter429 + 1);
    });
  });

  group(
    'PROMPT 07 — Giao diện màn hình nhỏ, chữ lớn & hộp thoại đồng ý (D16–D18)',
    () {
      testWidgets(
        '[D16–D18] PersonalMapScreen hiển thị không overflow ở 320x568 + chữ 1.3x và hộp thoại đồng ý đủ thông tin',
        (tester) async {
          tester.view.physicalSize = const Size(320, 568);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final auth = DevMockAuthSessionProvider(initialSession: sessionA);
          final api = _FakeApi();
          final gps = _FakeGps(
            PersonalLocation(
              latitude: 10.8017,
              longitude: 106.7145,
              accuracyMeters: 7.0,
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

          final groupCtrl = GroupLocationsController(
            authProvider: auth,
            apiService: api,
            initialGroupId: 10,
            clockUtc: () => baseNow,
          );
          addTearDown(groupCtrl.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: previewTheme(Brightness.dark),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: PersonalMapScreen(
                groupId: 10,
                groupName: 'Đoàn Phú Quốc 3N2Đ',
                gpsService: gps,
                tileProvider: _MemoryTileProvider(),
                sharingController: sharingCtrl,
                groupLocationsController: groupCtrl,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Không có lỗi RenderFlex overflow.
          expect(tester.takeException(), isNull);
          expect(find.text('Đoàn Phú Quốc 3N2Đ'), findsOneWidget);

          // Mở hộp thoại đồng ý chia sẻ lần đầu -> hiển thị rõ phạm vi foreground & tách biệt điểm danh QR.
          await tester.tap(find.byType(Switch));
          await tester.pumpAndSettle();
          expect(find.text('Bật chia sẻ vị trí'), findsOneWidget);
          expect(find.textContaining('điểm danh QR'), findsOneWidget);
          expect(find.textContaining('foreground'), findsOneWidget);

          await tester.tap(find.text('Hủy'));
          await tester.pumpAndSettle();
          expect(sharingCtrl.phase, LocationSharingPhase.disabled);
        },
      );
    },
  );
}
