import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/waveform_mapping.dart';
import 'package:voiceaccept/core/theme.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/inference_router.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/platform_bridge.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/dictation_mode_policy.dart';
import 'package:voiceaccept/ui/focus_dictation_screen.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/widgets/bubble_quick_toggle.dart';
import 'package:voiceaccept/ui/widgets/transcription_toolbar.dart';

// ---------------------------------------------------------------------------
// Fakes for the controller-level streaming vs live test
// ---------------------------------------------------------------------------

class _FakeAudio extends AudioCaptureService {
  final StreamController<AudioCapturePacket> controller = StreamController<AudioCapturePacket>.broadcast();
  bool running = false;

  @override
  Stream<AudioCapturePacket> get packets => controller.stream;

  @override
  bool get isRunning => running;

  @override
  Future<int> start({int sampleRate = 16000}) async {
    running = true;
    return sampleRate;
  }

  @override
  Future<void> stop() async {
    running = false;
  }

  /// Emits [count] 50 ms packets (800 samples each) of a constant speech-like
  /// amplitude so the energy RMS maps to a high waveform level.
  void emitSpeech({int count = 20, double amplitude = 0.15, int startSeq = 0}) {
    for (var i = 0; i < count; i++) {
      final samples = Float32List(800);
      for (var s = 0; s < samples.length; s++) {
        samples[s] = (s.isEven ? amplitude : -amplitude);
      }
      controller.add(AudioCapturePacket(samples: samples, rms: amplitude, sequence: startSeq + i));
    }
  }

  void emitSilence({int count = 10, int startSeq = 0}) {
    for (var i = 0; i < count; i++) {
      controller.add(AudioCapturePacket(samples: Float32List(800), rms: 0.0005, sequence: startSeq + i));
    }
  }

  Future<void> close() => controller.close();
}

class _FakeEngine extends RoutedInferenceEngine {
  int liveCalls = 0;
  int finalCalls = 0;
  String liveText = 'سلام دنیا';
  String finalText = 'سلام دنیا دوست من';
  String? _id;

  @override
  bool get isLoaded => true;

  @override
  String? get loadedModelId => _id;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    _id = model.id;
  }

  @override
  Future<void> unload() async {
    _id = null;
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (config.live) {
      liveCalls++;
      return InferenceResult(text: liveText, language: language, audioMs: samples.length * 1000 ~/ 16000);
    }
    finalCalls++;
    return InferenceResult(text: finalText, language: language, audioMs: samples.length * 1000 ~/ 16000);
  }
}

class _FakeBridge extends PlatformBridge {
  DeviceStatus status;
  int startCalls = 0;
  int stopCalls = 0;
  int openSettingsCalls = 0;
  String? lastSettingsTarget;

  _FakeBridge({this.status = DeviceStatus.unknown});

  @override
  Future<DeviceStatus> getStatus() async => status;

  @override
  Future<bool> requestPermission(String name) async => true;

  @override
  Future<String?> getAppDocumentsDir() async => null;

  @override
  Future<void> syncDictationConfig(Map<String, Object?> config) async {}

  @override
  Future<bool> startOverlay() async {
    startCalls++;
    status = _withOverlay(status, running: true);
    return true;
  }

  @override
  Future<bool> stopOverlay() async {
    stopCalls++;
    status = _withOverlay(status, running: false);
    return true;
  }

  @override
  Future<bool> openSettings(String target) async {
    openSettingsCalls++;
    lastSettingsTarget = target;
    return true;
  }
}

DeviceStatus _withOverlay(DeviceStatus s, {required bool running, bool? granted}) => DeviceStatus(
      microphoneGranted: s.microphoneGranted,
      notificationsGranted: s.notificationsGranted,
      overlayGranted: granted ?? s.overlayGranted,
      overlayRunning: running,
      imeEnabled: s.imeEnabled,
      imeSelected: s.imeSelected,
      batteryOptimizationIgnored: s.batteryOptimizationIgnored,
      availableRamMb: s.availableRamMb,
      totalRamMb: s.totalRamMb,
      deviceModel: s.deviceModel,
      abi: s.abi,
      cores: s.cores,
      sdkInt: s.sdkInt,
      defaultIme: s.defaultIme,
    );

