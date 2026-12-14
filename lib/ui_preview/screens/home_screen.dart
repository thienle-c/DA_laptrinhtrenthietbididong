import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../widgets/preview_widgets.dart';
import 'attendance_screens.dart';
import 'group_screens.dart';
import 'itinerary_screens.dart';
import 'map_screens.dart';
import 'message_screens.dart';
import 'tour_screens.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Hành trình',
    actions: [
      IconButton(
        tooltip: 'Thông báo',
        onPressed: () => openPreview(context, NoticesScreen(store: store)),
        icon: Badge.count(
          count: store.notices.where((n) => !n.read).length,
          isLabelVisible: store.notices.any((n) => !n.read),
          child: const Icon(Icons.notifications_outlined),
        ),
      ),
    ],
    children: [
      Text(
        'Xin chào, ${store.user.name}',
        style: Theme.of(context).textTheme.bodyLarge,
      ),
      const SectionHeading(
        'Đi xa hơn.\nGần nhau hơn.',
        subtitle: 'Khám phá những điểm đến mới và kết nối\ncùng những người bạn đồng hành.',
      ),
      if (store.groups.isEmpty)
        const InfoCard(
          title: 'Chuyến đi mới đang chờ bạn',
          subtitle:
              'Khám phá tour và theo dõi trạng thái yêu cầu tại Tour đã đặt.',
          icon: Icons.explore_outlined,
        ),
      if (store.groups.isNotEmpty)
        Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CHUYẾN ĐI SẮP TỚI',
                  style: TextStyle(
                    letterSpacing: 2,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '${store.groups.first.destination} đang chờ bạn 🌲',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  store.groups.first.name,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => openPreview(
                    context,
                    GroupDetailScreen(store: store, group: store.groups.first),
                  ),
                  child: const Text('Xem hành trình của đoàn'),
                ),
              ],
            ),
          ),
        ),
      const SectionHeading('Mọi thứ cho chuyến đi'),
      LayoutBuilder(
        builder: (context, constraints) {
          final items = <(String, IconData, VoidCallback)>[
            (
              'Khám phá tour',
              Icons.explore_outlined,
              () => openPreview(context, ToursScreen(store: store)),
            ),
            (
              'Tour đã đặt',
              Icons.luggage_outlined,
              () => openPreview(context, BookingsScreen(store: store)),
            ),
            if (store.groups.isNotEmpty)
              (
                'Bản đồ đoàn',
                Icons.map_outlined,
                () => openPreview(
                  context,
                  GroupMapScreen(store: store, group: store.groups.first),
                ),
              ),
            if (store.groups.isNotEmpty)
              (
                'Điểm danh',
                Icons.qr_code_scanner,
                () => openPreview(
                  context,
                  AttendanceScreen(store: store, group: store.groups.first),
                ),
              ),
            (
              'Nhắc lịch',
              Icons.alarm,
              () => openPreview(context, RemindersScreen(store: store)),
            ),
            if (store.groups.isNotEmpty)
              (
                'Lịch trình',
                Icons.route_outlined,
                () => openPreview(
                  context,
                  ItineraryScreen(store: store, group: store.groups.first),
                ),
              ),
          ];
          final columns = constraints.maxWidth < 340 ? 1 : 2;
          return Wrap(
            spacing: 12,
            children: [
              for (final item in items)
                SizedBox(
                  width: (constraints.maxWidth - 12 * (columns - 1)) / columns,
                  child: Card(
                    child: InkWell(
                      onTap: item.$3,
                      borderRadius: BorderRadius.circular(20),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              item.$2,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              item.$1,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      const SectionHeading(
        'Cảm hứng cho hành trình mới',
        subtitle: 'Những điểm đến được chọn trong dữ liệu mẫu',
      ),
      for (final tour in store.tours)
        TourCard(
          tour: tour,
          onTap: () =>
              openPreview(context, TourDetailScreen(store: store, tour: tour)),
        ),
    ],
  );
}
