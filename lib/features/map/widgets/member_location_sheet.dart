import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui_preview/widgets/preview_widgets.dart' show StatusPill;
import '../controllers/group_locations_controller.dart';
import '../models/group_member_location.dart';
import 'group_map_widgets.dart';

/// Bottom sheet hiển thị thông tin cơ bản khi người dùng nhấn marker thành viên.
///
/// Chỉ hiển thị: tên hiển thị, vai trò, thời điểm cập nhật gần nhất, độ chính xác GPS
/// và trạng thái vị trí còn hiệu lực. Không hiển thị email, SĐT, token hay lịch sử di chuyển.
/// Tự động đóng nếu marker bị thu hồi, tắt chia sẻ, mất mạng hoặc hết TTL trong lúc đang mở.
class MemberLocationSheet extends StatefulWidget {
  const MemberLocationSheet({
    super.key,
    required this.controller,
    required this.userId,
    required this.initialMember,
  });

  final GroupLocationsController controller;
  final int userId;
  final GroupMemberLocation initialMember;

  @override
  State<MemberLocationSheet> createState() => _MemberLocationSheetState();
}

class _MemberLocationSheetState extends State<MemberLocationSheet> {
  bool _popScheduled = false;

  void _scheduleAutoClose() {
    if (_popScheduled) return;
    _popScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).maybePop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final timeFormat = DateFormat('HH:mm:ss dd/MM/yyyy');

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final member = widget.controller.findByUserId(widget.userId);
        // FIX 08.6: Ràng buộc bottom sheet theo cả groupId lẫn userId (không giữ dữ liệu đoàn cũ).
        final sameGroup =
            widget.controller.groupId == widget.initialMember.groupId &&
            member?.groupId == widget.initialMember.groupId;
        final isStillValid =
            member != null &&
            sameGroup &&
            member.isFreshAt(
              widget.controller.estimatedServerNowUtc,
              ttlSeconds: widget.controller.locationTtlSeconds,
              maxFutureSkewSeconds: widget.controller.maxFutureSkewSeconds,
            );

        if (!isStillValid) {
          _scheduleAutoClose();
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.location_off_outlined,
                        color: colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Vị trí không còn khả dụng',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Thành viên đã tắt chia sẻ vị trí, rời đoàn hoặc tọa độ đã hết hiệu lực.',
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          );
        }

        final roleStyle = roleVisualFor(member.role);
        final updatedLocal = timeFormat.format(member.capturedAtUtc.toLocal());
        final receivedLocal = timeFormat.format(member.receivedAtUtc.toLocal());
        final accuracyText = member.accuracyM == null
            ? 'Không có thông tin'
            : '±${member.accuracyM!.toStringAsFixed(1)} m';

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: roleStyle.color.withValues(alpha: 0.16),
                      foregroundColor: roleStyle.color,
                      child: Icon(roleStyle.icon),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            member.displayName,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              StatusPill(
                                member.role.displayLabel,
                                color: roleStyle.color,
                              ),
                              const StatusPill(
                                'Vị trí còn hiệu lực',
                                color: Color(0xFF16A34A),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Đóng',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _DetailRow(
                  icon: Icons.access_time_outlined,
                  label: 'Cập nhật gần nhất',
                  value: updatedLocal,
                ),
                const SizedBox(height: 8),
                _DetailRow(
                  icon: Icons.cloud_done_outlined,
                  label: 'Máy chủ ghi nhận',
                  value: receivedLocal,
                ),
                const SizedBox(height: 8),
                _DetailRow(
                  icon: Icons.gps_fixed_outlined,
                  label: 'Độ chính xác GPS',
                  value: accuracyText,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
        Expanded(
          child: Text(
            value,
            style: Theme.of(context).textTheme.bodyMedium,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
