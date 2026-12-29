import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/hf_hub/curated_packs.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/mixed_asr_pipeline.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/settings_screen.dart';
import 'package:voiceaccept/ui/widgets/app_widgets.dart';
import 'package:voiceaccept/update/app_version.dart';

void main() {
  group('v2.2.0 version', () {
    test('AppVersion is 2.2.0+20 and matches pubspec, About text, Runner.rc, installer, build script', () {
      expect(AppVersion.version, '2.2.0');
      expect(AppVersion.build, 20);
      expect(AppVersion.full, '2.2.0+20');
      expect(File('pubspec.yaml').readAsStringSync(), contains('version: 2.2.0+20'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.2.0'));
      expect(settings, contains('نسخهٔ 2.2.0 (build 20)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,2,0,20'));
      expect(rc, contains('#define VERSION_AS_STRING "2.2.0"'));
      final iss = File('windows/installer/voiceaccept.iss').readAsStringSync();
      expect(iss, contains('#define AppVersion "2.2.0"'));
      expect(File('build-apk.sh').readAsStringSync(), contains('VERSION=2.2.0'));
    });
  });

  group('v2.2.0 Smart Mixed pipeline wiring', () {
    test('engine config carries the Smart Mixed switch and companion path', () {
      const cfg = EngineConfig();
      expect(cfg.smartMixedEnabled, isFalse);
      expect(cfg.companionModelPath, isNull);
      const on = EngineConfig(smartMixedEnabled: true, companionModelPath: '/m/en-ru-uk.tzf');
      expect(on.smartMixedEnabled, isTrue);
      expect(on.companionModelPath, '/m/en-ru-uk.tzf');
    });

    test('Dart engines (Android channel + desktop FFI) use the shared pipeline', () {
      final android = File('lib/inference/tiny_asr_engine.dart').readAsStringSync();
      expect(android, contains("import 'mixed_asr_pipeline.dart';"));
      expect(android, contains('MixedAsrPipeline('));
      expect(android, contains('_ensureCompanion('));
      expect(android, contains('lidSpeechMs'));
      final desktop = File('lib/inference/desktop_native_engines.dart').readAsStringSync();
      expect(desktop, contains("import 'mixed_asr_pipeline.dart';"));
      expect(desktop, contains('MixedAsrPipeline('));
      expect(desktop, contains('_ensureCompanion('));
      final providers = File('lib/ui/providers.dart').readAsStringSync();
      expect(providers, contains('MixedAsrCompanion.appliesTo(selected)'));
      expect(providers, contains('companionModelPath: companionPath'));
    });

    test('native bridge exposes VAD speech milliseconds (JNI + Kotlin)', () {
      final jni = File('android/app/src/main/cpp/tinyasr_jni.cpp').readAsStringSync();
      expect(jni, contains('nativeLidSpeechMs'));
      expect(jni, contains('tinylid_speech('));
      final kt = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/TinyAsrNative.kt').readAsStringSync();
      expect(kt, contains('external fun nativeLidSpeechMs(handle: Long, samples: FloatArray): Int'));
      final bridge =
          File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/TinyAsrBridge.kt').readAsStringSync();
      expect(bridge, contains('"lidSpeechMs" ->'));
    });

    test('AppSettings.smartMixedEnabled defaults on, round-trips JSON and resets with the engine section', () {
      const d = AppSettings();
      expect(d.smartMixedEnabled, isTrue);
      final off = d.copyWith(smartMixedEnabled: false);
      expect(off.smartMixedEnabled, isFalse);
      final decoded = AppSettings.fromJson(jsonDecode(jsonEncode(off.toJson())) as Map<String, Object?>);
      expect(decoded.smartMixedEnabled, isFalse);
      // old settings without the key migrate to the default (on)
      final legacy = Map<String, Object?>.of(d.toJson())..remove('smartMixedEnabled');
      expect(AppSettings.fromJson(legacy).smartMixedEnabled, isTrue);
      // resetting the engine/audio section restores the default
      expect(off.resetSection(SettingsSection.engineAudio).smartMixedEnabled, isTrue);
    });

    test('judge pack path and companion selection helpers', () {
      expect(MixedAsrCompanion.isJudgePackPath('/models/fa.tzf.gz'), isTrue);
      expect(MixedAsrCompanion.isJudgePackPath('/models/en-ru-uk.tzf'), isFalse);
    });
  });

  group('v2.2.0 Model Hub ordering', () {
    test('fa.tzf mixed pack is the very first curated pack; en-ru-uk companion next', () {
      expect(curatedPacks.first.id, 'tinyasr-fa-tzf');
      expect(curatedPacks.first.fileName, 'fa.tzf.gz');
      expect(curatedPacks.first.repoId, 'TelegramMessenger/TinyASR');
      expect(curatedPacks.first.tags, contains('پیشنهادی'));
      expect(curatedPacks[1].id, 'tinyasr-en-ru-uk-tzf');
      expect(curatedPacks[1].fileName, 'en-ru-uk.tzf.gz');
      expect(curatedPacks[1].repoId, 'TelegramMessenger/TinyASR');
      expect(curatedPacks[1].language, 'en');

      final tiny = curatedPacks.where((p) => p.section == 'tinyasr').toList();
      expect(tiny.first.id, 'tinyasr-fa-tzf');
      expect(tiny[1].id, 'tinyasr-en-ru-uk-tzf');
      // Lombalo bilingual mode is kept for users who already rely on it.
      expect(tiny.any((p) => p.id == 'lombalo-persian-tzf'), isTrue);
    });

    test('model hub TinyASR header mentions fa.tzf and en-ru-uk', () {
      final hub = File('lib/ui/model_hub_screen.dart').readAsStringSync();
      expect(hub, contains('‎fa.tzf (فارسی + انگلیسی ترکیبی)'));
      expect(hub, contains('‎en-ru-uk'));
    });
  });

  group('v2.2.0 onboarding recommendation', () {
    testWidgets('onboarding step 2 recommends fa.tzf and offers the optional en-ru-uk companion', (tester) async {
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

      expect(find.textContaining('فارسی + انگلیسی ترکیبی'), findsWidgets);
      expect(find.text('دریافت مدل پیشنهادی (‎fa.tzf)'), findsOneWidget);
      expect(find.text('دریافت پک همراه انگلیسی ‎en-ru-uk (اختیاری)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.2.0 tabbed Settings', () {
    testWidgets('five compact tabs; the Smart Mixed switch flips the setting', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const VoiceAcceptApp()),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('تنظیمات'));
      await tester.pump(const Duration(milliseconds: 500));

      // 5 tab pills, compact.
      for (final label in ['عمومی', 'مدل و موتور', 'دستگاه و حباب', 'حریم خصوصی', 'درباره']) {
        expect(find.text(label), findsWidgets, reason: 'tab $label');
      }
      // Tab 0 = general: theme + language, not the engine sliders.
      expect(find.text('زبان و ظاهر (Language / Theme)'), findsOneWidget);
      expect(find.text('موتور و صدا (Audio / VAD / Engine)'), findsNothing);

      // Tab 1 = model & engine: Smart Mixed card + engine sliders + network.
      await tester.tap(find.text('مدل و موتور'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('دوزبانهٔ هوشمند فارسی + انگلیسی (‎fa.tzf)'), findsOneWidget);
      expect(find.text('حالت دوزبانهٔ هوشمند فعال باشد'), findsOneWidget);
      // the Smart Mixed card is the first card of the engine tab
      expect(find.byType(MiniTag), findsWidgets);
      expect(container.read(settingsProvider).smartMixedEnabled, isTrue);

      await tester.tap(find.text('حالت دوزبانهٔ هوشمند فعال باشد'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(container.read(settingsProvider).smartMixedEnabled, isFalse);

      // Tab 2 = device & bubble, tab 3 = privacy, tab 4 = about.
      final listScroll = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      );
      Future<void> scrollTo(Finder target) async {
        await tester.scrollUntilVisible(target, 300, scrollable: listScroll.first, maxScrolls: 60);
        await tester.pump(const Duration(milliseconds: 120));
      }

      await tester.tap(find.text('دستگاه و حباب'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('راه‌اندازی اندروید'), findsOneWidget);
      await scrollTo(find.text('حباب شناور و کیبورد'));
      expect(find.text('حباب شناور و کیبورد'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('حریم خصوصی'));
      await tester.pump(const Duration(milliseconds: 350));
      await scrollTo(find.text('پشتیبان‌گیری رمزگذاری‌شده'));
      expect(find.text('پشتیبان‌گیری رمزگذاری‌شده'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('درباره'));
      await tester.pump(const Duration(milliseconds: 350));
      await scrollTo(find.textContaining('VoiceAccept 2.2.0'));
      expect(find.textContaining('VoiceAccept 2.2.0'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('narrow 360×740 phone: tab bar wraps without overflow', (tester) async {
      tester.view.physicalSize = const Size(720, 1480);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('تنظیمات'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      expect(find.byType(MiniTag), findsNothing); // general tab has no MiniTag overflow risk
      for (final label in ['عمومی', 'مدل و موتور', 'دستگاه و حباب', 'حریم خصوصی', 'درباره']) {
        expect(find.text(label), findsWidgets);
      }
      await tester.tap(find.text('مدل و موتور'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      expect(find.text('حالت دوزبانهٔ هوشمند فعال باشد'), findsOneWidget);
    });
  });
}
