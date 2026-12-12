
import 'package:flutter_test/flutter_test.dart';
import 'package:android_project1/main.dart';

void main() {
  testWidgets('Kiem tra giao dien Flutter',
          (WidgetTester tester) async {
        await tester.pumpWidget(const MyApp());

        expect(find.text('Hello Flutter!'), findsOneWidget);
      });
}
