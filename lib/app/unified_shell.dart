import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;

import 'package:material_ui/material_ui.dart';

import '../features/thien/contracts/thien_integrations.dart';
import '../features/thien/controllers/announcement_controller.dart';
import '../features/thien/controllers/departure_reminder_controller.dart';
import '../features/thien/controllers/group_chat_controller.dart';
import '../features/thien/models/auth_session.dart';
import '../features/thien/models/chat_message.dart';
import '../features/thien/models/group_announcement.dart';
import '../features/thien/models/notification_payload.dart';
import '../features/thien/repositories/announcement_repository.dart';
import '../features/thien/repositories/chat_repository.dart';
import '../features/thien/screens/announcements_screen.dart';
import '../features/thien/screens/departure_reminders_screen.dart';
import '../features/thien/screens/group_chat_screen.dart';
import '../features/thien/services/chat_websocket_client.dart';
import '../features/thien/services/local_notification_gateway.dart';
import '../features/thien/services/thien_api_exception.dart';
import '../features/thien/services/thien_http_client.dart';
import '../features/map/controllers/location_sharing_controller.dart';
import '../features/map/screens/personal_map_screen.dart';
import '../features/map/services/location_api_service.dart';
import '../features/map/services/pending_revoke_store.dart';
import '../features/map/services/personal_gps_service.dart';
import '../features/viet/repositories/itinerary_repository.dart';
import '../features/viet/screens/itinerary_screen.dart';
import '../ui_preview/widgets/preview_widgets.dart'
    show InfoCard, SectionHeading;

enum _ConversationView { chat, announcements, reminders }

class UnifiedShell extends StatefulWidget {
  const UnifiedShell({
    super.key,
    required this.session,
    required this.auth,
    required this.groups,
    required this.http,
    required this.itineraries,
    required this.reminders,
    required this.notifications,
    required this.onLogout,
    required this.onSessionExpired,
    required this.dark,
    required this.onDarkChanged,
    required this.pending,
    required this.routeSequence,
    required this.onRouteConsumed,
    this.locationSharingController,
  });

  final AuthSession session;
  final AuthSessionProvider auth;
  final List<TourGroupSummary> groups;
  final ThienHttpClient http;
  final ItineraryRepository itineraries;
  final DepartureReminderController reminders;
  final LocalNotificationGateway notifications;
  final Future<void> Function() onLogout;
  final Future<void> Function() onSessionExpired;
  final bool dark;
  final ValueChanged<bool> onDarkChanged;
  final NotificationRoutePayload? pending;
  final int routeSequence;
  final ValueChanged<int> onRouteConsumed;
  final LocationSharingController? locationSharingController;

  @override
  State<UnifiedShell> createState() => _UnifiedShellState();
}

