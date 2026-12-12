import 'package:material_ui/material_ui.dart';

import '../controllers/announcement_controller.dart';
import '../controllers/departure_reminder_controller.dart';
import '../controllers/group_chat_controller.dart';
import '../models/auth_session.dart';
import '../models/notification_payload.dart';
import '../theme/thien_theme.dart';
import 'announcements_screen.dart';
import 'departure_reminders_screen.dart';
import 'group_chat_screen.dart';

/// Màn hình gom 3 chức năng của thành viên Thiên để dễ ghép vào điều hướng chung
/// hoặc chạy thử độc lập.
class ThienHubScreen extends StatefulWidget {
  const ThienHubScreen({
    super.key,
    required this.chatController,
    required this.announcementController,
    required this.reminderController,
    required this.availableGroups,
    this.isDevMockMode = false,
    this.isIntegrationTestMode = false,
    this.currentUserLabel,
    this.currentUserId,
    this.onLogoutOrSwitchAccount,
    this.onSendTestReminderNotification,
    this.onScheduleShortTestReminder,
    this.onSendTestAnnouncementNotification,
    this.pendingNotificationRoute,
    this.pendingRouteSeq = 0,
    this.onPendingRouteConsumed,
  });

  final GroupChatController chatController;
  final AnnouncementController announcementController;
  final DepartureReminderController reminderController;
  final List<TourGroupSummary> availableGroups;
  final bool isDevMockMode;
  final bool isIntegrationTestMode;
  final String? currentUserLabel;
  final int? currentUserId;
  final VoidCallback? onLogoutOrSwitchAccount;
  final VoidCallback? onSendTestReminderNotification;
  final VoidCallback? onScheduleShortTestReminder;
  final VoidCallback? onSendTestAnnouncementNotification;
  final NotificationRoutePayload? pendingNotificationRoute;
  final int pendingRouteSeq;
  final VoidCallback? onPendingRouteConsumed;

  @override
  State<ThienHubScreen> createState() => _ThienHubScreenState();
}

class _ThienHubScreenState extends State<ThienHubScreen> {
  int _tabIndex = 0;
  int? _pendingAnnouncementId;
  String? _highlightedItineraryItemId;

  @override
  void initState() {
    super.initState();
    _applyPendingRoute(widget.pendingNotificationRoute);
  }

  @override
  void didUpdateWidget(covariant ThienHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final routeChanged =
        widget.pendingNotificationRoute != null &&
        (widget.pendingNotificationRoute !=
                oldWidget.pendingNotificationRoute ||
            widget.pendingRouteSeq != oldWidget.pendingRouteSeq);
    if (routeChanged) {
      _applyPendingRoute(widget.pendingNotificationRoute);
    }
  }

  void _applyPendingRoute(NotificationRoutePayload? route) {
    if (route == null) return;
    final routeSeq = widget.pendingRouteSeq;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || routeSeq != widget.pendingRouteSeq) return;
      widget.onPendingRouteConsumed?.call();

