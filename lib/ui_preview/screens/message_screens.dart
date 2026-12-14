import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';

class ConversationsScreen extends StatelessWidget {
  const ConversationsScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Tin nhắn',
    actions: [
      IconButton(
        tooltip: 'Thông báo',
        onPressed: () => openPreview(context, NoticesScreen(store: store)),
        icon: const Icon(Icons.notifications_outlined),
      ),
      IconButton(
        tooltip: 'Nhắc lịch',
        onPressed: () => openPreview(context, RemindersScreen(store: store)),
        icon: const Icon(Icons.alarm),
      ),
    ],
    children: [
      const SectionHeading('Giữ kết nối trên mọi hành trình'),
      if (store.groups.isEmpty)
        const InfoCard(
          title: 'Chưa có cuộc trò chuyện',
          subtitle: 'Bạn cần tham gia đoàn để xem trò chuyện của đoàn.',
        ),
      for (final group in store.groups)
        InfoCard(
          title: group.name,
          subtitle: store.messages(group.id).isEmpty
              ? 'Bắt đầu cuộc trò chuyện'
              : store.messages(group.id).last.text,
          icon: Icons.forum_outlined,
          onTap: () =>
              openPreview(context, GroupChatScreen(store: store, group: group)),
        ),
    ],
  );
}

