import 'group_member_location.dart';

/// Sự kiện WebSocket GPS do máy chủ phát (không cho phép client tự phát).
sealed class LocationRealtimeEvent {
  const LocationRealtimeEvent({
    required this.groupId,
    required this.serverTimeUtc,
  });

  final int groupId;
  final DateTime serverTimeUtc;

  /// Parse an toàn một payload WebSocket JSON; trả về `null` nếu không phải sự kiện GPS
  /// hoặc dữ liệu không hợp lệ (không crash ứng dụng).
  static LocationRealtimeEvent? tryParse(Map<String, dynamic> payload) {
    final type = payload['type'];
    if (type is! String) return null;

    if (type == 'location.updated') {
      return LocationUpdatedEvent.tryParse(payload);
    }
    if (type == 'location.revoked') {
      return LocationRevokedEvent.tryParse(payload);
    }
    if (type == 'location.snapshot_required') {
      return LocationSnapshotRequiredEvent.tryParse(payload);
    }
    return null;
  }
}

class LocationUpdatedEvent extends LocationRealtimeEvent {
  const LocationUpdatedEvent({
    required this.eventId,
    required this.eventSeq,
    required super.groupId,
    required this.userId,
    required this.consentVersion,
    required super.serverTimeUtc,
    required this.member,
  });

  final String eventId;
  final int? eventSeq;
  final int userId;
  final int consentVersion;
  final GroupMemberLocation member;

  static LocationUpdatedEvent? tryParse(Map<String, dynamic> payload) {
    final eventId = _parseNonEmptyString(payload['event_id']);
    final groupId = _parsePositiveInt(payload['group_id']);
    final userId = _parsePositiveInt(payload['user_id']);
    final consentVersion = _parsePositiveInt(payload['consent_version']);
    final serverTime = _parseUtc(payload['server_time_utc']);
    final rawData = payload['data'];

    if (eventId == null ||
        groupId == null ||
        userId == null ||
        consentVersion == null ||
        serverTime == null ||
        rawData is! Map) {
      return null;
    }

    final merged = <String, dynamic>{
      ...Map<String, dynamic>.from(rawData),
      'group_id': groupId,
      'user_id': userId,
      'consent_version': consentVersion,
    };
    final member = GroupMemberLocation.tryParse(merged, groupId: groupId);
    if (member == null) return null;

    final rawSeq = payload['event_seq'];
    final eventSeq = rawSeq == null ? null : _parsePositiveInt(rawSeq);
    if (rawSeq != null && eventSeq == null) return null;

    return LocationUpdatedEvent(
      eventId: eventId,
      eventSeq: eventSeq,
      groupId: groupId,
      userId: userId,
      consentVersion: consentVersion,
      serverTimeUtc: serverTime,
      member: member,
    );
  }
}

class LocationRevokedEvent extends LocationRealtimeEvent {
  const LocationRevokedEvent({
    required this.eventId,
    required this.eventSeq,
    required super.groupId,
    required this.userId,
    required this.consentVersion,
    required super.serverTimeUtc,
  });

  final String eventId;
  final int? eventSeq;
  final int userId;
  final int consentVersion;

  static LocationRevokedEvent? tryParse(Map<String, dynamic> payload) {
    final eventId = _parseNonEmptyString(payload['event_id']);
    final groupId = _parsePositiveInt(payload['group_id']);
    final userId = _parsePositiveInt(payload['user_id']);
    final consentVersion = _parseNonNegativeInt(payload['consent_version']);
    final serverTime = _parseUtc(payload['server_time_utc']);

    if (eventId == null ||
        groupId == null ||
        userId == null ||
        consentVersion == null ||
        serverTime == null) {
      return null;
    }

    final rawSeq = payload['event_seq'];
    final eventSeq = rawSeq == null ? null : _parsePositiveInt(rawSeq);
    if (rawSeq != null && eventSeq == null) return null;

    return LocationRevokedEvent(
      eventId: eventId,
      eventSeq: eventSeq,
      groupId: groupId,
      userId: userId,
      consentVersion: consentVersion,
      serverTimeUtc: serverTime,
    );
  }
}

class LocationSnapshotRequiredEvent extends LocationRealtimeEvent {
  const LocationSnapshotRequiredEvent({
    required super.groupId,
    required super.serverTimeUtc,
  });

  static LocationSnapshotRequiredEvent? tryParse(Map<String, dynamic> payload) {
    final groupId = _parsePositiveInt(payload['group_id']);
    final serverTime = _parseUtc(payload['server_time_utc']);
    if (groupId == null || serverTime == null) return null;
    return LocationSnapshotRequiredEvent(
      groupId: groupId,
      serverTimeUtc: serverTime,
    );
  }
}

String? _parseNonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _parsePositiveInt(Object? raw) {
  final v = _parseNonNegativeInt(raw);
  return (v != null && v >= 1) ? v : null;
}

int? _parseNonNegativeInt(Object? raw) {
  if (raw is int) return raw >= 0 ? raw : null;
  if (raw is num) {
    if (raw.isNaN || raw.isInfinite) return null;
    final i = raw.toInt();
    return (i == raw && i >= 0) ? i : null;
  }
  if (raw is String) {
    final i = int.tryParse(raw.trim());
    return (i != null && i >= 0) ? i : null;
  }
  return null;
}

DateTime? _parseUtc(Object? raw) {
  if (raw is! String) return null;
  final dt = DateTime.tryParse(raw.trim());
  return dt?.toUtc();
}
