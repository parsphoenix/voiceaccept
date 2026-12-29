import 'package:material_ui/material_ui.dart';

import 'bento_tokens.dart';

/// VoiceAccept visual language (v1.3.0 — Bento Glass):
/// airy off-white/ice-mist canvas, crisp white squircle cards with hairline
/// borders and ultra-soft shadows, the signature flat blue→emerald-green
/// gradient, compact editorial Persian RTL typography (Inter + Vazirmatn)
/// and a calm deep-slate dark theme.
class AppTheme {
  AppTheme._();

  // Brand / accents (kept for backwards compatibility with existing callers)
  static const Color seed = BentoColors.sky;
  static const Color accentTeal = BentoColors.emerald;
  static const Color accentPeach = Color(0xFFF59E0B);
  static const Color accentLavender = BentoColors.sky;
  static const Color accentButter = Color(0xFFF59E0B);
  static const Color accentSky = BentoColors.sky;
  static const Color accentGreen = BentoColors.green;

  static const String latinFamily = 'Inter';
  static const String persianFamily = 'Vazirmatn';
  static const List<String> fallbackFamily = ['Vazirmatn'];

  // Light palette
  static const Color lightBg = BentoColors.lightCanvas;
  static const Color lightSurface = BentoColors.lightCard;
  static const Color lightSurfaceAlt = BentoColors.lightCardAlt;
  static const Color lightOutline = BentoColors.lightBorder;

  // Dark palette
  static const Color darkBg = BentoColors.darkCanvas;
  static const Color darkSurface = BentoColors.darkCard;
  static const Color darkSurfaceAlt = BentoColors.darkCardAlt;
  static const Color darkOutline = BentoColors.darkBorder;

  /// Signature blue → emerald gradient for the given brightness.
  static List<Color> brandGradient(Brightness brightness) => BentoColors.brandFor(brightness);

  /// Pastel accent container for the given brightness.
  static Color pastel(Color accent, Brightness b, {double alpha = 0.14}) =>
      accent.withValues(alpha: b == Brightness.dark ? alpha * 1.6 : alpha);

  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final canvas = BentoColors.canvasFor(brightness);
    final card = BentoColors.cardFor(brightness);
    final cardAlt = BentoColors.cardAltFor(brightness);
    final border = BentoColors.borderFor(brightness);
    final text = BentoColors.textFor(brightness);
    final textSecondary = BentoColors.textSecondaryFor(brightness);

