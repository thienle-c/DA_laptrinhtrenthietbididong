import '../models/group_announcement.dart';
import '../services/chat_websocket_client.dart';
import '../services/thien_http_client.dart';

class AnnouncementRepository {
  AnnouncementRepository({required this.httpClient, this.realtimeTransport});

  final ThienHttpClient httpClient;
  final ChatRealtimeTransport? realtimeTransport;

  Stream<WsIncomingEvent> get realtimeEvents =>
      realtimeTransport?.events ?? const Stream.empty();

  Stream<WsConnectionState> get connectionStates =>
      realtimeTransport?.connectionStates ?? const Stream.empty();

  Future<AnnouncementListResult> fetchAnnouncements({
    int? groupId,
    int limit = 30,
    int offset = 0,
    int? announcementId,
  }) async {
    final query = <String, String>{
      'limit': limit.toString(),
      'offset': offset.toString(),
      if (groupId != null) 'group_id': groupId.toString(),
      if (announcementId != null) 'announcement_id': announcementId.toString(),
    };

    final data = await httpClient.getJson(
      '/announcements/index.php',
      queryParameters: query,
    );

    final rawItems = (data['items'] as List<dynamic>? ?? []);
    final items = rawItems
        .whereType<Map<String, dynamic>>()
        .map(GroupAnnouncement.fromJson)
        .toList();

    return AnnouncementListResult(
      items: items,
      canPost: (data['can_post'] as bool?) ?? false,
    );
  }

  Future<GroupAnnouncement> createAnnouncement({
    required int groupId,
    required String title,
    required String body,
    required AnnouncementCategory category,
    String? relatedItineraryId,
  }) async {
    final data = await httpClient.postJson(
      '/announcements/index.php',
      body: {
        'group_id': groupId,
        'title': title,
        'body': body,
        'category': category.toApi(),
        if (relatedItineraryId != null && relatedItineraryId.isNotEmpty)
          'related_itinerary_id': relatedItineraryId,
      },
    );

    return GroupAnnouncement.fromJson(
      data['announcement'] as Map<String, dynamic>,
    );
  }

  Future<DateTime?> markAsRead(int announcementId) async {
    final data = await httpClient.postJson(
      '/announcements/read.php',
      body: {'announcement_id': announcementId},
    );
    final raw = data['read_at'] as String?;
    return raw != null ? DateTime.parse(raw).toUtc() : null;
  }
}
