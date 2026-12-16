import 'dart:async';

import 'package:geolocator/geolocator.dart';

import '../models/personal_location.dart';

/// Giao diện trừu tượng cho dịch vụ định vị GPS cá nhân (chỉ dùng khi mở ứng dụng).
abstract class PersonalGpsService {
  Future<bool> isLocationServiceEnabled();

  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  });

  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5});

  Future<bool> openLocationSettings();

  Future<bool> openAppSettings();
}

/// Triển khai định vị GPS cá nhân bằng thư viện geolocator.
/// Chỉ yêu cầu quyền vị trí khi sử dụng ứng dụng, không chạy nền.
class GeolocatorPersonalGpsService implements PersonalGpsService {
  const GeolocatorPersonalGpsService();

  @override
  Future<bool> isLocationServiceEnabled() {
    return Geolocator.isLocationServiceEnabled();
  }

  @override
  Future<LocationResult> getCurrentLocation({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const LocationResult.failure(
          LocationErrorType.serviceDisabled,
          'GPS đang tắt. Vui lòng bật dịch vụ định vị trên thiết bị.',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied) {
        return const LocationResult.failure(
          LocationErrorType.permissionDenied,
          'Bạn đã từ chối quyền vị trí. Vui lòng cấp quyền khi sử dụng ứng dụng để xem vị trí của bạn.',
        );
      }

      if (permission == LocationPermission.deniedForever) {
        return const LocationResult.failure(
          LocationErrorType.permissionDeniedForever,
          'Quyền vị trí đã bị từ chối vĩnh viễn. Vui lòng mở Cài đặt ứng dụng để cấp lại quyền.',
        );
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeout,
        ),
      );

      return LocationResult.success(_fromPosition(position));
    } on TimeoutException {
      return const LocationResult.failure(
        LocationErrorType.timeout,
        'Hết thời gian chờ tín hiệu GPS. Vui lòng di chuyển ra nơi thoáng hơn và thử lại.',
      );
    } on LocationServiceDisabledException {
      return const LocationResult.failure(
        LocationErrorType.serviceDisabled,
        'GPS đã bị tắt trong lúc định vị. Vui lòng bật lại dịch vụ định vị.',
      );
    } on PermissionDeniedException {
      return const LocationResult.failure(
        LocationErrorType.permissionDenied,
        'Không có quyền truy cập vị trí. Vui lòng cấp quyền để tiếp tục.',
      );
    } catch (_) {
      return const LocationResult.failure(
        LocationErrorType.unavailable,
        'Không thể lấy vị trí GPS hiện tại. Vui lòng thử lại.',
      );
    }
  }

  @override
  Stream<PersonalLocation> watchPosition({int distanceFilterMeters = 5}) {
    final settings = LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: distanceFilterMeters,
    );
    return Geolocator.getPositionStream(locationSettings: settings)
        .map(_fromPosition);
  }

  @override
  Future<bool> openLocationSettings() {
    return Geolocator.openLocationSettings();
  }

  @override
  Future<bool> openAppSettings() {
    return Geolocator.openAppSettings();
  }

  PersonalLocation _fromPosition(Position position) {
    return PersonalLocation(
      latitude: position.latitude,
      longitude: position.longitude,
      accuracyMeters: position.accuracy,
      capturedAt: position.timestamp,
    );
  }
}
