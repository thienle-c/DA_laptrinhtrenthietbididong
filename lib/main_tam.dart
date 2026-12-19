import 'package:material_ui/material_ui.dart';

import 'features/tam/account_screen.dart';
import 'features/tam/tam_api.dart';
import 'features/tam/tour_screens.dart';
import 'ui_preview/theme/preview_theme.dart';

void main() => runApp(const TamApp());

class TamApp extends StatefulWidget {
  const TamApp({super.key, this.api});
  final TamApi? api;
  @override
  State<TamApp> createState() => _TamAppState();
}

class _TamAppState extends State<TamApp> {
  late final _api = widget.api ?? TamApi();
  @override
  void dispose() {
    if (widget.api == null) _api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _api,
    builder: (context, _) => MaterialApp(
      // Khi hết phiên, bỏ cả các trang chi tiết đang mở.
      key: ValueKey(_api.profile?.id),
      debugShowCheckedModeBanner: false,
      title: 'Khám phá tour',
      theme: previewTheme(Brightness.light),
      darkTheme: previewTheme(Brightness.dark),
      home: _api.profile == null ? AccountForm(_api) : _Home(_api),
    ),
  );
}

class _Home extends StatefulWidget {
  const _Home(this.api);
  final TamApi api;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  int _tab = 0;
  static const _titles = ['Khám phá tour', 'Tour đã đặt', 'Tài khoản'];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_titles[_tab])),
    body: switch (_tab) {
      0 => TourSearch(widget.api, onBooked: () => setState(() => _tab = 1)),
      1 => BookingHistory(widget.api),
      _ => AccountScreen(widget.api),
    },
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.explore_outlined),
          selectedIcon: Icon(Icons.explore),
          label: 'Khám phá',
        ),
        NavigationDestination(
          icon: Icon(Icons.luggage_outlined),
          selectedIcon: Icon(Icons.luggage),
          label: 'Tour đã đặt',
        ),
        NavigationDestination(
          icon: Icon(Icons.person_outline),
          selectedIcon: Icon(Icons.person),
          label: 'Tài khoản',
        ),
      ],
    ),
  );
}
