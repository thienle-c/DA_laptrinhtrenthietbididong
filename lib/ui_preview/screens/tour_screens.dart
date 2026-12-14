import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';

String money(int value) =>
    '${value.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]}.')} đ';

class TourCard extends StatelessWidget {
  const TourCard({super.key, required this.tour, required this.onTap});
  final Tour tour;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Theme.of(context).colorScheme.primaryContainer,
                  Theme.of(context).colorScheme.tertiaryContainer,
                ],
              ),
            ),
            child: Row(
              children: [
                Text(tour.symbol, style: const TextStyle(fontSize: 56)),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tour.destination.toUpperCase(),
                        style: TextStyle(
                          letterSpacing: 2,
                          fontWeight: FontWeight.w800,
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Một miền ký ức mới',
                        style: TextStyle(
                          color: Theme.of(context)
                              .colorScheme
                              .onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tour.name,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Text('${tour.days} ngày · ${tour.days - 1} đêm'),
                    Text(
                      'Từ ${money(tour.price)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class ToursScreen extends StatefulWidget {
  const ToursScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  State<ToursScreen> createState() => _ToursScreenState();
}

class _ToursScreenState extends State<ToursScreen> {
  String _query = '';
  String _destination = 'Tất cả';
  double _budget = 5000000;
  DemoView _mode = DemoView.content;
  Future<void> _filter() async {
    final result = await openPreview<TourFilter>(
      context,
      TourFilterScreen(
        initial: TourFilter(_destination, _budget),
        destinations: widget.store.tours
            .map((t) => t.destination)
            .toSet()
            .toList(),
      ),
    );
    if (result != null && mounted) {
      setState(() {
        _destination = result.destination;
        _budget = result.budget;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tours = widget.store.tours
        .where(
          (t) =>
              '${t.name} ${t.destination}'.toLowerCase().contains(
                _query.toLowerCase(),
              ) &&
              (_destination == 'Tất cả' || t.destination == _destination) &&
              t.price <= _budget,
        )
        .toList();
    return PreviewPage(
      title: 'Khám phá tour',
      actions: [
        IconButton(
          onPressed: _filter,
          tooltip: 'Bộ lọc tour',
          icon: const Icon(Icons.tune),
        ),
      ],
      children: [
        TextField(
          decoration: const InputDecoration(
            labelText: 'Tìm tên tour, điểm đến',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            ActionChip(
              label: Text('$_destination · ≤ ${money(_budget.toInt())}'),
              onPressed: _filter,
            ),
            ActionChip(
              label: const Text('Xóa bộ lọc'),
              onPressed: () => setState(() {
                _destination = 'Tất cả';
                _budget = 5000000;
              }),
            ),
          ],
        ),
        const SizedBox(height: 16),
        DemoContent(
          mode: _mode,
          onChanged: (v) => setState(() => _mode = v),
          child: Column(
            children: [
              if (tours.isEmpty)
                const InfoCard(
                  title: 'Không tìm thấy tour phù hợp',
                  subtitle: 'Thử từ khóa khác hoặc mở rộng bộ lọc.',
                  icon: Icons.search_off,
                ),
              for (final tour in tours)
                TourCard(
                  tour: tour,
                  onTap: () => openPreview(
                    context,
                    TourDetailScreen(store: widget.store, tour: tour),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class TourFilter {
  const TourFilter(this.destination, this.budget);
  final String destination;
  final double budget;
}

class TourFilterScreen extends StatefulWidget {
  const TourFilterScreen({
    super.key,
    required this.initial,
    required this.destinations,
  });
  final TourFilter initial;
  final List<String> destinations;
  @override
  State<TourFilterScreen> createState() => _TourFilterScreenState();
}

class _TourFilterScreenState extends State<TourFilterScreen> {
  late String _destination = widget.initial.destination;
  late double _budget = widget.initial.budget;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Bộ lọc tour',
    children: [
      const SectionHeading('Đi đâu tiếp theo?'),
      DropdownButtonFormField<String>(
        initialValue: _destination,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Điểm đến'),
        items: [
          'Tất cả',
          ...widget.destinations,
        ].map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
        onChanged: (v) => setState(() => _destination = v!),
      ),
      SectionHeading('Ngân sách tối đa: ${money(_budget.toInt())}'),
      Slider(
        value: _budget,
        min: 1000000,
        max: 5000000,
        divisions: 8,
        label: money(_budget.toInt()),
        onChanged: (v) => setState(() => _budget = v),
      ),
      PrimaryAction(
        'Áp dụng bộ lọc',
        () => Navigator.pop(context, TourFilter(_destination, _budget)),
      ),
    ],
  );
}

class TourDetailScreen extends StatelessWidget {
  const TourDetailScreen({super.key, required this.store, required this.tour});
  final PreviewStore store;
  final Tour tour;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chi tiết tour',
    children: [
      TourCard(
        tour: tour,
        onTap: () =>
            previewSnack(context, 'Thông tin tour mẫu đang hiển thị bên dưới.'),
      ),
      const SectionHeading('Một chuyến đi đáng nhớ'),
      Text(tour.description),
      const SizedBox(height: 16),
      InfoCard(
        title: '${tour.days} ngày trải nghiệm',
        subtitle: 'Lịch khởi hành: ${store.departures.join(' · ')}',
        icon: Icons.calendar_month,
      ),
      const InfoCard(
        title: 'Thông tin gói tour mẫu',
        subtitle: 'Xe di chuyển, lưu trú, các bữa ăn theo chương trình. Chi phí cá nhân chưa bao gồm.',
      ),
      if (store.departures.isEmpty)
        const InfoCard(title: 'Chưa có lịch khởi hành'),
      PrimaryAction(
        'Chọn lịch & yêu cầu đặt',
        store.departures.isEmpty
            ? null
            : () => openPreview(
                context,
                BookingFormScreen(store: store, tour: tour),
              ),
        icon: Icons.luggage_outlined,
      ),
    ],
  );
}

class BookingFormScreen extends StatefulWidget {
  const BookingFormScreen({super.key, required this.store, required this.tour});
  final PreviewStore store;
  final Tour tour;
  @override
  State<BookingFormScreen> createState() => _BookingFormScreenState();
}

class _BookingFormScreenState extends State<BookingFormScreen> {
  late String _date = widget.store.departures.first;
  int _people = 1;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Yêu cầu đặt tour',
    children: [
      SectionHeading(widget.tour.name),
      DropdownButtonFormField<String>(
        initialValue: _date,
        decoration: const InputDecoration(labelText: 'Ngày khởi hành mẫu'),
        items: widget.store.departures
            .map((d) => DropdownMenuItem(value: d, child: Text(d)))
            .toList(),
        onChanged: (v) => setState(() => _date = v!),
      ),
      const SizedBox(height: 16),
      DropdownButtonFormField<int>(
        initialValue: _people,
        decoration: const InputDecoration(labelText: 'Số khách'),
        items: List.generate(
          6,
          (i) => DropdownMenuItem(value: i + 1, child: Text('${i + 1} khách')),
        ),
        onChanged: (v) => setState(() => _people = v!),
      ),
      SectionHeading('Tạm tính: ${money(widget.tour.price * _people)}'),
      const InfoCard(
        title: 'Yêu cầu mô phỏng',
        subtitle: 'Gửi yêu cầu không đồng nghĩa với xác nhận đặt tour hoặc tham gia đoàn. Không có thanh toán.',
      ),
      PrimaryAction('Gửi yêu cầu mẫu', () {
        final booking = Booking(
          'MOCK-B${widget.store.bookings.length + 2}',
          widget.tour,
          _date,
          _people,
        );
        widget.store.update(() => widget.store.bookings.add(booking));
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) =>
                BookingDetailScreen(store: widget.store, booking: booking),
          ),
        );
      }),
    ],
  );
}

class BookingsScreen extends StatelessWidget {
  const BookingsScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Tour đã đặt',
      children: [
        if (store.bookings.isEmpty)
          const InfoCard(
            title: 'Bạn chưa có lượt đặt mẫu',
            icon: Icons.luggage_outlined,
          ),
        for (final booking in store.bookings)
          InfoCard(
            title: booking.tour.name,
            subtitle: '${booking.departure}\n${booking.status}',
            icon: Icons.confirmation_number_outlined,
            onTap: () => openPreview(
              context,
              BookingDetailScreen(store: store, booking: booking),
            ),
          ),
      ],
    ),
  );
}

class BookingDetailScreen extends StatelessWidget {
  const BookingDetailScreen({
    super.key,
    required this.store,
    required this.booking,
  });
  final PreviewStore store;
  final Booking booking;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Chi tiết lượt đặt',
      children: [
        SectionHeading(booking.tour.name, subtitle: booking.id),
        Wrap(children: [StatusPill(booking.status)]),
        const SizedBox(height: 16),
        InfoCard(
          title: booking.departure,
          subtitle:
              '${booking.people} khách · ${money(booking.people * booking.tour.price)}',
          icon: Icons.calendar_month,
        ),
        const InfoCard(
          title: 'Tư cách thành viên độc lập',
          subtitle: 'Lượt đặt mẫu không cấp quyền tham gia đoàn, chat hoặc xem vị trí.',
        ),
        if (booking.status != 'Đã hủy')
          PrimaryAction('Hủy yêu cầu mẫu', () async {
            final confirmed = await previewConfirm(
              context,
              'Hủy lượt đặt mẫu?',
              'Thao tác chỉ thay đổi trạng thái trong phiên xem trước.',
            );
            if (confirmed) store.update(() => booking.status = 'Đã hủy');
          }, icon: Icons.cancel_outlined),
      ],
    ),
  );
}
