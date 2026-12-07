import 'package:flutter/material.dart';

class AppColors {
  static const bg = Color(0xFF0F1B2D);
  static const surface = Color(0xFF172740);
  static const border = Color(0xFF233757);
  static const fog = Color(0xFFB8C4D6);
  static const text = Color(0xFFF1F5F9);
  static const aqua = Color(0xFF37E0D0);
  static const aquaFill = Color(0x2E37E0D0);
  static const wa = Color(0xFFF87171);
  static const tle = Color(0xFFFBBF24);
  static const mleRe = Color(0xFFC084FC);
  static const navy = bg;
}

ThemeData buildAppTheme() {
  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: AppColors.bg,
    colorScheme: const ColorScheme.dark(
      surface: AppColors.surface,
      primary: AppColors.aqua,
      onPrimary: AppColors.navy,
      error: AppColors.wa,
      onSurface: AppColors.text,
      outline: AppColors.border,
    ),
    fontFamily: 'Courier New',
    fontFamilyFallback: const ['Cousine', 'Courier', 'monospace'],
    textTheme: const TextTheme(
      displayLarge: TextStyle(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700, color: AppColors.text),
      headlineLarge: TextStyle(fontSize: 22, height: 28 / 22, fontWeight: FontWeight.w700, color: AppColors.text),
      headlineSmall: TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w700, color: AppColors.text),
      bodyMedium: TextStyle(fontSize: 14, height: 20 / 14, color: AppColors.fog),
      labelSmall: TextStyle(fontSize: 12, height: 16 / 12, color: AppColors.fog),
    ),
    dividerColor: AppColors.border,
  );
}
