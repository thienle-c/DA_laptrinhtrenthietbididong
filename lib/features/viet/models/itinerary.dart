enum ItineraryStatus { scheduled, updated, cancelled }

class ItineraryItem {
  const ItineraryItem({
    required this.id,
    required this.groupId,
    required this.title,
    required this.status,
    required this.startsAtUtc,
    required this.updatedAtUtc,
    required this.sortOrder,
    this.endsAtUtc,
    this.description,
    this.locationName,
    this.latitude,
    this.longitude,
  });

  factory ItineraryItem.fromJson(Map<String, dynamic> json) => ItineraryItem(
    id: json['itinerary_item_id'] as int,
    groupId: json['group_id'] as int,
    title: json['title'] as String,
    status: ItineraryStatus.values.byName(json['status'] as String),
    startsAtUtc: DateTime.parse(json['starts_at_utc'] as String).toUtc(),
    updatedAtUtc: DateTime.parse(json['updated_at_utc'] as String).toUtc(),
    endsAtUtc: switch (json['ends_at_utc']) {
      final String value => DateTime.parse(value).toUtc(),
      _ => null,
    },
    description: json['description'] as String?,
    locationName: json['location_name'] as String?,
    latitude: (json['latitude'] as num?)?.toDouble(),
    longitude: (json['longitude'] as num?)?.toDouble(),
    sortOrder: json['sort_order'] as int,
  );

  final int id;
  final int groupId;
  final String title;
  final String? description;
  final String? locationName;
  final double? latitude;
  final double? longitude;
  final ItineraryStatus status;
  final DateTime startsAtUtc;
  final DateTime? endsAtUtc;
  final DateTime updatedAtUtc;
  final int sortOrder;

  Map<String, Object?> toJson() => {
    'itinerary_item_id': id,
    'group_id': groupId,
    'title': title,
    'description': description,
    'location_name': locationName,
    'latitude': latitude,
    'longitude': longitude,
    'status': status.name,
    'starts_at_utc': startsAtUtc.toIso8601String(),
    'ends_at_utc': endsAtUtc?.toIso8601String(),
    'updated_at_utc': updatedAtUtc.toIso8601String(),
    'sort_order': sortOrder,
  };
}

class ItinerarySnapshot {
  const ItinerarySnapshot({
    required this.groupId,
    required this.groupName,
    required this.items,
    required this.serverTimeUtc,
  });

  final int groupId;
  final String groupName;
  final List<ItineraryItem> items;
  final DateTime serverTimeUtc;
}

typedef ItineraryAccount = ({String server, int userId});
