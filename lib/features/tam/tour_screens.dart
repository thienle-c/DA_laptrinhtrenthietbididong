import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'tam_api.dart';
import 'widgets.dart';

class TourSearch extends StatefulWidget {
  const TourSearch(this.api, {super.key, required this.onBooked});
  final TamApi api;
  final VoidCallback onBooked;
  @override
  State<TourSearch> createState() => _TourSearchState();
}

class _TourSearchState extends State<TourSearch> {
  final _query = TextEditingController();
  Timer? _debounce;
  int? _budget;
  late Future<List<Tour>> _results = widget.api.search('', null);

  void _search({bool typing = false}) {
    _debounce?.cancel();
    if (!typing) FocusScope.of(context).unfocus();
    final results = widget.api.search(_query.text, _budget);
    setState(() {
      _results = results;
    });
  }

  Future<void> _open(Tour tour) async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => _TourDetails(widget.api, tour)),
    );
    if (!mounted) return;
    if (code == null) {
      _search();
    } else {
      widget.onBooked();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Đã gửi yêu cầu $code.')));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PageBody(
      children: [
        TextField(
          controller: _query,
          textInputAction: TextInputAction.search,
          onChanged: (_) {
            _debounce?.cancel();
            _debounce = Timer(
              const Duration(milliseconds: 350),
              () => _search(typing: true),
            );
          },
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            labelText: 'Tên tour hoặc điểm đến',
            prefixIcon: IconButton(
              tooltip: 'Tìm kiếm',
              icon: const Icon(Icons.search),
              onPressed: _search,
            ),
            suffixIcon: ValueListenableBuilder(
              valueListenable: _query,
              builder: (_, value, _) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: 'Xóa tìm kiếm',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _query.clear();
                        _search();
                      },
                    ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final limit in [null, 1, 3, 5])
              ChoiceChip(
                labelPadding: EdgeInsets.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                label: Text(limit == null ? 'Mọi giá' : '≤ $limit triệu'),
                showCheckmark: false,
                selected: _budget == (limit == null ? null : limit * 1000000),
                onSelected: (selected) {
                  _budget = !selected || limit == null ? null : limit * 1000000;
                  _search();
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        ResultList<Tour>(
          future: _results,
          retry: _search,
          empty: 'Không tìm thấy tour phù hợp. Hãy thử điểm đến hoặc mức giá khác.',
          item: (tour) => Card(
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _open(tour),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Stack(
                    children: [
                      Landscape(url: tour.cover, variant: tour.id),
                      Positioned(
                        left: 14,
                        bottom: 12,
                        right: 14,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xdd123451),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              child: Text(
                                '${tour.destination}  ·  ${tour.days} ngày',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tour.title,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          tour.next == null
                              ? 'Chưa có lịch có thể đặt'
                              : 'Khởi hành ${vietnamTime(tour.next!.utc)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${money(tour.price)} / khách',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_rounded,
                              color: theme.colorScheme.primary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TourDetails extends StatefulWidget {
  const _TourDetails(this.api, this.tour);
  final TamApi api;
  final Tour tour;
  @override
  State<_TourDetails> createState() => _TourDetailsState();
}

class _TourDetailsState extends State<_TourDetails> {
  late Departure? _selected = widget.tour.next;
  int _guests = 1;
  bool _busy = false;
  String? _error;

  Future<void> _book() async {
    final departure = _selected!;
    final tour = widget.tour;
    final yes = await confirm(
      context,
      'Gửi yêu cầu đặt tour?',
      '${tour.title}\n${vietnamTime(departure.utc)}\n$_guests khách · ${money(tour.price * _guests)}\n\n'
          'Yêu cầu sẽ chờ xác nhận. Bạn chưa cần thanh toán.',
      'Xác nhận đặt',
    );
    if (!yes || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final code = await widget.api.book(tour, departure, _guests);
      if (mounted) Navigator.pop(context, code);
    } on TamException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tour = widget.tour;
    final theme = Theme.of(context);
    final heading = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final maxGuests = (_selected?.remaining ?? 65535).clamp(0, 65535);
    return Scaffold(
      appBar: AppBar(title: const Text('Chi tiết tour')),
      body: PageBody(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Landscape(url: tour.cover, variant: tour.id),
          ),
          const SizedBox(height: 18),
          Text(
            tour.title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${tour.destination} · ${tour.days} ngày · ${money(tour.price)}/khách',
          ),
          if (tour.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(tour.description),
          ],
          const SizedBox(height: 24),
          Text('Chọn lịch khởi hành', style: heading),
          const Text('Giờ Việt Nam (UTC+7)'),
          const SizedBox(height: 12),
          for (final date in tour.departures)
            Card(
              clipBehavior: Clip.antiAlias,
              color: _selected == date
                  ? theme.colorScheme.primaryContainer
                  : null,
              child: ListTile(
                title: Text(vietnamTime(date.utc)),
                subtitle: Text(date.availability),
                leading: Icon(
                  _selected == date
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                enabled: date.available && !_busy,
                onTap: () => setState(() {
                  _selected = date;
                  _guests = 1;
                  _error = null;
                }),
              ),
            ),
          if (_selected != null) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Số khách', style: heading),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Giảm số khách',
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: _busy || _guests <= 1
                          ? null
                          : () => setState(() => _guests--),
                    ),
                    Text('$_guests', style: heading),
                    IconButton(
                      tooltip: 'Tăng số khách',
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: _busy || _guests >= maxGuests
                          ? null
                          : () => setState(() => _guests++),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 28),
            Text(
              'Tổng tiền  ${money(tour.price * _guests)}',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            if (_error != null) FeedbackText(_error!),
            FilledButton.icon(
              onPressed: _busy ? null : _book,
              icon: const Icon(Icons.confirmation_number_outlined),
              label: Text(_busy ? 'Đang gửi yêu cầu…' : 'Đặt tour'),
            ),
          ] else
            const FeedbackText(
              'Không còn lịch có thể đặt cho tour này.',
              error: false,
            ),
        ],
      ),
    );
  }
}

class BookingHistory extends StatefulWidget {
  const BookingHistory(this.api, {super.key});
  final TamApi api;
  @override
  State<BookingHistory> createState() => _BookingHistoryState();
}

class _BookingHistoryState extends State<BookingHistory> {
  late Future<List<Booking>> _future = widget.api.bookings();
  int? _busy;

  void _reload() {
    final bookings = widget.api.bookings();
    setState(() {
      _future = bookings;
    });
  }

  Future<void> _cancel(Booking order) async {
    final yes = await confirm(
      context,
      'Hủy đơn ${order.code}?',
      '${order.title}\n${order.start}\n${order.guests} khách · ${money(order.total)}\n\n'
          'Sau khi hủy, bạn cần đặt lại nếu muốn đi tour này.',
      'Xác nhận hủy',
      destructive: true,
    );
    if (!yes || !mounted) return;
    setState(() => _busy = order.id);
    try {
      await widget.api.cancel(order.id);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Đã hủy đơn ${order.code}.')));
      }
    } on TamException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) {
        _busy = null;
        _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PageBody(
      children: [
        Row(
          children: [
            const Expanded(child: Text('Giờ khởi hành theo giờ Việt Nam')),
            IconButton(
              tooltip: 'Làm mới',
              onPressed: _busy == null ? _reload : null,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ResultList<Booking>(
          future: _future,
          retry: _reload,
          empty: 'Bạn chưa đặt tour nào.',
          item: (order) => Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    runSpacing: 6,
                    children: [
                      Text(order.code, style: theme.textTheme.labelLarge),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: order.canCancel
                              ? theme.colorScheme.primaryContainer
                              : theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Text(
                          order.label,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    order.title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(order.start),
                  if (order.departureStatus == 'cancelled')
                    const FeedbackText('Chuyến đi đã bị hủy.'),
                  if (order.departureStatus == 'changed')
                    const Text('Lịch khởi hành đã được cập nhật.'),
                  const SizedBox(height: 8),
                  Text(
                    '${order.guests} khách · ${money(order.total)}',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (order.canCancel) ...[
                    const SizedBox(height: 16),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                      ),
                      onPressed: _busy != null ? null : () => _cancel(order),
                      child: Text(
                        _busy == order.id ? 'Đang hủy…' : 'Hủy đặt tour',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
