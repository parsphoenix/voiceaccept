import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/core/theme.dart';
import 'package:voiceaccept/editor/export_saver.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/focus_dictation_screen.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/settings_screen.dart';
import 'package:voiceaccept/ui/widgets/desktop_frame.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('voiceaccept_desktop_ui_');
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  // -------------------------------------------------------------------------
  // Desktop export path helper
  // -------------------------------------------------------------------------
  group('ExportSaver desktop export path helper', () {
    test('saves text and bytes into the desktop export folder and reports the exact path', () async {
      final exportRoot = Directory(p.join(tmp.path, 'Downloads', 'VoiceAccept'));
      final textPath = await ExportSaver.saveText(
        'متن خروجی',
        fileName: 'voiceaccept_20261227_210000.txt',
        support: DesktopPlatformSupport.linux,
        desktopDirResolver: () async => exportRoot,
      );
      expect(textPath, isNotNull);
      expect(textPath, p.join(exportRoot.path, 'voiceaccept_20261227_210000.txt'));
      expect(await File(textPath!).readAsString(), 'متن خروجی');

      final bytesPath = await ExportSaver.saveBytes(
        [1, 2, 3, 4],
        fileName: 'سند.docx',
        support: DesktopPlatformSupport.windows,
        desktopDirResolver: () async => exportRoot,
      );
      expect(await File(bytesPath!).readAsBytes(), [1, 2, 3, 4]);

      // Non-export subfolders (backups) nest below the export root.
      final backupPath = await ExportSaver.saveBytes(
        [9, 9],
        fileName: 'voiceaccept_backup_1.vab',
        subdir: 'backups',
        support: DesktopPlatformSupport.linux,
        desktopDirResolver: () async => exportRoot,
      );
      expect(backupPath, p.join(exportRoot.path, 'backups', 'voiceaccept_backup_1.vab'));
      expect(await File(backupPath!).exists(), isTrue);
    });

    test('avoids overwriting when asked and sanitizes unsafe names', () async {
      final root = Directory(p.join(tmp.path, 'out'));
      final first = await ExportSaver.saveText(
        'یک',
        fileName: 'نام:بد/خطرناک?.srt',
        support: DesktopPlatformSupport.linux,
        desktopDirResolver: () async => root,
      );
      expect(first, isNotNull);
      expect(p.basename(first!), isNot(contains('/')));
      expect(p.basename(first), isNot(contains(':')));
      expect(await File(first).readAsString(), 'یک');

      final second = await ExportSaver.saveText(
        'دو',
        fileName: 'نام:بد/خطرناک?.srt',
        avoidOverwrite: true,
        support: DesktopPlatformSupport.linux,
        desktopDirResolver: () async => root,
      );
      expect(second, isNotNull);
      expect(second, isNot(first));
      expect(await File(first).readAsString(), 'یک', reason: 'first export untouched');
      expect(await File(second!).readAsString(), 'دو');

      expect(ExportSaver.safeFileName('   '), 'voiceaccept');
      expect(ExportSaver.timestamp(DateTime(2026, 12, 27, 21, 5, 9)), '20261227_210509');
    });

    test('Android branch keeps <app documents>/exports and returns null without a base dir', () async {
      final base = Directory(p.join(tmp.path, 'android_docs'))..createSync();
      final path = await ExportSaver.saveText(
        'سلام',
        fileName: 'out.txt',
        support: DesktopPlatformSupport.android,
        androidBaseDir: () async => base.path,
      );
      expect(path, p.join(base.path, 'exports', 'out.txt'));
      expect(await File(path!).exists(), isTrue);

      final none = await ExportSaver.saveText(
        'سلام',
        fileName: 'out.txt',
        support: DesktopPlatformSupport.android,
        androidBaseDir: () async => null,
      );
      expect(none, isNull);
      // The desktop resolver is never consulted on Android.
      var desktopCalled = false;
      final none2 = await ExportSaver.saveBytes(
        [1],
        fileName: 'x.bin',
        support: DesktopPlatformSupport.android,
        androidBaseDir: () async => null,
        desktopDirResolver: () async {
          desktopCalled = true;
          return tmp;
        },
      );
      expect(none2, isNull);
      expect(desktopCalled, isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // Responsive desktop layout (1440×900 and 1920×1080, light & dark)
  // -------------------------------------------------------------------------
  group('Responsive desktop layout', () {
    Future<void> pumpApp(WidgetTester tester, {required Size size, String themeMode = 'light', bool tutorialDone = true}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(
              const AppSettings().copyWith(tutorialDone: tutorialDone, themeMode: themeMode),
            ),
          ],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
    }

    testWidgets('1440×900 light: centered ≤1080 content, compact dock ≤640, no overflow on all tabs', (tester) async {
      await pumpApp(tester, size: const Size(1440, 900));
      expect(tester.takeException(), isNull);

      final content = find.byKey(const ValueKey('desktop-content-frame'));
      expect(content, findsOneWidget);
      final contentSize = tester.getSize(content);
      expect(contentSize.width, lessThanOrEqualTo(DesktopContentFrame.contentMaxWidth));
      expect(contentSize.width, 1080);
      // Centered horizontally.
      final contentRect = tester.getRect(content);
      expect(contentRect.center.dx, closeTo(720, 1.0));

      final dock = find.byKey(const ValueKey('desktop-dock-frame'));
      expect(dock, findsOneWidget);
      expect(tester.getSize(dock).width, lessThanOrEqualTo(DesktopContentFrame.dockMaxWidth));
      expect(tester.getSize(dock).width, 640);

      // Desktop studio: Android bubble switch replaced by an «فقط اندروید» badge.
      expect(find.byKey(const ValueKey('bubble-quick-switch')), findsNothing);
      expect(find.text('فقط اندروید'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Walk through every tab on the desktop window size — no overflow.
      for (final label in ['مدل‌ها', 'تاریخچه', 'واژه‌نامه', 'تنظیمات', 'دیکته']) {
        await tester.tap(find.text(label).last);
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull, reason: 'tab $label');
      }
    });

    testWidgets('1440×900 dark: same desktop layout without overflow', (tester) async {
      await pumpApp(tester, size: const Size(1440, 900), themeMode: 'dark');
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byKey(const ValueKey('desktop-content-frame'))).width, 1080);
      expect(find.text('استودیوی دیکته'), findsOneWidget);
      expect(find.byKey(const ValueKey('bubble-quick-switch')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1920×1080: content and dock stay capped on very wide windows', (tester) async {
      await pumpApp(tester, size: const Size(1920, 1080));
      expect(tester.takeException(), isNull);
      final contentRect = tester.getRect(find.byKey(const ValueKey('desktop-content-frame')));
      expect(contentRect.width, 1080);
      expect(contentRect.center.dx, closeTo(960, 1.0));
      final dockRect = tester.getRect(find.byKey(const ValueKey('desktop-dock-frame')));
      expect(dockRect.width, 640);
      expect(dockRect.center.dx, closeTo(960, 1.0));
    });

    testWidgets('Desktop Settings replaces the Android setup wizard with the desktop capability card', (tester) async {
      await pumpApp(tester, size: const Size(1440, 900));
      await tester.tap(find.text('تنظیمات').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      // v2.2.0: desktop setup/device cards live in the «دستگاه و حباب» tab.
      await tester.tap(find.text('دستگاه و حباب'));
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('راه‌اندازی اندروید'), findsNothing);
      expect(find.textContaining('راه‌اندازی دسکتاپ'), findsOneWidget);
      expect(find.textContaining('کیبورد IME، حباب شناور، کاشی Quick Settings و سرویس Accessibility فقط اندروید هستند'),
          findsWidgets);

      final settingsScrollable = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(find.text('حباب شناور و کیبورد'), 320,
          scrollable: settingsScrollable.first, maxScrolls: 40);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('حباب شناور و کیبورد'), findsOneWidget);
      expect(find.text('فقط اندروید'), findsWidgets);
      expect(find.text('این بخش روی دسکتاپ غیرفعال است'), findsOneWidget);
      // No Android-only switches on desktop.
      expect(find.text('کاشی تنظیمات سریع'), findsNothing);
      // v2.2.0: the engine switches live on the «مدل و موتور» tab.
      await tester.tap(find.text('مدل و موتور'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(SwitchListTile), findsWidgets); // unrelated engine switches still exist
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desktop onboarding step 3 explains desktop features instead of the Android keyboard', (tester) async {
      await pumpApp(tester, size: const Size(1440, 900), tutorialDone: false);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('بعدی'));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      await tester.tap(find.text('بعدی'));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(find.textContaining('آمادهٔ شروع روی دسکتاپ'), findsOneWidget);
      expect(find.text('فعال‌سازی کیبورد'), findsNothing);
      expect(find.textContaining('whisper-cli'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('شروع استفاده'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('استودیوی دیکته'), findsOneWidget);
    });

    testWidgets('Desktop Focus View at 1440×900 is spacious and capped at 940 px', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const Directionality(textDirection: TextDirection.rtl, child: FocusDictationScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      final frame = find.byKey(const ValueKey('focus-content-frame'));
      expect(frame, findsOneWidget);
      expect(tester.getSize(frame).width, lessThanOrEqualTo(DesktopContentFrame.focusMaxWidth));
      expect(tester.getSize(frame).width, 940);
      expect(find.byKey(const ValueKey('focus-transcription-box')), findsOneWidget);
      expect(find.text('حالت تمرکز'), findsOneWidget);
    });
  });
}
