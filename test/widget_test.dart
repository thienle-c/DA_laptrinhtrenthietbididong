import 'package:android_project1/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Entrypoint mặc định mở màn hình hiện tại của nhóm', (
    tester,
  ) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('cảm ơn anh độ cho!'), findsOneWidget);
    expect(find.text('Phiên kiểm thử tích hợp'), findsNothing);
  });
}