    final scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    ).copyWith(
      primary: isDark ? BentoColors.skyDark : BentoColors.sky,
      onPrimary: isDark ? const Color(0xFF04121A) : Colors.white,
      secondary: isDark ? BentoColors.emeraldDark : BentoColors.emerald,
      onSecondary: isDark ? const Color(0xFF04140D) : Colors.white,
      tertiary: isDark ? BentoColors.skyDark : BentoColors.skyDeep,
      onTertiary: Colors.white,
      surface: card,
      onSurface: text,
      onSurfaceVariant: textSecondary,
      outline: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
      outlineVariant: border,
      surfaceContainerHighest: cardAlt,
      surfaceContainerHigh: cardAlt,
      surfaceContainer: card,
      error: BentoColors.danger,
      onError: Colors.white,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      fontFamily: latinFamily,
      fontFamilyFallback: fallbackFamily,
      visualDensity: VisualDensity.compact,
      splashFactory: InkSparkle.splashFactory,
      splashColor: scheme.primary.withValues(alpha: 0.08),
      highlightColor: Colors.transparent,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.10),
    );

    final t = base.textTheme.apply(
      fontFamily: latinFamily,
      fontFamilyFallback: fallbackFamily,
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );

    // Compact, refined editorial scale:
    // titles 16–18 · card titles 13.5–14.5 · body 13–13.5 · captions 10.5–11.5.
    final textTheme = t.copyWith(
      displayLarge: t.displayLarge?.copyWith(fontSize: 26, fontWeight: FontWeight.w700, height: 1.3),
      displayMedium: t.displayMedium?.copyWith(fontSize: 22, fontWeight: FontWeight.w700, height: 1.3),
      displaySmall: t.displaySmall?.copyWith(fontSize: 20, fontWeight: FontWeight.w700, height: 1.35),
      headlineLarge: t.headlineLarge?.copyWith(fontSize: 19, fontWeight: FontWeight.w700, height: 1.4),
      headlineMedium: t.headlineMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w700, height: 1.4),
      headlineSmall: t.headlineSmall?.copyWith(fontSize: 17, fontWeight: FontWeight.w700, height: 1.45),
      titleLarge: t.titleLarge?.copyWith(fontSize: BentoText.screenTitle, fontWeight: FontWeight.w700, height: 1.45),
      titleMedium: t.titleMedium?.copyWith(fontSize: BentoText.cardTitle, fontWeight: FontWeight.w700, height: 1.45),
      titleSmall: t.titleSmall?.copyWith(fontSize: 12.8, fontWeight: FontWeight.w600, height: 1.5),
      bodyLarge: t.bodyLarge?.copyWith(fontSize: 13.5, height: 1.75),
      bodyMedium: t.bodyMedium?.copyWith(fontSize: BentoText.body, height: 1.65),
      bodySmall: t.bodySmall?.copyWith(fontSize: BentoText.caption, height: 1.6),
      labelLarge: t.labelLarge?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      labelMedium: t.labelMedium?.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
      labelSmall: t.labelSmall?.copyWith(fontSize: BentoText.chip, fontWeight: FontWeight.w600),
    );

    return base.copyWith(
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 52,
        titleSpacing: 4,
        titleTextStyle: textTheme.titleLarge?.copyWith(fontSize: BentoText.screenTitle, fontWeight: FontWeight.w700),
        iconTheme: IconThemeData(color: textSecondary, size: 20),
        actionsIconTheme: IconThemeData(color: textSecondary, size: 20),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: card,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BentoRadius.card),
          side: BorderSide(color: border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? cardAlt : card,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        hintStyle: TextStyle(fontSize: 12.5, color: textSecondary.withValues(alpha: 0.75)),
        labelStyle: TextStyle(fontSize: 12.5, color: textSecondary),
        prefixIconColor: textSecondary,
        suffixIconColor: textSecondary,
        prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 36),
        suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BentoRadius.input),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BentoRadius.input),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BentoRadius.input),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BentoRadius.input),
          borderSide: BorderSide(color: scheme.error),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          minimumSize: const Size(0, 38),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          elevation: 0,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          minimumSize: const Size(0, 38),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          minimumSize: const Size(0, 36),
          shape: const StadiumBorder(),
          side: BorderSide(color: border, width: 1.1),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 32),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(RoundedRectangleBorder(borderRadius: BorderRadius.circular(BentoRadius.icon))),
          minimumSize: WidgetStateProperty.all(const Size(36, 36)),
          iconSize: WidgetStateProperty.all(19),
          visualDensity: VisualDensity.compact,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: const StadiumBorder(),
        side: BorderSide(color: border),
        backgroundColor: card,
        selectedColor: scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14),
        checkmarkColor: scheme.primary,
        labelStyle: textTheme.labelMedium?.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.primary),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        labelPadding: const EdgeInsets.symmetric(horizontal: 3),
        elevation: 0,
        pressElevation: 0,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStateProperty.all(const StadiumBorder()),
          textStyle: WidgetStateProperty.all(const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          visualDensity: VisualDensity.compact,
          padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 8, vertical: 6)),
          side: WidgetStateProperty.all(BorderSide(color: border)),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: scheme.primary,
        unselectedLabelColor: textSecondary,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark ? BentoColors.darkCard : Colors.white,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        elevation: 0,
        height: 60,
        labelTextStyle: WidgetStateProperty.all(
          const TextStyle(fontSize: BentoText.navLabel, fontWeight: FontWeight.w700),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        // v2.2.1: explicit high-contrast pairing. Before this, contentTextStyle
        // had no colour, so in dark mode the ambient white text sat on
        // Material's light inverseSurface (white on white). Dark mode now uses
        // a crisp light surface with near-black text; light mode the reverse.
        backgroundColor: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
        contentTextStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        ),
        actionTextColor: isDark ? const Color(0xFF1D4ED8) : const Color(0xFF7DD3FC),
        insetPadding: const EdgeInsets.fromLTRB(14, 0, 14, 84),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        backgroundColor: card,
        titleTextStyle: textTheme.titleMedium?.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
        contentTextStyle: textTheme.bodyMedium?.copyWith(fontSize: 13, height: 1.7, color: textSecondary),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: card,
        modalBackgroundColor: card,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(BentoRadius.sheet)),
        ),
        showDragHandle: true,
        dragHandleColor: border,
        dragHandleSize: const Size(36, 4),
      ),
      dividerTheme: DividerThemeData(color: border.withValues(alpha: 0.9), space: 1, thickness: 1),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        dense: true,
        visualDensity: VisualDensity.compact,
        iconColor: textSecondary,
        titleTextStyle: textTheme.bodyMedium?.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: text),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(fontSize: 11.5, color: textSecondary),
        minVerticalPadding: 6,
      ),
      sliderTheme: base.sliderTheme.copyWith(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.primary.withValues(alpha: 0.16),
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.10),
        trackHeight: 4,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      switchTheme: SwitchThemeData(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        thumbColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? Colors.white : scheme.outline),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.7)),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: border),
        ),
        textStyle: textTheme.bodyMedium?.copyWith(fontSize: 12.5),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.primary.withValues(alpha: 0.14),
        linearMinHeight: 5,
        circularTrackColor: Colors.transparent,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF24313D) : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      ),
    );
  }
}