class GroupChatScreen extends StatefulWidget {
  const GroupChatScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final _composer = TextEditingController();
  final _scroll = ScrollController();
  bool _disconnected = false;
  bool _failNext = false;
  @override
  void dispose() {
    _composer.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _deliver(PreviewMessage message) async {
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    widget.store.update(
      () => message.status = _disconnected || _failNext
          ? Delivery.failed
          : Delivery.sent,
    );
  }

  void _send() {
    final text = _composer.text.trim();
    if (text.isEmpty) {
      previewSnack(context, 'Nhập nội dung tin nhắn mẫu.');
      return;
    }
    final now = TimeOfDay.now().format(context);
    final message = PreviewMessage('Bạn', text, true, now, Delivery.sending);
    widget.store.update(
      () => widget.store.messages(widget.group.id).add(message),
    );
    _composer.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
    _deliver(message);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text(widget.group.name)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: MockBanner(),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Mất kết nối WebSocket'),
                      selected: _disconnected,
                      onSelected: (v) => setState(() => _disconnected = v),
                    ),
                    FilterChip(
                      label: const Text('Gửi thất bại'),
                      selected: _failNext,
                      onSelected: (v) => setState(() => _failNext = v),
                    ),
                  ],
                ),
                if (_disconnected)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      'Đang ngoại tuyến · Tin nhắn mẫu sẽ thất bại.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      for (final message in widget.store.messages(
                        widget.group.id,
                      ))
                        _bubble(context, message),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _composer,
                          minLines: 1,
                          maxLines: 4,
                          maxLength: 1000,
                          decoration: const InputDecoration(
                            hintText: 'Viết tin nhắn mẫu…',
                            counterText: '',
                          ),
                          textInputAction: TextInputAction.newline,
                        ),
                      ),
                      IconButton.filled(
                        tooltip: 'Gửi tin nhắn mẫu',
                        onPressed: _send,
                        icon: const Icon(Icons.send),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  Widget _bubble(BuildContext context, PreviewMessage message) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: message.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .86,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: message.mine
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!message.mine)
                Text(
                  message.sender,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              Text(message.text),
              const SizedBox(height: 8),
              Text(
                '${message.time} · ${switch (message.status) {
                  Delivery.sending => 'Đang gửi…',
                  Delivery.sent => 'Đã gửi · Mock',
                  Delivery.failed => 'Gửi thất bại',
                }}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              if (message.mine && message.status == Delivery.failed)
                TextButton.icon(
                  onPressed: () {
                    widget.store.update(
                      () => message.status = Delivery.sending,
                    );
                    _deliver(message);
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Gửi lại mẫu'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class NoticesScreen extends StatefulWidget {
  const NoticesScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  State<NoticesScreen> createState() => _NoticesScreenState();
}

class _NoticesScreenState extends State<NoticesScreen> {
  DemoView _mode = DemoView.content;
  bool _unreadOnly = false;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final items = widget.store.notices
          .where((n) => !_unreadOnly || !n.read)
          .toList();
      return PreviewPage(
        title: 'Thông báo',
        actions: [
          if (widget.store.isLeader)
            IconButton(
              tooltip: 'Tạo thông báo',
              onPressed: () =>
                  openPreview(context, NoticeEditorScreen(store: widget.store)),
              icon: const Icon(Icons.add),
            ),
        ],
        children: [
          FilterChip(
            label: const Text('Chỉ chưa đọc'),
            selected: _unreadOnly,
            onSelected: (v) => setState(() => _unreadOnly = v),
          ),
          const SizedBox(height: 16),
          DemoContent(
            mode: _mode,
            onChanged: (v) => setState(() => _mode = v),
            child: Column(
              children: [
                if (items.isEmpty)
                  const InfoCard(
                    title: 'Không có thông báo chưa đọc',
                    icon: Icons.mark_email_read_outlined,
                  ),
                for (final notice in items)
                  InfoCard(
                    title: notice.title,
                    subtitle:
                        '${notice.read ? 'Đã đọc' : 'Chưa đọc'} · ${notice.time}',
                    icon: notice.read
                        ? Icons.drafts_outlined
                        : Icons.mark_email_unread_outlined,
                    onTap: () {
                      widget.store.update(() => notice.read = true);
                      openPreview(context, NoticeDetailScreen(notice: notice));
                    },
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class NoticeDetailScreen extends StatelessWidget {
  const NoticeDetailScreen({super.key, required this.notice});
  final PreviewNotice notice;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chi tiết thông báo',
    children: [
      SectionHeading(notice.title, subtitle: notice.time),
      Text(notice.body),
      const SizedBox(height: 24),
      const StatusPill('Đã đọc · Mock'),
    ],
  );
}

class NoticeEditorScreen extends StatefulWidget {
  const NoticeEditorScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  State<NoticeEditorScreen> createState() => _NoticeEditorScreenState();
}

class _NoticeEditorScreenState extends State<NoticeEditorScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(), _body = TextEditingController();
  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Tạo thông báo mẫu',
    children: [
      const InfoCard(
        title: 'Dành cho vai trò trưởng đoàn mẫu',
        subtitle: 'Thông báo chỉ xuất hiện trong phiên xem trước, không gửi đến thiết bị khác.',
      ),
      Form(
        key: _form,
        child: Column(
          children: [
            PreviewField(label: 'Tiêu đề', controller: _title),
            PreviewField(label: 'Nội dung', controller: _body, lines: 5),
            PrimaryAction('Đăng thông báo mẫu', () {
              if (!_form.currentState!.validate()) return;
              widget.store.update(
                () => widget.store.notices.insert(
                  0,
                  PreviewNotice(
                    _title.text.trim(),
                    _body.text.trim(),
                    'Vừa xong · Mock',
                  ),
                ),
              );
              Navigator.pop(context);
              previewSnack(context, 'Đã thêm thông báo mẫu.');
            }, icon: Icons.campaign_outlined),
          ],
        ),
      ),
    ],
  );
}

class RemindersScreen extends StatelessWidget {
  const RemindersScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Nhắc khởi hành',
      actions: [
        IconButton(
          tooltip: 'Tạo nhắc lịch',
          onPressed: store.activities.isEmpty
              ? null
              : () => openPreview(context, ReminderEditorScreen(store: store)),
          icon: const Icon(Icons.add_alarm),
        ),
      ],
      children: [
        const InfoCard(
          title: 'Nhắc lịch mẫu',
          subtitle: 'Không đặt thông báo hệ thống và không lưu SQLite.',
          icon: Icons.notifications_paused_outlined,
        ),
        if (store.reminders.isEmpty)
          const InfoCard(title: 'Chưa có nhắc lịch mẫu'),
        for (final reminder in store.reminders)
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(reminder.title),
                  subtitle: Text(
                    '${reminder.time}\nNhắc trước ${reminder.minutes} phút',
                  ),
                  value: reminder.enabled,
                  onChanged: (v) => store.update(() => reminder.enabled = v),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => openPreview(
                      context,
                      ReminderEditorScreen(store: store, reminder: reminder),
                    ),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Chỉnh sửa'),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

class ReminderEditorScreen extends StatefulWidget {
  const ReminderEditorScreen({super.key, required this.store, this.reminder});
  final PreviewStore store;
  final PreviewReminder? reminder;
  @override
  State<ReminderEditorScreen> createState() => _ReminderEditorScreenState();
}

class _ReminderEditorScreenState extends State<ReminderEditorScreen> {
  late String _activityId =
      widget.reminder?.activityId ?? widget.store.activities.first.id;
  late int _minutes = widget.reminder?.minutes ?? 30;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: widget.reminder == null
        ? 'Tạo nhắc khởi hành'
        : 'Chỉnh sửa nhắc lịch',
    children: [
      DropdownButtonFormField<String>(
        initialValue: _activityId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Hoạt động khởi hành mẫu'),
        items: widget.store.activities
            .map(
              (a) => DropdownMenuItem(
                value: a.id,
                child: Text(a.name, overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
        onChanged: (v) => setState(() => _activityId = v!),
      ),
      const SizedBox(height: 16),
      DropdownButtonFormField<int>(
        initialValue: _minutes,
        decoration: const InputDecoration(labelText: 'Nhắc trước'),
        items: [15, 30, 45, 60, 120]
            .map((v) => DropdownMenuItem(value: v, child: Text('$v phút')))
            .toList(),
        onChanged: (v) => setState(() => _minutes = v!),
      ),
      PrimaryAction('Lưu nhắc lịch mẫu', () {
        final activity = widget.store.activities.firstWhere(
          (a) => a.id == _activityId,
        );
        final time = '${activity.time} · ${19 + activity.day}/12/2026';
        widget.store.update(() {
          final old = widget.reminder;
          if (old != null) widget.store.reminders.remove(old);
          widget.store.reminders.add(
            PreviewReminder(
              activity.id,
              activity.name,
              time,
              minutes: _minutes,
              enabled: old?.enabled ?? true,
            ),
          );
        });
        Navigator.pop(context);
        previewSnack(context, 'Đã lưu trạng thái nhắc lịch mẫu.');
      }, icon: Icons.check),
    ],
  );
}
