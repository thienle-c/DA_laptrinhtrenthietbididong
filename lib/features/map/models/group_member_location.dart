import 'package:latlong2/latlong.dart';

/// Vai trò của thành viên trong đoàn (khớp ENUM `group_members.role` phía MySQL).
enum GroupMemberRole {
  leader,
  guide,
  member;

  String get displayLabel => switch (this) {
    GroupMemberRole.leader => 'Trưởng đoàn',
    GroupMemberRole.guide => 'Hướng dẫn viên',
    GroupMemberRole.member => 'Thành viên',
  };

  int get sortPriority => switch (this) {
    GroupMemberRole.leader => 0,
    GroupMemberRole.guide => 1,
    GroupMemberRole.member => 2,
  };

  static GroupMemberRole? tryParse(Object? raw) {
    if (raw is! String) return null;
    switch (raw.trim().toLowerCase()) {
      case 'leader':
        return GroupMemberRole.leader;
      case 'guide':
        return GroupMemberRole.guide;
      case 'member':
        return GroupMemberRole.member;
      default:
        return null;
    }
  }
}

/// Vị trí GPS hợp lệ của một thành viên trong đoàn (ánh xạ từ API 04 `GET /locations/index.php`).
class GroupMemberLocation {
  const GroupMemberLocation({
    required this.groupId,
    required this.userId,
    required this.displayName,
    required this.role,
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.capturedAtUtc,
    required this.receivedAtUtc,
    this.consentVersion,
  });

  final int groupId;
  final int userId;
  final String displayName;
  final GroupMemberRole role;
  final double latitude;
  final double longitude;
  final double? accuracyM;
  final DateTime capturedAtUtc;
  final DateTime receivedAtUtc;
  final int? consentVersion;

  LatLng get latLng => LatLng(latitude, longitude);

  /// Kiểm tra vị trí còn trong thời hạn TTL và không nằm quá xa ở tương lai
  /// theo mốc thời gian máy chủ [referenceServerUtc].
  bool isFreshAt(
    DateTime referenceServerUtc, {
    required int ttlSeconds,
    int maxFutureSkewSeconds = 60,
  }) {
    final ref = referenceServerUtc.toUtc();
    final ttlMs = ttlSeconds * 1000;
    final skewMs = maxFutureSkewSeconds * 1000;

    final receivedAgeMs = ref.difference(receivedAtUtc.toUtc()).inMilliseconds;
    final capturedAgeMs = ref.difference(capturedAtUtc.toUtc()).inMilliseconds;

    if (receivedAgeMs > ttlMs || capturedAgeMs > ttlMs) {
      return false;
    }
    if (-capturedAgeMs > skewMs) {
      return false;
    }
    return true;
  }

  /// Parse an toàn một bản ghi vị trí thành viên.
  /// Trả về `null` nếu thiếu trường bắt buộc, tọa độ ngoài phạm vi, `NaN`/`Infinity`,
  /// `accuracy_m` âm hoặc timestamp UTC không hợp lệ (không thay bằng 0,0 và không crash).
  static GroupMemberLocation? tryParse(Object? raw, {required int groupId}) {
    if (raw is! Map) return null;

    final itemGroupId = raw.containsKey('group_id')
        ? _parsePositiveInt(raw['group_id'])
        : groupId;
    if (itemGroupId == null || itemGroupId != groupId) {
      return null;
    }

    final userId = _parsePositiveInt(raw['user_id']);
    if (userId == null) return null;

    final rawName = raw['display_name'];
    if (rawName is! String || rawName.trim().isEmpty) return null;

    final role = GroupMemberRole.tryParse(raw['role']);
    if (role == null) return null;

    final lat = _parseFiniteDouble(raw['latitude']);
    final lng = _parseFiniteDouble(raw['longitude']);
    if (lat == null ||
        lng == null ||
        lat < -90.0 ||
        lat > 90.0 ||
        lng < -180.0 ||
        lng > 180.0) {
      return null;
    }

    double? accuracyM;
    if (raw['accuracy_m'] != null) {
      final parsedAcc = _parseFiniteDouble(raw['accuracy_m']);
      if (parsedAcc == null || parsedAcc < 0.0 || parsedAcc > 999999.99) {
        return null;
      }
      accuracyM = parsedAcc;
    }

    final capturedAt = _parseUtcDateTime(raw['captured_at_utc']);
    final receivedAt = _parseUtcDateTime(raw['received_at_utc']);
    if (capturedAt == null || receivedAt == null) {
      return null;
    }

    int? consentVersion;
    if (raw['consent_version'] != null) {
      final parsedVer = _parsePositiveInt(raw['consent_version']);
      if (parsedVer == null) return null;
      consentVersion = parsedVer;
    }

    return GroupMemberLocation(
      groupId: groupId,
      userId: userId,
      displayName: rawName.trim(),
      role: role,
      latitude: lat,
      longitude: lng,
      accuracyM: accuracyM,
      capturedAtUtc: capturedAt,
      receivedAtUtc: receivedAt,
      consentVersion: consentVersion,
    );
  }
}

