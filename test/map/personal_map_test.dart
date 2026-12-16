import 'dart:async';
import 'dart:typed_data';

import 'package:android_project1/features/map/controllers/personal_map_controller.dart';
import 'package:android_project1/features/map/models/personal_location.dart';
import 'package:android_project1/features/map/screens/personal_map_screen.dart';
import 'package:android_project1/features/map/services/personal_gps_service.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 1x1 PNG hợp lệ dùng cho kiểm thử widget không cần kết nối mạng thật.
final Uint8List _transparentPngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _MemoryTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(_transparentPngBytes);
  }
}

class _FailingTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return MemoryImage(Uint8List(0));
  }
}

class _FakePersonalGpsService implements PersonalGpsService {
  _FakePersonalGpsService({
    required this.onGetCurrentLocation,
    this.serviceEnabled = true,
  });

  final Future<LocationResult> Function() onGetCurrentLocation;
  final bool serviceEnabled;
  final StreamController<PersonalLocation> positionStreamController =
      StreamController<PersonalLocation>.broadcast();

  bool openedLocationSettings = false;
  bool openedAppSettings = false;
  bool streamCancelled = false;

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  }) {
    return onGetCurrentLocation();
  }

  @override
  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5}) {
    positionStreamController.onCancel = () {
      streamCancelled = true;
    };
    return positionStreamController.stream;
  }

  @override
  Future<bool> openLocationSettings() async {
    openedLocationSettings = true;
    return true;
  }

  @override
  Future<bool> openAppSettings() async {
    openedAppSettings = true;
    return true;
  }

  Future<void> dispose() => positionStreamController.close();
}

Widget _wrapScreen(Widget child) {
  return MaterialApp(theme: previewTheme(Brightness.light), home: child);
}

