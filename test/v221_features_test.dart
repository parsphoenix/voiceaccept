import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/inference/lombalo_bilingual.dart';
import 'package:voiceaccept/inference/mixed_asr_pipeline.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/theme/bento_theme.dart';
import 'package:voiceaccept/ui/widgets/waveform_view.dart';
import 'package:voiceaccept/update/app_version.dart';

class _FakeModels extends ModelsNotifier {
  final List<InstalledModel> initial;
  _FakeModels(this.initial);

  @override
  List<InstalledModel> build() => initial;

  @override
  Future<void> load() async {}
}

class _FakeRuntime implements MixedAsrRuntime {
  final Set<String> langs;
  Future<MixedDecodeResult> Function(Float32List audio, String lang) onDecode;
  Future<int> Function(Float32List audio) onSpeech;
  final List<(String, int)> decodeCalls = [];

  _FakeRuntime({
    this.langs = const {'fa', 'en'},
    required this.onDecode,
    Future<int> Function(Float32List)? onSpeech,
  }) : onSpeech = onSpeech ?? ((a) async => a.length * 1000 ~/ 16000);

  @override
  bool supports(String lang) => langs.contains(lang);

  @override
  bool isJudgePack(String lang) => lang == 'fa';

  @override
  Future<MixedLid?> detect(Float32List audio, List<String> candidates) async => null;

  @override
  Future<int> speechMs(Float32List audio) => onSpeech(audio);

  @override
  Future<MixedDecodeResult> decode(Float32List audio, String lang) {
    decodeCalls.add((lang, audio.length));
    return onDecode(audio, lang);
  }
}

Float32List _audio(int ms) => Float32List(16000 * ms ~/ 1000)..fillRange(0, 16000 * ms ~/ 1000, 0.1);

MixedWord _w(String text, double start, double end) => MixedWord(text, start: start, end: end);

InstalledModel _model(String id, String path, {String runtime = 'tinyAsr', String format = 'tzf', double? rtf = 0.2}) =>
    InstalledModel(
      id: id,
      displayName: path.split('/').last,
      path: path,
      format: format,
      runtime: runtime,
      sizeBytes: 34 * 1024 * 1024,
      installedAtMs: 0,
      lastRtf: rtf,
      supported: true,
    );

final _judge = _model('tg::fa', '/data/models/TelegramMessenger_TinyASR/models_fa.tzf.gz/fa.tzf.gz');
final _companion =
    _model('tg::en-ru-uk', '/data/models/TelegramMessenger_TinyASR/models_en-ru-uk.tzf.gz/en-ru-uk.tzf.gz');

