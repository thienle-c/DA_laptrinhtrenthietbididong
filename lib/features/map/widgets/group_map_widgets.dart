import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui_preview/widgets/preview_widgets.dart' show StatusPill;
import '../controllers/group_locations_controller.dart';
import '../models/group_member_location.dart';

class RoleVisualStyle {
  const RoleVisualStyle({
    required this.color,
    required this.icon,
    required this.shortLabel,
  });

  final Color color;
  final IconData icon;
  final String shortLabel;
}

RoleVisualStyle roleVisualFor(GroupMemberRole role) => switch (role) {
  GroupMemberRole.leader => const RoleVisualStyle(
    color: Color(0xFFD97706),
    icon: Icons.flag_rounded,
    shortLabel: 'Trưởng đoàn',
  ),
  GroupMemberRole.guide => const RoleVisualStyle(
    color: Color(0xFF0F766E),
    icon: Icons.explore_rounded,
    shortLabel: 'HDV',
  ),
  GroupMemberRole.member => const RoleVisualStyle(
    color: Color(0xFF2563EB),
    icon: Icons.person_pin_circle_rounded,
    shortLabel: 'Thành viên',
  ),
};

/// Marker thành viên trên FlutterMap: phân biệt bằng cả màu sắc, biểu tượng và nhãn vai trò.
class GroupMemberMarkerWidget extends StatelessWidget {
  const GroupMemberMarkerWidget({
    super.key,
    required this.member,
    required this.onTap,
  });

  final GroupMemberLocation member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = roleVisualFor(member.role);
    final label = member.role == GroupMemberRole.leader
        ? 'Trưởng đoàn'
        : member.role == GroupMemberRole.guide
        ? 'HDV'
        : _compactName(member.displayName);

    return GestureDetector(
      onTap: onTap,
      child: Tooltip(
        message: '${member.displayName} (${member.role.displayLabel})',
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: style.color,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x44000000),
                    blurRadius: 4,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: style.color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x55000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(style.icon, color: Colors.white, size: 17),
            ),
          ],
        ),
      ),
    );
  }

  String _compactName(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 'TV';
    final last = parts.last;
    return last.length <= 10 ? last : '${last.substring(0, 9)}…';
  }
}

/// Thanh trạng thái đồng bộ đoàn, số người đang chia sẻ và chú thích marker.
class GroupMapStatusBar extends StatelessWidget {
  const GroupMapStatusBar({
    super.key,
    required this.controller,
    required this.onManualRefresh,
  });

  final GroupLocationsController controller;
  final VoidCallback onManualRefresh;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final phase = controller.phase;
    final count = controller.validMemberCount;
    final lastSynced = controller.lastSyncedAtUtc;
    final timeFormat = DateFormat('HH:mm:ss');

    final Color pillColor = switch (phase) {
      GroupLocationsPhase.ready => const Color(0xFF16A34A),
      GroupLocationsPhase.empty => colorScheme.secondary,
      GroupLocationsPhase.loading => colorScheme.primary,
      GroupLocationsPhase.offline ||
      GroupLocationsPhase.error ||
      GroupLocationsPhase.sessionExpired ||
      GroupLocationsPhase.noActiveGroup => colorScheme.error,
      GroupLocationsPhase.idle => colorScheme.outline,
    };

    final Color modeColor = switch (controller.realtimeMode) {
      GroupRealtimeMode.realtime => const Color(0xFF16A34A),
      GroupRealtimeMode.connecting ||
      GroupRealtimeMode.synchronizing => colorScheme.primary,
      GroupRealtimeMode.reconnecting ||
      GroupRealtimeMode.pollingFallback => const Color(0xFFD97706),
      GroupRealtimeMode.offline ||
      GroupRealtimeMode.sessionExpired ||
      GroupRealtimeMode.noActiveGroup ||
      GroupRealtimeMode.error => colorScheme.error,
      GroupRealtimeMode.idle => colorScheme.outline,
    };

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        border: Border(
          bottom: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(
                      controller.connectionStatusLabel,
                      color: modeColor,
                    ),
                    StatusPill('$count người đang chia sẻ', color: pillColor),
                    Text(
                      controller.statusLabel,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                    if (lastSynced != null &&
                        (phase == GroupLocationsPhase.ready ||
                            phase == GroupLocationsPhase.empty))
                      Text(
                        'Đồng bộ: ${timeFormat.format(lastSynced.toLocal())}',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (phase == GroupLocationsPhase.offline ||
                  phase == GroupLocationsPhase.error)
                TextButton(
                  onPressed: controller.isRefreshing ? null : onManualRefresh,
                  child: const Text('Thử lại'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _LegendItem(
                color: colorScheme.primary,
                icon: Icons.my_location,
                label: 'Bản thân',
              ),
              const _LegendItem(
                color: Color(0xFFD97706),
                icon: Icons.flag_rounded,
                label: 'Trưởng đoàn',
              ),
              const _LegendItem(
                color: Color(0xFF0F766E),
                icon: Icons.explore_rounded,
                label: 'HDV',
              ),
              const _LegendItem(
                color: Color(0xFF2563EB),
                icon: Icons.person_pin_circle_rounded,
                label: 'Thành viên',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.icon,
    required this.label,
  });

  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}
