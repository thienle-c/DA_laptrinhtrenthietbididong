import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../controllers/announcement_controller.dart';
import '../models/auth_session.dart';
import '../models/group_announcement.dart';
import '../services/chat_websocket_client.dart';
import '../theme/thien_theme.dart';
import '../widgets/thien_state_view.dart';

class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({
    super.key,
    required this.controller,
    required this.availableGroups,
    this.onNavigateToGroupChat,
    this.onNavigateToReminders,
    this.onSessionExpired,
    this.isDevMockMode = false,
    this.pendingOpenAnnouncementId,
    this.onPendingAnnouncementHandled,
    this.verifiedPendingAnnouncement,
  });

  final AnnouncementController controller;
  final List<TourGroupSummary> availableGroups;
  final void Function(int groupId, String groupName)? onNavigateToGroupChat;
  final VoidCallback? onNavigateToReminders;
  final VoidCallback? onSessionExpired;
  final bool isDevMockMode;
  final int? pendingOpenAnnouncementId;
  final VoidCallback? onPendingAnnouncementHandled;
  final GroupAnnouncement? verifiedPendingAnnouncement;

  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen> {
  int? _lastOpenedPendingId;
  bool _detailOpen = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_tryOpenPendingAnnouncement);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.initialize();
        _tryOpenPendingAnnouncement();
      }
    });
  }

  @override
  void didUpdateWidget(covariant AnnouncementsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_tryOpenPendingAnnouncement);
      widget.controller.addListener(_tryOpenPendingAnnouncement);
      _lastOpenedPendingId = null;
      widget.controller.initialize();
    } else if (widget.pendingOpenAnnouncementId != null &&
        widget.pendingOpenAnnouncementId !=
            oldWidget.pendingOpenAnnouncementId) {
      _lastOpenedPendingId = null;
      _tryOpenPendingAnnouncement();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_tryOpenPendingAnnouncement);
    super.dispose();
  }

  void _tryOpenPendingAnnouncement() {
    final targetId = widget.pendingOpenAnnouncementId;
    if (targetId == null || _detailOpen || _lastOpenedPendingId == targetId) {
      return;
    }
    if (widget.verifiedPendingAnnouncement == null &&
        widget.controller.state != AnnouncementScreenState.ready) {
      return;
    }
    final target =
        widget.verifiedPendingAnnouncement ??
        widget.controller.items.where((a) => a.id == targetId).firstOrNull;
    final controller = widget.controller;
    _lastOpenedPendingId = targetId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          controller != widget.controller ||
          widget.pendingOpenAnnouncementId != targetId) {
        return;
      }
      widget.onPendingAnnouncementHandled?.call();
      if (target != null) {
        _openDetail(target);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không tìm thấy thông báo hoặc bạn không còn quyền truy cập đoàn này.',
            ),
          ),
        );
      }
    });
  }

  Future<void> _openDetail(GroupAnnouncement item) async {
    if (_detailOpen) return;
    _detailOpen = true;
    widget.controller.setCurrentlyViewingAnnouncement(item.id);
    var markedOnDisplay = false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) {
          if (!markedOnDisplay) {
            markedOnDisplay = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                widget.controller.markAsRead(item.id);
              }
            });
          }
          final localTime = DateFormat('HH:mm dd/MM/yyyy')
              .format(item.createdAtUtc.toLocal());
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${item.groupName} • ${item.category.labelVi}',
                      style: Theme.of(ctx).textTheme.labelMedium?.copyWith(
                        color: ThienTheme.resolve(context, ThienTheme.primary),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.title,
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        color: ThienTheme.resolve(
                          context,
                          ThienTheme.textPrimary,
                        ),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Đăng bởi ${item.authorName} lúc $localTime',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                        color: ThienTheme.resolve(
                          context,
                          ThienTheme.textSecondary,
                        ),
                      ),
                    ),
                    const Divider(height: 20),
                    Text(
                      item.body,
                      style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                        color: ThienTheme.resolve(
                          context,
                          ThienTheme.textPrimary,
                        ),
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (widget.onNavigateToGroupChat != null)
                          SizedBox(
                            height: 48,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                widget.onNavigateToGroupChat!(
                                  item.groupId,
                                  item.groupName,
                                );
                              },
                              icon: const Icon(Icons.chat_outlined, size: 18),
                              label: const Text('Mở chat đoàn'),
                            ),
                          ),
                        if (widget.onNavigateToReminders != null &&
                            (item.category ==
                                    AnnouncementCategory.scheduleChange ||
                                item.category ==
                                    AnnouncementCategory.departure))
                          SizedBox(
                            height: 48,
                            child: FilledButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                widget.onNavigateToReminders!();
                              },
                              icon: const Icon(Icons.alarm, size: 18),
                              label: const Text('Xem nhắc khởi hành'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } finally {
      _detailOpen = false;
      if (mounted) {
        widget.controller.setCurrentlyViewingAnnouncement(null);
        _tryOpenPendingAnnouncement();
      }
    }
  }

  List<TourGroupSummary> get _postableGroups => widget.availableGroups
      .where(
        (g) =>
            g.isActiveMember &&
            (g.memberRole == 'leader' ||
                g.memberRole == 'guide' ||
                g.memberRole == 'admin'),
      )
      .toList();

  Future<void> _openCreateDialog() async {
    final postableGroups = _postableGroups;
    if (postableGroups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bạn không thuộc đoàn nào có quyền đăng thông báo.'),
        ),
      );
      return;
    }

    final created = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _CreateAnnouncementDialog(
        controller: widget.controller,
        postableGroups: postableGroups,
        isDevMockMode: widget.isDevMockMode,
      ),
    );

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isDevMockMode
                ? 'Đã tạo thông báo demo (chỉ lưu tạm, không gửi lên máy chủ thật).'
                : 'Đã đăng thông báo cho đoàn.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        return Scaffold(
          appBar: AppBar(
            title: Text(
              ctrl.unreadCount > 0
                  ? 'Thông báo đoàn (${ctrl.unreadCount} chưa đọc)'
                  : 'Thông báo đoàn',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            ),
            actions: [
              IconButton(
                tooltip: 'Tải lại thông báo',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => ctrl.refresh(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          floatingActionButton:
              ctrl.canPost &&
                  _postableGroups.isNotEmpty &&
                  ctrl.state == AnnouncementScreenState.ready
              ? FloatingActionButton.extended(
                  onPressed: _openCreateDialog,
                  backgroundColor: ThienTheme.resolve(
                    context,
                    ThienTheme.primary,
                  ),
                  foregroundColor: Colors.white,
                  icon: const Icon(Icons.campaign_outlined),
                  label: const Text('Đăng thông báo'),
                )
              : null,
          body: SafeArea(
            child: Column(
              children: [
                if (ctrl.wsState != WsConnectionState.connected)
                  ThienConnectionBanner(
                    label: 'Thông báo mới chỉ đẩy tức thời khi đang mở ứng dụng và có WebSocket. Mở lại app hoặc kéo xuống để tải cập nhật mới nhất.',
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

  Widget _buildBody(AnnouncementController ctrl) {
    switch (ctrl.state) {
      case AnnouncementScreenState.initial:
      case AnnouncementScreenState.loading:
        return const Center(child: CircularProgressIndicator());

      case AnnouncementScreenState.unauthorized:
        return ThienStateView(
          icon: Icons.lock_clock_outlined,
          title: 'Phiên đăng nhập hết hạn',
          description:
              ctrl.errorMessage ??
              'Vui lòng đăng nhập lại để xem thông báo của đoàn.',
          actionLabel: widget.onSessionExpired != null
              ? 'Đăng nhập lại'
              : 'Thử lại',
          onAction: widget.onSessionExpired ?? () => ctrl.refresh(),
          isError: true,
        );

      case AnnouncementScreenState.forbidden:
        return ThienStateView(
          icon: Icons.block_outlined,
          title: 'Không có quyền xem thông báo',
          description:
              ctrl.errorMessage ??
              'Bạn không thuộc đoàn này nên không thể xem thông báo.',
          actionLabel: 'Tải lại',
          onAction: () => ctrl.refresh(),
          isError: true,
        );

      case AnnouncementScreenState.error:
        return ThienStateView(
          icon: Icons.wifi_off_outlined,
          title: 'Không tải được thông báo',
          description: ctrl.errorMessage ?? 'Vui lòng thử lại sau.',
          actionLabel: 'Thử lại',
          onAction: () => ctrl.refresh(),
          isError: true,
        );

      case AnnouncementScreenState.ready:
        if (ctrl.items.isEmpty) {
          return const ThienStateView(
            icon: Icons.notifications_none,
            title: 'Chưa có thông báo nào',
            description: 'Thông báo cập nhật từ trưởng đoàn hoặc hướng dẫn viên sẽ hiển thị tại đây.',
          );
        }

        return RefreshIndicator(
          onRefresh: () => ctrl.refresh(),
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: ctrl.items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = ctrl.items[index];
              final timeStr = DateFormat('HH:mm dd/MM')
                  .format(item.createdAtUtc.toLocal());

              return InkWell(
                onTap: () => _openDetail(item),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: item.isRead
                        ? ThienTheme.resolve(context, ThienTheme.card)
                        : ThienTheme.resolve(context, ThienTheme.unreadTint),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: item.isRead
                          ? ThienTheme.resolve(context, ThienTheme.border)
                          : ThienTheme.resolve(
                              context,
                              ThienTheme.primary,
                            ).withValues(alpha: 0.45),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${item.groupName} • ${item.category.labelVi}',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: ThienTheme.resolve(
                                      context,
                                      ThienTheme.primary,
                                    ),
                                    fontWeight: FontWeight.w600,
                                  ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: item.isRead
                                  ? ThienTheme.resolve(
                                      context,
                                      ThienTheme.border,
                                    ).withValues(alpha: 0.4)
                                  : ThienTheme.resolve(
                                      context,
                                      ThienTheme.primary,
                                    ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              item.isRead ? 'Đã đọc' : 'Chưa đọc',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: item.isRead
                                    ? ThienTheme.resolve(
                                        context,
                                        ThienTheme.textSecondary,
                                      )
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: ThienTheme.resolve(
                            context,
                            ThienTheme.textPrimary,
                          ),
                          fontWeight: item.isRead
                              ? FontWeight.w500
                              : FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: ThienTheme.resolve(
                            context,
                            ThienTheme.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${item.authorName} • $timeStr',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: ThienTheme.resolve(
                            context,
                            ThienTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
    }
  }
}

class _CreateAnnouncementDialog extends StatefulWidget {
  const _CreateAnnouncementDialog({
    required this.controller,
    required this.postableGroups,
    required this.isDevMockMode,
  });

  final AnnouncementController controller;
  final List<TourGroupSummary> postableGroups;
  final bool isDevMockMode;

  @override
  State<_CreateAnnouncementDialog> createState() =>
      _CreateAnnouncementDialogState();
}

class _CreateAnnouncementDialogState extends State<_CreateAnnouncementDialog> {
  late int _selectedGroupId;
  AnnouncementCategory _selectedCategory = AnnouncementCategory.general;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _bodyCtrl;
  late final FocusNode _titleFocusNode;
  late final FocusNode _bodyFocusNode;
  String? _formError;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _selectedGroupId = widget.postableGroups.first.groupId;
    _titleCtrl = TextEditingController();
    _bodyCtrl = TextEditingController();
    _titleFocusNode = FocusNode();
    _bodyFocusNode = FocusNode();
  }

  @override
  void dispose() {
    _titleFocusNode.dispose();
    _bodyFocusNode.dispose();
    _titleCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  void _closeDialog(bool result) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(result);
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _formError = null;
    });

    final err = await widget.controller.createAnnouncement(
      groupId: _selectedGroupId,
      title: _titleCtrl.text,
      body: _bodyCtrl.text,
      category: _selectedCategory,
    );

    if (!mounted) return;
    if (err == null) {
      _closeDialog(true);
    } else {
      setState(() {
        _isSubmitting = false;
        _formError = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSubmitting,
      child: AlertDialog(
        title: const Text('Đăng thông báo đoàn'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.isDevMockMode) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: ThienTheme.resolve(
                      context,
                      ThienTheme.warning,
                    ).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: ThienTheme.resolve(
                        context,
                        ThienTheme.warning,
                      ).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    'Chế độ demo (Mock): thông báo chỉ lưu tạm trên thiết bị, không gửi lên máy chủ thật.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: ThienTheme.resolve(
                        context,
                        ThienTheme.textPrimary,
                      ),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              DropdownButtonFormField<int>(
                initialValue: _selectedGroupId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Đoàn nhận thông báo',
                  border: OutlineInputBorder(),
                ),
                items: widget.postableGroups
                    .map(
                      (g) => DropdownMenuItem(
                        value: g.groupId,
                        child: Text(
                          g.groupName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _isSubmitting
                    ? null
                    : (v) {
                        if (v != null) {
                          setState(() => _selectedGroupId = v);
                        }
                      },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AnnouncementCategory>(
                initialValue: _selectedCategory,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Phân loại',
                  border: OutlineInputBorder(),
                ),
                items: AnnouncementCategory.values
                    .map(
                      (c) => DropdownMenuItem(value: c, child: Text(c.labelVi)),
                    )
                    .toList(),
                onChanged: _isSubmitting
                    ? null
                    : (v) {
                        if (v != null) {
                          setState(() => _selectedCategory = v);
                        }
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _titleCtrl,
                focusNode: _titleFocusNode,
                enabled: !_isSubmitting,
                maxLength: 150,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _bodyFocusNode.requestFocus(),
                decoration: const InputDecoration(
                  labelText: 'Tiêu đề',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _bodyCtrl,
                focusNode: _bodyFocusNode,
                enabled: !_isSubmitting,
                minLines: 3,
                maxLines: 5,
                maxLength: 3000,
                decoration: const InputDecoration(
                  labelText: 'Nội dung chi tiết',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_formError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _formError!,
                  style: TextStyle(
                    color: ThienTheme.resolve(context, ThienTheme.danger),
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _isSubmitting ? null : () => _closeDialog(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: _isSubmitting ? null : _submit,
            child: _isSubmitting
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('Đang gửi...'),
                    ],
                  )
                : const Text('Đăng thông báo'),
          ),
        ],
      ),
    );
  }
}
