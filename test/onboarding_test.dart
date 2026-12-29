import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/providers.dart';

void main() {
  testWidgets('first-run onboarding shows 3 steps and skip opens the studio', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialSettingsProvider.overrideWithValue(const AppSettings().copyWith(tutorialDone: false)),
        ],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    // Step 1: language
    expect(find.textContaining('زبان دیکته را انتخاب کنید'), findsOneWidget);
    expect(find.text('رد کردن'), findsOneWidget);

    // Next → step 2 (model download)
    await tester.tap(find.text('بعدی'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    // v2.2.0: onboarding now recommends Telegram's official Persian + English
    // Mixed pack (fa.tzf) and offers the optional en-ru-uk companion.
    expect(find.textContaining('مدل آفلاین «فارسی + انگلیسی ترکیبی» را دانلود کنید'), findsOneWidget);
    expect(find.text('دریافت مدل پیشنهادی (‎fa.tzf)'), findsOneWidget);
    expect(find.textContaining('‎fa.tzf'), findsWidgets);
    expect(find.textContaining('en-ru-uk'), findsWidgets);

    // Next → step 3 (keyboard)
    await tester.tap(find.text('بعدی'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.textContaining('کیبورد صوتی را فعال کنید'), findsOneWidget);
    expect(find.text('شروع استفاده'), findsOneWidget);

    // Skip → settings.tutorialDone becomes true and studio appears.
    await tester.tap(find.text('رد کردن'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('استودیوی دیکته'), findsOneWidget);
  });

  testWidgets('finishing step 3 also closes onboarding', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.25;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialSettingsProvider.overrideWithValue(const AppSettings().copyWith(tutorialDone: false)),
        ],
        child: const VoiceAcceptApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('بعدی'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tap(find.text('بعدی'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    await tester.tap(find.text('شروع استفاده'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('استودیوی دیکته'), findsOneWidget);
  });
}
