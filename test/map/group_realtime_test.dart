import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:android_project1/features/map/controllers/group_locations_controller.dart';
import 'package:android_project1/features/map/models/group_member_location.dart';
import 'package:android_project1/features/map/models/location_realtime_event.dart';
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

class _FakeRealtimeTransport implements ChatRealtimeTransport {
  final _states = StreamController<WsConnectionState>.broadcast();
  final _events = StreamController<WsIncomingEvent>.broadcast();
  WsConnectionState _state = WsConnectionState.disconnected;

  int connectCalls = 0;
  int disconnectCalls = 0;
  final List<int?> connectedGroupIds = <int?>[];

  @override
  Stream<WsConnectionState> get connectionStates => _states.stream;

  @override
  Stream<WsIncomingEvent> get events => _events.stream;

  @override
  WsConnectionState get currentState => _state;

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {
    connectCalls++;
    connectedGroupIds.add(groupId);
    _emitState(WsConnectionState.connecting);
  }

  @override
  Future<void> joinGroup(int groupId) async {
    connectedGroupIds.add(groupId);
  }

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {}

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
    _emitState(WsConnectionState.disconnected);
  }

  void _emitState(WsConnectionState next) {
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  void simulateConnectedAndJoined(int groupId) {
    _emitState(WsConnectionState.connected);
    if (!_events.isClosed) {
      _events.add(
        WsIncomingEvent(
          type: 'joined_group',
          payload: {'type': 'joined_group', 'group_id': groupId},
        ),
      );
    }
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

  void simulateReconnecting() => _emitState(WsConnectionState.reconnecting);

  Future<void> close() async {
    await _states.close();
    await _events.close();
  }
}

class _FakeApi implements LocationApiService {
  Future<GroupLocationsSnapshot> Function(int groupId)? onGetGroupLocations;
  int fetchCalls = 0;

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    fetchCalls++;
    if (onGetGroupLocations != null) return onGetGroupLocations!(groupId);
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
  const sessionB = AuthSession(
    userId: 20,
    fullName: 'Thành viên B',
    role: 'user',
    accessToken: 'tok_b',
  );
  final baseNow = DateTime.utc(2026, 12, 16, 6, 0, 0);

  Map<String, dynamic> updatedPayload({
    required String eventId,
    int groupId = 10,
    int userId = 1,
    int consentVersion = 3,
    String name = 'Nguyễn Trưởng Đoàn',
    String role = 'leader',
    double lat = 10.8025,
    double lng = 106.7155,
    double accuracyM = 6.0,
    DateTime? capturedAt,
    DateTime? receivedAt,
    DateTime? serverTime,
  }) => {
    'type': 'location.updated',
    'event_id': eventId,
    'event_seq': 1,
    'group_id': groupId,
    'user_id': userId,
    'consent_version': consentVersion,
    'server_time_utc': (serverTime ?? baseNow).toIso8601String(),
    'data': {
      'display_name': name,
      'role': role,
      'latitude': lat,
      'longitude': lng,
      'accuracy_m': accuracyM,
      'captured_at_utc':
          (capturedAt ?? baseNow.subtract(const Duration(seconds: 2)))
              .toIso8601String(),
      'received_at_utc':
          (receivedAt ?? baseNow.subtract(const Duration(seconds: 1)))
              .toIso8601String(),
    },
  };

  Map<String, dynamic> revokedPayload({
    required String eventId,
    int groupId = 10,
    int userId = 1,
    int consentVersion = 3,
    DateTime? serverTime,
  }) => {
    'type': 'location.revoked',
    'event_id': eventId,
    'event_seq': 2,
    'group_id': groupId,
    'user_id': userId,
    'consent_version': consentVersion,
    'server_time_utc': (serverTime ?? baseNow).toIso8601String(),
  };

  group('Nhóm C — Flutter WebSocket event parsing & anti-stale (26–39)', () {
    test('[C26–C29] Parse location.updated, location.revoked, bỏ qua JSON/tọa độ sai mà không crash', () {
      final u = LocationRealtimeEvent.tryParse(updatedPayload(eventId: 'e1'));
      expect(u, isA<LocationUpdatedEvent>());
      final upd = u! as LocationUpdatedEvent;
      expect(upd.consentVersion, 3);
      expect(upd.member.role, GroupMemberRole.leader);

      final r = LocationRealtimeEvent.tryParse(revokedPayload(eventId: 'e2'));
      expect(r, isA<LocationRevokedEvent>());

      expect(
        LocationRealtimeEvent.tryParse({
          'type': 'location.updated',
          'group_id': 'bad',
        }),
        isNull,
      );
      expect(
        LocationRealtimeEvent.tryParse(
          updatedPayload(eventId: 'bad_coord', lat: 120.0),
        ),
        isNull,
      );
    });

    test('[C30–C38] Chống trùng, chặn event cũ, tombstone sau revoke, bỏ qua revoke cũ, đoàn cũ & tài khoản cũ', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeRealtimeTransport();
      addTearDown(ws.close);
      final api = _FakeApi();

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      ws.simulateConnectedAndJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);

      // C30: Event hợp lệ v3 -> hiển thị marker; gửi trùng event_id không tạo trùng.
      ws.simulateEvent(
        updatedPayload(eventId: 'e-v3-1', consentVersion: 3, lat: 10.8010),
      );
      ws.simulateEvent(
        updatedPayload(eventId: 'e-v3-1', consentVersion: 3, lat: 10.8099),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations.length, 1);
      expect(controller.locations.first.latitude, closeTo(10.8010, 0.0001));

      // C31 & C32: Event cũ hơn (captured_at cũ hơn hoặc version 2 cũ hơn) không ghi đè v3.
      ws.simulateEvent(
        updatedPayload(
          eventId: 'e-old-time',
          consentVersion: 3,
          lat: 10.8099,
          capturedAt: baseNow.subtract(const Duration(seconds: 20)),
        ),
      );
      ws.simulateEvent(
        updatedPayload(eventId: 'e-v2-old', consentVersion: 2, lat: 10.8088),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations.first.latitude, closeTo(10.8010, 0.0001));

      // C33: Thu hồi v3 -> marker biến mất; event update v3 đến muộn KHÔNG làm marker xuất hiện lại!
      ws.simulateEvent(revokedPayload(eventId: 'e-rev-v3', consentVersion: 3));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations, isEmpty);

      ws.simulateEvent(
        updatedPayload(
          eventId: 'e-late-v3',
          consentVersion: 3,
          lat: 10.8055,
          capturedAt: baseNow.add(const Duration(seconds: 2)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations, isEmpty);

      // Bật lại phiên v4 -> marker v4 hiển thị; event revoke cũ (v3) KHÔNG xóa marker v4 (C34)!
      ws.simulateEvent(
        updatedPayload(
          eventId: 'e-v4-new',
          consentVersion: 4,
          lat: 10.8066,
          capturedAt: baseNow.add(const Duration(seconds: 3)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations.length, 1);
      expect(controller.locations.first.consentVersion, 4);

      ws.simulateEvent(
        revokedPayload(eventId: 'e-stale-rev-v3', consentVersion: 3),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.locations.length, 1);

      // C35: Event từ đoàn khác (group_id=99) bị bỏ qua.
      ws.simulateEvent(
        updatedPayload(eventId: 'e-other-group', groupId: 99, userId: 77),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.findByUserId(77), isNull);

      // C36: Đổi tài khoản -> event cũ bị bỏ qua.
      auth.updateMockSession(sessionB);
      ws.simulateEvent(updatedPayload(eventId: 'e-old-acct', userId: 88));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.findByUserId(88), isNull);
    });
  });

  group('Nhóm D — Snapshot sync, buffer, fallback & reconnect (40–53)', () {
    test('[D40–D43, D52–D53] Event đến trong lúc tải snapshot được buffer & áp dụng đúng, snapshot cũ không phục hồi marker đã thu hồi', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeRealtimeTransport();
      addTearDown(ws.close);

      final syncCompleter = Completer<GroupLocationsSnapshot>();
      var call = 0;
      final api = _FakeApi()
        ..onGetGroupLocations = (gid) {
          call++;
          if (call == 2) return syncCompleter.future;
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
        clockUtc: () => baseNow,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();

      // WebSocket join -> bắt đầu synchronizing & gọi snapshot #2 đang chờ.
      ws.simulateConnectedAndJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.realtimeMode, GroupRealtimeMode.synchronizing);

      // Trong lúc snapshot #2 đang tải: nhận event thu hồi user 1 (v3) và event cập nhật mới user 2 (v2).
      ws.simulateEvent(
        revokedPayload(eventId: 'buf-rev-1', userId: 1, consentVersion: 3),
      );
      ws.simulateEvent(
        updatedPayload(
          eventId: 'buf-upd-2',
          userId: 2,
          name: 'HDV Mới',
          role: 'guide',
          consentVersion: 2,
          lat: 10.8077,
          capturedAt: baseNow.add(const Duration(seconds: 5)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.syncBufferLength, 2);

      // Snapshot #2 cũ trả về vẫn có user 1 (v3) và user 2 (v1 cũ).
      syncCompleter.complete(
        GroupLocationsSnapshot(
          groupId: 10,
          serverTimeUtc: baseNow,
          locationTtlSeconds: 180,
          locations: [
            GroupMemberLocation(
              groupId: 10,
              userId: 1,
              displayName: 'Trưởng đoàn cũ',
              role: GroupMemberRole.leader,
              latitude: 10.801,
              longitude: 106.714,
              accuracyM: 5,
              capturedAtUtc: baseNow.subtract(const Duration(seconds: 5)),
              receivedAtUtc: baseNow.subtract(const Duration(seconds: 4)),
              consentVersion: 3,
            ),
            GroupMemberLocation(
              groupId: 10,
              userId: 2,
              displayName: 'HDV Cũ',
              role: GroupMemberRole.guide,
              latitude: 10.800,
              longitude: 106.710,
              accuracyM: 5,
              capturedAtUtc: baseNow.subtract(const Duration(seconds: 10)),
              receivedAtUtc: baseNow.subtract(const Duration(seconds: 9)),
              consentVersion: 1,
            ),
          ],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
      // User 1 đã bị thu hồi trong buffer -> KHÔNG còn trên bản đồ!
      expect(controller.findByUserId(1), isNull);
      // User 2 được cập nhật lên v2 từ buffer -> không bị snapshot v1 ghi đè!
      expect(controller.findByUserId(2)?.consentVersion, 2);
      expect(controller.findByUserId(2)?.latitude, closeTo(10.8077, 0.0001));
    });

    test('[D44–D51] WS ngắt chuyển REST polling dự phòng, reconnect đồng bộ lại, SESSION_EXPIRED dừng reconnect ngay', () async {
      final auth = DevMockAuthSessionProvider(initialSession: sessionA);
      final ws = _FakeRealtimeTransport();
      addTearDown(ws.close);
      var expiredCount = 0;
      final api = _FakeApi();

      final controller = GroupLocationsController(
        authProvider: auth,
        apiService: api,
        realtimeTransport: ws,
        initialGroupId: 10,
        pollingInterval: const Duration(seconds: 10),
        reconciliationInterval: const Duration(seconds: 60),
        clockUtc: () => baseNow,
        onSessionExpired: () => expiredCount++,
      );
      addTearDown(controller.dispose);

      await controller.startPolling();
      ws.simulateConnectedAndJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
      expect(controller.lastScheduledDelay, const Duration(seconds: 60));

      // D44: WS mất kết nối -> chuyển sang reconnecting + REST polling 10s.
      ws.simulateReconnecting();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.realtimeMode, GroupRealtimeMode.reconnecting);
      expect(controller.lastScheduledDelay, const Duration(seconds: 10));

      // D46–D48: WS reconnect -> joined_group -> đồng bộ snapshot -> trở lại realtime (60s).
      ws.simulateConnectedAndJoined(10);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.realtimeMode, GroupRealtimeMode.realtime);
      expect(controller.lastScheduledDelay, const Duration(seconds: 60));

      // D51: SESSION_EXPIRED -> xóa marker, disconnect WS, không reconnect vô hạn.
      ws.simulateEvent({'type': 'error', 'code': 'SESSION_EXPIRED'});
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(controller.realtimeMode, GroupRealtimeMode.sessionExpired);
      expect(controller.hasActivePollingTimer, isFalse);
      expect(controller.hasRealtimeSubscriptions, isFalse);
      expect(ws.disconnectCalls, greaterThanOrEqualTo(1));
      expect(expiredCount, 1);
    });
  });

  group(
    'Nhóm E — Đồng hồ đơn điệu & giao diện trạng thái realtime (54–65)',
    () {
      test('[E65] Chỉnh lùi đồng hồ hệ thống thiết bị KHÔNG thể kéo dài TTL nhờ đồng hồ đơn điệu', () async {
        var wallClock = baseNow;
        var monoMs = 1000;
        final auth = DevMockAuthSessionProvider(initialSession: sessionA);
        final api = _FakeApi()
          ..onGetGroupLocations = (gid) async => GroupLocationsSnapshot(
            groupId: gid,
            serverTimeUtc: baseNow,
            locationTtlSeconds: 180,
            locations: [
              GroupMemberLocation(
                groupId: gid,
                userId: 1,
                displayName: 'Trưởng đoàn',
                role: GroupMemberRole.leader,
                latitude: 10.8017,
                longitude: 106.7145,
                accuracyM: 6.0,
                capturedAtUtc: baseNow.subtract(const Duration(seconds: 10)),
                receivedAtUtc: baseNow.subtract(const Duration(seconds: 5)),
                consentVersion: 1,
              ),
            ],
          );

        final controller = GroupLocationsController(
          authProvider: auth,
          apiService: api,
          initialGroupId: 10,
          clockUtc: () => wallClock,
          monotonicMs: () => monoMs,
        );
        addTearDown(controller.dispose);

        await controller.startPolling();
        expect(controller.locations.length, 1);

        // Người dùng chỉnh lùi đồng hồ hệ thống 1 giờ, nhưng đồng hồ đơn điệu đã trôi qua 190 giây (> 180s).
        wallClock = baseNow.subtract(const Duration(hours: 1));
        monoMs += 190 * 1000;

        final expired = controller.expireLocations();
        expect(expired, isTrue);
        expect(controller.locations, isEmpty);
      });

      testWidgets(
        '[E62–E63, C39] Hiển thị đúng "Trực tiếp" khi WS realtime, chuyển fallback khi rớt & đóng popup khi nhận location.revoked',
        (tester) async {
          final auth = DevMockAuthSessionProvider(initialSession: sessionA);
          final ws = _FakeRealtimeTransport();
          addTearDown(ws.close);
          final api = _FakeApi()
            ..onGetGroupLocations = (gid) async => GroupLocationsSnapshot(
              groupId: gid,
              serverTimeUtc: baseNow,
              locationTtlSeconds: 180,
              locations: [
                GroupMemberLocation(
                  groupId: gid,
                  userId: 1,
                  displayName: 'Trưởng đoàn Realtime',
                  role: GroupMemberRole.leader,
                  latitude: 10.8025,
                  longitude: 106.7155,
                  accuracyM: 5.0,
                  capturedAtUtc: baseNow.subtract(const Duration(seconds: 2)),
                  receivedAtUtc: baseNow.subtract(const Duration(seconds: 1)),
                  consentVersion: 3,
                ),
              ],
            );

          final groupCtrl = GroupLocationsController(
            authProvider: auth,
            apiService: api,
            realtimeTransport: ws,
            initialGroupId: 10,
            clockUtc: () => baseNow,
          );
          addTearDown(groupCtrl.dispose);

          await tester.pumpWidget(
            MaterialApp(
              theme: previewTheme(Brightness.light),
              home: PersonalMapScreen(
                groupId: 10,
                groupName: 'Đoàn Realtime 01',
                gpsService: _FakeGps(
                  PersonalLocation(
                    latitude: 10.8017,
                    longitude: 106.7145,
                    accuracyMeters: 6.0,
                    capturedAt: baseNow,
                  ),
                ),
                tileProvider: _MemoryTileProvider(),
                groupLocationsController: groupCtrl,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Khi chưa kết nối xong WS -> KHÔNG hiển thị "Trực tiếp".
          expect(find.text('Trực tiếp'), findsNothing);

          // Khi WS xác thực + join + đồng bộ snapshot xong -> hiển thị "Trực tiếp".
          ws.simulateConnectedAndJoined(10);
          await tester.pumpAndSettle();
          expect(find.text('Trực tiếp'), findsOneWidget);

          // Mở MemberLocationSheet của trưởng đoàn -> nhận location.revoked qua WS -> popup tự đóng & marker biến mất!
          await tester.tap(find.byKey(const ValueKey('member_marker_1')));
          await tester.pumpAndSettle();
          expect(find.text('Trưởng đoàn Realtime'), findsOneWidget);

          ws.simulateEvent(
            revokedPayload(eventId: 'ui-rev-1', userId: 1, consentVersion: 3),
          );
          await tester.pumpAndSettle();
          expect(find.text('Trưởng đoàn Realtime'), findsNothing);
          expect(find.byKey(const ValueKey('member_marker_1')), findsNothing);

          // Rớt WS -> không còn hiển thị "Trực tiếp", chuyển sang "Đang kết nối lại".
          ws.simulateReconnecting();
          await tester.pumpAndSettle();
          expect(find.text('Trực tiếp'), findsNothing);
          expect(find.text('Đang kết nối lại'), findsOneWidget);
        },
      );
    },
  );
}
