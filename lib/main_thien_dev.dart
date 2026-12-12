import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'features/thien/contracts/thien_integrations.dart';
import 'features/thien/controllers/announcement_controller.dart';
import 'features/thien/controllers/departure_reminder_controller.dart';
import 'features/thien/controllers/group_chat_controller.dart';
import 'features/thien/models/auth_session.dart';
import 'features/thien/models/chat_message.dart';
import 'features/thien/models/group_announcement.dart';
import 'features/thien/repositories/announcement_repository.dart';
import 'features/thien/repositories/chat_repository.dart';
import 'features/thien/repositories/reminder_repository.dart';
import 'features/thien/screens/thien_hub_screen.dart';
import 'features/thien/services/chat_websocket_client.dart';
import 'features/thien/services/local_notification_gateway.dart';
import 'features/thien/services/reminder_local_db.dart';
import 'features/thien/services/thien_api_config.dart';
import 'features/thien/services/thien_api_exception.dart';
import 'features/thien/services/thien_http_client.dart';
import 'features/thien/theme/thien_theme.dart';

/// Điểm khởi chạy riêng cho chế độ Dev/Mock của phân hệ Thiên.
/// KHÔNG thay thế `lib/main.dart` của nhóm.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ThienDevApp());
}

class ThienDevApp extends StatefulWidget {
  const ThienDevApp({super.key});

  @override
  State<ThienDevApp> createState() => _ThienDevAppState();
}

class _ThienDevAppState extends State<ThienDevApp> {
  late final DevMockAuthSessionProvider _authProvider;
  late final _MockRealtimeTransport _realtime;
  late final GroupChatController _chatController;
  late final AnnouncementController _announcementController;
  late final DepartureReminderController _reminderController;
  late final List<TourGroupSummary> _groups;

  @override
  void initState() {
    super.initState();
    const session = AuthSession(
      userId: 101,
      fullName: 'Nguyễn Minh Thiên (Mock)',
      role: 'leader',
      accessToken: 'dev-mock-token',
    );
    _authProvider = DevMockAuthSessionProvider(initialSession: session);
    _groups = const [
      TourGroupSummary(
        groupId: 12,
        groupName: 'Đoàn Đà Lạt 15/12',
        memberRole: 'leader',
        isActiveMember: true,
      ),
    ];

    final groupProvider = DevMockGroupAccessProvider(_groups);
    final itineraryProvider = DevMockItinerarySourceProvider([
      ItineraryDepartureItem(
        itineraryItemId: 'it_dl_01',
        groupId: 12,
        groupName: 'Đoàn Đà Lạt 15/12',
        title: 'Khởi hành đi Đồi Chè Cầu Đất',
        departureAtUtc: DateTime.now().toUtc().add(const Duration(hours: 3)),
        meetingPoint: 'Sảnh khách sạn trung tâm',
      ),
    ]);

    _realtime = _MockRealtimeTransport();
    final httpClient = ThienHttpClient(
      config: ThienApiConfig.fromEnvironment(),
      authProvider: _authProvider,
    );

    final chatRepo = _MockChatRepository(
      httpClient: httpClient,
      realtimeTransport: _realtime,
    );
    final annRepo = _MockAnnouncementRepository(
      httpClient: httpClient,
      groups: _groups,
      realtimeTransport: _realtime,
    );
    final reminderRepo = ReminderRepository(
      localDb: ReminderLocalDb(),
      notificationGateway: FlutterLocalNotificationGateway(),
      groupAccessProvider: groupProvider,
      itinerarySourceProvider: itineraryProvider,
    );

    _chatController = GroupChatController(
      groupId: 12,
      initialGroupName: 'Đoàn Đà Lạt 15/12',
      authProvider: _authProvider,
      chatRepository: chatRepo,
    );
    _announcementController = AnnouncementController(
      authProvider: _authProvider,
      repository: annRepo,
    );
    _reminderController = DepartureReminderController(
      authProvider: _authProvider,
      repository: reminderRepo,
    );
  }

  @override
  void dispose() {
    _chatController.dispose();
    _announcementController.dispose();
    _reminderController.dispose();
    _realtime.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CMP177 - Phân hệ Thiên (Mock)',
      theme: ThienTheme.buildTheme(),
      home: ThienHubScreen(
        chatController: _chatController,
        announcementController: _announcementController,
        reminderController: _reminderController,
        availableGroups: _groups,
        isDevMockMode: true,
      ),
    );
  }
}

class _MockRealtimeTransport implements ChatRealtimeTransport {
  final _states = StreamController<WsConnectionState>.broadcast();
  final _events = StreamController<WsIncomingEvent>.broadcast();
  WsConnectionState _current = WsConnectionState.disconnected;
  int _serverIdSeq = 2;

  @override
  Stream<WsConnectionState> get connectionStates => _states.stream;

  @override
  Stream<WsIncomingEvent> get events => _events.stream;

  @override
  WsConnectionState get currentState => _current;

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {
    _current = WsConnectionState.connected;
    _states.add(_current);
  }

