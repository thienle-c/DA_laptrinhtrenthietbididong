import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';

class ItinerariesScreen extends StatelessWidget {
  const ItinerariesScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Lịch trình',
    children: [
      const SectionHeading(
        'Mỗi ngày, một khám phá',
        subtitle: 'Theo dõi những trải nghiệm sắp tới của đoàn.',
      ),
      if (store.groups.isEmpty)
        const InfoCard(
          title: 'Chưa có lịch trình đoàn',
          subtitle: 'Lịch trình sẽ xuất hiện khi bạn được thêm vào đoàn.',
        ),
      for (final group in store.groups)
        InfoCard(
          title: group.name,
          subtitle: store.activities.any((a) => a.groupId == group.id)
              ? '20 – 22/12/2026 · 3 ngày'
              : 'Chưa có lịch trình mẫu',
          icon: Icons.route_outlined,
          onTap: () =>
              openPreview(context, ItineraryScreen(store: store, group: group)),
        ),
    ],
  );
}

class ItineraryScreen extends StatefulWidget {
  const ItineraryScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  State<ItineraryScreen> createState() => _ItineraryScreenState();
}

class _ItineraryScreenState extends State<ItineraryScreen> {
  int _day = 1;
  DemoView _mode = DemoView.content;
  bool _syncing = false;
  Future<void> _sync() async {
    if (widget.store.offline) {
      previewSnack(context, 'Mất kết nối mẫu. Hãy bật lại kết nối để đồng bộ.');
      return;
    }
    setState(() => _syncing = true);
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted) return;
    if (widget.store.offline) {
      setState(() => _syncing = false);
      previewSnack(context, 'Đồng bộ mẫu bị gián đoạn do mất kết nối.');
      return;
    }
    widget.store.update(() {
      widget.store.lastSync = DateTime.now();
      if (widget.store.downloaded) {
        widget.store.cachedVersion = widget.store.serverVersion;
      }
    });
    setState(() => _syncing = false);
    previewSnack(context, 'Đã đồng bộ giao diện mẫu.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store;
      final hasSchedule = store.activities.any(
        (a) => a.groupId == widget.group.id,
      );
      final activities = hasSchedule
          ? store.activities
                .where((a) => a.groupId == widget.group.id && a.day == _day)
                .toList()
          : <Activity>[];
      final sync = store.lastSync;
      return PreviewPage(
        title: 'Lịch trình của đoàn',
        children: [
          SectionHeading(widget.group.name),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mô phỏng mất kết nối'),
            value: store.offline,
            onChanged: (v) => store.update(() => store.offline = v),
          ),
          if (store.offline)
            InfoCard(
              title: 'Bạn đang ngoại tuyến',
              subtitle: store.downloaded
                  ? 'Đang hiển thị bản mẫu đã lưu trong phiên này.'
                  : 'Chưa tải lịch trình. Kết nối lại để xem dữ liệu.',
              icon: Icons.cloud_off,
            ),
          InfoCard(
            title: store.downloaded
                ? 'Đã tải offline · Mock'
                : 'Chưa tải lịch trình offline',
            subtitle:
                'Bản lưu: v${store.cachedVersion} · Bản máy chủ mô phỏng: v${store.serverVersion}\n'
                '${sync == null ? 'Chưa đồng bộ trong phiên này' : 'Đồng bộ gần nhất: ${sync.hour.toString().padLeft(2, '0')}:${sync.minute.toString().padLeft(2, '0')} (giờ thiết bị)'}',
            icon: store.downloaded
                ? Icons.offline_pin_outlined
                : Icons.download_outlined,
          ),
          if (hasSchedule) ...[
            PrimaryAction(
              store.downloaded
                  ? 'Xóa bản tải mẫu'
                  : 'Tải lịch trình offline mẫu',
              () {
                if (store.offline && !store.downloaded) {
                  previewSnack(context, 'Cần kết nối để tải bản mẫu.');
                  return;
                }
                store.update(() {
                  store.downloaded = !store.downloaded;
                  store.cachedVersion = store.downloaded ? 1 : 0;
                });
              },
              icon: Icons.download_outlined,
            ),
            PrimaryAction(
              _syncing ? 'Đang đồng bộ mẫu…' : 'Đồng bộ lịch trình mẫu',
              _syncing ? null : _sync,
              icon: Icons.sync,
            ),
            if (_syncing) const LinearProgressIndicator(),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: List.generate(
                3,
                (i) => ChoiceChip(
                  label: Text('Ngày ${i + 1} · ${20 + i}/12'),
                  selected: _day == i + 1,
                  onSelected: (_) => setState(() => _day = i + 1),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (!hasSchedule)
            const InfoCard(
              title: 'Lịch trình chưa được công bố',
              subtitle: 'Đoàn này chưa có hoạt động mẫu.',
            ),
          if (hasSchedule && (!store.offline || store.downloaded))
            DemoContent(
              mode: _mode,
              onChanged: (v) => setState(() => _mode = v),
              child: Column(
                children: [
                  for (final activity in activities)
                    TimelineActivity(
                      activity: activity,
                      onTap: () => openPreview(
                        context,
                        ActivityDetailScreen(activity: activity),
                      ),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          const Text(
            'Tải và đồng bộ chỉ thay đổi UI trong bộ nhớ, chưa có SQLite hay REST API.',
          ),
        ],
      );
    },
  );
}

class TimelineActivity extends StatelessWidget {
  const TimelineActivity({
    super.key,
    required this.activity,
    required this.onTap,
  });
  final Activity activity;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 20, right: 12),
        child: Column(
          children: [
            Text(
              activity.time,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Icon(
              Icons.circle,
              size: 10,
              color: Theme.of(context).colorScheme.primary,
            ),
            Container(
              width: 2,
              height: 76,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ],
        ),
      ),
      Expanded(
        child: Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activity.name,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(activity.location),
                  const SizedBox(height: 8),
                  Text(
                    activity.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 12),
                  StatusPill(activity.status),
                ],
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class ActivityDetailScreen extends StatelessWidget {
  const ActivityDetailScreen({super.key, required this.activity});
  final Activity activity;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chi tiết hoạt động',
    children: [
      SectionHeading(activity.name),
      Wrap(children: [StatusPill(activity.status)]),
      const SizedBox(height: 16),
      InfoCard(
        title: 'Ngày ${activity.day} · ${activity.time}',
        subtitle: activity.location,
        icon: Icons.schedule,
      ),
      Text(activity.description),
      const SizedBox(height: 24),
      const InfoCard(
        title: 'Chuẩn bị cho hành trình',
        subtitle:
            'Mang theo nước uống, điện thoại và giữ liên lạc với trưởng đoàn.',
        icon: Icons.backpack_outlined,
      ),
    ],
  );
}
