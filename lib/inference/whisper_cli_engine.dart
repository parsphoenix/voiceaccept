import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../audio/wav_codec.dart';
import '../core/app_exception.dart';
import '../storage/models.dart';
import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import 'inference_engine.dart';

typedef CliProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

/// Desktop offline engine: runs an existing whisper.cpp CLI (`whisper-cli`, or
/// the legacy `whisper` binary) against the selected `.bin` / `.ggml` /
/// Whisper-`.gguf` model — no extra native code is bundled in the app (zero
/// Android APK bloat).
///
/// Each transcription writes the 16 kHz mono samples to a temporary WAV and
/// calls:
/// `whisper-cli -m model -f wav -l lang -t threads -np -oj -of prefix
///  [--prompt prompt]`
/// then parses `prefix.json` (`transcription[].offsets.from/to` are ms).
/// Falls back to stdout when the JSON file is missing.
class WhisperCliEngine implements InferenceEngine {
  final DesktopPlatformSupport support;
  final DesktopToolchain? toolchainOverride;
  final CliProcessRunner? runnerOverride;
  final Directory? tempDirOverride;

  String? _modelPath;
  String? _modelId;
  String _binaryPath = '';

  WhisperCliEngine({
    DesktopPlatformSupport? support,
    this.toolchainOverride,
    this.runnerOverride,
    this.tempDirOverride,
  }) : support = support ?? DesktopPlatformSupport.current();

  DesktopToolchain get _toolchain => toolchainOverride ?? DesktopToolchain.detect();

  DesktopToolchain get toolchain => _toolchain;

  @override
  String get name => 'whisper.cpp (CLI)';

  @override
  bool get isAvailable => _toolchain.hasWhisperCli;

  @override
  bool get isLoaded => _modelPath != null;

  @override
  String? get loadedModelId => _modelId;

  String get binaryPath => _binaryPath;

  static List<String> buildArgs({
    required String modelPath,
    required String wavPath,
    required String outputPrefix,
    String language = 'auto',
    String prompt = '',
    int threads = 4,
  }) {
    final lang = language.trim().isEmpty ? 'auto' : language.trim();
    return [
      '-m',
      modelPath,
      '-f',
      wavPath,
      '-l',
      lang,
      '-t',
      '${threads.clamp(1, 64)}',
      '-np',
      '-oj',
      '-of',
      outputPrefix,
      if (prompt.trim().isNotEmpty) ...['--prompt', prompt.trim()],
    ];
  }