class _UnifiedShellState extends State<UnifiedShell>
    with WidgetsBindingObserver {
  late List<TourGroupSummary> _groups;
  int? _groupId;
  int _tab = 0;
  _ConversationView _conversation = _ConversationView.chat;
  GroupAnnouncement? _targetAnnouncement;
  String? _highlightedItinerary;
  int? _routingSequence;
  int? _visibleMessage;
  bool _signingOut = false;
  late final LocationSharingController _locationSharing;
  HttpLocationApiService? _ownedLocationApi;
  SqlitePendingRevokeStore? _ownedRevokeStore;
  bool _ownsLocationSharing = false;
  bool _locationSharingInitialized = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _groups = widget.groups;
    _groupId = _groups.firstOrNull?.groupId;
    if (widget.locationSharingController != null) {
      _locationSharing = widget.locationSharingController!;
    } else {
      _ownedLocationApi = HttpLocationApiService(
        config: widget.http.config,
        authProvider: widget.auth,
      );
      _ownedRevokeStore = SqlitePendingRevokeStore();
      _locationSharing = LocationSharingController(
        authProvider: widget.auth,
        apiService: _ownedLocationApi!,
        gpsService: const GeolocatorPersonalGpsService(),
        pendingRevokeStore: _ownedRevokeStore,
        initialGroupId: _groupId,
        onSessionExpired: () => unawaited(widget.onSessionExpired()),
      );
      _ownsLocationSharing = true;
    }
    _scheduleRoute();
  }

  @override
  void didUpdateWidget(covariant UnifiedShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeSequence != widget.routeSequence) _scheduleRoute();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _locationSharing.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      _scheduleRoute();
      if (_locationSharingInitialized) {
        unawaited(_locationSharing.onAppResumed());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsLocationSharing) {
      _locationSharing.dispose();
    }
    _ownedLocationApi?.close();
    if (_ownedRevokeStore != null) {
      unawaited(_ownedRevokeStore!.close());
    }
    super.dispose();
  }

  void _scheduleRoute() {
    if (widget.pending == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_routeNotification());
    });
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _setGroup(int? id) {
    if (_groupId == id) return;
    _groupId = id;
    _targetAnnouncement = null;
    _highlightedItinerary = null;
    if (_locationSharingInitialized) {
      unawaited(_locationSharing.switchGroup(id));
    }
  }

  Future<void> _routeNotification() async {
    final route = widget.pending;
    final seq = widget.routeSequence;
    if (route == null || _routingSequence == seq || _signingOut) return;
    if (route.type == NotificationRouteType.chatMessage &&
        (route.recipientUserId == null || (route.messageId ?? 0) <= 0)) {
      widget.onRouteConsumed(seq);
      _showMessage('Thông báo chat thiếu người nhận hoặc mã tin nhắn.');
      return;
    }
    if (route.recipientUserId != null &&
        route.recipientUserId != widget.session.userId) {
      widget.onRouteConsumed(seq);
      _showMessage('Thông báo này thuộc tài khoản khác.');
      return;
    }
    _routingSequence = seq;
    bool isCurrent() => mounted && !_signingOut && widget.routeSequence == seq;
    try {
      final groups = await widget.itineraries.fetchMyActiveGroups();
      if (!isCurrent()) return;
      final allowed = groups.any((group) => group.groupId == route.groupId);
      if (!allowed) {
        setState(() {
          _groups = groups;
          if (!groups.any((group) => group.groupId == _groupId)) {
            _setGroup(groups.firstOrNull?.groupId);
          }
        });
        widget.onRouteConsumed(seq);
        _showMessage('Tài khoản hiện tại không có quyền truy cập đoàn này.');
        return;
      }
      ChatMessage? targetMessage;
      GroupAnnouncement? targetAnnouncement;
      if (route.type == NotificationRouteType.announcement) {
        final announcementId = route.announcementId;
        if (announcementId == null) {
          throw const FormatException('Invalid announcement ID');
        }
        targetAnnouncement = await AnnouncementRepository(
          httpClient: widget.http,
        ).fetchNotificationTarget(route.groupId, announcementId);
        if (targetAnnouncement == null) {
          throw const FormatException('Notification announcement mismatch');
        }
      }
      if (route.type == NotificationRouteType.chatMessage &&
          route.messageId != null) {
        final data = await widget.http.getJson(
          '/chat/messages.php',
          queryParameters: {
            'group_id': route.groupId.toString(),
            'message_id': route.messageId.toString(),
          },
        );
        final message = ChatMessage.fromJson(
          data['message'] as Map<String, dynamic>,
        );
        if (message.groupId != route.groupId ||
            message.serverId != route.messageId) {
          throw const FormatException('Notification message mismatch');
        }
        targetMessage = message;
      }
      if (route.type == NotificationRouteType.departureReminder) {
        final itemId = int.tryParse(route.itineraryItemId ?? '');
        if (itemId == null) throw const FormatException('Invalid itinerary ID');
        // Deliberately verify the target over REST before revealing its local record.
        await widget.http.getJson(
          '/itineraries/detail.php',
          queryParameters: {
            'group_id': route.groupId.toString(),
            'itinerary_item_id': itemId.toString(),
          },
        );
      }
      if (!isCurrent()) return;
      if (targetMessage != null && _visibleMessage == targetMessage.serverId) {
        widget.onRouteConsumed(seq);
        return;
      }
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        _groups = groups;
        _setGroup(route.groupId);
        _tab = 3;
        _conversation = switch (route.type) {
          NotificationRouteType.announcement => _ConversationView.announcements,
          NotificationRouteType.departureReminder =>
            _ConversationView.reminders,
          NotificationRouteType.chatMessage => _ConversationView.chat,
        };
        _targetAnnouncement = targetAnnouncement;
        _highlightedItinerary = route.itineraryItemId;
      });
      widget.onRouteConsumed(seq);
      if (mounted && targetMessage != null) {
        final message = targetMessage;
        _visibleMessage = message.serverId;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('${message.senderName} · #${message.serverId}'),
            content: SingleChildScrollView(child: Text(message.content)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Đóng'),
              ),
            ],
          ),
        );
        if (_visibleMessage == message.serverId) _visibleMessage = null;
      }
    } on ThienApiException catch (error) {
      if (!isCurrent()) return;
      if (error.kind != ThienApiErrorKind.network && !error.isAuthFailure) {
        widget.onRouteConsumed(seq);
      }
      _showMessage(error.message);
      if (error.isAuthFailure) unawaited(widget.onSessionExpired());
    } catch (_) {
      if (!isCurrent()) return;
      widget.onRouteConsumed(seq);
      _showMessage('Không tìm thấy nội dung thông báo.');
    } finally {
      if (_routingSequence == seq) _routingSequence = null;
    }
  }

  Future<void> _logout() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    await _locationSharing.revokeBeforeLogout();
    await widget.onLogout();
  }

  Future<void> _syncGroupsAndReminders() async {
    try {
      final groups = await widget.itineraries.fetchMyActiveGroups();
      if (!mounted || _signingOut) return;
      setState(() {
        _groups = groups;
        if (!groups.any((group) => group.groupId == _groupId)) {
          _setGroup(groups.firstOrNull?.groupId);
        }
      });
      await widget.reminders.initializeAndSync();
      _scheduleRoute();
    } on ThienApiException catch (error) {
      if (mounted && !_signingOut) _showMessage(error.message);
    }
  }

  Future<void> _testReminder(bool scheduled) async {
    final record = widget.reminders.records
        .where((item) => item.groupId == _groupId)
        .firstOrNull;
    if (record == null) {
      _showMessage('Hãy đồng bộ lịch trình trước khi thử thông báo.');
      return;
    }
    final payload = NotificationRoutePayload.departureReminder(
      groupId: record.groupId,
      itineraryItemId: record.itineraryItemId,
      recipientUserId: widget.session.userId,
    ).toJsonString();
    if (scheduled) {
      final start = DateTime.now().toUtc();
      final target = start.add(const Duration(seconds: 15));
      final result = await widget.notifications.scheduleDepartureReminder(
        notificationId: 99002,
        title: 'Nhắc lịch thử nghiệm (+15s)',
        body: record.title,
        scheduledAtUtc: target,
        payload: payload,
      );
      debugPrint(
        '[CMP177-NOTIF] scheduled_15s start=$start target=$target success=${result.success}',
      );
    } else {
      await widget.notifications.showImmediateNotification(
        notificationId: 99001,
        title: 'Kiểm thử bấm nhắc khởi hành',
        body: record.title,
        payload: payload,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = _groups.where((item) => item.groupId == _groupId).firstOrNull;
    final names = {for (final group in _groups) group.groupId: group.groupName};
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _tab != 0) setState(() => _tab = 0);
      },
      child: Scaffold(
        appBar: _tab == 3 ? null : AppBar(title: Text(_tabNames[_tab])),
        body: SafeArea(
          child: _signingOut
              ? const Center(child: CircularProgressIndicator())
              : IndexedStack(
                  index: _tab,
                  children: [
                    _page([
                      SectionHeading(
                        widget.session.fullName,
                        subtitle: 'Phiên kiểm thử tích hợp',
                      ),
                      InfoCard(
                        title: 'Lịch trình',
                        icon: Icons.route_outlined,
                        onTap: () => setState(() => _tab = 1),
                      ),
                      InfoCard(
                        title: 'Thông báo đoàn',
                        icon: Icons.notifications_outlined,
                        onTap: () => setState(() {
                          _conversation = _ConversationView.announcements;
                          _tab = 3;
                        }),
                      ),
                    ]),
                    ItineraryScreen(
                      repository: widget.itineraries,
                      groups: names,
                      groupId: _groupId,
                      onGroupSelected: (id) => setState(() => _setGroup(id)),
                      onOnlineRefresh: _syncGroupsAndReminders,
                    ),
                    _page([
                      for (final group in _groups)
                        InfoCard(
                          title: group.groupName,
                          subtitle: group.memberRole,
                          icon: Icons.groups_outlined,
                          onTap: () => setState(() {
                            _setGroup(group.groupId);
                            _tab = 1;
                          }),
                        ),
                      if (_groups.isEmpty)
                        const InfoCard(title: 'Chưa được xếp vào đoàn'),
                      const InfoCard(
                        title: 'Quản lý đoàn và điểm danh',
                        subtitle: 'Chờ tích hợp từ Thuận',
                      ),
                      InfoCard(
                        title: 'Bản đồ và chia sẻ vị trí',
                        subtitle: 'Bản đồ OpenStreetMap, GPS cá nhân và chia sẻ theo đoàn',
                        icon: Icons.map_outlined,
                        onTap: () {
                          if (!_locationSharingInitialized) {
                            _locationSharingInitialized = true;
                            unawaited(_locationSharing.initialize());
                          } else if (_locationSharing.groupId !=
                              group?.groupId) {
                            unawaited(
                              _locationSharing.switchGroup(group?.groupId),
                            );
                          }
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => PersonalMapScreen(
                                groupId: group?.groupId,
                                groupName: group?.groupName,
                                sharingController: _locationSharing,
                                apiConfig: widget.http.config,
                                authProvider: widget.auth,
                                onSessionExpired: () =>
                                    unawaited(widget.onSessionExpired()),
                              ),
                            ),
                          );
                        },
                      ),
                    ]),
                    if (group == null)
                      const Center(child: Text('Chưa được xếp vào đoàn'))
                    else
                      Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                            child: Column(
                              children: [
                                if (_groups.length > 1)
                                  DropdownButton<int>(
                                    value: group.groupId,
                                    isExpanded: true,
                                    items: [
                                      for (final item in _groups)
                                        DropdownMenuItem(
                                          value: item.groupId,
                                          child: Text(
                                            item.groupName,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                    ],
                                    onChanged: (id) =>
                                        setState(() => _setGroup(id)),
                                  ),
                                Wrap(
                                  spacing: 8,
                                  children: [
                                    for (final item in _ConversationView.values)
                                      ChoiceChip(
                                        label: Text(
                                          _conversationNames[item.index],
                                        ),
                                        selected: _conversation == item,
                                        onSelected: (_) => setState(
                                          () => _conversation = item,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: _GroupCommunication(
                              key: ValueKey(group.groupId),
                              group: group,
                              auth: widget.auth,
                              http: widget.http,
                              view: _conversation,
                              reminders: widget.reminders,
                              targetAnnouncement: _targetAnnouncement,
                              highlightedItinerary: _highlightedItinerary,
                              onAnnouncementHandled: () =>
                                  setState(() => _targetAnnouncement = null),
                              onSessionExpired: widget.onSessionExpired,
                              onSectionSelected: (view) =>
                                  setState(() => _conversation = view),
                              onTestReminder: _testReminder,
                              notifications: widget.notifications,
                              userId: widget.session.userId,
                            ),
                          ),
                        ],
                      ),
                    _page([
                      SectionHeading(
                        widget.session.fullName,
                        subtitle: 'Tài khoản kiểm thử',
                      ),
                      SwitchListTile(
                        title: const Text('Giao diện tối'),
                        value: widget.dark,
                        onChanged: widget.onDarkChanged,
                      ),
                      const InfoCard(
                        title: 'Tài khoản và đặt tour',
                        subtitle: 'Chờ tích hợp từ Tâm',
                      ),
                      OutlinedButton(
                        onPressed: _logout,
                        child: const Text('Đổi tài khoản'),
                      ),
                    ]),
                  ],
                ),
        ),
        bottomNavigationBar: _signingOut
            ? null
            : NavigationBar(
                selectedIndex: _tab,
                onDestinationSelected: (index) => setState(() => _tab = index),
                destinations: [
                  for (final (index, icon) in _tabIcons.indexed)
                    NavigationDestination(
                      icon: Icon(icon),
                      label: _tabNames[index],
                    ),
                ],
              ),
      ),
    );
  }

  static const _tabNames = [
    'Trang chủ',
    'Lịch trình',
    'Đoàn của tôi',
    'Tin nhắn',
    'Tài khoản',
  ];
  static const _tabIcons = [
    Icons.home_outlined,
    Icons.calendar_month_outlined,
    Icons.groups_outlined,
    Icons.chat_bubble_outline,
    Icons.person_outline,
  ];
  static const _conversationNames = ['Chat đoàn', 'Thông báo', 'Nhắc lịch'];

  Widget _page(List<Widget> children) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: ListView(padding: const EdgeInsets.all(16), children: children),
    ),
  );
}

