import 'package:material_ui/material_ui.dart';

/// Bento Glass design tokens (v1.3.0).
///
/// Airy ice-mist canvas, crisp white cards with hairline borders and
/// ultra-soft shadows in light mode; deep matte slate with luminous
/// sky/emerald accents in dark mode. The signature brand gradient runs
/// sky-blue → emerald-green and no neon purple is used anywhere.
class BentoColors {
  BentoColors._();

  // Light palette
  static const Color lightCanvas = Color(0xFFF4F8FB);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightCardAlt = Color(0xFFEDF4F9);
  static const Color lightBorder = Color(0xFFE2EBF2);
  static const Color lightText = Color(0xFF0F172A);
  static const Color lightTextSecondary = Color(0xFF475569);
  static const Color lightTextMuted = Color(0xFF64748B);

  // Dark palette
  static const Color darkCanvas = Color(0xFF0A0F14);
  static const Color darkCard = Color(0xFF131B23);
  static const Color darkCardAlt = Color(0xFF1A2530);
  static const Color darkBorder = Color(0xFF22303D);
  static const Color darkText = Color(0xFFF1F5F9);
  static const Color darkTextSecondary = Color(0xFF94A3B8);

  // Brand (flat blue → emerald green)
  static const Color sky = Color(0xFF0EA5E9);
  static const Color skyDeep = Color(0xFF2563EB);
  static const Color emerald = Color(0xFF10B981);
  static const Color green = Color(0xFF22C55E);
  static const Color skyDark = Color(0xFF38BDF8);
  static const Color emeraldDark = Color(0xFF34D399);
  static const Color danger = Color(0xFFEF4444);
  static const Color amber = Color(0xFFF59E0B);

  /// Signature brand gradient used for hero surfaces and primary buttons.
  static const List<Color> brandGradient = [Color(0xFF0EA5E9), Color(0xFF22C55E)];
  static const List<Color> brandGradientDeep = [Color(0xFF2563EB), Color(0xFF10B981)];
  static const List<Color> brandGradientDark = [Color(0xFF38BDF8), Color(0xFF34D399)];
  static const List<Color> brandGradientHero = [
    Color(0xFF2563EB),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFF22C55E),
  ];

  static List<Color> brandFor(Brightness brightness) =>
      brightness == Brightness.dark ? brandGradientDark : brandGradient;

  static Color canvasFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkCanvas : lightCanvas;

  static Color cardFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkCard : lightCard;

  static Color cardAltFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkCardAlt : lightCardAlt;

  static Color borderFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkBorder : lightBorder;

  static Color textFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkText : lightText;

  static Color textSecondaryFor(Brightness brightness) =>
      brightness == Brightness.dark ? darkTextSecondary : lightTextSecondary;
}

/// Squircle radii shared by Bento cards, chips and sheets.
class BentoRadius {
  BentoRadius._();

  static const double card = 20;
  static const double cardLarge = 22;
  static const double chip = 12;
  static const double input = 16;
  static const double icon = 12;
  static const double sheet = 26;
  static const double nav = 28;
}

/// Tight, harmonious spacing scale.
class BentoSpace {
  BentoSpace._();

  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 10;
  static const double xl = 12;
  static const double page = 14;
  static const double card = 14;
}

/// Standard, slightly smaller refined typography scale (sp).
class BentoText {
  BentoText._();

  static const double screenTitle = 16.5;
  static const double cardTitle = 14;
  static const double body = 13.2;
  static const double caption = 11.5;
  static const double chip = 10.5;
  static const double sectionLabel = 12;
  static const double navLabel = 10.5;
  static const double heroTimer = 26;
}
