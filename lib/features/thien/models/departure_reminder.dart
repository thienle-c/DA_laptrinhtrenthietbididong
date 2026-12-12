class DepartureReminderRecord {
  const DepartureReminderRecord({
    required this.userId,
    required this.itineraryItemId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.departureAtUtc,
    this.meetingPoint,
    required this.enabled,
    required this.leadMinutes,
    required this.notificationId,
    required this.isCancelled,
    required this.lastSyncedAtUtc,
    this.lastScheduledAtUtc,
  });

  static const int defaultLeadMinutes = 30;
  static const List<int> leadMinuteOptions = [15, 30, 45, 60, 120];

  final int userId;
  final String itineraryItemId;
  final int groupId;
  final String groupName;
  final String title;
  final DateTime departureAtUtc;
  final String? meetingPoint;
  final bool enabled;
  final int leadMinutes;
  final int notificationId;
  final bool isCancelled;
  final DateTime lastSyncedAtUtc;
  final DateTime? lastScheduledAtUtc;

  DateTime get triggerAtUtc =>
      departureAtUtc.subtract(Duration(minutes: leadMinutes));

  bool isPast(DateTime nowUtc) => !departureAtUtc.isAfter(nowUtc);

  bool isTriggerPast(DateTime nowUtc) => !triggerAtUtc.isAfter(nowUtc);

  Map<String, Object?> toSqlMap() {
    return {
      'user_id': userId,
      'itinerary_item_id': itineraryItemId,
      'group_id': groupId,
      'group_name': groupName,
      'title': title,
      'departure_at_utc': departureAtUtc.toUtc().toIso8601String(),
      'meeting_point': meetingPoint,
      'enabled': enabled ? 1 : 0,
      'lead_minutes': leadMinutes,
      'notification_id': notificationId,
      'is_cancelled': isCancelled ? 1 : 0,
      'last_synced_at_utc': lastSyncedAtUtc.toUtc().toIso8601String(),
      'last_scheduled_at_utc': lastScheduledAtUtc?.toUtc().toIso8601String(),
    };
  }

  factory DepartureReminderRecord.fromSqlMap(Map<String, Object?> map) {
    return DepartureReminderRecord(
      userId: (map['user_id'] as num).toInt(),
      itineraryItemId: map['itinerary_item_id'] as String,
      groupId: (map['group_id'] as num).toInt(),
      groupName: map['group_name'] as String,
      title: map['title'] as String,
      departureAtUtc: DateTime.parse(map['departure_at_utc'] as String).toUtc(),
      meetingPoint: map['meeting_point'] as String?,
      enabled: ((map['enabled'] as num?)?.toInt() ?? 0) == 1,
      leadMinutes: (map['lead_minutes'] as num?)?.toInt() ?? defaultLeadMinutes,
      notificationId: (map['notification_id'] as num).toInt(),
      isCancelled: ((map['is_cancelled'] as num?)?.toInt() ?? 0) == 1,
      lastSyncedAtUtc: DateTime.parse(map['last_synced_at_utc'] as String)
          .toUtc(),
      lastScheduledAtUtc: map['last_scheduled_at_utc'] != null
          ? DateTime.parse(map['last_scheduled_at_utc'] as String).toUtc()
          : null,
    );
  }

  DepartureReminderRecord copyWith({
    int? groupId,
    String? groupName,
    String? title,
    DateTime? departureAtUtc,
    String? meetingPoint,
    bool? enabled,
    int? leadMinutes,
    bool? isCancelled,
    DateTime? lastSyncedAtUtc,
    DateTime? lastScheduledAtUtc,
    bool clearLastScheduled = false,
  }) {
    return DepartureReminderRecord(
      userId: userId,
      itineraryItemId: itineraryItemId,
      groupId: groupId ?? this.groupId,
      groupName: groupName ?? this.groupName,
      title: title ?? this.title,
      departureAtUtc: departureAtUtc ?? this.departureAtUtc,
      meetingPoint: meetingPoint ?? this.meetingPoint,
      enabled: enabled ?? this.enabled,
      leadMinutes: leadMinutes ?? this.leadMinutes,
      notificationId: notificationId,
      isCancelled: isCancelled ?? this.isCancelled,
      lastSyncedAtUtc: lastSyncedAtUtc ?? this.lastSyncedAtUtc,
      lastScheduledAtUtc: clearLastScheduled
          ? null
          : (lastScheduledAtUtc ?? this.lastScheduledAtUtc),
    );
  }
}
