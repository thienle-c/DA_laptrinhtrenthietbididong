enum AnnouncementCategory {
  general,
  scheduleChange,
  departure,
  urgent;

  static AnnouncementCategory fromApi(String raw) {
    switch (raw) {
      case 'schedule_change':
        return AnnouncementCategory.scheduleChange;
      case 'departure':
        return AnnouncementCategory.departure;
      case 'urgent':
        return AnnouncementCategory.urgent;
      default:
        return AnnouncementCategory.general;
    }
  }

  String toApi() {
    switch (this) {
      case AnnouncementCategory.scheduleChange:
        return 'schedule_change';
      case AnnouncementCategory.departure:
        return 'departure';
      case AnnouncementCategory.urgent:
        return 'urgent';
      case AnnouncementCategory.general:
        return 'general';
    }
  }

  String get labelVi {
    switch (this) {
      case AnnouncementCategory.scheduleChange:
        return 'Đổi lịch trình';
      case AnnouncementCategory.departure:
        return 'Khởi hành';
      case AnnouncementCategory.urgent:
        return 'Khẩn cấp';
      case AnnouncementCategory.general:
        return 'Thông báo chung';
    }
  }
}

class GroupAnnouncement {
  const GroupAnnouncement({
    required this.id,
    required this.groupId,
    required this.groupName,
    required this.authorId,
    required this.authorName,
    required this.title,
    required this.body,
    required this.category,
    required this.createdAtUtc,
    required this.isRead,
    this.readAtUtc,
    this.relatedItineraryId,
  });

  final int id;
  final int groupId;
  final String groupName;
  final int authorId;
  final String authorName;
  final String title;
  final String body;
  final AnnouncementCategory category;
  final DateTime createdAtUtc;
  final bool isRead;
  final DateTime? readAtUtc;
  final String? relatedItineraryId;

  factory GroupAnnouncement.fromJson(Map<String, dynamic> json) {
    return GroupAnnouncement(
      id: (json['id'] as num).toInt(),
      groupId: (json['group_id'] as num).toInt(),
      groupName: (json['group_name'] as String?) ?? 'Đoàn du lịch',
      authorId: (json['author_id'] as num).toInt(),
      authorName: (json['author_name'] as String?) ?? 'Trưởng đoàn',
      title: (json['title'] as String?) ?? '',
      body: (json['body'] as String?) ?? '',
      category: AnnouncementCategory.fromApi(
        (json['category'] as String?) ?? 'general',
      ),
      createdAtUtc: DateTime.parse(json['created_at'] as String).toUtc(),
      isRead: (json['is_read'] as bool?) ?? false,
      readAtUtc: json['read_at'] != null
          ? DateTime.parse(json['read_at'] as String).toUtc()
          : null,
      relatedItineraryId: json['related_itinerary_id'] as String?,
    );
  }

  GroupAnnouncement copyWith({bool? isRead, DateTime? readAtUtc}) {
    return GroupAnnouncement(
      id: id,
      groupId: groupId,
      groupName: groupName,
      authorId: authorId,
      authorName: authorName,
      title: title,
      body: body,
      category: category,
      createdAtUtc: createdAtUtc,
      isRead: isRead ?? this.isRead,
      readAtUtc: readAtUtc ?? this.readAtUtc,
      relatedItineraryId: relatedItineraryId,
    );
  }
}

class AnnouncementListResult {
  const AnnouncementListResult({required this.items, required this.canPost});

  final List<GroupAnnouncement> items;
  final bool canPost;
}
