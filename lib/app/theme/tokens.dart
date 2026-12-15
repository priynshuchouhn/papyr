import 'package:flutter/material.dart';

/// Papyr design tokens. Widgets read colours from here rather than from
/// Material's ColorScheme so the identity stays consistent.
@immutable
class PapyrColors extends ThemeExtension<PapyrColors> {
  const PapyrColors({
    required this.workspace,
    required this.sidebar,
    required this.surface,
    required this.surfaceRaised,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.hover,
    required this.selected,
    required this.canvas,
    required this.danger,
    required this.favorite,
  });

  final Color workspace;
  final Color sidebar;
  final Color surface;
  final Color surfaceRaised;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accent;
  final Color accentSoft;
  final Color onAccent;
  final Color hover;
  final Color selected;

  /// Backdrop behind pages in the editor.
  final Color canvas;
  final Color danger;
  final Color favorite;

  static const light = PapyrColors(
    workspace: Color(0xFFFAF8F5),
    sidebar: Color(0xFFF2EFEA),
    surface: Color(0xFFFFFFFF),
    surfaceRaised: Color(0xFFFFFFFF),
    border: Color(0xFFE7E3DC),
    borderStrong: Color(0xFFD6D1C8),
    textPrimary: Color(0xFF1D1C1A),
    textSecondary: Color(0xFF66625B),
    textTertiary: Color(0xFF9B968D),
    accent: Color(0xFF4F57C9),
    accentSoft: Color(0xFFE6E7F8),
    onAccent: Color(0xFFFFFFFF),
    hover: Color(0x0A1D1C1A),
    selected: Color(0x141D1C1A),
    canvas: Color(0xFFEAE7E1),
    danger: Color(0xFFC92A2A),
    favorite: Color(0xFFE5A50A),
  );

  static const dark = PapyrColors(
    workspace: Color(0xFF1C1C1F),
    sidebar: Color(0xFF232327),
    surface: Color(0xFF27272B),
    surfaceRaised: Color(0xFF2E2E33),
    border: Color(0xFF34343A),
    borderStrong: Color(0xFF44444B),
    textPrimary: Color(0xFFEDEDEF),
    textSecondary: Color(0xFFA3A3AA),
    textTertiary: Color(0xFF707078),
    accent: Color(0xFF8D95F5),
    accentSoft: Color(0xFF2F3152),
    onAccent: Color(0xFF15162B),
    hover: Color(0x0FFFFFFF),
    selected: Color(0x1AFFFFFF),
    canvas: Color(0xFF151517),
    danger: Color(0xFFFF6B6B),
    favorite: Color(0xFFF5C451),
  );

  @override
  PapyrColors copyWith() => this;

  @override
  PapyrColors lerp(PapyrColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return PapyrColors(
      workspace: l(workspace, other.workspace),
      sidebar: l(sidebar, other.sidebar),
      surface: l(surface, other.surface),
      surfaceRaised: l(surfaceRaised, other.surfaceRaised),
      border: l(border, other.border),
      borderStrong: l(borderStrong, other.borderStrong),
      textPrimary: l(textPrimary, other.textPrimary),
      textSecondary: l(textSecondary, other.textSecondary),
      textTertiary: l(textTertiary, other.textTertiary),
      accent: l(accent, other.accent),
      accentSoft: l(accentSoft, other.accentSoft),
      onAccent: l(onAccent, other.onAccent),
      hover: l(hover, other.hover),
      selected: l(selected, other.selected),
      canvas: l(canvas, other.canvas),
      danger: l(danger, other.danger),
      favorite: l(favorite, other.favorite),
    );
  }
}

/// Spacing, radii and motion constants.
abstract final class Insets {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

abstract final class Radii {
  static const sm = 6.0;
  static const md = 8.0;
  static const lg = 10.0;
}

abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const normal = Duration(milliseconds: 200);
  static const curve = Curves.easeOutCubic;
}

extension PapyrThemeX on BuildContext {
  PapyrColors get colors => Theme.of(this).extension<PapyrColors>()!;
  TextTheme get text => Theme.of(this).textTheme;
}