class _GroupCommunication extends StatefulWidget {
  const _GroupCommunication({
    super.key,
    required this.group,
    required this.auth,
    required this.http,
    required this.view,
    required this.reminders,
    required this.targetAnnouncement,
    required this.highlightedItinerary,
    required this.onAnnouncementHandled,
    required this.onSessionExpired,
    required this.onSectionSelected,
    required this.onTestReminder,
    required this.notifications,
    required this.userId,
  });

  final TourGroupSummary group;
  final AuthSessionProvider auth;
  final ThienHttpClient http;
  final _ConversationView view;
  final DepartureReminderController reminders;
  final GroupAnnouncement? targetAnnouncement;
  final String? highlightedItinerary;
  final VoidCallback onAnnouncementHandled;
  final VoidCallback onSessionExpired;
  final ValueChanged<_ConversationView> onSectionSelected;
  final ValueChanged<bool> onTestReminder;
  final LocalNotificationGateway notifications;
  final int userId;

  @override
  State<_GroupCommunication> createState() => _GroupCommunicationState();
}

class _GroupCommunicationState extends State<_GroupCommunication> {
  late final _socket = ChatWebSocketClient(wsUrl: widget.http.config.wsUrl);
  late final _chat = GroupChatController(
    groupId: widget.group.groupId,
    initialGroupName: widget.group.groupName,
    authProvider: widget.auth,
    chatRepository: ChatRepository(
      httpClient: widget.http,
      realtimeTransport: _socket,
    ),
  );
  late final _announcements = AnnouncementController(
    authProvider: widget.auth,
    filterGroupId: widget.group.groupId,
    repository: AnnouncementRepository(
      httpClient: widget.http,
      realtimeTransport: _socket,
    ),
  );

