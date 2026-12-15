import 'package:flutter/material.dart';

import 'tokens.dart';

/// Builds the light and dark themes from [PapyrColors].
abstract final class AppTheme {
  static ThemeData light() => _build(Brightness.light, PapyrColors.light);
  static ThemeData dark() => _build(Brightness.dark, PapyrColors.dark);

  static ThemeData _build(Brightness brightness, PapyrColors c) {
    final scheme = ColorScheme.fromSeed(seedColor: c.accent, brightness: brightness).copyWith(
      primary: c.accent,
      onPrimary: c.onAccent,
      surface: c.surface,
      onSurface: c.textPrimary,
      onSurfaceVariant: c.textSecondary,
      outline: c.border,
      outlineVariant: c.border,
      error: c.danger,
      surfaceContainerHighest: c.surfaceRaised,
      surfaceContainerHigh: c.surfaceRaised,
      surfaceContainer: c.surface,
    );

    TextStyle t(double size, FontWeight w, Color color, {double spacing = 0, double height = 1.35}) =>
        TextStyle(fontSize: size, fontWeight: w, color: color, letterSpacing: spacing, height: height);

    final text = TextTheme(
      displaySmall: t(28, FontWeight.w700, c.textPrimary, spacing: -0.6, height: 1.2),
      headlineSmall: t(22, FontWeight.w700, c.textPrimary, spacing: -0.4, height: 1.25),
      titleLarge: t(17, FontWeight.w600, c.textPrimary, spacing: -0.2),
      titleMedium: t(14, FontWeight.w600, c.textPrimary, spacing: -0.1),
      titleSmall: t(13, FontWeight.w600, c.textPrimary),
      bodyLarge: t(14, FontWeight.w400, c.textPrimary, height: 1.5),
      bodyMedium: t(13, FontWeight.w400, c.textPrimary),
      bodySmall: t(12, FontWeight.w400, c.textSecondary),
      labelLarge: t(13, FontWeight.w500, c.textPrimary),
      labelMedium: t(12, FontWeight.w500, c.textSecondary),
      labelSmall: t(11, FontWeight.w600, c.textTertiary, spacing: 0.4),
    );

    final borderSide = BorderSide(color: c.border);
    final inputBorder = OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.md), borderSide: borderSide);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.workspace,
      canvasColor: c.workspace,
      textTheme: text,
      extensions: [c],
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: c.hover,
      focusColor: c.accent.withValues(alpha: 0.16),
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      iconTheme: IconThemeData(color: c.textSecondary, size: 18),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 500),
        decoration: BoxDecoration(color: c.textPrimary, borderRadius: BorderRadius.circular(Radii.sm)),
        textStyle: TextStyle(color: c.workspace, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: c.surface,
        hintStyle: TextStyle(color: c.textTertiary, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(borderSide: BorderSide(color: c.accent, width: 1.5)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg), side: borderSide),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyMedium?.copyWith(color: c.textSecondary),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.surfaceRaised,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md), side: borderSide),
        textStyle: text.bodyMedium,
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(c.surfaceRaised),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(8),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md), side: borderSide),
          ),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
        ),
      ),
      menuButtonTheme: MenuButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStatePropertyAll(text.bodyMedium),
          minimumSize: const WidgetStatePropertyAll(Size(180, 32)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
          iconSize: const WidgetStatePropertyAll(16),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.textPrimary,
        contentTextStyle: TextStyle(color: c.workspace, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        width: 420,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.accent,
          foregroundColor: c.onAccent,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.textPrimary,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: BorderSide(color: c.borderStrong),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.textPrimary,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: c.textSecondary,
          minimumSize: const Size(30, 30),
          padding: const EdgeInsets.all(6),
          iconSize: 18,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
          side: WidgetStatePropertyAll(BorderSide(color: c.border)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md))),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStatePropertyAll(c.textTertiary.withValues(alpha: 0.45)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.onAccent : c.surface),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.border),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}
