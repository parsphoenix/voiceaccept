import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/desktop_audio_decoder.dart';
import 'package:voiceaccept/audio/desktop_mic_recorder.dart';
import 'package:voiceaccept/audio/wav_codec.dart';
import 'package:voiceaccept/cloud/cloud_key_store.dart';
import 'package:voiceaccept/core/app_exception.dart';
import 'package:voiceaccept/core/formatting.dart';
import 'package:voiceaccept/inference/desktop_model_policy.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/inference_router.dart';
import 'package:voiceaccept/inference/whisper_cli_engine.dart';
import 'package:voiceaccept/inference/whisper_engine.dart';
import 'package:voiceaccept/post_processing/action_extractor.dart';
import 'package:voiceaccept/post_processing/calendar_event_text.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';
import 'package:voiceaccept/system_integration/desktop_tools.dart';
import 'package:voiceaccept/system_integration/platform_bridge.dart';
import 'package:voiceaccept/ui/desktop_file_picker.dart';

class _FakeJniWhisper extends WhisperEngine {
  int loadCalls = 0;
  int transcribeCalls = 0;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    loadCalls++;
  }

  @override
  Future<void> unload() async {}

  @override
  bool get isLoaded => true;

  @override
  String? get loadedModelId => 'jni';

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    transcribeCalls++;
    return const InferenceResult(text: 'jni', audioMs: 1000);
  }
}

class _FakeCliWhisper extends WhisperCliEngine {
  int loadCalls = 0;
  int transcribeCalls = 0;

  _FakeCliWhisper()
      : super(support: DesktopPlatformSupport.linux, toolchainOverride: DesktopToolchain.empty);

  @override
  DesktopToolchain get toolchain => DesktopToolchain.empty;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    loadCalls++;
  }

  @override
  Future<void> unload() async {}

  @override
  bool get isLoaded => true;

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    transcribeCalls++;
    return const InferenceResult(text: 'cli', audioMs: 1000);
  }
}

InstalledModel _model({
  String id = 'm-whisper',
  String runtime = 'whisperCpp',
  String format = 'ggml',
  String path = '/tmp/ggml-demo.bin',
  bool supported = true,
}) =>
    InstalledModel(
      id: id,
      displayName: 'Demo Model',
      path: path,
      format: format,
      runtime: runtime,
      sizeBytes: 4,
      installedAtMs: 0,
      supported: supported,
    );

