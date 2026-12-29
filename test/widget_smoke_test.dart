import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/dictionary_screen.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/settings_screen.dart';

void main() {
  testWidgets('VoiceAcceptApp renders Dictation Studio and switches all five tabs', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Tab 1: Dictation Studio
    expect(find.text('استودیوی دیکته'), findsOneWidget);
    expect(find.text('متن رونویسی'), findsOneWidget);

    // Tab 2: Model Hub
    await tester.tap(find.text('مدل‌ها'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('مرکز مدل'), findsOneWidget);
    expect(find.text('پک‌ها'), findsOneWidget);
    expect(find.text('نصب‌شده‌ها'), findsOneWidget);

    // Tab 3: Dictionary
    await tester.tap(find.text('واژه‌نامه'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('واژه‌نامه و اصطلاحات'), findsOneWidget);
    expect(find.text('فایل‌های واژه‌نامه'), findsOneWidget);
    // v2.1.1: the file + manual-rule cards sit above the language section, so
    // scroll the dictionary list to reach it.
    final dictScrollable = find.descendant(
      of: find.byType(DictionaryScreen),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(find.text('حالت زبان'), 260,
        scrollable: dictScrollable.first, maxScrolls: 30);
    expect(find.text('حالت زبان'), findsWidgets);

    // Tab 4: History & snippets
    await tester.tap(find.text('تاریخچه'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تاریخچه و میان‌برها'), findsOneWidget);

    // Tab 5: Settings
    await tester.tap(find.text('تنظیمات'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('تنظیمات و یکپارچگی سیستم'), findsOneWidget);
    expect(find.text('راه‌اندازی اندروید'), findsOneWidget);
  });

  testWidgets('Dictation Studio shows empty-state hint and language/model pills', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('انتخاب مدل'), findsOneWidget);
    expect(find.text('خودکار (ترکیبی)'), findsOneWidget);
    expect(find.textContaining('میکروفن را بزنید'), findsOneWidget);
  });

  testWidgets('Studio: three-mode segmented control switches modes and toolbar is present', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Mode segments
    expect(find.text('زنده'), findsOneWidget);
    expect(find.text('فایل'), findsOneWidget);
    expect(find.text('استریمینگ'), findsOneWidget);

    // v1.8.0 editor toolbar: word counter + one compact grouped toolbar.
    expect(find.text('0 واژه'), findsOneWidget);
    expect(find.text('0 نویسه'), findsOneWidget);
    expect(find.byTooltip('واگرد'), findsOneWidget);
    expect(find.byTooltip('ازنو'), findsOneWidget);
    expect(find.text('خروجی'), findsOneWidget);
    expect(find.text('قالب‌بندی'), findsOneWidget);
    expect(find.text('ویرایش'), findsOneWidget);
    expect(find.text('پاک‌کردن'), findsOneWidget);
    // Tools live inside the grouped menus (no longer scattered on the card):
    await tester.tap(find.text('ویرایش'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('کپی سریع'), findsOneWidget);
    expect(find.text('بریدن'), findsOneWidget);
    expect(find.text('ویرایش متن'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pump(const Duration(milliseconds: 400));

    // Switch to File mode
    await tester.tap(find.text('فایل'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('رونویسی فایل صوتی'), findsWidgets);
    expect(find.text('انتخاب فایل صوتی'), findsWidgets);

    // Switch to Streaming mode
    await tester.tap(find.text('استریمینگ'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('حالت استریمینگ'), findsOneWidget);
    // v2.1.1: the bottom «شروع استریم / شروع ضبط» bar and its timer were removed
    // from the first screen; the round studio mic button remains the main control.
    expect(find.text('شروع استریم'), findsNothing);
    expect(find.text('شروع ضبط'), findsNothing);
  });

  testWidgets('Settings: per-section reset buttons, bubble mode and encrypted backup cards', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('تنظیمات'));
    await tester.pump(const Duration(milliseconds: 500));

    // Scroll through the settings list looking for the key sections.
    final settingsScrollable = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(Scrollable),
    );
    Future<void> scrollTo(String text) async {
      await tester.scrollUntilVisible(find.text(text), 320, scrollable: settingsScrollable.first, maxScrolls: 60);
      await tester.pump(const Duration(milliseconds: 100));
    }

    await scrollTo('حباب شناور و کیبورد');
    expect(find.text('حباب همیشه روی صفحه فعال است'), findsOneWidget);
    expect(find.textContaining('FloatingBubbleService'), findsWidgets);
    expect(find.textContaining('Android 17 / HyperOS'), findsOneWidget);

    await scrollTo('موتور و صدا (Audio / VAD / Engine)');
    expect(find.byTooltip('بروزرسانی وضعیت'), findsOneWidget);
    expect(find.text('بازنشانی به پیش‌فرض'), findsWidgets);

    await scrollTo('پشتیبان‌گیری رمزگذاری‌شده');
    expect(find.text('خروجی رمزگذاری‌شده'), findsOneWidget);
    expect(find.text('بازیابی از پشتیبان'), findsOneWidget);

    await scrollTo('بازنشانی همهٔ تنظیمات');
    expect(find.text('بازنشانی همهٔ تنظیمات'), findsOneWidget);
  });
}
