import 'package:flutter/material.dart';

class AppColors {
  static const darkGreen = Color(0xFF1B5E20);
  static const green = Color(0xFF2E7D32);
  static const lightGreen = Color(0xFF8BC34A);
  static const grey = Color(0xFF607D8B);
  static const warning = Color(0xFFEF6C00); // orange — alerts
  static const danger = Color(0xFFC62828); // red — warnings
  static const ok = Color(0xFF2E7D32);

  static Color severity(String? s) {
    switch (s) {
      case 'critical':
        return danger;
      case 'high':
        return const Color(0xFFE53935);
      case 'medium':
        return warning;
      case 'low':
        return const Color(0xFFFFA000);
      default:
        return grey;
    }
  }
}

class AppTheme {
  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  static ThemeData _base(Brightness b) {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.darkGreen,
      brightness: b,
      primary: b == Brightness.light ? AppColors.darkGreen : AppColors.lightGreen,
      secondary: AppColors.lightGreen,
      error: AppColors.danger,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: 'DejaVuSans',
      appBarTheme: AppBarTheme(
        backgroundColor: b == Brightness.light ? AppColors.darkGreen : null,
        foregroundColor: b == Brightness.light ? Colors.white : null,
      ),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), isDense: true),
    );
  }
}
