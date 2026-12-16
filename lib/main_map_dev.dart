import 'package:material_ui/material_ui.dart';

import 'features/map/screens/personal_map_screen.dart';
import 'ui_preview/theme/preview_theme.dart';

/// Điểm khởi chạy riêng cho phân hệ Bản đồ GPS cá nhân (Thiện - Giai đoạn 1).
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PersonalMapDevApp());
}

class PersonalMapDevApp extends StatelessWidget {
  const PersonalMapDevApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'CMP177 · Bản đồ GPS cá nhân',
      theme: previewTheme(Brightness.light),
      darkTheme: previewTheme(Brightness.dark),
      home: const PersonalMapScreen(),
    );
  }
}
