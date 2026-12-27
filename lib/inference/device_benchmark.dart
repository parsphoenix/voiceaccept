import 'dart:math' as math;
import 'dart:typed_data';

import '../storage/models.dart';
import 'inference_engine.dart';

class BenchmarkResult {
  final String modelId;
  final int audioMs;
  final int elapsedMs;
  final int loadMs;
  final double rtf;
  final int probeSampleRate;
  final bool usedSpeechProbe;

  const BenchmarkResult({
    required this.modelId,
    required this.audioMs,
    required this.elapsedMs,
    required this.loadMs,
    required this.rtf,
    this.probeSampleRate = 16000,
    this.usedSpeechProbe = false,
  });

  /// Human-readable verdict in Persian.
  String get verdictFa {
    if (rtf <= 0) return 'اندازه‌گیری نشد';
    if (rtf < 0.35) return 'بسیار سریع (سریع‌تر از زمان واقعی)';
    if (rtf < 0.7) return 'سریع';
    if (rtf < 1.0) return 'قابل قبول';
    if (rtf < 2.0) return 'کند';
    return 'بسیار کند (برای دیکتهٔ زنده مناسب نیست)';
  }
}

class DeviceBenchmark {
  DeviceBenchmark._();

  /// Builds a deterministic probe signal: 220 Hz hum with slow amplitude
  /// modulation + light noise, so the encoder/decoder actually run.
  static Float32List syntheticProbe({int durationMs = 3000, int sampleRate = 16000}) {
    final n = (sampleRate * durationMs / 1000).round();
    final out = Float32List(n);
    final rnd = math.Random(42);
    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final envelope = 0.5 + 0.5 * math.sin(2 * math.pi * 1.5 * t);
      out[i] = 0.06 * envelope * math.sin(2 * math.pi * 220 * t) + (rnd.nextDouble() - 0.5) * 0.004;
    }
    return out;
  }

  /// Runs the engine on the provided speech samples or the synthetic probe and
  /// reports real elapsed timing and RTF.
  static Future<BenchmarkResult> run({
    required InferenceEngine engine,
    required InstalledModel model,
    EngineConfig config = const EngineConfig(),
    Float32List? speechSamples,
    int probeDurationMs = 3000,
    String language = 'fa',
  }) async {
    // (Re)load to measure load time and ensure the model is warm.
    var loadMs = 0;
    if (!engine.isLoaded || engine.loadedModelId != model.id) {
      final sw = Stopwatch()..start();
      await engine.load(model, config: config);
      sw.stop();
      loadMs = sw.elapsedMilliseconds;
    }

    final samples = speechSamples ?? syntheticProbe(durationMs: probeDurationMs);
    final result = await engine.transcribe(
      samples,
      language: language,
      initialPrompt: '',
      config: config,
    );
    final audioMs = (samples.length * 1000 / 16000).round();
    final rtf = audioMs <= 0 ? 0.0 : result.elapsedMs / audioMs;
    return BenchmarkResult(
      modelId: model.id,
      audioMs: audioMs,
      elapsedMs: result.elapsedMs,
      loadMs: loadMs,
      rtf: rtf,
      usedSpeechProbe: speechSamples != null,
    );
  }
}
