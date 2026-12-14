import 'package:latlong2/latlong.dart';

/// Vị trí GPS cá nhân đọc trực tiếp trên thiết bị ở giai đoạn 1.
class PersonalLocation {
  const PersonalLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.capturedAt,
  });

  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime capturedAt;

  LatLng get latLng => LatLng(latitude, longitude);
}

/// Các trạng thái lỗi khi kiểm tra quyền và lấy vị trí GPS.
enum LocationErrorType {
  serviceDisabled,
  permissionDenied,
  permissionDeniedForever,
  timeout,
  unavailable,
}

/// Kết quả của một lần yêu cầu lấy vị trí GPS cá nhân.
class LocationResult {
  const LocationResult._({this.location, this.errorType, this.errorMessage});

  const LocationResult.success(PersonalLocation location)
    : this._(location: location);

  const LocationResult.failure(LocationErrorType errorType, String errorMessage)
    : this._(errorType: errorType, errorMessage: errorMessage);

  final PersonalLocation? location;
  final LocationErrorType? errorType;
  final String? errorMessage;

  bool get isSuccess => location != null && errorType == null;
}
