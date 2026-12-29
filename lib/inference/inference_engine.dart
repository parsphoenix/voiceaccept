import 'dart:typed_data';

import '../storage/models.dart';

class EngineConfig {
  final int threads;
  final int beamSize;
  final double temperature;
  final int maxContext;

  /// Live / streaming slice mode: greedy decoding (`best_of = 1`), no context
  /// carry-over, single segment — much faster for short rolling windows.
  final bool live;

  /// v1.5.0 «تقویت صدای ضعیف» — legacy flag (effective 15 dB gain when set).
  final bool quietBoost;

  /// v1.6.0 microphone sensitivity: maximum pre-ASR adaptive gain in dB
  /// (0 = off, standard 6 dB, «بسیار حساس» 15 dB).
  final double gainDb;

  /// v2.1.1: TinyASR tinylid code-switching in auto/mixed modes. Default on
  /// (previous behaviour); the Lombalo bilingual mode turns it off.
  final bool tinylidEnabled;

  /// v2.1.1: context-biasing phrase list (English terms, comma-separated)
  /// passed to `tinyasr_file_set_context` / `tinyasr_session_set_context`.
  /// Empty/null = no biasing.
  final String? contextPhrases;

  /// v2.1.1: context/hotword score for [contextPhrases]; clamped to `<= 7.0`.
  final double contextScore;

  /// v2.2.0: Smart Mixed Persian + English (Dictagram-style) pipeline for the
  /// official `fa.tzf` judge pack (only applied by the TinyASR engines).
  final bool smartMixedEnabled;

  /// v2.2.0: path of the English companion TinyASR pack (`en-ru-uk.tzf` /
  /// `en-fa.tzf`) used as the second ear of the Smart Mixed pipeline.
  final String? companionModelPath;

  const EngineConfig({
    this.threads = 4,
    this.beamSize = 1,
    this.temperature = 0.0,
    this.maxContext = 0,
    this.live = false,
    this.quietBoost = false,
    this.gainDb = 0.0,
    this.tinylidEnabled = true,
    this.contextPhrases,
    this.contextScore = 0.0,
    this.smartMixedEnabled = false,
    this.companionModelPath,
  });

  /// Safe context score ceiling shared by every engine adapter.
  static const double maxContextScore = 7.0;

  static double clampContextScore(double value) {
    if (value.isNaN || value <= 0) return 0;
    return value > maxContextScore ? maxContextScore : value;
  }
}

class TranscriptionSegment {
  final int t0Ms;
  final int t1Ms;
  final String text;

  const TranscriptionSegment({required this.t0Ms, required this.t1Ms, required this.text});
}

class InferenceResult {
  final String text;
  final List<TranscriptionSegment> segments;
  final String language;
  final int elapsedMs;
  final int audioMs;

  const InferenceResult({
    required this.text,
    this.segments = const [],
    this.language = '',
    this.elapsedMs = 0,
    this.audioMs = 0,
  });

  /// Real-Time Factor: processing time / audio duration.
  double get rtf => audioMs <= 0 ? 0 : elapsedMs / audioMs;
}

/// Pluggable local inference engine.
abstract class InferenceEngine {
  String get name;

  /// Whether the native runtime for this engine exists in this build.
  bool get isAvailable;

  bool get isLoaded;

  String? get loadedModelId;

  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()});

  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  });

  Future<void> unload();
}