class _FakeModels extends ModelsNotifier {
  final List<InstalledModel> initial;
  _FakeModels(this.initial);

  @override
  List<InstalledModel> build() => initial;
}

class _FakeDeviceStatus extends DeviceStatusNotifier {
  final DeviceStatus status;
  _FakeDeviceStatus(this.status);

  @override
  DeviceStatus build() => status;
}

const _demoModel = InstalledModel(
  id: 'demo-model',
  displayName: 'Demo Whisper',
  path: '/tmp/demo.bin',
  format: 'ggml',
  runtime: 'whisperCpp',
  sizeBytes: 1024,
  installedAtMs: 0,
  supported: true,
);

const _testSettings = AppSettings(
  selectedModelId: 'demo-model',
  languageMode: 'persian',
  enabledPacks: [],
  saveHistory: false,
  keepAudio: false,
  vadEnabled: false,
  autoFinalizeOnSilence: false,
  noiseReduction: false,
  streamingStepMs: 300,
  llmEnabled: false,
  initialPromptEnabled: false,
  translateToEnglish: false,
  bilingualCloudPolish: false,
  autoParagraphing: false,
  smartFormatting: false,
  restoreEnglishTerms: false,
  fillerRemoval: false,
  zwnjFixer: false,
  voiceCommands: false,
  snippetExpansion: false,
  customDictionaryEnabled: false,
  bidiSpacing: false,
  normalizeArabicChars: false,
);

const _deviceReady = DeviceStatus(
  microphoneGranted: true,
  notificationsGranted: true,
  overlayGranted: true,
  overlayRunning: false,
  imeEnabled: true,
  imeSelected: false,
  batteryOptimizationIgnored: true,
  availableRamMb: 0, // 0 → memory guard skipped in the unit test
  totalRamMb: 8192,
  deviceModel: 'Test Phone',
  abi: 'arm64-v8a',
  cores: 4,
  sdkInt: 34,
  defaultIme: 'com.test.ime',
);

ProviderContainer _makeControllerContainer(_FakeAudio audio, _FakeEngine engine, {_FakeBridge? bridge}) {
  return ProviderContainer(
    overrides: [
      initialSettingsProvider.overrideWithValue(_testSettings),
      audioCaptureProvider.overrideWithValue(audio),
      whisperEngineProvider.overrideWithValue(engine),
      platformBridgeProvider.overrideWithValue(bridge ?? _FakeBridge()),
      deviceStatusProvider.overrideWith(() => _FakeDeviceStatus(_deviceReady)),
      modelsProvider.overrideWith(() => _FakeModels(const [_demoModel])),
    ],
  );
}