  @override
  void dispose() {
    _chat.dispose();
    _announcements.dispose();
    unawaited(_socket.dispose());
    super.dispose();
  }

  Future<void> _testChat() async {
    var input = '';
    final target = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Thử thông báo chat'),
        scrollable: true,
        content: TextField(
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Đoàn / Tin nhắn / Người nhận',
            hintText: '${widget.group.groupId} 123 ${widget.userId}',
          ),
          onChanged: (value) => input = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, input),
            child: const Text('Tạo thông báo QA'),
          ),
        ],
      ),
    );
    if (!mounted || target == null) return;
    final ids = target.trim().split(RegExp(r'\s+')).map(int.tryParse).toList();
    if (ids.length != 3 || ids.any((id) => id == null || id <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nhập ba mã số dương cách nhau bằng dấu cách.'),
        ),
      );
      return;
    }
    await widget.notifications.showImmediateNotification(
      notificationId: 99004,
      title: 'Chat QA #${ids[1]}',
      body: 'Mở tin nhắn đoàn',
      payload: NotificationRoutePayload.chatMessage(
        groupId: ids[0]!,
        messageId: ids[1],
        recipientUserId: ids[2],
      ).toJsonString(),
    );
  }

  Future<void> _testAnnouncement() async {
    final item = _announcements.items.firstOrNull;
    if (item == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Đoàn chưa có thông báo.')));
      return;
    }
    await widget.notifications.showImmediateNotification(
      notificationId: 99003,
      title: 'Thông báo đoàn: ${item.title}',
      body: item.body,
      payload: NotificationRoutePayload.announcement(
        groupId: item.groupId,
        announcementId: item.id,
        recipientUserId: widget.userId,
      ).toJsonString(),
    );
  }

  @override
  Widget build(BuildContext context) => IndexedStack(
    index: widget.view.index,
    children: [
      GroupChatScreen(
        controller: _chat,
        onSessionExpired: widget.onSessionExpired,
      ),
      AnnouncementsScreen(
        controller: _announcements,
        availableGroups: [widget.group],
        onSessionExpired: widget.onSessionExpired,
        onNavigateToGroupChat: (_, _) =>
            widget.onSectionSelected(_ConversationView.chat),
        onNavigateToReminders: () =>
            widget.onSectionSelected(_ConversationView.reminders),
        pendingOpenAnnouncementId: widget.targetAnnouncement?.id,
        onPendingAnnouncementHandled: widget.onAnnouncementHandled,
        verifiedPendingAnnouncement: widget.targetAnnouncement,
      ),
      DepartureRemindersScreen(
        controller: widget.reminders,
        groupId: widget.group.groupId,
        highlightedItineraryItemId: widget.highlightedItinerary,
        onSendTestNotification: () => widget.onTestReminder(false),
        onScheduleShortTestReminder: () => widget.onTestReminder(true),
        onSendTestAnnouncementNotification: _testAnnouncement,
        onTestChat: kDebugMode ? _testChat : null,
      ),
    ],
  );
}