/// Snapshot toàn bộ vị trí hợp lệ trong một đoàn trả về từ API 04 (`GET /locations/index.php`).
class GroupLocationsSnapshot {
  const GroupLocationsSnapshot({
    required this.groupId,
    required this.serverTimeUtc,
    required this.locationTtlSeconds,
    required this.locations,
    this.invalidRecordCount = 0,
  });

  final int groupId;
  final DateTime serverTimeUtc;
  final int locationTtlSeconds;
  final List<GroupMemberLocation> locations;
  final int invalidRecordCount;

  factory GroupLocationsSnapshot.fromJson(Map<String, dynamic> json) {
    final groupId = _parsePositiveInt(json['group_id']);
    final serverTime = _parseUtcDateTime(json['server_time_utc']);
    final ttl = _parsePositiveInt(json['location_ttl_seconds']);
    final rawLocations = json['locations'];

    if (groupId == null ||
        serverTime == null ||
        ttl == null ||
        rawLocations is! List) {
      throw const FormatException('Dữ liệu snapshot vị trí đoàn không hợp lệ.');
    }

    final byUserId = <int, GroupMemberLocation>{};
    var invalidCount = 0;

    for (final item in rawLocations) {
      final parsed = GroupMemberLocation.tryParse(item, groupId: groupId);
      if (parsed == null) {
        invalidCount++;
        continue;
      }
      final existing = byUserId[parsed.userId];
      if (existing == null ||
          parsed.capturedAtUtc.isAfter(existing.capturedAtUtc) ||
          (parsed.capturedAtUtc.isAtSameMomentAs(existing.capturedAtUtc) &&
              parsed.receivedAtUtc.isAfter(existing.receivedAtUtc))) {
        byUserId[parsed.userId] = parsed;
      }
    }

    final sorted = byUserId.values.toList()
      ..sort((a, b) {
        final roleCmp = a.role.sortPriority.compareTo(b.role.sortPriority);
        if (roleCmp != 0) return roleCmp;
        return b.receivedAtUtc.compareTo(a.receivedAtUtc);
      });

    return GroupLocationsSnapshot(
      groupId: groupId,
      serverTimeUtc: serverTime,
      locationTtlSeconds: ttl,
      locations: List<GroupMemberLocation>.unmodifiable(sorted),
      invalidRecordCount: invalidCount,
    );
  }
}

int? _parsePositiveInt(Object? raw) {
  if (raw is int) {
    return raw >= 1 ? raw : null;
  }
  if (raw is num) {
    if (raw.isNaN || raw.isInfinite) return null;
    final intVal = raw.toInt();
    if (intVal != raw || intVal < 1) return null;
    return intVal;
  }
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = int.tryParse(trimmed);
    return (parsed != null && parsed >= 1) ? parsed : null;
  }
  return null;
}

double? _parseFiniteDouble(Object? raw) {
  double? val;
  if (raw is num) {
    val = raw.toDouble();
  } else if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    val = double.tryParse(trimmed);
  }
  if (val == null || val.isNaN || val.isInfinite) {
    return null;
  }
  return val;
}

DateTime? _parseUtcDateTime(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return null;
  return parsed.toUtc();
}