void main() {
  // -------------------------------------------------------------------------
  // 1) Streaming vs Live mode routing (A1)
  // -------------------------------------------------------------------------
  group('v1.8.0 DictationModePolicy — استریمینگ vs زنده', () {
    test('only streaming runs the live decoder and shows text during speech', () {
      expect(DictationModePolicy.liveTickWhileListening(streaming: true), isTrue);
      expect(DictationModePolicy.liveTickWhileListening(streaming: false), isFalse);
      expect(DictationModePolicy.showLiveTextWhileListening(streaming: true), isTrue);
      expect(DictationModePolicy.showLiveTextWhileListening(streaming: false), isFalse);
      expect(DictationModePolicy.autoEndpointKeepsListening(streaming: true), isTrue);
      expect(DictationModePolicy.autoEndpointKeepsListening(streaming: false), isFalse);
      expect(DictationModePolicy.showsTranscriptAfterStop(streaming: false), isTrue);
      expect(DictationModePolicy.showsTranscriptAfterStop(streaming: true), isTrue);
    });

    test('mode labels and subtitles match the fixed behaviour', () {
      expect(StudioMode.live.labelFa, 'زنده');
      expect(StudioMode.streaming.labelFa, 'استریمینگ');
      expect(StudioMode.live.subtitleFa, contains('پایان'));
      expect(StudioMode.streaming.subtitleFa, contains('همان لحظه'));
    });

    test('Streaming emits progressive live text while speaking', () async {
      final audio = _FakeAudio();
      final engine = _FakeEngine();
      final container = _makeControllerContainer(audio, engine);
      addTearDown(() async {
        container.dispose();
        await audio.close();
      });
      final notifier = container.read(dictationProvider.notifier);
      await notifier.startStreaming();
      expect(container.read(dictationProvider).streaming, isTrue);
      expect(container.read(dictationProvider).isListening, isTrue);

      audio.emitSpeech(count: 20); // 1.0 s of speech audio
      await Future<void>.delayed(const Duration(milliseconds: 550));

      final during = container.read(dictationProvider);
      expect(during.isListening, isTrue, reason: 'streaming keeps listening');
      expect(engine.liveCalls, greaterThan(0), reason: 'live decoder ran during speech');
      expect(during.displayText.trim(), isNotEmpty, reason: 'text appears while still speaking');
      expect(during.displayText, contains('سلام'));

      await notifier.stop();
      final after = container.read(dictationProvider);
      expect(after.isListening, isFalse);
      expect(after.streaming, isFalse);
      expect(after.displayText.trim(), isNotEmpty);
      expect(engine.finalCalls, greaterThan(0));
    });

    test('Live records silently and shows the transcript only after stop', () async {
      final audio = _FakeAudio();
      final engine = _FakeEngine();
      final container = _makeControllerContainer(audio, engine);
      addTearDown(() async {
        container.dispose();
        await audio.close();
      });
      final notifier = container.read(dictationProvider.notifier);
      await notifier.start();
      expect(container.read(dictationProvider).isListening, isTrue);
      expect(container.read(dictationProvider).streaming, isFalse);

      audio.emitSpeech(count: 20);
      await Future<void>.delayed(const Duration(milliseconds: 750));

      final during = container.read(dictationProvider);
      expect(during.isListening, isTrue);
      expect(during.confirmedText, isEmpty, reason: 'Live shows nothing while speaking');
      expect(during.provisionalText, isEmpty);
      expect(during.displayText.trim(), isEmpty);
      expect(engine.liveCalls, 0, reason: 'Live must never run the live decoder');

      await notifier.stop();
      final after = container.read(dictationProvider);
      expect(after.isListening, isFalse);
      expect(after.confirmedText.trim(), isNotEmpty, reason: 'transcript appears after stop');
      expect(after.confirmedText, contains('سلام'));
      expect(engine.finalCalls, 1);
    });

    test('live waveform level comes from the real RMS via WaveformMapping', () async {
      final audio = _FakeAudio();
      final engine = _FakeEngine();
      final container = _makeControllerContainer(audio, engine);
      addTearDown(() async {
        container.dispose();
        await audio.close();
      });
      final notifier = container.read(dictationProvider.notifier);
      await notifier.start();
      audio.emitSpeech(count: 1, amplitude: 0.15, startSeq: 0);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final loud = container.read(dictationProvider);
      expect(loud.recentLevels, isNotEmpty);
      expect(loud.level, closeTo(WaveformMapping.levelFromRms(0.15), 1e-6));
      expect(loud.level, greaterThan(0.7));

      audio.emitSilence(count: 1, startSeq: 1);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final silent = container.read(dictationProvider);
      expect(silent.level, 0.0);
      expect(silent.recentLevels.last, 0.0);
      await notifier.stop();
    });
  });

  // -------------------------------------------------------------------------
  // 2) RMS → waveform bar mapping (A5)
  // -------------------------------------------------------------------------
  group('v1.8.0 WaveformMapping — real RMS → bar heights', () {
    test('silence stays flat, loud speech reaches the top, no clipping', () {
      expect(WaveformMapping.levelFromRms(0.0), 0.0);
      expect(WaveformMapping.levelFromRms(0.0005), 0.0);
      expect(WaveformMapping.levelFromRms(0.0012), 0.0); // floor
      final quiet = WaveformMapping.levelFromRms(0.01);
      final normal = WaveformMapping.levelFromRms(0.08);
      final loud = WaveformMapping.levelFromRms(0.25);
      expect(quiet, greaterThan(0.0));
      expect(quiet, lessThan(normal));
      expect(normal, lessThan(loud));
      expect(loud, greaterThan(0.7));
      expect(WaveformMapping.levelFromRms(0.40), 1.0);
      expect(WaveformMapping.levelFromRms(1.0), 1.0);
      expect(WaveformMapping.levelFromRms(double.nan), 0.0);
    });

    test('bar height fraction: silence ≈ thin line, loud fills the strip', () {
      expect(WaveformMapping.barHeightFraction(0.0), closeTo(0.06, 1e-9));
      expect(WaveformMapping.barHeightFraction(1.0), closeTo(1.0, 1e-9));
      expect(WaveformMapping.barHeightFraction(2.5), closeTo(1.0, 1e-9));
      expect(WaveformMapping.barHeightFraction(-1.0), closeTo(0.06, 1e-9));
      expect(WaveformMapping.barHeightFraction(0.5), greaterThan(0.5));
    });

    test('bars resamples the real level history with no synthetic motion', () {
      final empty = WaveformMapping.bars(const [], 12);
      expect(empty.length, 12);
      expect(empty.every((v) => v == 0.0), isTrue);

      final flat = WaveformMapping.bars(List<double>.filled(20, 0.0), 10);
      expect(flat.every((v) => v == 0.0), isTrue);

      final ramp = WaveformMapping.bars(List<double>.generate(8, (i) => i / 7), 8);
      expect(ramp.first, 0.0);
      expect(ramp.last, 1.0);
      for (var i = 1; i < ramp.length; i++) {
        expect(ramp[i], greaterThanOrEqualTo(ramp[i - 1]));
      }

      final quiet = WaveformMapping.bars(List<double>.filled(16, WaveformMapping.levelFromRms(0.0008)), 12);
      final loud = WaveformMapping.bars(List<double>.filled(16, WaveformMapping.levelFromRms(0.25)), 12);
      expect(quiet.every((v) => v == 0.0), isTrue);
      expect(loud.every((v) => v > 0.7), isTrue);
    });

    test('follow uses fast attack and gentle release', () {
      final up = WaveformMapping.follow(0.0, 1.0);
      final down = WaveformMapping.follow(1.0, 0.0);
      expect(up, greaterThan(0.5), reason: 'attack is fast');
      expect(1.0 - down, lessThan(0.5), reason: 'release is slower than attack');
      expect(WaveformMapping.follow(0.5, 0.5), closeTo(0.5, 1e-9));
    });
  });

  // -------------------------------------------------------------------------
  // 3) Focus View layout + button below the transcription box (A2/A3)
  // -------------------------------------------------------------------------
  group('v1.8.0 Focus View layout & Focus button placement', () {
    Future<void> pumpFocus(WidgetTester tester, {required DictationState state}) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 logical dp
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings(themeMode: 'system')),
            dictationProvider.overrideWith(() => _FakeDictationStateController(state)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const FocusDictationScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('transcription box spans from the top through screen centre and holds live text', (tester) async {
      await pumpFocus(
        tester,
        state: const DictationState(
          status: DictationStatus.listening,
          streaming: true,
          confirmedText: 'امروز با Flutter یک اپلیکیشن دیکتهٔ فارسی ساختم',
          provisionalText: 'و دارم روی حالت تمرکز کار می‌کنم',
          elapsedMs: 4200,
          level: 0.6,
          recentLevels: [0.1, 0.4, 0.7, 0.5, 0.6],
        ),
      );
      final box = find.byKey(const ValueKey('focus-transcription-box'));
      expect(box, findsOneWidget);
      final rect = tester.getRect(box);
      // 740 dp tall screen (logical). The box starts near the top and reaches
      // down through / past the vertical centre.
      expect(rect.top, lessThan(130));
      expect(rect.bottom, greaterThan(740 / 2 - 20));
      expect(rect.height, greaterThan(260));
      // Live streaming text (confirmed + gray provisional) renders inside that box.
      expect(find.descendant(of: box, matching: find.textContaining('امروز با Flutter')), findsOneWidget);
      expect(find.descendant(of: box, matching: find.textContaining('حالت تمرکز کار می‌کنم')), findsOneWidget);
      expect(find.text('استریم زنده'), findsOneWidget);
      // The control capsule (pause + timer) sits below the transcription box.
      final pause = find.byIcon(Icons.pause_rounded);
      expect(pause, findsOneWidget);
      expect(tester.getRect(pause).top, greaterThan(rect.bottom - 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('live mode placeholder explains text appears after stop', (tester) async {
      await pumpFocus(
        tester,
        state: const DictationState(status: DictationStatus.listening, streaming: false),
      );
      expect(find.textContaining('پس از توقف'), findsOneWidget);
      expect(find.text('متن رونویسی'), findsOneWidget);
    });

    testWidgets('Studio: Focus button sits below the transcription box, not in the AppBar', (tester) async {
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

      final focusTooltip = find.byTooltip('حالت تمرکز');
      expect(focusTooltip, findsOneWidget);
      expect(find.descendant(of: find.byType(AppBar), matching: focusTooltip), findsNothing,
          reason: 'Focus button must not be in the top app bar anymore');
      final heading = find.text('متن رونویسی');
      expect(heading, findsOneWidget);
      expect(tester.getRect(focusTooltip).top, greaterThan(tester.getRect(heading).bottom),
          reason: 'Focus button must be below the transcription box content');
      await tester.tap(focusTooltip);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('focus-transcription-box')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // 4) Compact grouped toolbar (A4)
  // -------------------------------------------------------------------------
  group('v1.8.0 grouped transcription toolbar', () {
    test('all previous tools stay reachable in four groups', () {
      expect(TranscriptionToolBarModel.groups.keys.toList(), TranscriptionToolGroup.values);
      expect(TranscriptionToolBarModel.groupLabels[TranscriptionToolGroup.exports], 'خروجی');
      expect(TranscriptionToolBarModel.groupLabels[TranscriptionToolGroup.formatting], 'قالب‌بندی');
      expect(TranscriptionToolBarModel.groupLabels[TranscriptionToolGroup.edit], 'ویرایش');
      expect(TranscriptionToolBarModel.groupLabels[TranscriptionToolGroup.clear], 'پاک‌کردن');
      final ids = TranscriptionToolBarModel.allIds.toSet();
      for (final id in [
        'export_txt',
        'export_md',
        'export_srt',
        'share',
        'smart_format',
        'auto_paragraph',
        'actions',
        'diarization',
        'rich_edit',
        'edit',
        'copy',
        'cut',
        'clear',
      ]) {
        expect(ids.contains(id), isTrue, reason: 'tool "$id" must remain reachable');
      }
      expect(TranscriptionToolBarModel.groups[TranscriptionToolGroup.clear]!.single.id, 'clear');
    });

    testWidgets('Studio renders one compact grouped bar and exposes tools through menus', (tester) async {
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

      expect(find.byType(TranscriptionToolBar), findsOneWidget);
      // Four compact group chips in one horizontal bar.
      expect(find.text('خروجی'), findsOneWidget);
      expect(find.text('قالب‌بندی'), findsOneWidget);
      expect(find.text('ویرایش'), findsOneWidget);
      expect(find.text('پاک‌کردن'), findsOneWidget);
      // Tools are not scattered across the card anymore (hidden inside menus).
      expect(find.text('قالب‌بندی هوشمند'), findsNothing);

      await tester.tap(find.text('قالب‌بندی'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('قالب‌بندی هوشمند'), findsOneWidget);
      expect(find.text('بندبندی خودکار'), findsOneWidget);
      // Close the menu by tapping outside.
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('ویرایش'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('کپی سریع'), findsOneWidget);
      expect(find.text('بریدن'), findsOneWidget);
      expect(find.text('ویرایش کامل'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // 5) Home-screen floating bubble toggle + no-dim source checks (A6)
  // -------------------------------------------------------------------------
  group('v1.8.0 Home bubble toggle + no background dim/blur', () {
    testWidgets('BubbleQuickToggle starts and stops the bubble with the shared state', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);
      final bridge = _FakeBridge(status: _deviceReady);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            platformBridgeProvider.overrideWithValue(bridge),
            deviceStatusProvider.overrideWith(() => _FakeDeviceStatus(_deviceReady)),
          ],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(BubbleQuickToggle), findsOneWidget);
      expect(find.text('حباب شناور'), findsOneWidget);
      final sw = find.byKey(const ValueKey('bubble-quick-switch'));
      expect(tester.widget<Switch>(sw).value, isFalse);

      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(bridge.startCalls, 1);
      expect(tester.widget<Switch>(sw).value, isTrue);

      await tester.tap(sw);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(bridge.stopCalls, 1);
      expect(tester.widget<Switch>(sw).value, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('BubbleQuickToggle asks for overlay permission when not granted', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);
      final bridge = _FakeBridge(status: _withOverlay(_deviceReady, running: false, granted: false));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings()),
            platformBridgeProvider.overrideWithValue(bridge),
            deviceStatusProvider.overrideWith(() => _FakeDeviceStatus(bridge.status)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: BubbleQuickToggle()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(const ValueKey('bubble-quick-switch')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(bridge.startCalls, 0);
      expect(bridge.openSettingsCalls, 1);
      expect(bridge.lastSettingsTarget, 'overlay');
      expect(tester.takeException(), isNull);
    });

    test('BubbleOverlay window has no blur/dim behind the bubble; manifest has no accessibility', () {
      final overlayRaw = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/BubbleOverlay.kt').readAsStringSync();
      final overlay = overlayRaw
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//') && !l.trimLeft().startsWith('*'))
          .join('\n');
      expect(overlay.contains('FLAG_BLUR_BEHIND'), isFalse);
      expect(overlay.contains('FLAG_DIM_BEHIND'), isFalse);
      expect(overlay.contains('blurBehindRadius = dp('), isFalse);
      expect(overlay.contains('blurBehindRadius = 0'), isTrue);
      expect(overlay.contains('dimAmount = 0f'), isTrue);

      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('KeyboardAccessibilityService'), isFalse);
      expect(manifest.contains('BIND_ACCESSIBILITY_SERVICE'), isFalse);
      expect(manifest.contains('VoiceImeService'), isTrue);
      expect(manifest.contains('extractNativeLibs="true"'), isTrue);
      expect(manifest.contains('android.intent.action.SEND_MULTIPLE'), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // 6) FlorisBoard keyboard: ported layout/config assets + native source checks (B)
  // -------------------------------------------------------------------------
  group('v1.8.0 FlorisBoard keyboard port', () {
    const dir = 'android/app/src/main/assets/floris/keyboard';
    List<List<dynamic>> loadRows(String name) {
      final raw = File('$dir/$name').readAsStringSync();
      final parsed = jsonDecode(raw) as List<dynamic>;
      return [for (final r in parsed) (r as List<dynamic>)];
    }

    List<Map<String, dynamic>> keysOf(List<List<dynamic>> rows) =>
        [for (final r in rows) for (final k in r) (k as Map<String, dynamic>)];

    test('bundled FlorisBoard layout assets exist for English QWERTY and Persian', () {
      for (final name in [
        'qwerty.json',
        'persian.json',
        'mod_qwerty.json',
        'mod_persian.json',
        'symbols_ltr.json',
        'symbols_rtl.json',
      ]) {
        expect(File('$dir/$name').existsSync(), isTrue, reason: '$name must be bundled');
      }
      final qwerty = loadRows('qwerty.json');
      expect(qwerty.map((r) => r.length).toList(), [10, 9, 7]);
      final qLabels = keysOf(qwerty).map((k) => k['label'] as String).join();
      for (final c in 'qwertyuiopasdfghjklzxcvbnm'.split('')) {
        expect(qLabels.contains(c), isTrue, reason: 'QWERTY must contain $c');
      }
      final persian = loadRows('persian.json');
      expect(persian.map((r) => r.length).toList(), [11, 11, 9]);
      final pLabels = keysOf(persian).map((k) => k['label'] as String).join();
      for (final c in ['ض', 'ص', 'ق', 'ف', 'ی', 'ش', 'ا', 'ت', 'ن', 'م', 'ک', 'گ', 'پ', 'چ', 'و', 'ر', 'د', 'خ', 'ح', 'ج', 'ع', 'غ', 'ط', 'ظ', 'ذ', 'ز', 'ث', 'ب', 'ل']) {
        expect(pLabels.contains(c), isTrue, reason: 'Persian layout must contain $c');
      }
      final symbols = loadRows('symbols_ltr.json');
      expect(symbols.length, 2);
      expect(keysOf(symbols).isNotEmpty, isTrue);
    });

    test('bottom rows carry space, half-space (ZWNJ), delete, enter, language switch and mic key', () {
      for (final name in ['mod_qwerty.json', 'mod_persian.json']) {
        final keys = keysOf(loadRows(name));
        final codes = keys.map((k) => (k['code'] as num?)?.toInt()).whereType<int>().toSet();
        expect(codes.contains(32), isTrue, reason: '$name: space');
        if (name == 'mod_persian.json') {
          expect(codes.contains(8204), isTrue, reason: '$name: half-space ZWNJ');
        }
        expect(codes.contains(-7), isTrue, reason: '$name: delete');
        expect(codes.contains(10), isTrue, reason: '$name: enter');
        expect(codes.contains(-227), isTrue, reason: '$name: language switch');
        expect(codes.contains(-202), isTrue, reason: '$name: symbols switch');
        expect(codes.contains(-233), isTrue, reason: '$name: microphone key (VOICE_INPUT)');
        expect(codes.contains(-212), isFalse, reason: '$name: media panel key was replaced by the mic key');
      }
    });

    test('native keyboard source is classic Views (no Compose) with attribution preserved', () {
      final files = [
        'FlorisKeyCode.kt',
        'FlorisKeyData.kt',
        'FlorisKeyboardLayouts.kt',
        'FlorisKeyboardView.kt',
      ];
      for (final f in files) {
        final src = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/$f').readAsStringSync();
        expect(RegExp(r'^import\s+androidx\.compose', multiLine: true).hasMatch(src), isFalse,
            reason: '$f must not depend on Jetpack Compose');
        expect(src.contains('FlorisBoard'), isTrue, reason: '$f keeps the FlorisBoard attribution');
      }
      final view = File(
              'android/app/src/main/kotlin/com/parsgrand/voiceaccept/keyboard/FlorisKeyboardView.kt')
          .readAsStringSync();
      expect(RegExp(r'^import\s+kotlinx\.serialization', multiLine: true).hasMatch(view), isFalse);
      expect(view.contains('FlorisLayoutParser'), isTrue);

      final notice = File('android/app/src/main/assets/floris/NOTICE.txt').readAsStringSync();
      expect(notice.contains('Apache License, Version 2.0'), isTrue);
      expect(File('android/app/src/main/assets/floris/LICENSE-Apache-2.0.txt').existsSync(), isTrue);
      expect(File('THIRD_PARTY_NOTICES.md').existsSync(), isTrue);

      final service = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/VoiceImeService.kt')
          .readAsStringSync();
      expect(service.contains('FlorisKeyboardView'), isTrue);
      expect(service.contains('ImeBridge.Host'), isTrue);
      expect(service.contains('RecordingSession'), isTrue);
      expect(service.contains('onVoiceInput'), isTrue);
      expect(File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/WaveformMath.kt').existsSync(), isTrue);
    });
  });
}

/// Minimal DictationController fake for pumping the Focus screen in a fixed state.
class _FakeDictationStateController extends DictationController {
  final DictationState initial;
  _FakeDictationStateController(this.initial);

  @override
  DictationState build() => initial;
}
