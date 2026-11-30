import 'package:flutter/material.dart';

abstract final class VedaColors {
  static const primary = Color(0xFF1464D8);
  static const background = Color(0xFFF1F6FA);
  static const surface = Color(0xFFFFFFFF);
  static const text = Color(0xFF132438);
  static const secondary = Color(0xFF526579);
  static const border = Color(0xFFDCE6EF);
  static const primarySoft = Color(0xFFE8F1FF);
  static const critical = Color(0xFFCF383F);
  static const criticalText = Color(0xFFAD292F);
  static const criticalSoft = Color(0xFFFCE3E5);
  static const criticalChip = Color(0xFFF6C8CC);
  static const warning = Color(0xFFD78A18);
  static const warningText = Color(0xFF995400);
  static const warningSoft = Color(0xFFFFF0DC);
  static const warningChip = Color(0xFFFBE0B5);
  static const resolved = Color(0xFF269B62);
  static const resolvedText = Color(0xFF16764B);
  static const resolvedSoft = Color(0xFFE0F3E9);
  static const resolvedChip = Color(0xFFC5EAD5);
}

ThemeData buildVedaTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: VedaColors.primary,
    brightness: Brightness.light,
  ).copyWith(
    primary: VedaColors.primary,
    onPrimary: Colors.white,
    surface: VedaColors.surface,
    onSurface: VedaColors.text,
    onSurfaceVariant: VedaColors.secondary,
    outline: VedaColors.border,
    error: VedaColors.criticalText,
    errorContainer: VedaColors.criticalSoft,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  return base.copyWith(
    scaffoldBackgroundColor: VedaColors.background,
    textTheme: base.textTheme.copyWith(
      headlineMedium: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w600,
        color: VedaColors.text,
      ),
      headlineSmall: const TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        color: VedaColors.text,
      ),
      titleLarge: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        color: VedaColors.text,
      ),
      titleMedium: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: VedaColors.text,
      ),
      bodyMedium: const TextStyle(fontSize: 14, color: VedaColors.text),
      bodySmall: const TextStyle(fontSize: 12, color: VedaColors.secondary),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: VedaColors.background,
      foregroundColor: VedaColors.text,
      surfaceTintColor: Colors.transparent,
      centerTitle: true,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: VedaColors.text,
      ),
    ),
    cardTheme: CardThemeData(
      color: VedaColors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: VedaColors.surface,
      contentPadding: const EdgeInsets.all(16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: VedaColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: VedaColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: VedaColors.primary, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        shape: controlShape,
        backgroundColor: VedaColors.primary,
        foregroundColor: Colors.white,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 48),
        shape: controlShape,
        foregroundColor: VedaColors.primary,
        side: const BorderSide(color: VedaColors.border),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: Colors.white,
      selectedColor: VedaColors.primarySoft,
      side: const BorderSide(color: VedaColors.border),
      labelStyle: const TextStyle(color: VedaColors.secondary, fontSize: 12),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
  );
}
