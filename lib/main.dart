
import 'package:material_ui/material_ui.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Text(
            'cảm ơn anh độ cho!',
            style: TextStyle(
              fontSize: 100,
              color: Colors.blue,
            ),
          ),
        ),      ),
    );
  }
}