      final wrongRecipient =
          route.recipientUserId != null &&
          route.recipientUserId != widget.currentUserId;
      if (wrongRecipient ||
          !widget.availableGroups.any(
            (g) => g.isActiveMember && g.groupId == route.groupId,
          )) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              wrongRecipient
                  ? 'Thông báo này thuộc tài khoản khác trên thiết bị.'
                  : 'Tài khoản hiện tại không còn quyền truy cập đoàn của thông báo này.',
            ),
          ),
        );
        return;
      }

      switch (route.type) {
        case NotificationRouteType.announcement:
          // Tải lại từ máy chủ trước khi mở chi tiết để đảm bảo dữ liệu thật mới nhất
          await widget.announcementController.refresh();
          if (!mounted || routeSeq != widget.pendingRouteSeq) return;
          setState(() {
            _tabIndex = 1;
            _pendingAnnouncementId = route.announcementId;
          });
          break;
        case NotificationRouteType.departureReminder:
          setState(() {
            _tabIndex = 2;
            _highlightedItineraryItemId = route.itineraryItemId;
          });
          break;
        case NotificationRouteType.chatMessage:
          setState(() => _tabIndex = 0);
          widget.chatController.syncMissedMessages();
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      GroupChatScreen(
        controller: widget.chatController,
        onSessionExpired: widget.onLogoutOrSwitchAccount,
      ),
      AnnouncementsScreen(
        controller: widget.announcementController,
        availableGroups: widget.availableGroups,
        isDevMockMode: widget.isDevMockMode,
        pendingOpenAnnouncementId: _pendingAnnouncementId,
        onPendingAnnouncementHandled: () {
          if (_pendingAnnouncementId != null && mounted) {
            setState(() => _pendingAnnouncementId = null);
          }
        },
        onSessionExpired: widget.onLogoutOrSwitchAccount,
        onNavigateToGroupChat: (_, _) => setState(() => _tabIndex = 0),
        onNavigateToReminders: () => setState(() => _tabIndex = 2),
      ),
      DepartureRemindersScreen(
        controller: widget.reminderController,
        highlightedItineraryItemId: _highlightedItineraryItemId,
        onSendTestNotification: widget.onSendTestReminderNotification,
        onScheduleShortTestReminder: widget.onScheduleShortTestReminder,
        onSendTestAnnouncementNotification:
            widget.onSendTestAnnouncementNotification,
      ),
    ];

    return ListenableBuilder(
      listenable: widget.announcementController,
      builder: (context, _) {
        final unreadCount = widget.announcementController.unreadCount;
        final incomingBanner =
            widget.announcementController.latestIncomingBanner;

        return Scaffold(
          body: Column(
            children: [
              if (widget.isDevMockMode)
                _TopModeBar(
                  color: ThienTheme.warning.withValues(alpha: 0.14),
                  icon: Icons.science_outlined,
                  iconColor: ThienTheme.warning,
                  text: 'Chế độ thử nghiệm cục bộ (Mock) — chưa nối backend thật.',
                )
              else if (widget.isIntegrationTestMode)
                _TopModeBar(
                  color: ThienTheme.primary.withValues(alpha: 0.1),
                  icon: Icons.verified_user_outlined,
                  iconColor: ThienTheme.primary,
                  text: widget.currentUserLabel != null
                      ? 'Chế độ tích hợp kiểm thử • ${widget.currentUserLabel}'
                      : 'Chế độ tích hợp kiểm thử (MySQL/PHP thật)',
                  trailingAction: widget.onLogoutOrSwitchAccount == null
                      ? null
                      : TextButton(
                          onPressed: widget.onLogoutOrSwitchAccount,
                          child: const Text('Đổi tài khoản'),
                        ),
                ),
              if (incomingBanner != null && _tabIndex != 1)
                Material(
                  color: ThienTheme.unreadTint,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.campaign_outlined,
                          size: 18,
                          color: ThienTheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Thông báo mới: ${incomingBanner.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: ThienTheme.textPrimary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            widget.announcementController
                                .dismissIncomingBanner();
                            setState(() {
                              _tabIndex = 1;
                              _pendingAnnouncementId = incomingBanner.id;
                            });
                          },
                          child: const Text('Xem'),
                        ),
                        IconButton(
                          tooltip: 'Đóng thông báo',
                          onPressed: () => widget.announcementController
                              .dismissIncomingBanner(),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: IndexedStack(index: _tabIndex, children: pages),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.chat_bubble_outline),
                selectedIcon: Icon(Icons.chat_bubble),
                label: 'Chat đoàn',
              ),
              NavigationDestination(
                icon: Badge.count(
                  count: unreadCount,
                  isLabelVisible: unreadCount > 0,
                  child: const Icon(Icons.notifications_none),
                ),
                selectedIcon: Badge.count(
                  count: unreadCount,
                  isLabelVisible: unreadCount > 0,
                  child: const Icon(Icons.notifications),
                ),
                label: 'Thông báo',
              ),
              const NavigationDestination(
                icon: Icon(Icons.alarm_outlined),
                selectedIcon: Icon(Icons.alarm),
                label: 'Nhắc lịch',
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TopModeBar extends StatelessWidget {
  const _TopModeBar({
    required this.color,
    required this.icon,
    required this.iconColor,
    required this.text,
    this.trailingAction,
  });

  final Color color;
  final IconData icon;
  final Color iconColor;
  final String text;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              Icon(icon, size: 16, color: iconColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: ThienTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ?trailingAction,
            ],
          ),
        ),
      ),
    );
  }
}
