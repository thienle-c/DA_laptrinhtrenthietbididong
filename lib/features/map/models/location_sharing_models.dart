/// Trạng thái chia sẻ vị trí được xác nhận từ PHP REST API (MySQL).
class LocationSharingState {
  const LocationSharingState({
    required this.groupId,
    required this.isEnabled,
    required this.consentVersion,
    required this.consentUpdatedAtUtc,
  });

  final int groupId;
  final bool isEnabled;
  final int consentVersion;
  final DateTime? consentUpdatedAtUtc;

  factory LocationSharingState.fromJson(Map<String, dynamic> json) {
    final rawGroupId = json['group_id'];
    final rawEnabled = json['is_enabled'];
    final rawVersion = json['consent_version'];
    final rawUpdated = json['consent_updated_at_utc'];

    if (rawGroupId is! num || rawEnabled is! bool || rawVersion is! num) {
      throw const FormatException('Dữ liệu trạng thái chia sẻ không hợp lệ.');
    }

    DateTime? parsedUpdated;
    if (rawUpdated != null) {
      if (rawUpdated is! String) {
        throw const FormatException(
          'Thời điểm consent_updated_at_utc sai kiểu.',
        );
      }
      parsedUpdated = DateTime.parse(rawUpdated).toUtc();
    }

    return LocationSharingState(
      groupId: rawGroupId.toInt(),
      isEnabled: rawEnabled,
      consentVersion: rawVersion.toInt(),
      consentUpdatedAtUtc: parsedUpdated,
    );
  }
}

/// Payload gửi tọa độ GPS cá nhân lên API 03 (`PUT /locations/me.php`).
/// Không chứa `user_id` hoặc `role` — máy chủ luôn lấy danh tính từ Bearer token.
class LocationUpdateRequest {
  const LocationUpdateRequest({
    required this.groupId,
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.capturedAtUtc,
    required this.consentVersion,
  });

  final int groupId;
  final double latitude;
  final double longitude;
  final double? accuracyM;
  final DateTime capturedAtUtc;
  final int consentVersion;

  Map<String, dynamic> toJson() {
    final utc = capturedAtUtc.toUtc();
    return <String, dynamic>{
      'latitude': double.parse(latitude.toStringAsFixed(7)),
      'longitude': double.parse(longitude.toStringAsFixed(7)),
      'accuracy_m': accuracyM == null
          ? null
          : double.parse(accuracyM!.toStringAsFixed(2)),
      'captured_at_utc': formatUtcIso8601Ms(utc),
      'consent_version': consentVersion,
    };
  }

  static String formatUtcIso8601Ms(DateTime dt) {
    final u = dt.toUtc();
    final y = u.year.toString().padLeft(4, '0');
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    final h = u.hour.toString().padLeft(2, '0');
    final min = u.minute.toString().padLeft(2, '0');
    final s = u.second.toString().padLeft(2, '0');
    final ms = u.millisecond.toString().padLeft(3, '0');
    return '$y-$m-${d}T$h:$min:$s.${ms}Z';
  }
}

enum LocationUpdateStatus { updated, ignoredStaleOrDuplicate }

/// Kết quả phản hồi từ API 03 (`PUT /locations/me.php`).
class LocationUpdateResult {
  const LocationUpdateResult({
    required this.status,
    required this.groupId,
    required this.userId,
    required this.consentVersion,
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.capturedAtUtc,
    required this.receivedAtUtc,
  });

  final LocationUpdateStatus status;
  final int groupId;
  final int userId;
  final int consentVersion;
  final double latitude;
  final double longitude;
  final double? accuracyM;
  final DateTime capturedAtUtc;
  final DateTime receivedAtUtc;

  factory LocationUpdateResult.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['status'];
    final rawGroupId = json['group_id'];
    final rawUserId = json['user_id'];
    final rawVersion = json['consent_version'];
    final rawLat = json['latitude'];
    final rawLng = json['longitude'];
    final rawAcc = json['accuracy_m'];
    final rawCap = json['captured_at_utc'];
    final rawRec = json['received_at_utc'];

    if (rawStatus is! String ||
        rawGroupId is! num ||
        rawUserId is! num ||
        rawVersion is! num ||
        rawLat is! num ||
        rawLng is! num ||
        rawCap is! String ||
        rawRec is! String) {
      throw const FormatException(
        'Dữ liệu phản hồi cập nhật GPS không hợp lệ.',
      );
    }

    final LocationUpdateStatus status;
    if (rawStatus == 'updated') {
      status = LocationUpdateStatus.updated;
    } else if (rawStatus == 'ignored_stale_or_duplicate') {
      status = LocationUpdateStatus.ignoredStaleOrDuplicate;
    } else {
      throw FormatException('Trạng thái cập nhật GPS không hợp lệ: $rawStatus');
    }

    return LocationUpdateResult(
      status: status,
      groupId: rawGroupId.toInt(),
      userId: rawUserId.toInt(),
      consentVersion: rawVersion.toInt(),
      latitude: rawLat.toDouble(),
      longitude: rawLng.toDouble(),
      accuracyM: rawAcc is num ? rawAcc.toDouble() : null,
      capturedAtUtc: DateTime.parse(rawCap).toUtc(),
      receivedAtUtc: DateTime.parse(rawRec).toUtc(),
    );
  }
}

enum LocationApiErrorKind {
  network,
  timeout,
  unauthorized,
  forbidden,
  sharingDisabled,
  consentVersionMismatch,
  validation,
  rateLimited,
  server,
}

class LocationApiException implements Exception {
  const LocationApiException({
    required this.kind,
    required this.code,
    required this.message,
    this.statusCode,
    this.retryAfterSeconds,
  });

  final LocationApiErrorKind kind;
  final String code;
  final String message;
  final int? statusCode;
  final int? retryAfterSeconds;

  bool get isNetworkOrTimeout =>
      kind == LocationApiErrorKind.network ||
      kind == LocationApiErrorKind.timeout;

  @override
  String toString() => 'LocationApiException($code): $message';
}
