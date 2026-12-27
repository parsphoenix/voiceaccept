import 'dart:typed_data';

import '../audio/adaptive_gain.dart';
import '../core/app_exception.dart';
import '../storage/models.dart';
import 'audio_cpp_engine.dart';
import 'gguf_probe.dart';
import 'inference_engine.dart';
import 'model_format_router.dart';
import 'tiny_asr_engine.dart';
import 'whisper_engine.dart';

/// Routes an installed model to the bundled engine that can really run it:
///
///  - `.bin` / `.ggml` and Whisper-compatible `.gguf` → whisper.cpp
///  - `.tzf.gz` / `.tzf` / `.gz` → TinyASR native (Rust)
///  - TinyASR `.gguf` (name or GGUF header family `tinyasr`) → audio.cpp C API
class RoutedInferenceEngine implements InferenceEngine {
  final WhisperEngine _whisper;
  final TinyAsrEngine _tinyAsr;
  final AudioCppEngine _audioCpp;

  InferenceEngine? _active;
  String? _modelId;
  String? _runtimeKey;

  RoutedInferenceEngine({
    WhisperEngine? whisper,
    TinyAsrEngine? tinyAsr,
    AudioCppEngine? audioCpp,
  })  : _whisper = whisper ?? WhisperEngine(),
        _tinyAsr = tinyAsr ?? TinyAsrEngine(),
        _audioCpp = audioCpp ?? AudioCppEngine();

  WhisperEngine get whisper => _whisper;
  TinyAsrEngine get tinyAsr => _tinyAsr;
  AudioCppEngine get audioCpp => _audioCpp;

  /// `tinyAsr` | `audioCpp` | `whisperCpp` for the loaded model.
  String? get loadedRuntime => _runtimeKey;

  /// Languages of the loaded TinyASR pack (native or GGUF), if any.
  List<String> get loadedLanguages => switch (_active) {
        TinyAsrEngine e => e.languages,
        AudioCppEngine e => e.languages,
        _ => const [],
      };

  @override
  String get name => _active?.name ?? 'voiceaccept-routed';

  @override
  bool get isAvailable => true;

  @override
  bool get isLoaded => _active?.isLoaded ?? false;

  @override
  String? get loadedModelId => _modelId;

  /// Chooses the engine for [model]; exposed for unit tests.
  Future<ModelRuntime> resolveRuntimeFor(InstalledModel model) async {
    final info = ModelFormatRouter.infoForKeys(model.format, model.runtime);
    if (model.runtime == ModelRuntime.tinyAsr.name || info.runtime == ModelRuntime.tinyAsr) {
      return ModelRuntime.tinyAsr;
    }
    if (model.runtime == ModelRuntime.audioCpp.name || info.runtime == ModelRuntime.audioCpp) {
      return ModelRuntime.audioCpp;
    }
    final base = model.path.split('/').last.toLowerCase();
    if (base.endsWith('.tzf') || base.endsWith('.tzf.gz')) return ModelRuntime.tinyAsr;
    if (base.endsWith('.gz') && !base.endsWith('.onnx.gz')) return ModelRuntime.tinyAsr;
    if (base.endsWith('.gguf') || model.format == ModelFormat.gguf.name) {
      if (base.contains('tinyasr')) return ModelRuntime.audioCpp;
      final family = await GgufProbe.readFamily(model.path);
      if (family == 'tinyasr') return ModelRuntime.audioCpp;
      return ModelRuntime.whisperCpp;
    }
    return ModelRuntime.whisperCpp;
  }

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (_active != null) await unload();
    final runtime = await resolveRuntimeFor(model);
    final InferenceEngine engine = switch (runtime) {
      ModelRuntime.tinyAsr => _tinyAsr,
      ModelRuntime.audioCpp => _audioCpp,
      _ => _whisper,
    };
    await engine.load(model, config: config);
    _active = engine;
    _modelId = model.id;
    _runtimeKey = runtime.name;
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    final engine = _active;
    if (engine == null || !engine.isLoaded) {
      throw AppException('هیچ مدلی بارگذاری نشده است');
    }
    // v1.6.0 mic sensitivity: adaptive pre-ASR gain + soft limiter with the
    // sensitivity-derived cap (standard = gentle ≤6 dB). The input is copied,
    // the caller's buffer is never modified.
    final gainDb = config.gainDb > 0 ? config.gainDb : (config.quietBoost ? 15.0 : 0.0);
    final input = gainDb >= 0.5 ? AdaptiveGain.process(samples, maxGainDb: gainDb) : samples;
    return engine.transcribe(
      input,
      language: language,
      initialPrompt: initialPrompt,
      config: config,
    );
  }

  @override
  Future<void> unload() async {
    final engine = _active;
    _active = null;
    _modelId = null;
    _runtimeKey = null;
    if (engine != null) await engine.unload();
  }

  /// Native runtime details for the About screen.
  Future<String> fetchSystemInfo() async {
    final whisperInfo = await _whisper.fetchSystemInfo();
    final parts = <String>[
      if (whisperInfo.isNotEmpty) whisperInfo,
      'TinyASR native (‎.tzf.gz) فعال',
      'audio.cpp TinyASR GGUF فعال',
    ];
    return parts.join('\n');
  }
}