void main() {
  group('v2.2.1 version', () {
    test('AppVersion is 2.2.1+21 and matches pubspec, About text, Runner.rc, installer, build script', () {
      expect(AppVersion.version, '2.2.1');
      expect(AppVersion.build, 21);
      expect(AppVersion.full, '2.2.1+21');
      expect(File('pubspec.yaml').readAsStringSync(), contains('version: 2.2.1+21'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.2.1'));
      expect(settings, contains('نسخهٔ 2.2.1 (build 21)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,2,1,21'));
      expect(rc, contains('#define VERSION_AS_STRING "2.2.1"'));
      final iss = File('windows/installer/voiceaccept.iss').readAsStringSync();
      expect(iss, contains('#define AppVersion "2.2.1"'));
      expect(File('build-apk.sh').readAsStringSync(), contains('VERSION=2.2.1'));
    });
  });

  group('v2.2.1 Smart Mixed fixes', () {
    test('accurate passes use at least TinyASR DEFAULT_BEAM (4) and accurateBeam is 4', () {
      expect(MixedAsr.accurateBeam, 4);
      final android = File('lib/inference/tiny_asr_engine.dart').readAsStringSync();
      expect(android, contains('MixedAsr.accurateBeam'));
      final desktop = File('lib/inference/desktop_native_engines.dart').readAsStringSync();
      expect(desktop, contains('MixedAsr.accurateBeam'));
    });

    test('native wrappers: beam<=0 means 4 and 0.4s trailing silence is pushed before finish', () {
      final jni = File('android/app/src/main/cpp/tinyasr_jni.cpp').readAsStringSync();
      expect(jni, contains('std::min<int>(beams, 16) : 4)'));
      expect(jni, contains('kTailSilence(6400, 0.0f)'));
      expect(jni, contains('tinyasr_file_push(f, kTailSilence.data(), kTailSilence.size());'));
      final capi = File('desktop/native/tinyasr/voicetinyasr_capi.cpp').readAsStringSync();
      expect(capi, contains('(beam_size > 16 ? 16 : beam_size) : 4'));
      expect(capi, contains('kTailSilence[6400]'));
      expect(capi, contains('tinylid.h'));
      expect(capi, contains('va_tinylid_init'));
      expect(capi, contains('va_tinylid_detect'));
      expect(capi, contains('va_tinylid_speech_ms'));
      expect(File('desktop/native/tinyasr/tinylid.h').existsSync(), isTrue);
      final desktop = File('lib/inference/desktop_native_engines.dart').readAsStringSync();
      expect(desktop, contains('va_tinylid_init'));
      expect(desktop, contains('va_tinylid_detect'));
      expect(desktop, contains('va_tinylid_speech_ms'));
      expect(desktop, contains('findTinylid'));
    });

    test('second ear retries a trimmed slice when the companion returns nothing', () async {
      final audio = _audio(4000);
      final rt = _FakeRuntime(
        onDecode: (a, l) async => l == 'en' && a.length < 30000
            ? MixedDecodeResult(text: 'GitHub', words: [_w('GitHub', 0.1, 0.4)], language: 'en')
            : const MixedDecodeResult(text: '', words: []),
      );
      final words = <MixedWord>[_w('امروز', 0.1, 0.5), _w('خوب', 2.6, 3.9)];
      await MixedAsrPipeline(rt).secondEar(audio, 'fa', words);
      expect(words.map((e) => e.text).toList(), ['امروز', 'GitHub', 'خوب']);
      // original hole slice + one trimmed retry on the companion
      expect(rt.decodeCalls.where((c) => c.$1 == 'en').length, 2);
    });

    test('second ear falls back to the script judge when the companion stays empty', () async {
      final audio = _audio(4000);
      final rt = _FakeRuntime(
        onDecode: (a, l) async => l == 'fa'
            ? MixedDecodeResult(text: 'However', words: [_w('However', 0.1, 0.4)], language: 'fa')
            : const MixedDecodeResult(text: '', words: []),
      );
      final words = <MixedWord>[_w('امروز', 0.1, 0.5), _w('خوب', 2.6, 3.9)];
      await MixedAsrPipeline(rt).secondEar(audio, 'fa', words);
      expect(words.map((e) => e.text).toList(), ['امروز', 'However', 'خوب']);
      expect(rt.decodeCalls.any((c) => c.$1 == 'fa'), isTrue);
    });

    test('without a companion the fa.tzf judge itself fills English holes in Persian speech', () async {
      final audio = _audio(4000);
      final rt = _FakeRuntime(
        langs: const {'fa'},
        onDecode: (a, l) async => l == 'fa'
            ? MixedDecodeResult(text: 'GitHub سلام', words: [_w('GitHub', 0.1, 0.4), _w('سلام', 0.4, 0.7)], language: 'fa')
            : const MixedDecodeResult(text: '', words: []),
      );
      final words = <MixedWord>[_w('امروز', 0.1, 0.5), _w('خوب', 2.6, 3.9)];
      await MixedAsrPipeline(rt).secondEar(audio, 'fa', words);
      // Latin word from the judge is kept, the Persian one is not duplicated
      expect(words.map((e) => e.text).toList(), ['امروز', 'GitHub', 'خوب']);
    });

    test('selecting a non-Lombalo model turns a stale Lombalo mode off; stale flag never disables smart mixed', () {
      final providers = File('lib/ui/providers.dart').readAsStringSync();
      expect(providers, contains('LombaloBilingual.isLombaloModel(model)'));
      expect(providers, contains('_lombaloActiveFor'));
      final disabled = LombaloBilingual.disable(const AppSettings(
        lombaloBilingualEnabled: true,
        lombaloPrevModelId: 'x',
        lombaloPrevLanguageMode: 'codeSwitch',
        lombaloPrevBeamSize: 1,
      ));
      expect(disabled.lombaloBilingualEnabled, isFalse);
      expect(disabled.languageMode, 'codeSwitch');
    });
  });

  group('v2.2.1 home screen cleanup', () {
    test('home source has no share AppBar button and no Lombalo chip/banner', () {
      final screen = File('lib/ui/dictation_studio_screen.dart').readAsStringSync();
      expect(screen, isNot(contains("icon: 'share'")));
      expect(screen, isNot(contains('لومبالو دوزبانه')));
      expect(screen, isNot(contains('lombalo-bilingual-chip')));
      expect(screen, isNot(contains('_toggleLombaloBilingual')));
      // sharing stays available from the toolbar/keyboard path
      expect(screen, contains('Future<void> _share()'));
    });

    testWidgets('home renders without the Lombalo chip and without the share AppBar button', (tester) async {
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
      expect(find.byTooltip('اشتراک‌گذاری'), findsNothing);
      expect(find.text('لومبالو دوزبانه'), findsNothing);
      expect(find.byKey(const ValueKey('lombalo-bilingual-chip')), findsNothing);
      expect(find.byTooltip('واگرد'), findsOneWidget);
      expect(find.byTooltip('ازنو'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('v2.2.1 SnackBar contrast', () {
    test('dark theme snack bar: light surface + near-black text; light theme the reverse', () {
      final dark = AppTheme.dark().snackBarTheme;
      expect(dark.backgroundColor, const Color(0xFFF1F5F9));
      expect(dark.contentTextStyle?.color, const Color(0xFF0F172A));
      expect(dark.actionTextColor, isNotNull);
      final light = AppTheme.light().snackBarTheme;
      expect(light.backgroundColor, const Color(0xFF0F172A));
      expect(light.contentTextStyle?.color, const Color(0xFFF8FAFC));
      // contrast check (WCAG relative luminance difference)
      expect((dark.backgroundColor!.computeLuminance() - dark.contentTextStyle!.color!.computeLuminance()).abs(),
          greaterThan(0.7));
      expect((light.backgroundColor!.computeLuminance() - light.contentTextStyle!.color!.computeLuminance()).abs(),
          greaterThan(0.7));
    });

    testWidgets('showAppSnack in dark mode renders dark text on a light snack bar (not white on white)', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(onPressed: () => showAppSnack(context, 'پیام تست'), child: const Text('go')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final snack = tester.widget<SnackBar>(find.byType(SnackBar));
      final text = tester.widget<Text>(find.text('پیام تست'));
      final fg = text.style!.color!;
      final bg = snack.backgroundColor!;
      expect(bg.computeLuminance(), greaterThan(0.6));
      expect(fg.computeLuminance(), lessThan(0.1));
    });
  });

  group('v2.2.1 Model Hub pair card', () {
    test('source has the dedicated pair card, one-tap download and activation', () {
      final hub = File('lib/ui/model_hub_screen.dart').readAsStringSync();
      expect(hub, contains("ValueKey('smart-mixed-pair-card')"));
      expect(hub, contains('فعال‌سازی با هم'));
      expect(hub, contains('_downloadSmartMixedPair'));
      expect(hub, contains('_activateSmartMixedPair'));
      expect(hub, contains('هر دو فعال'));
      expect(hub, contains('smartMixedEnabled: true'));
      expect(hub, contains('LombaloBilingual.disable(next)'));
      expect(hub, contains("languageMode: 'codeSwitch'"));
      // the pair card sits at the top of the curated tab list
      final idxCard = hub.indexOf('_buildSmartMixedPairCard(models, settings, downloads)');
      final idxList = hub.indexOf('Widget _buildCuratedTab()');
      final idxRec = hub.indexOf("پیشنهاد برای این گوشی");
      expect(idxList, greaterThan(-1));
      expect(idxCard, greaterThan(idxList));
      expect(idxCard, lessThan(idxRec));
    });

    testWidgets('only fa.tzf installed: pair card offers one-tap download of both', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings(selectedModelId: 'tg::fa')),
            modelsProvider.overrideWith(() => _FakeModels([_judge])),
          ],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('مدل‌ها'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const ValueKey('smart-mixed-pair-card')), findsOneWidget);
      expect(find.textContaining('جفت دوزبانهٔ هوشمند'), findsOneWidget);
      expect(find.byKey(const ValueKey('smart-mixed-download-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('smart-mixed-row-download-en')), findsOneWidget);
      expect(find.text('هر دو فعال'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('both installed and active: «هر دو فعال» badge is shown', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider
                .overrideWithValue(const AppSettings(selectedModelId: 'tg::fa', smartMixedEnabled: true)),
            modelsProvider.overrideWith(() => _FakeModels([_judge, _companion])),
          ],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('مدل‌ها'));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byKey(const ValueKey('smart-mixed-pair-card')), findsOneWidget);
      expect(find.text('هر دو فعال'), findsWidgets);
      expect(find.byKey(const ValueKey('smart-mixed-active-state')), findsOneWidget);
      expect(find.byKey(const ValueKey('smart-mixed-activate-button')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('one-tap activation selects fa.tzf, enables Smart Mixed, turns Lombalo off and activates both',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(
        overrides: [
          initialSettingsProvider.overrideWithValue(const AppSettings(
            selectedModelId: 'other',
            smartMixedEnabled: false,
            lombaloBilingualEnabled: true,
            lombaloPrevModelId: 'other',
            lombaloPrevLanguageMode: 'persian',
            lombaloPrevBeamSize: 1,
          )),
          modelsProvider.overrideWith(() => _FakeModels([_judge, _companion])),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const VoiceAcceptApp()),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('مدل‌ها'));
      await tester.pump(const Duration(milliseconds: 500));

      final btn = find.byKey(const ValueKey('smart-mixed-activate-button'));
      expect(btn, findsOneWidget);
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pump(const Duration(milliseconds: 400));

      final s = container.read(settingsProvider);
      expect(s.smartMixedEnabled, isTrue);
      expect(s.selectedModelId, 'tg::fa');
      expect(s.lombaloBilingualEnabled, isFalse);
      expect(s.languageMode, 'codeSwitch');
      expect(find.text('هر دو فعال'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
