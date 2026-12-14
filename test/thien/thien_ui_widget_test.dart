import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/controllers/announcement_controller.dart';
import 'package:android_project1/features/thien/controllers/departure_reminder_controller.dart';
import 'package:android_project1/features/thien/controllers/group_chat_controller.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/models/notification_payload.dart';
import 'package:android_project1/features/thien/repositories/announcement_repository.dart';
import 'package:android_project1/features/thien/repositories/chat_repository.dart';
import 'package:android_project1/features/thien/repositories/reminder_repository.dart';
import 'package:android_project1/features/thien/screens/announcements_screen.dart';
import 'package:android_project1/features/thien/screens/departure_reminders_screen.dart';
import 'package:android_project1/features/thien/screens/group_chat_screen.dart';
import 'package:android_project1/features/thien/screens/integration_login_screen.dart';
import 'package:android_project1/features/thien/screens/thien_hub_screen.dart';
import 'package:android_project1/features/thien/services/chat_websocket_client.dart';
import 'package:android_project1/features/thien/services/local_notification_gateway.dart';
import 'package:android_project1/features/thien/services/reminder_local_db.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/features/thien/services/thien_http_client.dart';
import 'package:android_project1/features/thien/theme/thien_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _screenshotDir = String.fromEnvironment('SCREENSHOT_DIR');

