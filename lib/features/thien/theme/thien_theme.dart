import 'package:material_ui/material_ui.dart';

/// Quy ước giao diện tối thiểu cho phân hệ Thiên (đề xuất tạm thời trong lúc chờ
/// theme chung của Việt; có thể thay thế bằng ThemeData dùng chung khi ghép nhóm).
class ThienTheme {
  static const Color primary = Color(0xFF0F4C81);
  static const Color surface = Color(0xFFF8FAFC);
  static const Color card = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFD8E0E8);
  static const Color textPrimary = Color(0xFF14213D);
  static const Color textSecondary = Color(0xFF4A5568);
  static const Color ownBubble = Color(0xFF0F4C81);
  static const Color otherBubble = Color(0xFFFFFFFF);
  static const Color unreadTint = Color(0xFFEEF5FB);
  static const Color success = Color(0xFF1E7E34);
  static const Color warning = Color(0xFFB45309);
  static const Color danger = Color(0xFFB91C1C);

  static Color resolve(BuildContext context, Color fallback) {
    final theme = Theme.of(context);
    if (theme.brightness == Brightness.light) return fallback;
    final colors = theme.colorScheme;
    return switch (fallback) {
      primary => colors.primary,
      card => colors.surface,
      border => colors.outlineVariant,
      textPrimary => colors.onSurface,
      textSecondary => colors.onSurfaceVariant,
      unreadTint => colors.surfaceContainerHighest,
      success => const Color(0xFF87D99A),
      warning => const Color(0xFFFFBD76),
      danger => colors.error,
      _ => fallback,
    };
  }

  static ThemeData buildTheme() {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: primary, surface: surface),
      scaffoldBackgroundColor: surface,
    );

    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: card,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: Border(bottom: BorderSide(color: border)),
      ),
      dividerColor: border,
    );
  }
}
