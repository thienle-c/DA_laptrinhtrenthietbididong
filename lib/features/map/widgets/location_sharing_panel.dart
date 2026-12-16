import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui_preview/widgets/preview_widgets.dart' show StatusPill;
import '../controllers/location_sharing_controller.dart';
import '../models/personal_location.dart';

/// Khu vực quản lý bật/tắt chia sẻ vị trí theo đoàn trên màn hình bản đồ (Prompt 04 & 07).
class LocationSharingPanel extends StatefulWidget {
  const LocationSharingPanel({
    super.key,
    required this.controller,
    this.groupName,
    this.requireConsentDialog = true,
  });

  final LocationSharingController controller;
  final String? groupName;
  final bool requireConsentDialog;

  @override
  State<LocationSharingPanel> createState() => _LocationSharingPanelState();
}

class _LocationSharingPanelState extends State<LocationSharingPanel> {
  bool _isDialogOpen = false;

  Future<void> _handleToggle(BuildContext context, bool nextValue) async {
    if (!nextValue) {
      await widget.controller.disableSharing();
      return;
    }

    if (widget.requireConsentDialog) {
      if (_isDialogOpen) return;
      _isDialogOpen = true;
      // FIX 08.5: Chụp ngữ cảnh (controller, userId, groupId, generation) trước khi mở dialog.
      final capturedController = widget.controller;
      final capturedUserId = capturedController.currentUserId;
      final capturedGroupId = capturedController.groupId;
      final capturedGeneration = capturedController.contextGeneration;
      bool? confirmed;
      try {
        final targetGroup =
            widget.groupName != null && widget.groupName!.trim().isNotEmpty
            ? 'đoàn "${widget.groupName}"'
            : 'đoàn hiện tại';
        confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Bật chia sẻ vị trí'),
            content: SingleChildScrollView(
              child: Text(
                '• Ai có thể xem: Trưởng đoàn và các thành viên đang hoạt động trong $targetGroup.\n'
                '• Mục đích: Hỗ trợ tập trung và bảo đảm an toàn khi di chuyển cùng đoàn.\n'
                '• Phạm vi: Chỉ gửi vị trí khi ứng dụng đang mở (foreground), không chạy nền.\n'
                '• Quyền kiểm soát: Bạn có thể tắt chia sẻ bất kỳ lúc nào.\n'
                '• Lưu ý: Việc chia sẻ bản đồ tách biệt hoàn toàn với quyền GPS dùng khi điểm danh QR.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Hủy'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Đồng ý chia sẻ'),
              ),
            ],
          ),
        );
      } finally {
        _isDialogOpen = false;
      }
      if (confirmed != true || !mounted || !context.mounted) return;

      // Xác minh lại toàn bộ ngữ cảnh trước khi bật chia sẻ: nếu đổi tài khoản, đổi đoàn,
      // xuống nền, đăng xuất hoặc phiên thay đổi -> hủy và yêu cầu xác nhận lại.
      final sameContext =
          widget.controller == capturedController &&
          capturedUserId != null &&
          capturedGroupId != null &&
          capturedController.currentUserId == capturedUserId &&
          capturedController.groupId == capturedGroupId &&
          capturedController.contextGeneration == capturedGeneration &&
          !capturedController.isPausedInBackground &&
          capturedController.phase != LocationSharingPhase.sessionExpired &&
          capturedController.phase != LocationSharingPhase.noActiveGroup &&
          capturedController.phase != LocationSharingPhase.pendingServerDisable;
      if (!sameContext) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Ngữ cảnh tài khoản hoặc đoàn đã thay đổi. Vui lòng xác nhận lại trước khi bật chia sẻ.',
              ),
            ),
          );
        return;
      }
    }

    await widget.controller.enableSharing();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final colorScheme = Theme.of(context).colorScheme;
    final timeFormat = DateFormat('HH:mm:ss');

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final phase = controller.phase;
        final canToggle =
            !controller.isBusy &&
            phase != LocationSharingPhase.noActiveGroup &&
            phase != LocationSharingPhase.sessionExpired &&
            phase != LocationSharingPhase.pendingServerDisable;

        final Color pillColor = switch (phase) {
          LocationSharingPhase.activeSharing => const Color(0xFF16A34A),
          LocationSharingPhase.activeWaitingGps ||
          LocationSharingPhase.enabling ||
          LocationSharingPhase.disabling ||
          LocationSharingPhase.loading => colorScheme.primary,
          LocationSharingPhase.pendingServerDisable ||
          LocationSharingPhase.activeGpsInterrupted => const Color(0xFFD97706),
          LocationSharingPhase.disabled => colorScheme.onSurfaceVariant,
          LocationSharingPhase.noGpsPermission ||
          LocationSharingPhase.noActiveGroup ||
          LocationSharingPhase.sessionExpired ||
          LocationSharingPhase.error => colorScheme.error,
        };

        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            border: Border(
              top: BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.share_location_outlined,
                    size: 20,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chia sẻ vị trí',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (controller.isBusy)
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  Switch(
                    value: controller.switchValue,
                    onChanged: canToggle
                        ? (value) => _handleToggle(context, value)
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusPill(controller.statusLabel, color: pillColor),
                  if (controller.lastConfirmedServerAtUtc
                      case final DateTime syncedUtc)
                    Text(
                      'Cập nhật máy chủ: ${timeFormat.format(syncedUtc.toLocal())}',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
              if (controller.statusDetail != null &&
                  controller.statusDetail != controller.statusLabel) ...[
                const SizedBox(height: 6),
                Text(
                  controller.statusDetail!,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
              ],
              _buildActionRow(context, phase),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActionRow(BuildContext context, LocationSharingPhase phase) {
    final controller = widget.controller;
    final actions = <Widget>[];

    if (phase == LocationSharingPhase.noGpsPermission) {
      if (controller.gpsErrorType == LocationErrorType.serviceDisabled) {
        actions.add(
          OutlinedButton.icon(
            onPressed: controller.openLocationSettings,
            icon: const Icon(Icons.settings_outlined, size: 16),
            label: const Text('Mở cài đặt GPS'),
          ),
        );
      } else if (controller.gpsErrorType ==
          LocationErrorType.permissionDeniedForever) {
        actions.add(
          OutlinedButton.icon(
            onPressed: controller.openAppSettings,
            icon: const Icon(Icons.app_settings_alt_outlined, size: 16),
            label: const Text('Mở cài đặt quyền'),
          ),
        );
      }
      actions.add(
        FilledButton.tonalIcon(
          onPressed: controller.enableSharing,
          icon: const Icon(Icons.refresh, size: 16),
          label: const Text('Thử lại'),
        ),
      );
    } else if (phase == LocationSharingPhase.pendingServerDisable) {
      actions.add(
        FilledButton.tonalIcon(
          onPressed: controller.initialize,
          icon: const Icon(Icons.cloud_done_outlined, size: 16),
          label: const Text('Thử xác nhận tắt'),
        ),
      );
    } else if (phase == LocationSharingPhase.error ||
        phase == LocationSharingPhase.activeGpsInterrupted) {
      actions.add(
        OutlinedButton.icon(
          onPressed: controller.initialize,
          icon: const Icon(Icons.sync, size: 16),
          label: const Text('Đồng bộ lại'),
        ),
      );
    }

    if (actions.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(spacing: 8, runSpacing: 8, children: actions),
    );
  }
}
