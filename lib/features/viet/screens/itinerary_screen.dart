import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ui_preview/widgets/preview_widgets.dart'
    show InfoCard, SectionHeading, StatusPill;
import '../../thien/services/thien_api_exception.dart';
import '../controllers/itinerary_controller.dart';
import '../models/itinerary.dart';
import '../repositories/itinerary_repository.dart';

class ItineraryScreen extends StatefulWidget {
  const ItineraryScreen({
    super.key,
    required this.repository,
    required this.groups,
    required this.groupId,
    required this.onGroupSelected,
    this.onOnlineRefresh,
  });

  final ItineraryRepository repository;
  final Map<int, String> groups;
  final int? groupId;
  final ValueChanged<int> onGroupSelected;
  final Future<void> Function()? onOnlineRefresh;

  @override
  State<ItineraryScreen> createState() => _ItineraryScreenState();
}

class _ItineraryScreenState extends State<ItineraryScreen> {
  ItineraryController? _controller;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(covariant ItineraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.groupId != oldWidget.groupId ||
        widget.repository != oldWidget.repository) {
      _bind();
    }
  }

  void _bind() {
    _controller?.dispose();
    final groupId = widget.groupId;
    _controller = groupId == null
        ? null
        : ItineraryController(repository: widget.repository, groupId: groupId);
    _controller?.refresh();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _refresh(
    ItineraryController controller, {
    bool download = false,
  }) async {
    if (controller.busy) return;
    await controller.refresh(download: download);
    if (mounted &&
        identical(controller, _controller) &&
        controller.data?.offline == false &&
        controller.error == null) {
      await widget.onOnlineRefresh?.call();
    }
  }

  Future<void> _open(ItineraryController controller, int id) async {
    if (_opening) return;
    _opening = true;
    try {
      final (:item, :offline) = await controller.detail(id);
      if (!mounted || !identical(controller, _controller)) return;
      if (item == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không có chi tiết đã tải cho mốc này.'),
          ),
        );
        return;
      }
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => _ItineraryDetail(item: item, offline: offline),
        ),
      );
    } on ThienApiException catch (error) {
      if (mounted && identical(controller, _controller)) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
        if (error.isForbidden || error.isAuthFailure) {
          await controller.refresh();
        }
      }
    } catch (_) {
      if (mounted && identical(controller, _controller)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không thể tải chi tiết. Vui lòng thử lại.'),
          ),
        );
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Chưa có lịch trình đoàn.'),
        ),
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final data = controller.data;
        final headers = <Widget>[
          if (widget.groups.length > 1)
            DropdownButtonFormField<int>(
              key: ValueKey(widget.groupId),
              initialValue: widget.groupId,
              decoration: const InputDecoration(labelText: 'Đoàn du lịch'),
              isExpanded: true,
              items: widget.groups.entries
                  .map(
                    (group) => DropdownMenuItem(
                      value: group.key,
                      child: Text(group.value, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: (id) {
                if (id != null) widget.onGroupSelected(id);
              },
            ),
          SectionHeading(widget.groups[widget.groupId] ?? 'Lịch trình đoàn'),
          if (controller.busy) const LinearProgressIndicator(),
          if (controller.error != null)
            InfoCard(title: controller.error!, icon: Icons.error_outline),
          if (data?.offline == true)
            InfoCard(
              title: data?.snapshot == null
                  ? 'Chưa có dữ liệu offline'
                  : 'Đang xem bản đã tải',
              icon: Icons.cloud_off_outlined,
              subtitle: data?.savedAt == null
                  ? 'Kết nối để tải lịch trình của đoàn.'
                  : null,
            ),
          if (data?.savedAt case final DateTime saved)
            Text(
              'Đồng bộ bản tải: ${DateFormat('dd/MM/yyyy HH:mm').format(saved.toLocal())}',
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!widget.repository.offlineOnly)
                OutlinedButton.icon(
                  onPressed: controller.busy
                      ? null
                      : () => _refresh(controller),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Làm mới'),
                ),
              if (data?.savedAt != null)
                TextButton.icon(
                  onPressed: controller.busy ? null : controller.removeDownload,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Xóa bản tải'),
                )
              else if (data?.offline == false &&
                  widget.repository.canReadOffline)
                FilledButton.icon(
                  onPressed: controller.busy
                      ? null
                      : () => _refresh(controller, download: true),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Tải lịch trình offline'),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ];
        final items = data?.snapshot?.items ?? const <ItineraryItem>[];
        final days = DateFormat('dd/MM/yyyy');
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount:
                  headers.length + items.length + (items.isEmpty ? 1 : 0),
              itemBuilder: (context, index) {
                if (index < headers.length) return headers[index];
                if (items.isEmpty) {
                  return data?.snapshot == null
                      ? const SizedBox.shrink()
                      : const Text('Đoàn chưa có hoạt động nào.');
                }
                final itemIndex = index - headers.length;
                final item = items[itemIndex];
                final day = days.format(item.startsAtUtc.toLocal());
                final startsDay =
                    itemIndex == 0 ||
                    days.format(items[itemIndex - 1].startsAtUtc.toLocal()) !=
                        day;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (startsDay) SectionHeading(day),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 76,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 16, right: 8),
                            child: Column(
                              children: [
                                Text(
                                  DateFormat.Hm().format(
                                    item.startsAtUtc.toLocal(),
                                  ),
                                ),
                                Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Card(
                            child: ListTile(
                              title: Text(item.title),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (item.locationName case final String place)
                                    Text(place),
                                  const SizedBox(height: 8),
                                  _status(context, item.status),
                                ],
                              ),
                              onTap: () => _open(controller, item.id),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

Widget _status(BuildContext context, ItineraryStatus status) {
  final colors = Theme.of(context).colorScheme;
  return switch (status) {
    ItineraryStatus.scheduled => const StatusPill('Đã lên lịch'),
    ItineraryStatus.updated => StatusPill(
      'Đã thay đổi',
      color: colors.tertiary,
    ),
    ItineraryStatus.cancelled => StatusPill('Đã hủy', color: colors.error),
  };
}

class _ItineraryDetail extends StatelessWidget {
  const _ItineraryDetail({required this.item, required this.offline});
  final ItineraryItem item;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    final format = DateFormat('dd/MM/yyyy HH:mm');
    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết hoạt động')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SectionHeading(
                  item.title,
                  subtitle: offline ? 'Dữ liệu đã tải' : null,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _status(context, item.status),
                ),
                const SizedBox(height: 16),
                InfoCard(
                  icon: Icons.schedule,
                  title: format.format(item.startsAtUtc.toLocal()),
                  subtitle: item.endsAtUtc == null
                      ? item.locationName
                      : 'Kết thúc: ${format.format(item.endsAtUtc!.toLocal())}\n${item.locationName ?? ''}',
                ),
                if (item.description case final String description)
                  Text(description),
                const SizedBox(height: 16),
                Text('Cập nhật: ${format.format(item.updatedAtUtc.toLocal())}'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