void main() {
  final sampleLocation = PersonalLocation(
    latitude: 10.801725,
    longitude: 106.714512,
    accuracyMeters: 12.5,
    capturedAt: DateTime.utc(2026, 12, 14, 10, 30, 0),
  );

  testWidgets(
    'Mở bản đồ, hiển thị bản quyền OSM, userAgent và marker cá nhân',
    (tester) async {
      final fakeGps = _FakePersonalGpsService(
        onGetCurrentLocation: () async =>
            LocationResult.success(sampleLocation),
      );
      addTearDown(fakeGps.dispose);

      await tester.pumpWidget(
        _wrapScreen(
          PersonalMapScreen(
            groupName: 'Đoàn Đà Lạt',
            gpsService: fakeGps,
            tileProvider: _MemoryTileProvider(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FlutterMap), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.text('Đã định vị GPS'), findsOneWidget);
      expect(find.textContaining('10.801725'), findsOneWidget);
      expect(find.textContaining('106.714512'), findsOneWidget);
      expect(find.textContaining('12.5 m'), findsOneWidget);
      expect(find.byType(MarkerLayer), findsOneWidget);
      expect(find.byType(CircleLayer), findsOneWidget);

      final tileLayer = tester.widget<TileLayer>(find.byType(TileLayer));
      expect(
        PersonalMapScreen.osmUserAgentPackageName,
        'com.example.android_project1',
      );
      expect(tileLayer.urlTemplate, PersonalMapScreen.osmTileUrl);

      // Phóng to, thu nhỏ và kéo bản đồ không gây lỗi.
      await tester.tap(find.byTooltip('Phóng to bản đồ'));
      await tester.pump();
      await tester.tap(find.byTooltip('Thu nhỏ bản đồ'));
      await tester.pump();
      await tester.drag(find.byType(FlutterMap), const Offset(80, 60));
      await tester.pump();
      await tester.tap(find.byTooltip('Về vị trí hiện tại'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Xử lý GPS bị tắt và mở cài đặt GPS', (tester) async {
    final fakeGps = _FakePersonalGpsService(
      serviceEnabled: false,
      onGetCurrentLocation: () async => const LocationResult.failure(
        LocationErrorType.serviceDisabled,
        'GPS đang tắt. Vui lòng bật dịch vụ định vị trên thiết bị.',
      ),
    );
    addTearDown(fakeGps.dispose);

    await tester.pumpWidget(
      _wrapScreen(
        PersonalMapScreen(
          gpsService: fakeGps,
          tileProvider: _MemoryTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('GPS đang tắt'), findsOneWidget);
    expect(find.text('Mở cài đặt GPS'), findsOneWidget);

    await tester.tap(find.text('Mở cài đặt GPS'));
    await tester.pump();
    expect(fakeGps.openedLocationSettings, isTrue);
  });

  testWidgets('Xử lý từ chối quyền vị trí và cấp quyền lại', (tester) async {
    var attempts = 0;
    final fakeGps = _FakePersonalGpsService(
      onGetCurrentLocation: () async {
        attempts++;
        if (attempts == 1) {
          return const LocationResult.failure(
            LocationErrorType.permissionDenied,
            'Bạn đã từ chối quyền vị trí.',
          );
        }
        return LocationResult.success(sampleLocation);
      },
    );
    addTearDown(fakeGps.dispose);

    await tester.pumpWidget(
      _wrapScreen(
        PersonalMapScreen(
          gpsService: fakeGps,
          tileProvider: _MemoryTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('từ chối quyền vị trí'), findsOneWidget);
    expect(find.text('Cấp quyền lại'), findsOneWidget);

    await tester.tap(find.text('Cấp quyền lại'));
    await tester.pumpAndSettle();

    expect(find.text('Đã định vị GPS'), findsOneWidget);
    expect(attempts, 2);
  });

  testWidgets('Xử lý quyền bị từ chối vĩnh viễn và mở cài đặt ứng dụng', (
    tester,
  ) async {
    final fakeGps = _FakePersonalGpsService(
      onGetCurrentLocation: () async => const LocationResult.failure(
        LocationErrorType.permissionDeniedForever,
        'Quyền vị trí đã bị từ chối vĩnh viễn.',
      ),
    );
    addTearDown(fakeGps.dispose);

    await tester.pumpWidget(
      _wrapScreen(
        PersonalMapScreen(
          gpsService: fakeGps,
          tileProvider: _MemoryTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('từ chối vĩnh viễn'), findsOneWidget);
    expect(find.text('Mở cài đặt ứng dụng'), findsOneWidget);

    await tester.tap(find.text('Mở cài đặt ứng dụng'));
    await tester.pump();
    expect(fakeGps.openedAppSettings, isTrue);
  });

  testWidgets('Hiển thị lỗi tải bản đồ khi mất kết nối Internet', (
    tester,
  ) async {
    final fakeGps = _FakePersonalGpsService(
      onGetCurrentLocation: () async => LocationResult.success(sampleLocation),
    );
    addTearDown(fakeGps.dispose);

    await tester.pumpWidget(
      _wrapScreen(
        PersonalMapScreen(
          gpsService: fakeGps,
          tileProvider: _FailingTileProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Không thể tải mảnh bản đồ OpenStreetMap'),
      findsOneWidget,
    );
    expect(find.text('Thử lại'), findsOneWidget);
  });

  testWidgets('Thoát màn hình khi đang lấy GPS không gây crash', (
    tester,
  ) async {
    final completer = Completer<LocationResult>();
    final fakeGps = _FakePersonalGpsService(
      onGetCurrentLocation: () => completer.future,
    );
    addTearDown(fakeGps.dispose);

    await tester.pumpWidget(
      _wrapScreen(
        PersonalMapScreen(
          gpsService: fakeGps,
          tileProvider: _MemoryTileProvider(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Đang lấy vị trí GPS...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // Thoát màn hình trước khi GPS trả kết quả.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();

    // Hoàn tất future sau khi màn hình đã dispose.
    completer.complete(LocationResult.success(sampleLocation));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  test('PersonalMapController hủy subscription khi dispose', () async {
    final fakeGps = _FakePersonalGpsService(
      onGetCurrentLocation: () async => LocationResult.success(sampleLocation),
    );
    addTearDown(fakeGps.dispose);

    final controller = PersonalMapController(gpsService: fakeGps);
    final result = await controller.fetchCurrentLocation();
    expect(result, isNotNull);
    expect(controller.currentLocation?.latitude, sampleLocation.latitude);

    controller.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(fakeGps.streamCancelled, isTrue);
  });
}
