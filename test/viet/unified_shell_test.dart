import 'package:android_project1/app/unified_shell.dart';
import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/controllers/departure_reminder_controller.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/repositories/reminder_repository.dart';
import 'package:android_project1/features/thien/services/local_notification_gateway.dart';
import 'package:android_project1/features/thien/services/reminder_local_db.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/features/thien/services/thien_http_client.dart';
import 'package:android_project1/features/viet/repositories/itinerary_repository.dart';
import 'package:android_project1/features/viet/services/itinerary_local_db.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets(
    'Giao diện tích hợp có một thanh điều hướng trong giao diện tối',
    (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const session = AuthSession(
        userId: 42,
        fullName: 'Thành viên thử nghiệm',
        role: 'user',
        accessToken: 'fixture',
      );
      final auth = DevMockAuthSessionProvider(initialSession: session);
      final gateway = FlutterLocalNotificationGateway();
      final http = ThienHttpClient(
        config: const ThienApiConfig(
          apiBaseUrl: 'https://fixture.invalid',
          wsUrl: 'wss://fixture.invalid',
        ),
        authProvider: auth,
        httpClient: MockClient(
          (_) async => throw StateError('Unexpected request'),
        ),
      );
      final db = ItineraryLocalDb();
      final reminders = DepartureReminderController(
        authProvider: auth,
        repository: ReminderRepository(
          localDb: ReminderLocalDb(databaseFactoryOverride: databaseFactoryFfi),
          notificationGateway: gateway,
          groupAccessProvider: DevMockGroupAccessProvider(const []),
          itinerarySourceProvider: DevMockItinerarySourceProvider(const []),
        ),
      );
      addTearDown(http.close);
      addTearDown(reminders.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: previewTheme(Brightness.dark),
          home: UnifiedShell(
            session: session,
            auth: auth,
            groups: const [],
            http: http,
            itineraries: ItineraryRepository(
              account: (server: http.config.apiBaseUrl, userId: session.userId),
              localDb: db,
              offlineUntil: null,
            ),
            reminders: reminders,
            notifications: gateway,
            onLogout: () async {},
            onSessionExpired: () async {},
            dark: true,
            onDarkChanged: (_) {},
            pending: null,
            routeSequence: 0,
            onRouteConsumed: (_) {},
          ),
        ),
      );
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationDestination), findsNWidgets(5));
      expect(find.textContaining('MOCK DATA'), findsNothing);
      await tester.tap(
        find.widgetWithText(NavigationDestination, 'Lịch trình'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chưa có lịch trình đoàn.'), findsOneWidget);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Tin nhắn'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa được xếp vào đoàn'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
