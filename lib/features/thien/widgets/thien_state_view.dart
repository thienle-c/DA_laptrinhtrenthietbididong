import 'package:material_ui/material_ui.dart';

import '../theme/thien_theme.dart';

/// Khung hiển thị trạng thái chuẩn (empty, error, offline, hết phiên, thiếu quyền)
/// với vùng chạm tối thiểu 48dp cho nút hành động.
class ThienStateView extends StatelessWidget {
  const ThienStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final accent = isError
        ? ThienTheme.resolve(context, ThienTheme.danger)
        : ThienTheme.resolve(context, ThienTheme.primary);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: accent),
              const SizedBox(height: 12),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: ThienTheme.resolve(context, ThienTheme.textPrimary),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: ThienTheme.resolve(context, ThienTheme.textSecondary),
                  height: 1.4,
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: onAction,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                    ),
                    child: Text(actionLabel!),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ThienConnectionBanner extends StatelessWidget {
  const ThienConnectionBanner({
    super.key,
    required this.label,
    required this.color,
    this.trailingAction,
  });

  final String label;
  final Color color;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.3))),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: ThienTheme.resolve(context, ThienTheme.textPrimary),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          ?trailingAction,
        ],
      ),
    );
  }
}

/// Giới hạn độ rộng tối đa trên màn hình lớn/ngang (theo hướng dẫn LayoutBuilder/ConstrainedBox)
/// mà vẫn giữ toàn bộ chiều rộng trên điện thoại nhỏ.
class ThienResponsiveContainer extends StatelessWidget {
  const ThienResponsiveContainer({
    super.key,
    required this.child,
    this.maxWidth = 680,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= maxWidth) {
          return child;
        }
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: child,
          ),
        );
      },
    );
  }
}
