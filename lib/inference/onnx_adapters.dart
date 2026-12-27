import 'dart:typed_data';

import '../core/app_exception.dart';
import '../storage/models.dart';
import 'inference_engine.dart';

/// Base for runtimes that are intentionally NOT bundled in this APK.
/// They never fake transcripts: loading reports exactly which native runtime
/// is required.
abstract class UnbundledEngine implements InferenceEngine {
  final String runtimeLabel;
  final String requirementFa;

  UnbundledEngine(this.runtimeLabel, this.requirementFa);

  @override
  bool get isAvailable => false;

  @override
  bool get isLoaded => false;

  @override
  String? get loadedModelId => null;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    throw EngineUnavailableException(
      runtimeLabel,
      'موتور $runtimeLabel در این نسخه بسته‌بندی نشده است',
      detail: requirementFa,
    );
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    throw EngineUnavailableException(
      runtimeLabel,
      'موتور $runtimeLabel در این نسخه بسته‌بندی نشده است',
      detail: requirementFa,
    );
  }

  @override
  Future<void> unload() async {}
}

/// sherpa-onnx (ONNX Runtime) adapter for Zipformer/Paraformer/SenseVoice/
/// Whisper-ONNX models with hotword boosting. Interface + binding hooks are
/// ready; the native `libsherpa-onnx-jni.so` is not bundled in this build.
class SherpaOnnxEngine extends UnbundledEngine {
  SherpaOnnxEngine()
      : super(
          'sherpa-onnx / ONNX Runtime',
          'برای اجرای مدل‌های ONNX باید کتابخانهٔ بومی sherpa-onnx (libsherpa-onnx-jni.so) و رانتایم ONNX به APK اضافه شود.',
        );

  @override
  String get name => 'sherpa-onnx';
}

/// libvosk adapter for Kaldi/Vosk zipped models.
class VoskEngine extends UnbundledEngine {
  VoskEngine()
      : super(
          'Vosk (libvosk)',
          'برای اجرای مدل‌های Vosk باید کتابخانهٔ بومی libvosk.so به APK اضافه شود. مدل‌های سبک Vosk گزینهٔ خوبی برای گوشی‌های کم‌رم هستند.',
        );

  @override
  String get name => 'Vosk';
}

/// LiteRT / TFLite adapter.
class LiteRtEngine extends UnbundledEngine {
  LiteRtEngine()
      : super(
          'LiteRT (TFLite)',
          'برای اجرای مدل‌های .tflite/.task باید رانتایم LiteRT به APK اضافه شود.',
        );

  @override
  String get name => 'LiteRT';
}

/// Core ML adapter (iOS only).
class CoreMlEngine extends UnbundledEngine {
  CoreMlEngine()
      : super(
          'Core ML',
          'مدل‌های Core ML فقط روی iOS با Apple Neural Engine اجرا می‌شوند.',
        );

  @override
  String get name => 'Core ML';
}

/// Routes a model to its engine instance (single shared Whisper engine).
class EngineRegistry {
  final InferenceEngine whisper;
  final SherpaOnnxEngine sherpa = SherpaOnnxEngine();
  final VoskEngine vosk = VoskEngine();
  final LiteRtEngine liteRt = LiteRtEngine();
  final CoreMlEngine coreMl = CoreMlEngine();

  EngineRegistry(this.whisper);

  InferenceEngine? engineFor(String runtimeKey) {
    switch (runtimeKey) {
      case 'whisperCpp':
        return whisper;
      case 'onnxRuntime':
        return sherpa;
      case 'vosk':
        return vosk;
      case 'liteRt':
        return liteRt;
      case 'coreMl':
        return coreMl;
      default:
        return null;
    }
  }
}
