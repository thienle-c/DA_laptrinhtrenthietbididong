/// Trạng thái chia sẻ vị trí được xác nhận từ PHP REST API (MySQL).
class LocationSharingState {
  const LocationSharingState({
    required this.groupId,
    required this.isEnabled,
    required this.consentVersion,
    required this.consentUpdatedAtUtc,
    this.stateRevision = 0,
  });

  final int groupId;
  final bool isEnabled;
  final int consentVersion;
  final int stateRevision;
  final DateTime? consentUpdatedAtUtc;

  factory LocationSharingState.fromJson(Map<String, dynamic> json) {
    final rawGroupId = json['group_id'];
    final rawEnabled = json['is_enabled'];
    final rawVersion = json['consent_version'];
    final hasRevision = json.containsKey('state_revision');
    final rawRevision = json['state_revision'];
    final rawUpdated = json['consent_updated_at_utc'];

    // FIX 08.1.2: Bắt buộc state_revision là số nguyên không âm, không mặc định 0 khi thiếu
    // và không tự ép kiểu từ số thực (double).
    if (rawGroupId is! int ||
        rawEnabled is! bool ||
        rawVersion is! int ||
        !hasRevision ||
        rawRevision is! int) {
      throw const FormatException('Dữ liệu trạng thái chia sẻ không hợp lệ.');
    }
    final groupId = rawGroupId;
    final consentVersion = rawVersion;
    final stateRevision = rawRevision;
    if (groupId < 1 ||
        consentVersion < 0 ||
        stateRevision < 0 ||
        (rawEnabled && consentVersion < 1)) {
      throw const FormatException(
        'group_id, consent_version hoặc state_revision trong phản hồi không hợp lệ.',
      );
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
      groupId: groupId,
      isEnabled: rawEnabled,
      consentVersion: consentVersion,
      stateRevision: stateRevision,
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

    final groupId = rawGroupId.toInt();
    final userId = rawUserId.toInt();
    final consentVersion = rawVersion.toInt();
    final lat = rawLat.toDouble();
    final lng = rawLng.toDouble();
    final acc = rawAcc is num ? rawAcc.toDouble() : null;
    if (groupId < 1 ||
        userId < 1 ||
        consentVersion < 1 ||
        lat.isNaN ||
        lat.isInfinite ||
        lat < -90 ||
        lat > 90 ||
        lng.isNaN ||
        lng.isInfinite ||
        lng < -180 ||
        lng > 180 ||
        (acc != null && (acc.isNaN || acc.isInfinite || acc < 0))) {
      throw const FormatException(
        'Giá trị phản hồi cập nhật GPS không hợp lệ.',
      );
    }

    return LocationUpdateResult(
      status: status,
      groupId: groupId,
      userId: userId,
      consentVersion: consentVersion,
      latitude: lat,
      longitude: lng,
      accuracyM: acc,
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
  sharingStateConflict,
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
