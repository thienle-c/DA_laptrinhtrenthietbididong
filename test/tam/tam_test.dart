import 'dart:convert';

import 'package:android_project1/features/tam/models.dart';
import 'package:android_project1/features/tam/tam_api.dart';
import 'package:android_project1/main_tam.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const user = {
  'id': 1,
  'full_name': 'Thanh Tâm',
  'email': 'tam@example.test',
  'phone': null,
  'role': 'user',
};
const departure = {
  'id': 32,
  'starts_at_utc': '2028-02-29T23:30:00Z',
  'remaining': 2,
  'already_booked': false,
};
const tour = {
  'id': 7,
  'title': 'Đà Lạt mùa thông reo',
  'destination': 'Đà Lạt',
  'duration_days': 3,
  'price_vnd': 1000000,
  'departures': [departure],
};
const session = {'user': user, 'access_token': 'fixture'};
http.Response ok(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode({'ok': true, 'data': data})),
  200,
);
TamApi withMock(MockClientHandler onRequest) {
  final api = TamApi(client: MockClient(onRequest));
  addTearDown(api.dispose);
  return api;
}

void phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> press(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> fill(WidgetTester t, String name, String value) async {
  final field = find.byKey(ValueKey(name));
  await t.ensureVisible(field);
  await t.enterText(field, value);
  await t.pumpAndSettle();
}

void main() {
  test('Thời gian Việt Nam qua ngày mới, lịch hết chỗ và đã đặt', () {
    expect(
      vietnamTime(departure['starts_at_utc'] as String),
      '06:30 · 01/03/2028',
    );
    expect(Departure.fromJson({...departure, 'remaining': 0}).available, false);
    expect(
      Departure.fromJson({...departure, 'remaining': null}).available,
      true,
    );
    expect(
      Departure.fromJson({...departure, 'already_booked': true}).available,
      false,
    );
  });

  test(
    'Phiên tương thích với nhóm, tìm kiếm và tự thoát khi nhận 401',
    () async {
      final api = withMock((r) async {
        if (r.url.path.endsWith('/login.php')) {
          expect(r.headers['Authorization'], isNull);
          return ok(session);
        }
        expect(r.headers['Authorization'], 'Bearer fixture');
        if (r.url.path.endsWith('/tours.php')) {
          expect(r.url.queryParameters, {
            'q': 'Đà Lạt',
            'max_price': '3000000',
          });
          return ok({
            'tours': [tour],
          });
        }
        return http.Response('Unauthorized', 401);
      });
      final changes = expectLater(
        api.sessionChanges.map((s) => s?.userId),
        emitsInOrder([1, null]),
      );
      await api.authenticate(
        email: 'tam@example.test',
        password: 'fixture-pass',
      );
      expect((await api.search(' Đà Lạt ', 3000000)).single.price, 1000000);
      await expectLater(api.bookings(), throwsA(isA<TamException>()));
      expect(api.currentSession, isNull);
      await changes;
    },
  );

  test('Đăng xuất mất mạng vẫn xóa phiên trên thiết bị', () async {
    final api = withMock((r) async {
      if (r.url.path.endsWith('/login.php')) return ok(session);
      throw http.ClientException('offline');
    });
    await api.authenticate(email: 'tam@example.test', password: 'fixture-pass');
    await api.logout();
    expect(api.profile, isNull);
    expect(api.notice, contains('chưa xác nhận'));
  });

  testWidgets('Từ đăng ký đến đặt hai chỗ, xem lịch sử, xác nhận hủy', (
    t,
  ) async {
    phone(t);
    var canceled = false;
    var posted = 0;
    final api = withMock((r) async {
      switch (r.url.pathSegments.last) {
        case 'register.php':
          expect(jsonDecode(r.body)['full_name'], 'Thanh Tâm');
          return ok(session);
        case 'tours.php':
          return ok({
            'tours': [tour],
          });
        case 'bookings.php':
          if (r.method == 'POST') {
            posted++;
            expect(jsonDecode(r.body), {
              'departure_id': 32,
              'guest_count': 2,
              'price_vnd': 1000000,
              'starts_at_utc': departure['starts_at_utc'],
            });
            return ok({'booking_code': 'T-123'});
          }
          return ok({
            'bookings': [
              {
                'id': 5,
                'booking_code': 'T-123',
                'title': tour['title'],
                'guest_count': 2,
                'total_price_vnd': 2000000,
                'starts_at_utc': departure['starts_at_utc'],
                'status': canceled ? 'cancelled' : 'pending',
                'departure_status': 'scheduled',
                'can_cancel': !canceled,
              },
            ],
          });
        case 'cancel.php':
          expect(jsonDecode(r.body), {'booking_id': 5});
          canceled = true;
          return ok({'status': 'cancelled'});
        default:
          throw StateError('Unexpected request');
      }
    });
    await t.pumpWidget(TamApp(api: api));
    await press(t, find.text('Chưa có tài khoản? Đăng ký'));
    await fill(t, 'Họ và tên', 'Thanh Tâm');
    await fill(t, 'Email', 'tam@example.test');
    await fill(t, 'Mật khẩu', 'fixture-pass');
    await fill(t, 'Nhập lại mật khẩu', 'different');
    await press(t, find.widgetWithText(FilledButton, 'Tạo tài khoản'));
    expect(find.text('Mật khẩu chưa khớp.'), findsOneWidget);
    await fill(t, 'Nhập lại mật khẩu', 'fixture-pass');
    await press(t, find.widgetWithText(FilledButton, 'Tạo tài khoản'));
    await t.enterText(find.byType(TextField), 'Đà Lạt');
    await press(t, find.byTooltip('Tìm kiếm'));
    await press(t, find.text('≤ 3 triệu'));
    await press(t, find.text('Đà Lạt mùa thông reo'));
    await press(t, find.byTooltip('Tăng số khách'));
    expect(find.textContaining('2.000.000'), findsOneWidget);
    await press(t, find.text('Đặt tour'));
    expect(posted, 0);
    await press(t, find.text('Xác nhận đặt'));
    expect(posted, 1);
    expect(find.text('Chờ xác nhận'), findsOneWidget);
    await press(t, find.text('Hủy đặt tour'));
    await press(t, find.text('Quay lại'));
    expect(canceled, false);
    await press(t, find.text('Hủy đặt tour'));
    await press(t, find.text('Xác nhận hủy'));
    expect(canceled, true);
    expect(find.text('Đã hủy'), findsOneWidget);
    expect(find.text('Hủy đặt tour'), findsNothing);
  });

  testWidgets(
    'Đăng nhập, sửa tên và đổi mật khẩu quay lại màn hình đăng nhập',
    (t) async {
      phone(t);
      final api = withMock((r) async {
        switch (r.url.pathSegments.last) {
          case 'login.php':
            return ok(session);
          case 'tours.php':
            return ok({'tours': []});
          case 'profile.php':
            expect(r.method, 'PUT');
            expect(jsonDecode(r.body)['full_name'], 'Tên mới');
            return ok({
              'user': {...user, 'full_name': 'Tên mới'},
            });
          case 'password.php':
            expect(jsonDecode(r.body)['new_password'], 'new-password');
            return ok([]);
          default:
            throw StateError('Unexpected request');
        }
      });
      await t.pumpWidget(TamApp(api: api));
      await fill(t, 'Email', 'tam@example.test');
      await fill(t, 'Mật khẩu', 'fixture-pass');
      await press(t, find.text('Đăng nhập'));
      await press(t, find.text('Tài khoản'));
      await press(t, find.text('Sửa hồ sơ'));
      await fill(t, 'Họ và tên', 'Tên mới');
      await fill(t, 'Mật khẩu hiện tại', 'fixture-pass');
      await press(t, find.text('Lưu thay đổi'));
      expect(find.text('Tên mới'), findsOneWidget);
      await press(t, find.text('Đổi mật khẩu'));
      await fill(t, 'Mật khẩu hiện tại', 'fixture-pass');
      await fill(t, 'Mật khẩu mới', 'new-password');
      await fill(t, 'Nhập lại mật khẩu', 'new-password');
      await press(t, find.widgetWithText(FilledButton, 'Đổi mật khẩu'));
      expect(api.currentSession, isNull);
      expect(find.text('Đăng nhập'), findsOneWidget);
    },
  );
}
