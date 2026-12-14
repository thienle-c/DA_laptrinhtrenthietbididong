import 'package:android_project1/ui_preview/preview_app.dart';
import 'package:android_project1/ui_preview/screens/attendance_screens.dart';
import 'package:android_project1/ui_preview/screens/group_screens.dart';
import 'package:android_project1/ui_preview/screens/map_screens.dart';
import 'package:android_project1/ui_preview/screens/message_screens.dart';
import 'package:android_project1/ui_preview/screens/tour_screens.dart';
import 'package:android_project1/ui_preview/data/mock_data.dart';
import 'package:android_project1/ui_preview/data/preview_store.dart';
import 'package:android_project1/ui_preview/models/preview_models.dart';
import 'package:android_project1/ui_preview/theme/preview_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> login(WidgetTester tester) async {
  await tester.pumpWidget(const TravelPreviewApp());
  await tester.tap(find.text('Bắt đầu hành trình'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Đăng nhập mô phỏng'));
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Five tabs, detail routes, Back and state retention', (
    tester,
  ) async {
    await login(tester);
    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trống'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavigationDestination).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavigationDestination).at(2));
    await tester.pumpAndSettle();
    expect(find.text('Chưa có dữ liệu'), findsOneWidget);
    await tester.tap(find.text('Dữ liệu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(MockData.groups.first.name));
    await tester.pumpAndSettle();
    expect(find.byType(GroupDetailScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Booking cancellation only changes preview state', (
    tester,
  ) async {
    final store = PreviewStore();
    addTearDown(store.dispose);
    final booking = store.bookings.first;
    await tester.pumpWidget(
      MaterialApp(
        home: BookingDetailScreen(store: store, booking: booking),
      ),
    );
    await tapVisible(tester, find.text('Hủy yêu cầu mẫu'));
    await tester.tap(find.text('Xác nhận'));
    await tester.pumpAndSettle();
    expect(booking.status, 'Đã hủy');
    expect(find.text('Đã hủy'), findsOneWidget);
    expect(store.sharing, isFalse);
  });

  testWidgets('Attendance permission does not opt into location sharing', (
    tester,
  ) async {
    final store = PreviewStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: GpsCheckScreen(store: store, group: MockData.groups.first),
      ),
    );
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Xem kết quả mẫu'));
    expect(find.byType(AttendanceResultScreen), findsOneWidget);
    expect(store.attendance.single.result, 'Thành công');
    expect(store.sharing, isFalse);
    expect(store.locationPermission, isFalse);
  });

  testWidgets('Chat exposes sending, failure and retry without a socket', (
    tester,
  ) async {
    final store = PreviewStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: GroupChatScreen(store: store, group: MockData.groups.first),
      ),
    );
    await tester.tap(find.text('Gửi thất bại'));
    await tester.enterText(find.byType(TextField), 'Tin nhắn thử');
    await tester.tap(find.byTooltip('Gửi tin nhắn mẫu'));
    await tester.pump();
    expect(store.messages('g1').last.status, Delivery.sending);
    await tester.pump(const Duration(seconds: 1));
    expect(store.messages('g1').last.status, Delivery.failed);
    await tester.tap(find.text('Gửi thất bại'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Gửi lại mẫu').last);
    await tester.pump(const Duration(seconds: 1));
    expect(store.messages('g1').last.status, Delivery.sent);
  });

  for (final width in [320.0, 412.0]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Home and map fit width $width in $brightness with large text',
        (tester) async {
          tester.view.physicalSize = Size(width, 915);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await login(tester);
          expect(tester.takeException(), isNull);
          final store = PreviewStore();
          addTearDown(store.dispose);
          await tester.pumpWidget(
            MaterialApp(
              theme: previewTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.5)),
                child: child!,
              ),
              home: GroupMapScreen(store: store, group: MockData.groups.first),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
