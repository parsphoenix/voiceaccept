import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/storage/history_search.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/settings_screen.dart';
import 'package:voiceaccept/ui/theme/bento_theme.dart';
import 'package:voiceaccept/ui/theme/bento_tokens.dart';
import 'package:voiceaccept/ui/widgets/app_widgets.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.25;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
      child: const VoiceAcceptApp(),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  group('Bento Glass theme tokens', () {
    test('light theme uses the airy ice-mist canvas, white cards and compact typography', () {
      final t = AppTheme.light();
      expect(t.scaffoldBackgroundColor, BentoColors.lightCanvas);
      expect(t.colorScheme.surface, BentoColors.lightCard);
      expect(t.colorScheme.onSurface, BentoColors.lightText);
      expect(t.colorScheme.primary, BentoColors.sky);
      expect(t.colorScheme.secondary, BentoColors.emerald);
      // Compact editorial scale: body 13–13.5, card titles 13.5–14.5, screen titles 16–18.
      expect(t.textTheme.bodyMedium!.fontSize, inInclusiveRange(13.0, 13.5));
      expect(t.textTheme.titleMedium!.fontSize, inInclusiveRange(13.5, 14.5));
      expect(t.textTheme.titleLarge!.fontSize, inInclusiveRange(16.0, 18.0));
      expect(t.textTheme.bodySmall!.fontSize, inInclusiveRange(10.5, 11.5));
      // Squircle 20 radius Bento cards with hairline border.
      final shape = t.cardTheme.shape as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(BentoRadius.card));
      expect(t.cardTheme.color, BentoColors.lightCard);
    });

    test('dark theme uses deep matte slate and luminous sky/emerald accents (no neon purple)', () {
      final t = AppTheme.dark();
      expect(t.scaffoldBackgroundColor, BentoColors.darkCanvas);
      expect(t.colorScheme.surface, BentoColors.darkCard);
      expect(t.colorScheme.onSurface, BentoColors.darkText);
      expect(t.colorScheme.primary, BentoColors.skyDark);
      expect(t.colorScheme.secondary, BentoColors.emeraldDark);
      final primary = t.colorScheme.primary;
      // Sky blue: blue channel dominates and red is far from a purple mix.
      expect(primary.b, greaterThan(primary.r));
      expect(primary.g, greaterThan(0.6));
    });

    test('brand gradient runs sky-blue → emerald-green', () {
      expect(BentoColors.brandGradient.first, const Color(0xFF0EA5E9));
      expect(BentoColors.brandGradient.last, const Color(0xFF22C55E));
      expect(BentoColors.brandGradientDark.first, const Color(0xFF38BDF8));
      expect(BentoColors.brandGradientDark.last, const Color(0xFF34D399));
    });
  });

  group('Bento Glass widget smoke checks', () {
    testWidgets('floating pill dock shows 5 tabs in the approved order', (tester) async {
      await _pumpApp(tester);
      const labels = ['دیکته', 'مدل‌ها', 'تاریخچه', 'واژه‌نامه', 'تنظیمات'];
      final xs = <double>[];
      for (final l in labels) {
        expect(find.text(l), findsOneWidget);
        xs.add(tester.getCenter(find.text(l)).dx);
      }
      // RTL layout: the first tab (دیکته) sits on the right, each next one further left.
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], lessThan(xs[i - 1]));
      }
      expect(find.byType(BackdropFilter), findsOneWidget);
    });

    testWidgets('History screen has the search bar, filter pills and snippets switch', (tester) async {
      await _pumpApp(tester);
      await tester.tap(find.text('تاریخچه'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('history-search-field')), findsOneWidget);
      expect(find.text('جست‌وجو در رونویسی‌ها…'), findsOneWidget);
      expect(find.text('همه'), findsOneWidget);
      expect(find.text('دارای صدا'), findsOneWidget);
      expect(find.text('فایل صوتی'), findsOneWidget);
      expect(find.text('جدیدترین'), findsOneWidget);
      expect(find.text('تاریخچه'), findsWidgets);
      expect(find.text('میان‌برهای صوتی'), findsOneWidget);

      // Typing in the search bar updates the provider query after the ~200 ms debounce.
      await tester.enterText(find.byKey(const ValueKey('history-search-field')), 'گزارش');
      await tester.pump(const Duration(milliseconds: 260));
      final container = ProviderScope.containerOf(tester.element(find.byType(AppShell)));
      expect(container.read(historyProvider).query, 'گزارش');

      // Tapping a filter pill switches the provider filter.
      await tester.tap(find.text('دارای صدا'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(historyProvider).filter, HistoryFilter.withAudio);

      // The snippets segment is reachable and shows its add button.
      await tester.tap(find.text('میان‌برهای صوتی'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('افزودن'), findsOneWidget);
    });

    testWidgets('Dictionary screen shows Bento search, add-word pill and word-pair section', (tester) async {
      await _pumpApp(tester);
      await tester.tap(find.text('واژه‌نامه'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('dictionary-search-field')), findsOneWidget);
      expect(find.text('جست‌وجو در واژگان و اصطلاحات…'), findsOneWidget);
      expect(find.text('فایل‌های واژه‌نامه'), findsOneWidget);
      expect(find.text('افزودن واژه'), findsOneWidget);
      expect(find.text('خروجی قواعد دستی'), findsOneWidget);
      expect(find.text('افزودن فایل واژه‌نامه'), findsOneWidget);
    });

    testWidgets('Settings shows visual theme previews and switches to dark mode', (tester) async {
      await _pumpApp(tester);
      await tester.tap(find.text('تنظیمات'));
      await tester.pump(const Duration(milliseconds: 400));

      final scrollable = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(find.text('خودکار'), 260, scrollable: scrollable.first, maxScrolls: 30);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('خودکار'), findsOneWidget);
      expect(find.text('روشن'), findsOneWidget);
      expect(find.text('تاریک'), findsOneWidget);

      await tester.ensureVisible(find.text('تاریک'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('تاریک'));
      await tester.pump(const Duration(milliseconds: 200));
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.themeMode, ThemeMode.dark);
    });

    testWidgets('Dictation Studio uses the compact Bento segmented modes and hero card', (tester) async {
      await _pumpApp(tester);
      expect(find.text('زنده'), findsOneWidget);
      expect(find.text('فایل'), findsOneWidget);
      expect(find.text('استریمینگ'), findsOneWidget);
      // Idle mini Bento cards (Active model + Quick stats).
      expect(find.text('مدل فعال'), findsOneWidget);
      expect(find.text('آمار سریع'), findsOneWidget);
      // Compact BentoCard surfaces exist on the studio screen.
      expect(find.byType(BentoCard), findsWidgets);
    });

    testWidgets('all five tabs lay out without overflow on a compact 360dp-wide phone', (tester) async {
      // A typical small Android phone: 1080 px / 3.0 = 360 dp wide, 800 dp tall.
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      for (final tab in const ['مدل‌ها', 'تاریخچه', 'واژه‌نامه', 'تنظیمات', 'دیکته']) {
        await tester.tap(find.text(tab));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'tab $tab overflowed at 360dp');
      }
    });
  });
}
