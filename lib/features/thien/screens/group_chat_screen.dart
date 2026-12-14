import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../controllers/group_chat_controller.dart';
import '../models/chat_message.dart';
import '../services/chat_websocket_client.dart';
import '../theme/thien_theme.dart';
import '../widgets/thien_state_view.dart';

class GroupChatScreen extends StatefulWidget {
  const GroupChatScreen({
    super.key,
    required this.controller,
    this.onSessionExpired,
  });

  final GroupChatController controller;
  final VoidCallback? onSessionExpired;

  @override
  State<GroupChatScreen> createState() => _GroupChatScreenState();
}

class _GroupChatScreenState extends State<GroupChatScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  int _lastRenderedCount = 0;
  bool _userReadingHistory = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    widget.controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.controller.initialize();
      }
    });
  }

  @override
  void didUpdateWidget(covariant GroupChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastRenderedCount = 0;
      widget.controller.initialize();
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final current = _scrollController.position.pixels;
    // Nếu người dùng cuộn lên cách đáy > 120px thì không tự kéo xuống khi có tin mới
    final nextReadingHistory = (maxScroll - current) > 120;
    if (nextReadingHistory != _userReadingHistory && mounted) {
      setState(() => _userReadingHistory = nextReadingHistory);
    }

    if (current <= 40 &&
        widget.controller.hasMore &&
        !widget.controller.loadingMore) {
      widget.controller.loadOlderMessages();
    }
  }

  void _jumpToLatest() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      _scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
    if (_userReadingHistory && mounted) {
      setState(() => _userReadingHistory = false);
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final count = widget.controller.messages.length;
    final hasNewMessage = count > _lastRenderedCount;
    _lastRenderedCount = count;

    if (hasNewMessage && !_userReadingHistory) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    }
  }

  Future<void> _handleSend() async {
    final text = _inputController.text;
    if (text.trim().isEmpty) return;
    _inputController.clear();
    _userReadingHistory = false;
    await widget.controller.sendMessage(text);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _scrollController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        return Scaffold(
          appBar: AppBar(
            titleSpacing: 16,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ctrl.groupName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                _ConnectionStatusText(state: ctrl.connectionState),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Tải lại tin nhắn',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => ctrl.syncMissedMessages(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: SafeArea(
            child: Column(
              children: [
                if (ctrl.connectionState == WsConnectionState.reconnecting)
                  ThienConnectionBanner(
                    label: 'Mất kết nối thời gian thực, đang thử nối lại. Không thể gửi tin khi ngoại tuyến.',
                    color: ThienTheme.resolve(context, ThienTheme.warning),
                  )
                else if (ctrl.connectionState ==
                        WsConnectionState.disconnected &&
                    ctrl.screenState == ChatScreenState.ready)
                  ThienConnectionBanner(
                    label: 'Chưa kết nối kênh chat thời gian thực.',
                    color: ThienTheme.resolve(
                      context,
                      ThienTheme.textSecondary,
                    ),
                  ),
                Expanded(
                  child: ThienResponsiveContainer(
                    child: Stack(
                      children: [
                        _buildBody(ctrl),
                        if (_userReadingHistory &&
                            ctrl.screenState == ChatScreenState.ready)
                          Positioned(
                            right: 12,
                            bottom: 12,
                            child: SizedBox(
                              height: 48,
                              child: FilledButton.tonalIcon(
                                onPressed: _jumpToLatest,
                                icon: const Icon(
                                  Icons.arrow_downward,
                                  size: 18,
                                ),
                                label: const Text('Xuống tin mới nhất'),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (ctrl.screenState == ChatScreenState.ready)
                  ThienResponsiveContainer(child: _buildComposer(ctrl)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(GroupChatController ctrl) {
    switch (ctrl.screenState) {
      case ChatScreenState.initial:
      case ChatScreenState.loading:
        return const Center(child: CircularProgressIndicator());

      case ChatScreenState.unauthorized:
        return ThienStateView(
          icon: Icons.lock_clock_outlined,
          title: 'Phiên đăng nhập hết hạn',
          description:
              ctrl.errorMessage ??
              'Vui lòng đăng nhập lại để tiếp tục trò chuyện cùng đoàn.',
          actionLabel: widget.onSessionExpired != null
              ? 'Đăng nhập lại'
              : 'Thử lại',
          onAction: widget.onSessionExpired ?? () => ctrl.initialize(),
          isError: true,
        );

      case ChatScreenState.forbidden:
        return ThienStateView(
          icon: Icons.block_outlined,
          title: 'Không có quyền truy cập đoàn',
          description:
              ctrl.errorMessage ??
              'Bạn chưa thuộc đoàn này hoặc quyền thành viên đã bị thu hồi.',
          actionLabel: 'Kiểm tra lại',
          onAction: () => ctrl.initialize(),
          isError: true,
        );

      case ChatScreenState.error:
        return ThienStateView(
          icon: Icons.wifi_off_outlined,
          title: 'Không tải được cuộc trò chuyện',
          description:
              ctrl.errorMessage ?? 'Kiểm tra kết nối mạng rồi thử tải lại.',
          actionLabel: 'Thử lại',
          onAction: () => ctrl.initialize(),
          isError: true,
        );

      case ChatScreenState.ready:
        if (ctrl.messages.isEmpty) {
          return const ThienStateView(
            icon: Icons.chat_bubble_outline,
            title: 'Chưa có tin nhắn nào',
            description: 'Hãy gửi lời chào hoặc thông tin tập trung cho các thành viên trong đoàn.',
          );
        }

        return RefreshIndicator(
          onRefresh: () => ctrl.syncMissedMessages(),
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            itemCount: ctrl.messages.length + (ctrl.loadingMore ? 1 : 0),
            itemBuilder: (context, index) {
              if (ctrl.loadingMore && index == 0) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                );
              }

              final msgIndex = ctrl.loadingMore ? index - 1 : index;
              final msg = ctrl.messages[msgIndex];
              final prev = msgIndex > 0 ? ctrl.messages[msgIndex - 1] : null;
              final showDateSeparator =
                  prev == null ||
                  !_isSameLocalDay(
                    prev.createdAtUtc.toLocal(),
                    msg.createdAtUtc.toLocal(),
                  );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showDateSeparator)
                    _DateSeparator(dateLocal: msg.createdAtUtc.toLocal()),
                  _MessageBubble(
                    message: msg,
                    isOwn: msg.senderId == ctrl.currentUserId,
                    onRetry: () => ctrl.retryMessage(msg.clientMsgId),
                  ),
                ],
              );
            },
          ),
        );
    }
  }

  Widget _buildComposer(GroupChatController ctrl) {
    final canType = ctrl.screenState == ChatScreenState.ready;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: ThienTheme.resolve(context, ThienTheme.card),
        border: Border(
          top: BorderSide(
            color: ThienTheme.resolve(context, ThienTheme.border),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Semantics(
              label: 'Ô nhập tin nhắn nhóm đoàn',
              child: TextField(
                controller: _inputController,
                enabled: canType,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                  hintText: 'Nhập tin nhắn cho đoàn...',
                  counterText: '',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 48,
            height: 48,
            child: IconButton.filled(
              tooltip: 'Gửi tin nhắn',
              onPressed: canType ? _handleSend : null,
              style: IconButton.styleFrom(
                backgroundColor: ThienTheme.resolve(
                  context,
                  ThienTheme.primary,
                ),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.send),
            ),
          ),
        ],
      ),
    );
  }

  bool _isSameLocalDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }
}

class _ConnectionStatusText extends StatelessWidget {
  const _ConnectionStatusText({required this.state});

  final WsConnectionState state;

  @override
  Widget build(BuildContext context) {
    final (String text, Color color) = switch (state) {
      WsConnectionState.connected => (
        'Đã kết nối thời gian thực',
        ThienTheme.resolve(context, ThienTheme.success),
      ),
      WsConnectionState.connecting => (
        'Đang kết nối...',
        ThienTheme.resolve(context, ThienTheme.textSecondary),
      ),
      WsConnectionState.reconnecting => (
        'Đang kết nối lại...',
        ThienTheme.resolve(context, ThienTheme.warning),
      ),
      WsConnectionState.disconnected => (
        'Ngoại tuyến',
        ThienTheme.resolve(context, ThienTheme.textSecondary),
      ),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: color),
          ),
        ),
      ],
    );
  }
}

class _DateSeparator extends StatelessWidget {
  const _DateSeparator({required this.dateLocal});

  final DateTime dateLocal;

  @override
  Widget build(BuildContext context) {
    final label = DateFormat('dd/MM/yyyy').format(dateLocal);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: ThienTheme.resolve(
              context,
              ThienTheme.border,
            ).withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: ThienTheme.resolve(context, ThienTheme.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isOwn,
    required this.onRetry,
  });

  final ChatMessage message;
  final bool isOwn;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final timeLabel = DateFormat('HH:mm')
        .format(message.createdAtUtc.toLocal());
    final bgColor = isOwn
        ? ThienTheme.ownBubble
        : ThienTheme.resolve(context, ThienTheme.otherBubble);
    final fgColor = isOwn
        ? Colors.white
        : ThienTheme.resolve(context, ThienTheme.textPrimary);
    final subColor = isOwn
        ? Colors.white.withValues(alpha: 0.85)
        : ThienTheme.resolve(context, ThienTheme.textSecondary);

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: isOwn
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!isOwn)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 2),
              child: Text(
                message.senderName,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: ThienTheme.resolve(context, ThienTheme.textSecondary),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.78,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
                border: isOwn
                    ? null
                    : Border.all(
                        color: ThienTheme.resolve(context, ThienTheme.border),
                      ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message.content,
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: fgColor, height: 1.35),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        timeLabel,
                        style: TextStyle(fontSize: 11, color: subColor),
                      ),
                      if (isOwn) ...[
                        const SizedBox(width: 6),
                        Text(
                          switch (message.status) {
                            ChatDeliveryStatus.sending => 'Đang gửi...',
                            ChatDeliveryStatus.sent => 'Đã gửi',
                            ChatDeliveryStatus.failed => 'Gửi lỗi',
                          },
                          style: TextStyle(
                            fontSize: 11,
                            color: message.status == ChatDeliveryStatus.failed
                                ? const Color(0xFFFECACA)
                                : subColor,
                            fontWeight:
                                message.status == ChatDeliveryStatus.failed
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (message.status == ChatDeliveryStatus.failed)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    message.errorMessage ?? 'Không gửi được tin nhắn.',
                    style: TextStyle(
                      fontSize: 12,
                      color: ThienTheme.resolve(context, ThienTheme.danger),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: TextButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Thử lại'),
                      style: TextButton.styleFrom(
                        foregroundColor: ThienTheme.resolve(
                          context,
                          ThienTheme.danger,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