  /// Parses whisper.cpp `-oj` JSON output:
  /// `{"result":{"language":"fa"},"transcription":[{"offsets":{"from":0,"to":1200},"text":" سلام"}]}`.
  static ({String text, List<TranscriptionSegment> segments, String language}) parseCliJson(
    Map<String, dynamic> json,
  ) {
    final segments = <TranscriptionSegment>[];
    final words = <String>[];
    final raw = json['transcription'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final text = (item['text'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        var from = 0;
        var to = 0;
        final offsets = item['offsets'];
        if (offsets is Map) {
          from = (offsets['from'] as num?)?.toInt() ?? 0;
          to = (offsets['to'] as num?)?.toInt() ?? from;
        }
        if (to < from) to = from;
        words.add(text);
        segments.add(TranscriptionSegment(t0Ms: from, t1Ms: to, text: text));
      }
    }
    var language = '';
    final result = json['result'];
    if (result is Map && result['language'] is String) {
      language = (result['language'] as String).trim();
    }
    return (text: words.join(' ').trim(), segments: segments, language: language);
  }

  /// Cleans stdout when the JSON file is unavailable: drops whisper.cpp
  /// timestamp brackets like `[00:00:00.000 --> 00:00:02.000]`.
  static String cleanStdout(String stdout) {
    final lines = stdout.replaceAll('\r', '\n').split('\n');
    final out = <String>[];
    final ts = RegExp(r'^\s*\[[0-9:.,\s\-–>]+\]\s*');
    for (final line in lines) {
      final cleaned = line.replaceFirst(ts, '').trim();
      if (cleaned.isNotEmpty) out.add(cleaned);
    }
    return out.join(' ').trim();
  }

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (!support.isDesktop) {
      throw AppException('موتور whisper.cpp CLI فقط در نسخهٔ دسکتاپ استفاده می‌شود');
    }
    if (model.format != 'ggml' && model.format != 'gguf') {
      throw AppException('این مدل با موتور Whisper سازگار نیست',
          detail: 'فرمت ${model.format} — فقط GGML/GGUF پشتیبانی می‌شود');
    }
    if (!_toolchain.hasWhisperCli) {
      throw AppException(
        'whisper-cli روی PATH پیدا نشد',
        detail: 'برای رونویسی آفلاین روی دسکتاپ دستور whisper-cli (یا whisper) از whisper.cpp را نصب کنید '
            'و آن را در PATH قرار دهید، یا از مدل ابری (مرکز مدل → آنلاین) استفاده کنید.',
      );
    }
    final file = File(model.path);
    if (!await file.exists()) {
      throw AppException('فایل مدل «${model.displayName}» پیدا نشد', detail: model.path);
    }
    await unload();
    _modelPath = model.path;
    _modelId = model.id;
    _binaryPath = _toolchain.whisperBinary!;
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    final modelPath = _modelPath;
    if (modelPath == null) {
      throw AppException('هیچ مدل Whisper بارگذاری نشده است');
    }
    if (samples.isEmpty) {
      return const InferenceResult(text: '');
    }
    final stopwatch = Stopwatch()..start();
    final baseTmp = tempDirOverride ?? Directory.systemTemp;
    final workDir = await Directory(
      p.join(baseTmp.path, 'voiceaccept_cli_${DateTime.now().microsecondsSinceEpoch}'),
    ).create(recursive: true);
    try {
      final wavPath = p.join(workDir.path, 'audio.wav');
      await File(wavPath).writeAsBytes(WavCodec.encodeWav16(samples), flush: true);
      final outPrefix = p.join(workDir.path, 'out');
      final args = buildArgs(
        modelPath: modelPath,
        wavPath: wavPath,
        outputPrefix: outPrefix,
        language: language,
        prompt: initialPrompt,
        threads: config.threads,
      );
      final runner = runnerOverride ??
          (String executable, List<String> arguments) => Process.run(executable, arguments);
      ProcessResult result;
      try {
        result = await runner(_binaryPath.isEmpty ? (_toolchain.whisperBinary ?? 'whisper-cli') : _binaryPath, args);
      } catch (e) {
        throw AppException('اجرای whisper-cli ناموفق بود', detail: '$e');
      }
      final stdoutText = result.stdout?.toString() ?? '';
      final stderrText = result.stderr?.toString() ?? '';
      if (result.exitCode != 0) {
        throw AppException(
          'رونویسی با whisper-cli ناموفق بود',
          detail: _tail(stderrText.trim().isEmpty ? stdoutText.trim() : stderrText.trim()),
        );
      }

      var text = '';
      var segments = const <TranscriptionSegment>[];
      var detected = '';
      final jsonFile = File('$outPrefix.json');
      if (await jsonFile.exists()) {
        try {
          final decoded = jsonDecode(await jsonFile.readAsString());
          if (decoded is Map) {
            final parsed = parseCliJson(decoded.cast<String, dynamic>());
            text = parsed.text;
            segments = parsed.segments;
            detected = parsed.language;
          }
        } catch (_) {
          // fall through to stdout parsing
        }
      }
      if (text.trim().isEmpty && stdoutText.trim().isNotEmpty) {
        text = cleanStdout(stdoutText);
      }
      stopwatch.stop();
      return InferenceResult(
        text: text.trim(),
        segments: segments,
        language: detected,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } finally {
      try {
        await workDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  @override
  Future<void> unload() async {
    _modelPath = null;
    _modelId = null;
    _binaryPath = '';
  }

  static String _tail(String s) {
    final flat = s.replaceAll('\r', '\n').split('\n').where((l) => l.trim().isNotEmpty).join(' | ');
    return flat.length > 300 ? flat.substring(flat.length - 300) : flat;
  }
}