Future<void> _maybeCaptureScreen(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  if (_screenshotDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    final dir = Directory(_screenshotDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File('${dir.path}/$fileName')
        .writeAsBytes(bytes.buffer.asUint8List());
  });
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'GroupChatScreen hiển thị ổn định ở màn hình nhỏ 360x640, chữ lớn 1.3x, tin dài và nút thử lại >= 48dp',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Thiên',
          role: 'customer',
          accessToken: 'tok-ui',
        ),
      );
      final mockHttp = MockClient((_) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {
                'group_id': 1,
                'group_name': 'Đoàn Đà Nẵng - Hội An',
                'has_more': false,
                'items': [
                  {
                    'id': 1,
                    'group_id': 1,
                    'sender_id': 2,
                    'sender_name': 'Hướng dẫn viên Lan',
                    'client_msg_id': 'init_msg_01',
                    'content': 'Đây là tin nhắn rất dài để kiểm tra khả năng xuống dòng tự nhiên trên màn hình nhỏ 360dp khi cỡ chữ hệ thống tăng lên 1.3x mà không bị tràn khung.',
                    'created_at': DateTime.now().toUtc().toIso8601String(),
                  },
                ],
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = GroupChatController(
        groupId: 1,
        initialGroupName: 'Đoàn Đà Nẵng - Hội An',
        authProvider: auth,
        chatRepository: ChatRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
          realtimeTransport: _DisconnectedTransport(),
        ),
      );

      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThienTheme.buildTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
                viewInsets: const EdgeInsets.only(bottom: 220),
              ),
              child: child!,
            ),
            home: GroupChatScreen(controller: ctrl),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đoàn Đà Nẵng - Hội An'), findsOneWidget);
      expect(find.text('Hướng dẫn viên Lan'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField),
        'Tin nhắn kiểm tra gửi lỗi',
      );
      await tester.tap(find.byTooltip('Gửi tin nhắn'));
      await tester.pumpAndSettle();

      expect(find.text('Thử lại'), findsOneWidget);

      final sendSize = tester.getSize(find.byTooltip('Gửi tin nhắn'));
      expect(sendSize.width, greaterThanOrEqualTo(48));
      expect(sendSize.height, greaterThanOrEqualTo(48));

      await _maybeCaptureScreen(tester, captureKey, '01_group_chat.png');
      ctrl.dispose();
    },
  );

  testWidgets(
    'AnnouncementsScreen phân biệt chưa đọc/đã đọc và mở chi tiết đánh dấu đã đọc',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Khách A',
          role: 'customer',
          accessToken: 'tok-ann',
        ),
      );
      var isReadOnServer = false;
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/announcements/read.php')) {
          isReadOnServer = true;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {
                  'announcement_id': 1,
                  'user_id': 1,
                  'is_read': true,
                  'read_at': DateTime.now().toUtc().toIso8601String(),
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {
                'can_post': false,
                'items': [
                  {
                    'id': 1,
                    'group_id': 12,
                    'group_name': 'Đoàn Đà Lạt 15/12',
                    'author_id': 9,
                    'author_name': 'Trưởng đoàn Minh',
                    'title': 'Cập nhật giờ xe đón',
                    'body': 'Xe đón tại sảnh chính lúc 06:30.',
                    'category': 'departure',
                    'created_at': DateTime.now().toUtc().toIso8601String(),
                    'is_read': isReadOnServer,
                    'read_at': null,
                  },
                ],
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThienTheme.buildTheme(),
            home: AnnouncementsScreen(
              controller: ctrl,
              availableGroups: const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chưa đọc'), findsOneWidget);
      expect(find.text('Cập nhật giờ xe đón'), findsOneWidget);
      await _maybeCaptureScreen(tester, captureKey, '02_announcements.png');

      await tester.tap(find.text('Cập nhật giờ xe đón'));
      await tester.pumpAndSettle();

      expect(isReadOnServer, isTrue);
      expect(find.text('Đăng thông báo'), findsNothing);
      ctrl.dispose();
    },
  );

  testWidgets(
    'AnnouncementsScreen mở form đăng thông báo, validate, gửi thành công (Mock) và không lỗi dispose controller',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 101,
          fullName: 'Trưởng đoàn Thiên',
          role: 'leader',
          accessToken: 'tok-leader',
        ),
      );
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/announcements/index.php') &&
            req.method == 'GET') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {'can_post': true, 'items': <dynamic>[]},
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {
                'announcement': {
                  'id': 99,
                  'group_id': body['group_id'],
                  'group_name': 'Đoàn Đà Lạt 15/12',
                  'author_id': 101,
                  'author_name': 'Trưởng đoàn Thiên',
                  'title': body['title'],
                  'body': body['body'],
                  'category': body['category'],
                  'created_at': DateTime.now().toUtc().toIso8601String(),
                  'is_read': false,
                  'read_at': null,
                },
              },
            }),
          ),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: AnnouncementsScreen(
            controller: ctrl,
            isDevMockMode: true,
            availableGroups: const [
              TourGroupSummary(
                groupId: 12,
                groupName: 'Đoàn Đà Lạt 15/12',
                memberRole: 'leader',
                isActiveMember: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mở dialog đăng thông báo
      await tester.tap(find.text('Đăng thông báo'));
      await tester.pumpAndSettle();

      expect(find.text('Đăng thông báo đoàn'), findsOneWidget);
      expect(find.textContaining('Chế độ demo (Mock)'), findsOneWidget);

      // Thử đăng khi chưa nhập tiêu đề -> báo lỗi validation ngay trong form
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng thông báo'));
      await tester.pumpAndSettle();
      expect(
        find.text('Tiêu đề thông báo phải từ 3 đến 150 ký tự.'),
        findsOneWidget,
      );

      // Nhập dữ liệu hợp lệ và gửi
      await tester.tap(find.text('Thông báo chung').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Khẩn cấp').last);
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Tập trung ăn sáng');
      await tester.enterText(fields.at(1), 'Mọi người xuống sảnh lúc 07:00.');
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng thông báo'));
      await tester.pumpAndSettle();

      // Dialog đã đóng gọn, không crash dispose, và thông báo mới hiển thị
      expect(find.text('Đăng thông báo đoàn'), findsNothing);
      expect(find.text('Tập trung ăn sáng'), findsOneWidget);
      expect(find.textContaining('Khẩn cấp'), findsOneWidget);
      expect(tester.takeException(), isNull);
      ctrl.dispose();
    },
  );

  testWidgets(
    'AnnouncementsScreen hiển thị lỗi máy chủ trong dialog khi đăng thất bại',
    (tester) async {
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 101,
          fullName: 'Trưởng đoàn Thiên',
          role: 'leader',
          accessToken: 'tok-leader',
        ),
      );
      final mockHttp = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {'can_post': true, 'items': <dynamic>[]},
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': false,
              'error': {
                'code': 'FORBIDDEN_POST_ANNOUNCEMENT',
                'message': 'Bạn không có quyền đăng thông báo cho đoàn này.',
              },
            }),
          ),
          403,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: AnnouncementsScreen(
            controller: ctrl,
            availableGroups: const [
              TourGroupSummary(
                groupId: 12,
                groupName: 'Đoàn Đà Lạt 15/12',
                memberRole: 'leader',
                isActiveMember: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Đăng thông báo'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Thông báo test 403');
      await tester.enterText(fields.at(1), 'Nội dung kiểm tra quyền.');
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng thông báo'));
      await tester.pumpAndSettle();

      expect(find.text('Đăng thông báo đoàn'), findsOneWidget);
      expect(
        find.text('Bạn không có quyền đăng thông báo cho đoàn này.'),
        findsOneWidget,
      );
      ctrl.dispose();
    },
  );

  testWidgets(
    'Chuỗi focus tiêu đề -> nhập -> chuyển focus nội dung nhiều dòng -> đóng bàn phím -> đăng -> đóng dialog không lỗi',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 101,
          fullName: 'Trưởng đoàn Thiên',
          role: 'leader',
          accessToken: 'tok-leader',
        ),
      );
      final completer = Completer<http.Response>();
      var postCount = 0;

      final mockHttp = MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {'can_post': true, 'items': <dynamic>[]},
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        postCount++;
        return completer.future;
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: AnnouncementsScreen(
            controller: ctrl,
            availableGroups: const [
              TourGroupSummary(
                groupId: 12,
                groupName: 'Đoàn Đà Lạt 15/12',
                memberRole: 'leader',
                isActiveMember: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Đăng thông báo'));
      await tester.pumpAndSettle();

      final fields = find.byType(TextField);
      // 1. Focus tiêu đề và nhập
      await tester.tap(fields.at(0));
      await tester.pump();
      await tester.enterText(fields.at(0), 'Lịch tập trung mới');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pump();

      // 2. Nhập nội dung nhiều dòng
      await tester.enterText(
        fields.at(1),
        'Dòng 1: Tập trung lúc 06:00\nDòng 2: Mang theo áo khoác\nDòng 3: Xe biển số 51B-12345',
      );
      await tester.pump();

      // 3. Đóng bàn phím (unfocus)
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      // 4. Nhấn đăng liên tiếp nhiều lần khi đang gửi bất đồng bộ
      final submitBtn = find.widgetWithText(FilledButton, 'Đăng thông báo');
      await tester.tap(submitBtn);
      await tester.pump();
      expect(find.text('Đang gửi...'), findsOneWidget);

      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(postCount, 1);

      // Hoàn tất response từ server -> đóng dialog gọn
      completer.complete(
        http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {
                'announcement': {
                  'id': 101,
                  'group_id': 12,
                  'group_name': 'Đoàn Đà Lạt 15/12',
                  'author_id': 101,
                  'author_name': 'Trưởng đoàn Thiên',
                  'title': 'Lịch tập trung mới',
                  'body': 'Dòng 1: Tập trung lúc 06:00\nDòng 2: Mang theo áo khoác\nDòng 3: Xe biển số 51B-12345',
                  'category': 'general',
                  'created_at': DateTime.now().toUtc().toIso8601String(),
                  'is_read': false,
                  'read_at': null,
                },
              },
            }),
          ),
          201,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đăng thông báo đoàn'), findsNothing);
      expect(find.text('Lịch tập trung mới'), findsOneWidget);
      expect(tester.takeException(), isNull);
      ctrl.dispose();
    },
  );

  testWidgets(
    'Đóng dialog đăng thông báo bằng Back và bấm ngoài dialog không gây lỗi',
    (tester) async {
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 101,
          fullName: 'Trưởng đoàn Thiên',
          role: 'leader',
          accessToken: 'tok-leader',
        ),
      );
      final mockHttp = MockClient((_) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {'can_post': true, 'items': <dynamic>[]},
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: AnnouncementsScreen(
            controller: ctrl,
            availableGroups: const [
              TourGroupSummary(
                groupId: 12,
                groupName: 'Đoàn Đà Lạt 15/12',
                memberRole: 'leader',
                isActiveMember: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mở dialog -> nhập nội dung -> đóng bằng Back (maybePop)
      await tester.tap(find.text('Đăng thông báo'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), 'Đang nhập dở');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Đăng thông báo đoàn'), findsNothing);
      expect(tester.takeException(), isNull);

      // Mở lại dialog -> nhập nội dung -> bấm ra ngoài barrier để đóng
      await tester.tap(find.text('Đăng thông báo'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).at(1),
        'Nhập rồi bấm ngoài',
      );
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Đăng thông báo đoàn'), findsNothing);
      expect(tester.takeException(), isNull);

      ctrl.dispose();
    },
  );

  testWidgets(
    'DepartureRemindersScreen hiển thị giờ khởi hành và bật/tắt nhắc thật',
    (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final db = ReminderLocalDb(
        databaseFactoryOverride: databaseFactoryFfiNoIsolate,
        dbPathOverride: inMemoryDatabasePath,
      );
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Khách A',
          role: 'customer',
          accessToken: 'tok-rem',
        ),
      );
      final repo = ReminderRepository(
        localDb: db,
        notificationGateway: _FakeGateway(),
        groupAccessProvider: DevMockGroupAccessProvider(const [
          TourGroupSummary(
            groupId: 12,
            groupName: 'Đoàn Đà Lạt 15/12',
            memberRole: 'member',
            isActiveMember: true,
          ),
        ]),
        itinerarySourceProvider: DevMockItinerarySourceProvider([
          ItineraryDepartureItem(
            itineraryItemId: 'it_1',
            groupId: 12,
            groupName: 'Đoàn Đà Lạt 15/12',
            title: 'Khởi hành đi Đồi Chè Cầu Đất',
            departureAtUtc: DateTime.now().toUtc().add(
              const Duration(hours: 4),
            ),
            meetingPoint: 'Sảnh khách sạn trung tâm',
          ),
        ]),
      );

      final ctrl = DepartureReminderController(
        authProvider: auth,
        repository: repo,
      );

      final captureKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThienTheme.buildTheme(),
            home: DepartureRemindersScreen(controller: ctrl),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (ctrl.loading && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      expect(find.text('Khởi hành đi Đồi Chè Cầu Đất'), findsOneWidget);
      expect(find.textContaining('Đã đặt nhắc cục bộ lúc'), findsOneWidget);
      await _maybeCaptureScreen(tester, captureKey, '03_reminders.png');

      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (ctrl.loading && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Đang tắt nhắc'), findsOneWidget);

      ctrl.dispose();
      await db.close();
    },
  );

  testWidgets(
    'IntegrationLoginScreen kiểm tra token rỗng, báo lỗi từ server và gửi xác thực',
    (tester) async {
      String? capturedToken;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: IntegrationLoginScreen(
            initialApiBaseUrl: 'http://10.0.2.2:8080',
            initialWsUrl: 'ws://10.0.2.2:8081',
            hasPendingNotification: true,
            onAuthenticate:
                ({required token, required apiBaseUrl, required wsUrl}) async {
                  capturedToken = token;
                  return 'Token không hợp lệ hoặc đã hết hạn.';
                },
          ),
        ),
      );

      expect(
        find.textContaining('mở ứng dụng từ một thông báo'),
        findsOneWidget,
      );

      await tester.tap(find.text('Vào ứng dụng'));
      await tester.pump();
      expect(
        find.text('Vui lòng nhập Bearer token để kiểm thử.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField).first, 'test-token-123');
      await tester.tap(find.text('Vào ứng dụng'));
      await tester.pumpAndSettle();

      expect(capturedToken, 'test-token-123');
      expect(find.text('Token không hợp lệ hoặc đã hết hạn.'), findsOneWidget);
    },
  );

  testWidgets(
    'AnnouncementsScreen mở đúng chi tiết khi nhận pendingOpenAnnouncementId và đánh dấu đã đọc 1 lần',
    (tester) async {
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 2,
          fullName: 'Thành viên B',
          role: 'customer',
          accessToken: 'tok-mem',
        ),
      );
      var readCalls = 0;
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/announcements/read.php')) {
          readCalls++;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {
                  'announcement_id': 5,
                  'user_id': 2,
                  'is_read': true,
                  'read_at': DateTime.now().toUtc().toIso8601String(),
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {
                'can_post': false,
                'items': [
                  {
                    'id': 5,
                    'group_id': 1,
                    'group_name': 'Đoàn Đà Lạt A',
                    'author_id': 1,
                    'author_name': 'Trưởng đoàn',
                    'title': 'Thông báo đích từ notification',
                    'body': 'Chi tiết thông báo cần mở.',
                    'category': 'general',
                    'created_at': DateTime.now().toUtc().toIso8601String(),
                    'is_read': false,
                    'read_at': null,
                  },
                ],
              },
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: mockHttp,
          ),
        ),
      );

      var handledCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: AnnouncementsScreen(
            controller: ctrl,
            availableGroups: const [],
            pendingOpenAnnouncementId: 5,
            onPendingAnnouncementHandled: () => handledCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Đăng bởi Trưởng đoàn'), findsOneWidget);
      expect(readCalls, 1);
      expect(handledCount, 1);
      ctrl.dispose();
    },
  );

  testWidgets(
    'ThienHubScreen đồng bộ trước khi mở thông báo đích và từ chối đoàn không có quyền',
    (tester) async {
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 2,
          fullName: 'Thành viên B',
          role: 'customer',
          accessToken: 'tok-mem',
        ),
      );

      var fetchAnnCalls = 0;
      var readCalls = 0;
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/chat/messages.php')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {
                  'group_id': 1,
                  'group_name': 'Đoàn Đà Lạt A',
                  'has_more': false,
                  'items': <dynamic>[],
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.url.path.endsWith('/announcements/read.php')) {
          readCalls++;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'ok': true,
                'data': {
                  'announcement_id': 88,
                  'user_id': 2,
                  'is_read': true,
                  'read_at': DateTime.now().toUtc().toIso8601String(),
                },
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        fetchAnnCalls++;
        final items = fetchAnnCalls == 1
            ? <dynamic>[]
            : [
                {
                  'id': 88,
                  'group_id': 1,
                  'group_name': 'Đoàn Đà Lạt A',
                  'author_id': 1,
                  'author_name': 'Trưởng đoàn',
                  'title': 'Thông báo vừa đồng bộ',
                  'body': 'Nội dung mới tải từ máy chủ.',
                  'category': 'general',
                  'created_at': DateTime.now().toUtc().toIso8601String(),
                  'is_read': false,
                  'read_at': null,
                },
              ];
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ok': true,
              'data': {'can_post': false, 'items': items},
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final httpClient = ThienHttpClient(
        config: const ThienApiConfig(
          apiBaseUrl: 'https://example.test/api',
          wsUrl: 'wss://example.test/ws',
        ),
        authProvider: auth,
        httpClient: mockHttp,
      );
      final db = ReminderLocalDb(
        databaseFactoryOverride: databaseFactoryFfiNoIsolate,
        dbPathOverride: inMemoryDatabasePath,
      );
      const groups = [
        TourGroupSummary(
          groupId: 1,
          groupName: 'Đoàn Đà Lạt A',
          memberRole: 'member',
          isActiveMember: true,
        ),
      ];

      final chatCtrl = GroupChatController(
        groupId: 1,
        initialGroupName: 'Đoàn Đà Lạt A',
        authProvider: auth,
        chatRepository: ChatRepository(
          httpClient: httpClient,
          realtimeTransport: _DisconnectedTransport(),
        ),
      );
      final annCtrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(httpClient: httpClient),
        filterGroupId: 1,
      );
      final remCtrl = DepartureReminderController(
        authProvider: auth,
        repository: ReminderRepository(
          localDb: db,
          notificationGateway: _FakeGateway(),
          groupAccessProvider: DevMockGroupAccessProvider(groups),
          itinerarySourceProvider: DevMockItinerarySourceProvider(const []),
        ),
      );

      NotificationRoutePayload? pending = NotificationRoutePayload.announcement(
        groupId: 99,
        announcementId: 1,
      );
      var seq = 1;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThienTheme.buildTheme(),
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return ThienHubScreen(
                chatController: chatCtrl,
                announcementController: annCtrl,
                reminderController: remCtrl,
                availableGroups: groups,
                currentUserId: 2,
                pendingNotificationRoute: pending,
                pendingRouteSeq: seq,
                onPendingRouteConsumed: () => pending = null,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Đoàn 99 ngoài quyền -> báo SnackBar từ chối, không mở thông báo
      expect(
        find.text(
          'Tài khoản hiện tại không còn quyền truy cập đoàn của thông báo này.',
        ),
        findsOneWidget,
      );
      expect(readCalls, 0);

      setHostState(() {
        pending = NotificationRoutePayload.announcement(
          groupId: 1,
          announcementId: 88,
          recipientUserId: 3,
        );
        seq++;
      });
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(
        find.text('Thông báo này thuộc tài khoản khác trên thiết bị.'),
        findsOneWidget,
      );
      expect(readCalls, 0);

      // Gửi route hợp lệ của đoàn 1 (chưa có trong list ban đầu) -> refresh rồi mở chi tiết & markAsRead
      setHostState(() {
        pending = NotificationRoutePayload.announcement(
          groupId: 1,
          announcementId: 88,
          recipientUserId: 2,
        );
        seq++;
      });
      await tester.pumpAndSettle();

      expect(
        find.text('Nội dung mới tải từ máy chủ.'),
        findsAtLeastNWidgets(2),
      );
      expect(readCalls, 1);

      chatCtrl.dispose();
      annCtrl.dispose();
      remCtrl.dispose();
      await db.close();
    },
  );
}