Float32List _tone({int samples = 16000, double freq = 440, int rate = 16000}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = 0.4 * math.sin(2 * math.pi * freq * i / rate);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('voiceaccept_desktop_platform_');
  });
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  // -------------------------------------------------------------------------
  // Capability flags
  // -------------------------------------------------------------------------
  group('DesktopPlatformSupport capability flags', () {
    test('Android keeps every native capability', () {
      const s = DesktopPlatformSupport.android;
      expect(s.isAndroid, isTrue);
      expect(s.isDesktop, isFalse);
      expect(s.supportsIme, isTrue);
      expect(s.supportsOverlayBubble, isTrue);
      expect(s.supportsTile, isTrue);
      expect(s.supportsNativeJni, isTrue);
      expect(s.supportsAndroidCalendarIntent, isTrue);
      expect(s.supportsAndroidKeystore, isTrue);
      expect(s.supportsShareSheet, isTrue);
      expect(s.supportsNativeAudioPlayback, isTrue);
      expect(s.supportsNativeAudioCapture, isTrue);
      expect(s.supportsBundledTinyAsr, isTrue);
    });

    test('Linux / Windows / macOS disable Android-only features and are desktop', () {
      for (final s in [
        DesktopPlatformSupport.linux,
        DesktopPlatformSupport.windows,
        DesktopPlatformSupport.macOS,
      ]) {
        expect(s.isDesktop, isTrue, reason: s.key);
        expect(s.isAndroid, isFalse, reason: s.key);
        expect(s.supportsIme, isFalse, reason: s.key);
        expect(s.supportsOverlayBubble, isFalse, reason: s.key);
        expect(s.supportsTile, isFalse, reason: s.key);
        expect(s.supportsNativeJni, isFalse, reason: s.key);
        expect(s.supportsAndroidCalendarIntent, isFalse, reason: s.key);
        expect(s.supportsAndroidKeystore, isFalse, reason: s.key);
        expect(s.supportsShareSheet, isFalse, reason: s.key);
        expect(s.supportsNativeAudioPlayback, isFalse, reason: s.key);
        expect(s.supportsNativeAudioCapture, isFalse, reason: s.key);
        expect(s.supportsBundledTinyAsr, isFalse, reason: s.key);
      }
      expect(DesktopPlatformSupport.linux.displayNameFa, 'لینوکس');
      expect(DesktopPlatformSupport.windows.displayNameFa, 'ویندوز');
      expect(DesktopPlatformSupport.linux.key, 'linux');
    });
  });

  // -------------------------------------------------------------------------
  // PlatformBridge desktop fallbacks — never a MissingPluginException
  // -------------------------------------------------------------------------
  group('PlatformBridge desktop fallbacks (zero MissingPluginException)', () {
    test('every method returns a typed fallback on Linux without touching a channel', () async {
      final bridge = PlatformBridge(
        supportOverride: DesktopPlatformSupport.linux,
        toolchainOverride: DesktopToolchain.empty,
      );
      expect(bridge.isAndroid, isFalse);

      final status = await bridge.getStatus();
      expect(status.microphoneGranted, isTrue);
      expect(status.overlayGranted, isFalse);
      expect(status.cores, greaterThan(0));
      expect(status.deviceModel, contains('desktop'));

      expect(await bridge.requestPermission('microphone'), isTrue);
      expect(await bridge.requestPermission('notifications'), isFalse);
      expect(await bridge.openSettings('ime'), isFalse);
      expect(await bridge.openSettings('overlay'), isFalse);
      expect(await bridge.pickFile(kind: 'audio'), isNull);
      expect(await bridge.shareText('سلام'), isFalse);
      expect(await bridge.startOverlay(), isFalse);
      expect(await bridge.stopOverlay(), isFalse);
      await bridge.syncDictationConfig({'language': 'fa'}); // completes silently
      expect(await bridge.playAudio('/tmp/x.wav'), -1);
      expect(await bridge.seekAudio(1000), -1);
      expect(await bridge.audioPosition(), -1);
      await bridge.stopAudio(); // completes silently
      expect(await bridge.getSharedAudio(), isNull);
      expect(await bridge.addCalendarEvent(title: 'جلسه', beginMs: 0), isFalse);

      final dir = await bridge.getAppDocumentsDir();
      expect(dir, isNotNull);
      expect(p.basename(dir!), 'VoiceAccept');
      // shareFile on desktop delegates to revealFile and never throws.
      expect(await bridge.shareFile('/definitely/not/here.pdf'), isA<bool>());
    });

    test('decodeAudioFile decodes a WAV with the built-in codec on desktop', () async {
      final wavPath = p.join(tmp.path, 'tone.wav');
      await File(wavPath).writeAsBytes(WavCodec.encodeWav16(_tone(samples: 8000)));
      final bridge = PlatformBridge(
        supportOverride: DesktopPlatformSupport.linux,
        toolchainOverride: DesktopToolchain.empty,
      );
      final decoded = await bridge.decodeAudioFile(PickedFile(path: wavPath, name: 'tone.wav', sizeBytes: 16044));
      expect(decoded, isNotNull);
      expect(decoded!.samples.length, 8000);
      expect(decoded.sampleRate, 16000);
      expect(decoded.durationMs, 500);
      expect(decoded.name, 'tone.wav');
    });

    test('decodeAudioFile explains the missing ffmpeg for mp3 on desktop', () async {
      final mp3Path = p.join(tmp.path, 'clip.mp3');
      await File(mp3Path).writeAsBytes(List<int>.filled(64, 7));
      final bridge = PlatformBridge(
        supportOverride: DesktopPlatformSupport.linux,
        toolchainOverride: DesktopToolchain.empty,
      );
      await expectLater(
        () => bridge.decodeAudioFile(PickedFile(path: mp3Path, name: 'clip.mp3', sizeBytes: 64)),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('ffmpeg'))),
      );
    });
  });

  // -------------------------------------------------------------------------
  // Desktop CLI detection (whisper-cli / ffmpeg / arecord)
  // -------------------------------------------------------------------------
  group('DesktopToolchain / DesktopCliDetector', () {
    test('finds executables on PATH and stays graceful when absent', () async {
      final bin = Directory(p.join(tmp.path, 'bin'))..createSync();
      final fakeWhisper = File(p.join(bin.path, 'whisper-cli'))..writeAsStringSync('#!/bin/sh\necho ok\n');
      await Process.run('chmod', ['755', fakeWhisper.path]);
      final fakeFfmpeg = File(p.join(bin.path, 'ffmpeg.exe'))..writeAsStringSync('MZ');
      final fakeArecord = File(p.join(bin.path, 'arecord'))..writeAsStringSync('#!/bin/sh\n');
      await Process.run('chmod', ['755', fakeArecord.path]);

      // POSIX search: only executable files are found.
      final notExec = File(p.join(bin.path, 'whisper'))..writeAsStringSync('plain');
      expect(DesktopCliDetector.findInPath('whisper-cli', pathEnv: bin.path, windows: false), fakeWhisper.path);
      expect(DesktopCliDetector.findInPath('whisper', pathEnv: bin.path, windows: false), isNull);
      expect(DesktopCliDetector.findInPath('ffmpeg', pathEnv: bin.path, windows: false), isNull);

      final linuxTools = DesktopToolchain.detect(pathEnv: bin.path, windows: false);
      expect(linuxTools.hasWhisperCli, isTrue);
      expect(linuxTools.whisperBinary, fakeWhisper.path);
      expect(linuxTools.hasFfmpeg, isFalse);
      expect(linuxTools.hasArecord, isTrue);

      // Windows search: PATHEXT (ffmpeg.exe) is resolved.
      final winTools = DesktopToolchain.detect(pathEnv: '${bin.path};C:\\nope', windows: true);
      expect(winTools.hasFfmpeg, isTrue);
      expect(winTools.ffmpegPath, fakeFfmpeg.path);
      expect(winTools.hasArecord, isFalse);

      // Absent everywhere → clean empty toolchain, no throw.
      final none = DesktopToolchain.detect(pathEnv: p.join(tmp.path, 'does-not-exist'), windows: false);
      expect(none.hasWhisperCli, isFalse);
      expect(none.hasFfmpeg, isFalse);
      expect(none.hasArecord, isFalse);
      expect(DesktopToolchain.empty.hasWhisperCli, isFalse);
      notExec.deleteSync();
      expect(DesktopCliDetector.findInPath('', pathEnv: bin.path), isNull);
    });
  });

  // -------------------------------------------------------------------------
  // Desktop audio decoding (WAV built-in + optional ffmpeg)
  // -------------------------------------------------------------------------
  group('DesktopAudioDecoder', () {
    test('decodes WAV without any external tool', () async {
      final wavPath = p.join(tmp.path, 'voice.wav');
      await File(wavPath).writeAsBytes(WavCodec.encodeWav16(_tone(samples: 16000)));
      final decoded = await DesktopAudioDecoder.decodeFile(wavPath, toolchain: DesktopToolchain.empty);
      expect(decoded.decoder, 'wav');
      expect(decoded.samples.length, 16000);
      expect(decoded.sampleRate, 16000);
      expect(decoded.durationMs, 1000);
    });

    test('non-WAV without ffmpeg raises a clear Persian error', () async {
      final oggPath = p.join(tmp.path, 'voice.ogg');
      await File(oggPath).writeAsBytes(List<int>.filled(32, 1));
      await expectLater(
        () => DesktopAudioDecoder.decodeFile(oggPath, toolchain: DesktopToolchain.empty),
        throwsA(isA<DesktopAudioDecodeException>().having(
          (e) => '${e.message} ${e.detail}',
          'text',
          allOf(contains('.ogg'), contains('ffmpeg')),
        )),
      );
      await expectLater(
        () => DesktopAudioDecoder.decodeFile(p.join(tmp.path, 'missing.wav'), toolchain: DesktopToolchain.empty),
        throwsA(isA<DesktopAudioDecodeException>()),
      );
    });

    test('decodes ogg through ffmpeg when installed on PATH (integration)', () async {
      final tc = DesktopToolchain.detect();
      if (!tc.hasFfmpeg) {
        // Optional tool: nothing to verify on a machine without ffmpeg.
        return;
      }
      final wavPath = p.join(tmp.path, 'src.wav');
      final oggPath = p.join(tmp.path, 'src.ogg');
      await File(wavPath).writeAsBytes(WavCodec.encodeWav16(_tone(samples: 24000)));
      final enc = await Process.run(tc.ffmpegPath!, ['-y', '-v', 'error', '-i', wavPath, '-c:a', 'libvorbis', oggPath]);
      if (enc.exitCode != 0 || !File(oggPath).existsSync()) {
        // ffmpeg build without libvorbis → skip the encode half honestly.
        return;
      }
      final decoded = await DesktopAudioDecoder.decodeFile(oggPath, toolchain: tc);
      expect(decoded.decoder, 'ffmpeg');
      expect(decoded.sampleRate, 16000);
      expect(decoded.samples.length, inInclusiveRange(22500, 25500));
      expect(decoded.durationMs, inInclusiveRange(1400, 1600));
      expect(decoded.samples.every((s) => s.isFinite && s >= -1.0 && s <= 1.0), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // Desktop microphone recorder fallback (arecord / ffmpeg)
  // -------------------------------------------------------------------------
  group('Desktop microphone capture fallback', () {
    test('AudioCaptureService never throws MissingPluginException on desktop', () async {
      final service = AudioCaptureService(
        supportOverride: DesktopPlatformSupport.linux,
        toolchainOverride: DesktopToolchain.empty,
      );
      expect(await service.hasPermission(), isTrue);
      expect(await service.requestPermission(), isTrue);
      expect(service.packets, isA<Stream<AudioCapturePacket>>());
      await expectLater(
        () => service.start(),
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('arecord'))),
      );
      expect(service.isRunning, isFalse);
      await service.stop(); // no-op, must not throw
    });

    test('Windows without ffmpeg gives an honest ffmpeg message', () async {
      final service = AudioCaptureService(
        supportOverride: DesktopPlatformSupport.windows,
        toolchainOverride: DesktopToolchain.empty,
      );
      await expectLater(
        () => service.start(),
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('ffmpeg'))),
      );
    });

    test('resolveCommand builds the right arecord / ffmpeg command lines', () async {
      final arecord = DesktopMicRecorder(
        support: DesktopPlatformSupport.linux,
        toolchain: const DesktopToolchain(arecordPath: '/usr/bin/arecord', ffmpegPath: '/usr/bin/ffmpeg'),
      );
      final cmd = await arecord.resolveCommand(sampleRate: 16000);
      expect(cmd.executable, '/usr/bin/arecord');
      expect(cmd.arguments, containsAllInOrder(['-t', 'raw', '-f', 'S16_LE', '-c', '1', '-r', '16000', '-']));

      final ffmpegPulse = DesktopMicRecorder(
        support: DesktopPlatformSupport.linux,
        toolchain: const DesktopToolchain(ffmpegPath: '/usr/bin/ffmpeg'),
      );
      final pulse = await ffmpegPulse.resolveCommand();
      expect(pulse.executable, '/usr/bin/ffmpeg');
      expect(pulse.arguments, containsAllInOrder(['-f', 'pulse', '-i', 'default', '-ac', '1', '-ar', '16000', '-f', 's16le', '-']));

      final win = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: const DesktopToolchain(ffmpegPath: 'C:\\ffmpeg\\bin\\ffmpeg.exe'),
        windowsDeviceOverride: 'Microphone (Realtek Audio)',
      );
      final dshow = await win.resolveCommand();
      expect(dshow.arguments, containsAllInOrder(['-f', 'dshow', '-i', 'audio=Microphone (Realtek Audio)']));

      expect(WindowsAudioDeviceProbe.parseFirstAudioDevice(
          '[dshow @ 0000] "Microphone (USB Audio)" (audio)\n[dshow @ 0000] "Camera" (video)'),
          'Microphone (USB Audio)');
      expect(WindowsAudioDeviceProbe.parseFirstAudioDevice('nothing here'), isNull);
    });

    test('Pcm16Packetizer emits 50 ms packets with RMS matching Android', () {
      final values = Int16List(800 + 400);
      for (var i = 0; i < values.length; i++) {
        values[i] = 16384; // ≈ +0.5 full scale
      }
      final bytes = Uint8List.view(values.buffer);
      final packetizer = Pcm16Packetizer(sampleRate: 16000);
      final packets = packetizer.add(bytes);
      expect(packets.length, 1);
      expect(packets.single.samples.length, 800);
      expect(packets.single.rms, closeTo(0.5, 0.002));
      expect(packets.single.sequence, 1);

      // Odd byte carry-over: 3 bytes + 1597 bytes = 1600 bytes = 800 samples.
      final split = Pcm16Packetizer();
      expect(split.add(bytes.sublist(0, 3)), isEmpty);
      final second = split.add(bytes.sublist(3, 1600));
      expect(second.length, 1);
      expect(second.single.sequence, 1);

      // Tail flushed on stop.
      final tail = packetizer.flush();
      expect(tail, isNotNull);
      expect(tail!.samples.length, 400);
      expect(tail.rms, closeTo(0.5, 0.002));
      expect(tail.sequence, 2);
    });
  });

  // -------------------------------------------------------------------------
  // Local CLI whisper.cpp hook
  // -------------------------------------------------------------------------
  group('WhisperCliEngine (desktop offline hook)', () {
    test('buildArgs and parseCliJson follow whisper.cpp CLI contracts', () {
      final args = WhisperCliEngine.buildArgs(
        modelPath: '/models/ggml-base.bin',
        wavPath: '/tmp/a.wav',
        outputPrefix: '/tmp/out',
        language: 'fa',
        prompt: 'سلام',
        threads: 2,
      );
      expect(args, containsAllInOrder(['-m', '/models/ggml-base.bin', '-f', '/tmp/a.wav']));
      expect(args, containsAllInOrder(['-l', 'fa', '-t', '2', '-np', '-oj', '-of', '/tmp/out']));
      expect(args, containsAllInOrder(['--prompt', 'سلام']));

      final noPrompt = WhisperCliEngine.buildArgs(
        modelPath: 'm',
        wavPath: 'w',
        outputPrefix: 'o',
        language: '',
      );
      expect(noPrompt, containsAllInOrder(['-l', 'auto']));
      expect(noPrompt.contains('--prompt'), isFalse);

      final parsed = WhisperCliEngine.parseCliJson({
        'result': {'language': 'fa'},
        'transcription': [
          {'offsets': {'from': 0, 'to': 620}, 'text': ' سلام'},
          {'offsets': {'from': 620, 'to': 1400}, 'text': ' دنیا'},
        ],
      });
      expect(parsed.text, 'سلام دنیا');
      expect(parsed.language, 'fa');
      expect(parsed.segments.length, 2);
      expect(parsed.segments.first.t0Ms, 0);
      expect(parsed.segments.first.t1Ms, 620);
      expect(parsed.segments.last.text, 'دنیا');

      expect(
        WhisperCliEngine.cleanStdout('[00:00:00.000 --> 00:00:02.000]  سلام\n[00:00:02.000 --> 00:00:03.000]  دنیا'),
        'سلام دنیا',
      );
    });

    test('load fails honestly when whisper-cli is missing or model file is absent', () async {
      final modelPath = p.join(tmp.path, 'ggml-demo.bin');
      await File(modelPath).writeAsString('ggml');
      final model = _model(path: modelPath);

      final missingTool = WhisperCliEngine(
        support: DesktopPlatformSupport.linux,
        toolchainOverride: DesktopToolchain.empty,
      );
      await expectLater(
        () => missingTool.load(model),
        throwsA(isA<AppException>().having((e) => e.message, 'message', contains('whisper-cli'))),
      );

      final tool = WhisperCliEngine(
        support: DesktopPlatformSupport.linux,
        toolchainOverride: const DesktopToolchain(whisperCliPath: '/usr/bin/whisper-cli'),
      );
      await expectLater(
        () => tool.load(_model(path: p.join(tmp.path, 'nope.bin'))),
        throwsA(isA<AppException>().having((e) => e.message, 'message', contains('پیدا نشد'))),
      );
    });

    test('transcribe writes WAV, runs whisper-cli, parses JSON and cleans temp files', () async {
      final modelPath = p.join(tmp.path, 'ggml-demo.bin');
      await File(modelPath).writeAsString('ggml');
      final workRoot = Directory(p.join(tmp.path, 'work'))..createSync();
      String? capturedExe;
      List<String>? capturedArgs;
      bool? wavExisted;
      bool? wavRiff;

      final engine = WhisperCliEngine(
        support: DesktopPlatformSupport.linux,
        toolchainOverride: const DesktopToolchain(whisperCliPath: '/opt/whisper/whisper-cli'),
        tempDirOverride: workRoot,
        runnerOverride: (exe, args) async {
          capturedExe = exe;
          capturedArgs = args;
          final wavPath = args[args.indexOf('-f') + 1];
          final wav = File(wavPath);
          wavExisted = wav.existsSync();
          wavRiff = String.fromCharCodes(wav.readAsBytesSync().take(4)) == 'RIFF';
          final prefix = args[args.indexOf('-of') + 1];
          File('$prefix.json').writeAsStringSync(jsonEncode({
            'result': {'language': 'fa'},
            'transcription': [
              {'offsets': {'from': 0, 'to': 600}, 'text': ' سلام'},
              {'offsets': {'from': 600, 'to': 1200}, 'text': ' دنیا'},
            ],
          }));
          return ProcessResult(1, 0, '', '');
        },
      );
      await engine.load(_model(path: modelPath));
      expect(engine.isLoaded, isTrue);
      expect(engine.isAvailable, isTrue);

      final result = await engine.transcribe(
        _tone(samples: 16000),
        language: 'fa',
        initialPrompt: 'واژه‌های قبلی',
        config: const EngineConfig(threads: 3),
      );
      expect(capturedExe, '/opt/whisper/whisper-cli');
      expect(capturedArgs, containsAllInOrder(['-m', modelPath, '-l', 'fa', '-t', '3', '-oj']));
      expect(capturedArgs, containsAllInOrder(['--prompt', 'واژه‌های قبلی']));
      expect(wavExisted, isTrue);
      expect(wavRiff, isTrue);
      expect(result.text, 'سلام دنیا');
      expect(result.segments.length, 2);
      expect(result.language, 'fa');
      expect(result.audioMs, 1000);
      // Temp work dir removed after transcription.
      expect(workRoot.listSync(), isEmpty);

      // Non-zero exit propagates as an honest AppException with stderr detail.
      final failing = WhisperCliEngine(
        support: DesktopPlatformSupport.linux,
        toolchainOverride: const DesktopToolchain(whisperCliPath: '/opt/whisper/whisper-cli'),
        tempDirOverride: workRoot,
        runnerOverride: (exe, args) async => ProcessResult(1, 2, '', 'failed to open model'),
      );
      await failing.load(_model(path: modelPath));
      await expectLater(
        () => failing.transcribe(_tone(samples: 1600)),
        throwsA(isA<AppException>().having((e) => e.detail ?? '', 'detail', contains('failed to open model'))),
      );
      expect(workRoot.listSync(), isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // Desktop model policy + routing
  // -------------------------------------------------------------------------
  group('Desktop model routing', () {
    test('DesktopModelPolicy allows Whisper + cloud and rejects TinyASR engines', () {
      expect(DesktopModelPolicy.rejectionFa(_model(), DesktopPlatformSupport.linux), isNull);
      expect(
        DesktopModelPolicy.rejectionFa(_model(runtime: 'cloud', format: 'cloud'), DesktopPlatformSupport.linux),
        isNull,
      );
      final tiny = DesktopModelPolicy.rejectionFa(
          _model(runtime: 'tinyAsr', format: 'tzf', path: '/tmp/fa.tzf.gz'), DesktopPlatformSupport.linux);
      expect(tiny, contains('فقط روی اندروید'));
      final audioCpp = DesktopModelPolicy.rejectionFa(
          _model(runtime: 'audioCpp', format: 'gguf', path: '/tmp/tinyasr.gguf'), DesktopPlatformSupport.windows);
      expect(audioCpp, contains('فقط روی اندروید'));
      // Android is untouched: TinyASR is accepted there.
      expect(
        DesktopModelPolicy.rejectionFa(_model(runtime: 'tinyAsr', format: 'tzf', path: '/tmp/fa.tzf.gz'),
            DesktopPlatformSupport.android),
        isNull,
      );
    });

    test('RoutedInferenceEngine uses whisper-cli on desktop and JNI on Android', () async {
      final cli = _FakeCliWhisper();
      final jni = _FakeJniWhisper();
      final desktop = RoutedInferenceEngine(
        support: DesktopPlatformSupport.linux,
        whisper: jni,
        whisperCli: cli,
      );
      await desktop.load(_model(path: p.join(tmp.path, 'ggml-x.bin')));
      expect(cli.loadCalls, 1);
      expect(jni.loadCalls, 0);
      expect(desktop.loadedRuntime, 'whisperCpp');
      final res = await desktop.transcribe(_tone(samples: 1600));
      expect(res.text, 'cli');

      await expectLater(
        () => desktop.load(_model(id: 'tiny', runtime: 'tinyAsr', format: 'tzf', path: '/tmp/fa.tzf.gz')),
        throwsA(isA<AppException>().having((e) => e.message, 'message', contains('فقط روی اندروید'))),
      );

      final info = await desktop.fetchSystemInfo();
      expect(info, contains('whisper.cpp CLI'));

      final android = RoutedInferenceEngine(
        support: DesktopPlatformSupport.android,
        whisper: jni,
        whisperCli: cli,
      );
      await android.load(_model(path: p.join(tmp.path, 'ggml-x.bin')));
      expect(jni.loadCalls, 1);
      expect(cli.loadCalls, 1);
      expect((await android.transcribe(_tone(samples: 1600))).text, 'jni');
    });
  });

  // -------------------------------------------------------------------------
  // Desktop cloud key store (local JSON, chmod 600)
  // -------------------------------------------------------------------------
  group('Cloud key store on desktop', () {
    test('FileCloudKeyStore stores keys in a 0600 JSON file and deletes cleanly', () async {
      final store = FileCloudKeyStore(directory: tmp);
      expect(await store.read('cloud_key_openai'), isNull);
      await store.write('cloud_key_openai', 'sk-test-secret');
      await store.write('cloud_key_groq', 'gsk-test');
      expect(await store.read('cloud_key_openai'), 'sk-test-secret');
      expect(await store.read('cloud_key_groq'), 'gsk-test');

      final file = File(p.join(tmp.path, 'cloud_keys.json'));
      expect(await file.exists(), isTrue);
      final decoded = jsonDecode(await file.readAsString()) as Map;
      expect(decoded['cloud_key_openai'], 'sk-test-secret');
      if (!Platform.isWindows) {
        final mode = file.statSync().mode & 0x1FF;
        expect(mode, 0x180, reason: 'chmod 600 — owner read/write only');
      }

      await store.delete('cloud_key_openai');
      expect(await store.read('cloud_key_openai'), isNull);
      expect(await store.read('cloud_key_groq'), 'gsk-test');

      // A corrupt file never crashes the app.
      await file.writeAsString('{not json');
      expect(await store.read('cloud_key_groq'), isNull);
      await store.write('cloud_key_gemini', 'gm-key');
      expect(await store.read('cloud_key_gemini'), 'gm-key');
    });

    test('PlatformCloudKeyStore delegates on desktop and keeps channel path on Android', () async {
      final memory = MemoryCloudKeyStore();
      final desktop = PlatformCloudKeyStore(
        supportOverride: DesktopPlatformSupport.linux,
        desktopStore: memory,
      );
      await desktop.write('cloud_key_openai', 'sk-1');
      expect(await desktop.read('cloud_key_openai'), 'sk-1');
      await desktop.delete('cloud_key_openai');
      expect(await desktop.read('cloud_key_openai'), isNull);

      // Android path with no host plugin: clean fallbacks, no throw.
      final android = PlatformCloudKeyStore(supportOverride: DesktopPlatformSupport.android);
      expect(await android.read('cloud_key_openai'), isNull);
      await android.write('cloud_key_openai', 'x');
      await android.delete('cloud_key_openai');
    });
  });

  // -------------------------------------------------------------------------
  // Calendar fallback text for desktop
  // -------------------------------------------------------------------------
  group('CalendarEventText (desktop copy-to-clipboard fallback)', () {
    test('formats a timed appointment in Persian digits', () {
      final action = ExtractedAction(
        text: 'جلسه با تیم فروش',
        kind: ActionKind.appointment,
        due: DateTime(2026, 12, 28, 14, 30),
        dueText: 'فردا ساعت دو و نیم',
        hasTime: true,
      );
      final text = CalendarEventText.format(action);
      expect(text, contains('عنوان: جلسه با تیم فروش'));
      expect(text, contains('نوع: قرار'));
      expect(text, contains('تاریخ: ${Fmt.persianDigits('2026/12/28')}'));
      expect(text, contains('ساعت: ${Fmt.persianDigits('14:30')}'));
      expect(text, contains('زمان گفته‌شده در متن: فردا ساعت دو و نیم'));
      expect(text, contains('یادداشت: از VoiceAccept'));
    });

    test('handles all-day and undated tasks with sane defaults', () {
      final allDay = CalendarEventText.format(ExtractedAction(
        text: 'تماس با بانک',
        due: DateTime(2026, 12, 29),
        hasTime: false,
      ));
      expect(allDay, contains('نوع: کار'));
      expect(allDay, contains('ساعت: تمام روز'));

      final undated = CalendarEventText.format(
        const ExtractedAction(text: 'خرید نان'),
        now: DateTime(2026, 12, 27, 22, 10),
      );
      expect(undated, contains(Fmt.persianDigits('2026/12/27')));
      expect(undated, contains(Fmt.persianDigits('09:00')));
    });
  });

  // -------------------------------------------------------------------------
  // Desktop path picker helpers
  // -------------------------------------------------------------------------
  group('Desktop file picker helpers', () {
    test('expands ~, strips quotes and validates files on disk', () async {
      final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
      if (home.isNotEmpty) {
        expect(expandUserPath('~/Downloads/a.wav'), p.join(home, 'Downloads/a.wav'));
      }
      expect(expandUserPath('  "/tmp/my file.wav" '), '/tmp/my file.wav');

      final file = File(p.join(tmp.path, 'صدا.wav'))..writeAsBytesSync(List<int>.filled(12, 0));
      final picked = pickedFileFromPath(file.path);
      expect(picked, isNotNull);
      expect(picked!.path, file.path);
      expect(picked.name, 'صدا.wav');
      expect(picked.sizeBytes, 12);

      expect(pickedFileFromPath(p.join(tmp.path, 'missing.wav')), isNull);
      expect(pickedFileFromPath(tmp.path), isNull, reason: 'directories are not files');
      expect(pickedFileFromPath('   '), isNull);
    });
  });
}