  @override
  Future<void> joinGroup(int groupId) async {}

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {
    _serverIdSeq++;
    _events.add(
      WsIncomingEvent(
        type: 'message_ack',
        payload: {
          'group_id': groupId,
          'message': {
            'id': _serverIdSeq,
            'group_id': groupId,
            'sender_id': 101,
            'sender_name': 'Nguyễn Minh Thiên (Mock)',
            'client_msg_id': clientMsgId,
            'content': content,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        },
      ),
    );
  }

  @override
  Future<void> disconnect() async {
    _current = WsConnectionState.disconnected;
    _states.add(_current);
  }

  Future<void> dispose() async {
    await _states.close();
    await _events.close();
  }
}

class _MockChatRepository extends ChatRepository {
  _MockChatRepository({
    required super.httpClient,
    required super.realtimeTransport,
  });

  @override
  Future<ChatMessagesPage> fetchMessages({
    required int groupId,
    int? beforeId,
    int? afterId,
    int limit = 30,
  }) async {
    if (beforeId != null || afterId != null) {
      return ChatMessagesPage(
        groupId: groupId,
        groupName: 'Đoàn Đà Lạt 15/12',
        items: const [],
        hasMore: false,
      );
    }
    return ChatMessagesPage(
      groupId: groupId,
      groupName: 'Đoàn Đà Lạt 15/12',
      hasMore: false,
      items: [
        ChatMessage(
          serverId: 1,
          groupId: groupId,
          senderId: 102,
          senderName: 'Trần Minh Tâm',
          clientMsgId: 'mock_init_1',
          content: 'Mọi người nhớ có mặt trước 15 phút nhé.',
          createdAtUtc: DateTime.now().toUtc().subtract(
            const Duration(minutes: 10),
          ),
          status: ChatDeliveryStatus.sent,
        ),
      ],
    );
  }
}

class _MockAnnouncementRepository extends AnnouncementRepository {
  _MockAnnouncementRepository({
    required super.httpClient,
    required this.groups,
    super.realtimeTransport,
  });

  final List<TourGroupSummary> groups;
  int _nextId = 2;

  final List<GroupAnnouncement> _items = [
    GroupAnnouncement(
      id: 1,
      groupId: 12,
      groupName: 'Đoàn Đà Lạt 15/12',
      authorId: 101,
      authorName: 'Nguyễn Minh Thiên (Mock)',
      title: 'Cập nhật điểm tập trung sáng mai',
      body: 'Xe đón tại sảnh chính lúc 06:30. Vui lòng mang theo giấy tờ tùy thân.',
      category: AnnouncementCategory.departure,
      createdAtUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
      isRead: false,
    ),
  ];

  bool _hasPostPermission(TourGroupSummary group) {
    return group.isActiveMember &&
        (group.memberRole == 'leader' ||
            group.memberRole == 'guide' ||
            group.memberRole == 'admin');
  }

  @override
  Future<AnnouncementListResult> fetchAnnouncements({
    int? groupId,
    int limit = 30,
    int offset = 0,
  }) async {
    final canPost = groups.any(
      (g) => (groupId == null || g.groupId == groupId) && _hasPostPermission(g),
    );
    return AnnouncementListResult(items: List.of(_items), canPost: canPost);
  }

  @override
  Future<DateTime?> markAsRead(int announcementId) async {
    final idx = _items.indexWhere((e) => e.id == announcementId);
    if (idx != -1) {
      final now = DateTime.now().toUtc();
      _items[idx] = _items[idx].copyWith(isRead: true, readAtUtc: now);
      return now;
    }
    return null;
  }

  @override
  Future<GroupAnnouncement> createAnnouncement({
    required int groupId,
    required String title,
    required String body,
    required AnnouncementCategory category,
    String? relatedItineraryId,
  }) async {
    final targetGroup = groups.where((g) => g.groupId == groupId).firstOrNull;
    if (targetGroup == null || !_hasPostPermission(targetGroup)) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.forbidden,
        code: 'FORBIDDEN_POST_ANNOUNCEMENT',
        message:
            'Tài khoản mô phỏng không có quyền đăng thông báo cho đoàn này.',
        statusCode: 403,
      );
    }

    final trimmedTitle = title.trim();
    final trimmedBody = body.trim();
    if (trimmedTitle.length < 3 || trimmedTitle.length > 150) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.validation,
        code: 'VALIDATION_ERROR',
        message: 'Tiêu đề thông báo phải từ 3 đến 150 ký tự.',
        statusCode: 422,
      );
    }
    if (trimmedBody.isEmpty || trimmedBody.length > 3000) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.validation,
        code: 'VALIDATION_ERROR',
        message: 'Nội dung thông báo phải từ 1 đến 3000 ký tự.',
        statusCode: 422,
      );
    }

    final created = GroupAnnouncement(
      id: _nextId++,
      groupId: targetGroup.groupId,
      groupName: targetGroup.groupName,
      authorId: 101,
      authorName: 'Nguyễn Minh Thiên (Mock)',
      title: trimmedTitle,
      body: trimmedBody,
      category: category,
      createdAtUtc: DateTime.now().toUtc(),
      isRead: false,
      relatedItineraryId: relatedItineraryId,
    );
    _items.insert(0, created);
    return created;
  }
}