class _DisconnectedTransport implements ChatRealtimeTransport {
  final _states = StreamController<WsConnectionState>.broadcast();
  final _events = StreamController<WsIncomingEvent>.broadcast();

  @override
  Stream<WsConnectionState> get connectionStates => _states.stream;

  @override
  Stream<WsIncomingEvent> get events => _events.stream;

  @override
  WsConnectionState get currentState => WsConnectionState.disconnected;

  @override
  Future<void> connect({required String accessToken, int? groupId}) async {}

  @override
  Future<void> joinGroup(int groupId) async {}

  @override
  Future<void> sendChatMessage({
    required int groupId,
    required String clientMsgId,
    required String content,
  }) async {}

  @override
  Future<void> disconnect() async {}
}

class _FakeGateway implements LocalNotificationGateway {
  @override
  Future<void> initialize({
    void Function(String? payload)? onNotificationTap,
  }) async {}

  @override
  Future<String?> getLaunchNotificationPayload() async => null;

  @override
  Future<bool> hasOrRequestPermission() async => true;

  @override
  Future<ScheduleNotificationResult> scheduleDepartureReminder({
    required int notificationId,
    required String title,
    required String body,
    required DateTime scheduledAtUtc,
    String? payload,
  }) async {
    return const ScheduleNotificationResult(
      success: true,
      permissionDenied: false,
    );
  }

  @override
  Future<bool> showImmediateNotification({
    required int notificationId,
    required String title,
    required String body,
    String? payload,
  }) async => true;

  @override
  Future<void> cancelReminder(int notificationId) async {}
}
