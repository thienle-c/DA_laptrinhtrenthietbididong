import 'package:material_ui/material_ui.dart';

import 'data/preview_store.dart';
import 'screens/account_screens.dart';
import 'screens/group_screens.dart';
import 'screens/home_screen.dart';
import 'screens/itinerary_screens.dart';
import 'screens/message_screens.dart';
import 'theme/preview_theme.dart';

class TravelPreviewApp extends StatefulWidget {
  const TravelPreviewApp({super.key});
  @override
  State<TravelPreviewApp> createState() => _TravelPreviewAppState();
}

class _TravelPreviewAppState extends State<TravelPreviewApp> {
  final _store = PreviewStore();
  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) => MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Hành trình · UI Preview',
      theme: previewTheme(Brightness.light),
      darkTheme: previewTheme(Brightness.dark),
      themeMode: _store.themeMode,
      home: _PreviewSession(store: _store),
    ),
  );
}

class _PreviewSession extends StatefulWidget {
  const _PreviewSession({required this.store});
  final PreviewStore store;
  @override
  State<_PreviewSession> createState() => _PreviewSessionState();
}

class _PreviewSessionState extends State<_PreviewSession> {
  int _stage = 0;
  @override
  Widget build(BuildContext context) => switch (_stage) {
    0 => SplashScreen(onContinue: () => setState(() => _stage = 1)),
    1 => LoginScreen(
      store: widget.store,
      onLogin: () => setState(() => _stage = 2),
    ),
    _ => PreviewShell(
      store: widget.store,
      onLogout: () => setState(() => _stage = 1),
    ),
  };
}

class PreviewShell extends StatefulWidget {
  const PreviewShell({super.key, required this.store, required this.onLogout});
  final PreviewStore store;
  final VoidCallback onLogout;
  @override
  State<PreviewShell> createState() => _PreviewShellState();
}

class _PreviewShellState extends State<PreviewShell> {
  int _tab = 0;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _tab != 0) setState(() => _tab = 0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _tab,
          children: [
            HomeScreen(store: widget.store),
            ItinerariesScreen(store: widget.store),
            GroupsScreen(store: widget.store),
            ConversationsScreen(store: widget.store),
            AccountScreen(store: widget.store, onLogout: widget.onLogout),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (index) => setState(() => _tab = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home),
              label: 'Trang chủ',
            ),
            NavigationDestination(
              icon: Icon(Icons.calendar_month_outlined),
              selectedIcon: Icon(Icons.calendar_month),
              label: 'Lịch trình',
            ),
            NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups),
              label: 'Đoàn của tôi',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(Icons.chat_bubble),
              label: 'Tin nhắn',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(Icons.person),
              label: 'Tài khoản',
            ),
          ],
        ),
      ),
    ),
  );
}
