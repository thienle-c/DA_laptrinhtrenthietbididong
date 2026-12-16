import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../controllers/departure_reminder_controller.dart';
import '../models/departure_reminder.dart';
import '../theme/thien_theme.dart';
import '../widgets/thien_state_view.dart';

class DepartureRemindersScreen extends StatefulWidget {
  const DepartureRemindersScreen({
    super.key,
    required this.controller,
    this.highlightedItineraryItemId,
    this.groupId,
    this.onSendTestNotification,
    this.onScheduleShortTestReminder,
    this.onSendTestAnnouncementNotification,
    this.onTestChat,
  });

  final DepartureReminderController controller;
  final String? highlightedItineraryItemId;
  final int? groupId;
  final VoidCallback? onSendTestNotification;
  final VoidCallback? onScheduleShortTestReminder;
  final VoidCallback? onSendTestAnnouncementNotification;
  final VoidCallback? onTestChat;

  @override
  State<DepartureRemindersScreen> createState() =>
      _DepartureRemindersScreenState();
}

class _DepartureRemindersScreenState extends State<DepartureRemindersScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.initializeAndSync();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final syncLabel = ctrl.lastSyncedAtUtc == null
            ? 'Chưa đồng bộ lịch trình'
            : 'Đồng bộ lúc ${DateFormat('HH:mm dd/MM/yyyy').format(ctrl.lastSyncedAtUtc!.toLocal())}';

        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'Nhắc lịch khởi hành',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            actions: [
              if (widget.onSendTestNotification != null ||
                  widget.onScheduleShortTestReminder != null ||
                  widget.onSendTestAnnouncementNotification != null)
                PopupMenuButton<String>(
                  tooltip: 'Công cụ kiểm thử thông báo',
                  icon: const Icon(Icons.notifications_active_outlined),
                  onSelected: (value) {
                    if (value == 'immediate_reminder') {
                      widget.onSendTestNotification?.call();
                    } else if (value == 'scheduled_15s') {
                      widget.onScheduleShortTestReminder?.call();
                    } else if (value == 'immediate_announcement') {
                      widget.onSendTestAnnouncementNotification?.call();
                    } else if (value == 'chat') {
                      widget.onTestChat?.call();
                    }
                  },
                  itemBuilder: (context) => [
                    if (widget.onTestChat != null)
                      const PopupMenuItem(
                        value: 'chat',
                        child: Text('Thử thông báo chat'),
                      ),
                    if (widget.onSendTestNotification != null)
                      const PopupMenuItem(
                        value: 'immediate_reminder',
                        child: Text('Gửi thử thông báo nhắc lịch ngay'),
                      ),
                    if (widget.onScheduleShortTestReminder != null)
                      const PopupMenuItem(
                        value: 'scheduled_15s',
                        child: Text('Hẹn thử nhắc lịch sau 15 giây'),
                      ),
                    if (widget.onSendTestAnnouncementNotification != null)
                      const PopupMenuItem(
                        value: 'immediate_announcement',
                        child: Text('Gửi thử thông báo đoàn ngay'),
                      ),
                  ],
                ),
              IconButton(
                tooltip: 'Đồng bộ lại lịch trình',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: ctrl.loading ? null : () => ctrl.initializeAndSync(),
                icon: const Icon(Icons.sync),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                ThienConnectionBanner(
                  label: ctrl.fromOfflineCache
                      ? '$syncLabel (Đang xem bản lưu cục bộ — không thể biết lịch đã đổi/hủy trên máy chủ khi chưa có mạng).'
                      : '$syncLabel • Nhắc cục bộ trên thiết bị hoạt động cả khi ngoại tuyến đối với lịch đã đồng bộ.',
                  color: ctrl.fromOfflineCache
                      ? ThienTheme.resolve(context, ThienTheme.warning)
                      : ThienTheme.resolve(context, ThienTheme.primary),
                ),
                if (ctrl.permissionDenied)
                  ThienConnectionBanner(
                    label: 'Thiết bị chưa cấp quyền thông báo. Bạn có thể cấp quyền trong Cài đặt ứng dụng nếu muốn nhận chuông nhắc.',
                    color: ThienTheme.resolve(context, ThienTheme.danger),
                  ),
                if (ctrl.statusMessage != null && !ctrl.permissionDenied)
                  ThienConnectionBanner(
                    label: ctrl.statusMessage!,
                    color: ThienTheme.resolve(
                      context,
                      ThienTheme.textSecondary,
                    ),
                  ),
                Expanded(
                  child: ThienResponsiveContainer(child: _buildBody(ctrl)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(DepartureReminderController ctrl) {
    if (!ctrl.hasSession) {
      return const ThienStateView(
        icon: Icons.person_off_outlined,
        title: 'Chưa đăng nhập',
        description: 'Vui lòng đăng nhập để đồng bộ lịch trình đoàn và cài đặt nhắc khởi hành.',
      );
    }

    final records = ctrl.records
        .where(
          (record) =>
              widget.groupId == null || record.groupId == widget.groupId,
        )
        .toList();
    final highlighted = records.indexWhere(
      (record) => record.itineraryItemId == widget.highlightedItineraryItemId,
    );
    if (highlighted > 0) records.insert(0, records.removeAt(highlighted));
    if (ctrl.loading && records.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (records.isEmpty) {
      return ThienStateView(
        icon: Icons.event_available_outlined,
        title: 'Chưa có lịch khởi hành',
        description: 'Khi lịch trình đoàn của bạn được cập nhật, các mốc khởi hành sẽ hiển thị ở đây.',
        actionLabel: 'Đồng bộ ngay',
        onAction: () => ctrl.initializeAndSync(),
      );
    }

    return RefreshIndicator(
      onRefresh: () => ctrl.initializeAndSync(),
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: records.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final record = records[index];
          return _ReminderCard(
            record: record,
            isHighlighted:
                widget.highlightedItineraryItemId == record.itineraryItemId,
            onToggle: (val) async {
              final msg = await ctrl.toggleReminder(record, val);
              if (msg != null && context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(msg)));
              }
            },
            onLeadChanged: (minutes) async {
              final msg = await ctrl.changeLeadMinutes(record, minutes);
              if (msg != null && context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(msg)));
              }
            },
          );
        },
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  const _ReminderCard({
    required this.record,
    required this.onToggle,
    required this.onLeadChanged,
    this.isHighlighted = false,
  });

  final DepartureReminderRecord record;
  final ValueChanged<bool> onToggle;
  final ValueChanged<int> onLeadChanged;
  final bool isHighlighted;

  @override
  Widget build(BuildContext context) {
    final nowUtc = DateTime.now().toUtc();
    final isPast = record.isPast(nowUtc);
    final localDeparture = record.departureAtUtc.toLocal();
    final departureStr = DateFormat('HH:mm dd/MM/yyyy').format(localDeparture);
    final triggerStr = DateFormat('HH:mm dd/MM')
        .format(record.triggerAtUtc.toLocal());

    final String statusText;
    final Color statusColor;
    if (record.isCancelled) {
      statusText = 'Lịch đã hủy — nhắc đã được tắt';
      statusColor = ThienTheme.resolve(context, ThienTheme.danger);
    } else if (isPast) {
      statusText = 'Đã qua giờ khởi hành';
      statusColor = ThienTheme.resolve(context, ThienTheme.textSecondary);
    } else if (record.enabled && record.lastScheduledAtUtc != null) {
      statusText = 'Đã đặt nhắc cục bộ lúc $triggerStr';
      statusColor = ThienTheme.resolve(context, ThienTheme.success);
    } else if (record.enabled) {
      statusText = 'Chưa đăng ký được với hệ thống thiết bị';
      statusColor = ThienTheme.resolve(context, ThienTheme.warning);
    } else {
      statusText = 'Đang tắt nhắc';
      statusColor = ThienTheme.resolve(context, ThienTheme.textSecondary);
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isHighlighted
            ? ThienTheme.resolve(context, ThienTheme.unreadTint)
            : ThienTheme.resolve(context, ThienTheme.card),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isHighlighted
              ? ThienTheme.resolve(context, ThienTheme.primary)
              : ThienTheme.resolve(context, ThienTheme.border),
          width: isHighlighted ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.groupName,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: ThienTheme.resolve(context, ThienTheme.primary),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      record.title,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: ThienTheme.resolve(
                          context,
                          ThienTheme.textPrimary,
                        ),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Semantics(
                label: 'Bật hoặc tắt nhắc cho ${record.title}',
                child: Switch(
                  value: record.enabled && !record.isCancelled && !isPast,
                  onChanged: (record.isCancelled || isPast) ? null : onToggle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Khởi hành: $departureStr',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: ThienTheme.resolve(context, ThienTheme.textPrimary),
            ),
          ),
          if (record.meetingPoint != null &&
              record.meetingPoint!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Điểm hẹn: ${record.meetingPoint}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: ThienTheme.resolve(context, ThienTheme.textSecondary),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Nhắc trước:',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: ThienTheme.resolve(context, ThienTheme.textSecondary),
                ),
              ),
              DropdownButton<int>(
                value:
                    DepartureReminderRecord.leadMinuteOptions.contains(
                      record.leadMinutes,
                    )
                    ? record.leadMinutes
                    : DepartureReminderRecord.defaultLeadMinutes,
                onChanged: (record.isCancelled || isPast)
                    ? null
                    : (val) {
                        if (val != null) onLeadChanged(val);
                      },
                items: DepartureReminderRecord.leadMinuteOptions
                    .map(
                      (m) => DropdownMenuItem(value: m, child: Text('$m phút')),
                    )
                    .toList(),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            statusText,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: statusColor, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
