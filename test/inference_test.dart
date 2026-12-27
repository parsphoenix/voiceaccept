import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/device_benchmark.dart';
import 'package:voiceaccept/inference/memory_guard.dart';
import 'package:voiceaccept/inference/model_format_router.dart';
import 'package:voiceaccept/inference/onnx_adapters.dart';
import 'package:voiceaccept/inference/streaming_coordinator.dart';
import 'package:voiceaccept/storage/models.dart';

void main() {
  group('ModelFormatRouter.detectFileName', () {
    test('GGML whisper file, with quantization', () {
      final info = ModelFormatRouter.detectFileName('ggml-base-q5_1.bin');
      expect(info.format, ModelFormat.ggml);
      expect(info.runtime, ModelRuntime.whisperCpp);
      expect(info.supported, isTrue);
      expect(ModelFormatRouter.extractQuantization('ggml-base-q5_1.bin'), 'Q5_1');
    });

    test('GGUF file with Q4_K_M', () {
      final info = ModelFormatRouter.detectFileName('whisper-small-Q4_K_M.gguf');
      expect(info.format, ModelFormat.gguf);
      expect(info.runtime, ModelRuntime.whisperCpp);
      expect(info.supported, isTrue);
      expect(ModelFormatRouter.extractQuantization('whisper-small-Q4_K_M.gguf'), 'Q4_K_M');
    });

    test('ONNX / ORT route to onnxRuntime and are not bundled', () {
      final onnx = ModelFormatRouter.detectFileName('encoder.onnx');
      expect(onnx.format, ModelFormat.onnx);
      expect(onnx.runtime, ModelRuntime.onnxRuntime);
      expect(onnx.supported, isFalse);
      final ort = ModelFormatRouter.detectFileName('model.ort');
      expect(ort.runtime, ModelRuntime.onnxRuntime);
      expect(ort.supported, isFalse);
    });

    test('TFLite / task route to LiteRT', () {
      expect(ModelFormatRouter.detectFileName('model.tflite').runtime, ModelRuntime.liteRt);
      expect(ModelFormatRouter.detectFileName('model.task').runtime, ModelRuntime.liteRt);
      expect(ModelFormatRouter.detectFileName('model.tflite').supported, isFalse);
    });

    test('raw PyTorch / safetensors require conversion', () {
      final st = ModelFormatRouter.detectFileName('model.safetensors');
      expect(st.format, ModelFormat.safetensors);
      expect(st.requiresConversion, isTrue);
      final pt = ModelFormatRouter.detectFileName('pytorch_model.bin');
      expect(pt.format, ModelFormat.pytorch);
      expect(pt.requiresConversion, isTrue);
      expect(pt.runtime, ModelRuntime.none);
      final pt2 = ModelFormatRouter.detectFileName('weights.pt');
      expect(pt2.requiresConversion, isTrue);
    });

    test('giant .bin with quant tag treated as GGML', () {
      expect(ModelFormatRouter.detectFileName('whisper-large-v3-q5_0.bin').format, ModelFormat.ggml);
    });

    test('Core ML and unknown', () {
      expect(ModelFormatRouter.detectFileName('model.mlpackage').runtime, ModelRuntime.coreMl);
      expect(ModelFormatRouter.detectFileName('notes.txt').format, ModelFormat.unknown);
      expect(ModelFormatRouter.detectFileName('foo.zip').format, ModelFormat.archive);
    });
  });

  group('ModelFormatRouter.detectDirectory', () {
    test('vosk folder', () {
      final info = ModelFormatRouter.detectDirectory(['am/final.mdl', 'conf/model.conf', 'graph/words.txt']);
      expect(info.format, ModelFormat.vosk);
      expect(info.runtime, ModelRuntime.vosk);
      expect(info.supported, isFalse);
    });

    test('sherpa-onnx folder', () {
      final info = ModelFormatRouter.detectDirectory(['encoder.onnx', 'decoder.onnx', 'tokens.txt']);
      expect(info.format, ModelFormat.onnx);
      expect(info.runtime, ModelRuntime.onnxRuntime);
    });

    test('ggml folder', () {
      expect(ModelFormatRouter.detectDirectory(['model.gguf']).runtime, ModelRuntime.whisperCpp);
    });
  });

  group('StreamingCoordinator (local agreement)', () {
    test('locks tokens agreed by consecutive hypotheses, keeps tail provisional', () {
      final c = StreamingCoordinator(agreementCount: 2);
      var st = c.addHypothesis('سلام دنیا');
      expect(st.confirmed, '');
      expect(st.provisional, 'سلام دنیا');

      st = c.addHypothesis('سلام دنیا');
      expect(st.confirmed, 'سلام');
      expect(st.provisional, 'دنیا');

      st = c.addHypothesis('سلام دنیا خوب');
      expect(st.confirmed, 'سلام دنیا');
      expect(st.provisional, 'خوب');

      st = c.addHypothesis('سلام دنیا خوب است');
      expect(st.confirmed, 'سلام دنیا خوب');
      expect(st.provisional, 'است');

      st = c.commitFinal('سلام دنیا خوب است.');
      expect(st.confirmed, 'سلام دنیا خوب است.');
      expect(st.provisional, '');
    });

    test('disagreeing hypotheses do not lock tokens', () {
      final c = StreamingCoordinator(agreementCount: 2);
      c.addHypothesis('سلام دنیا');
      final st = c.addHypothesis('سلام دنیای من');
      // token 1 agrees ("سلام"), but the newest hypothesis has 3 tokens → commit 1
      expect(st.confirmed, 'سلام');
      expect(st.provisional, 'دنیای من');
    });

    test('agreementCount = 3 requires three agreeing hypotheses', () {
      final c = StreamingCoordinator(agreementCount: 3);
      c.addHypothesis('a b c');
      c.addHypothesis('a b c');
      var st = c.addHypothesis('a b c');
      expect(st.confirmed, 'a b');
      expect(st.provisional, 'c');
      st = c.addHypothesis('a b c d');
      expect(st.confirmed, 'a b c');
      expect(st.provisional, 'd');
    });

    test('hypotheses that do not include confirmed prefix are still handled', () {
      final c = StreamingCoordinator(agreementCount: 2);
      c.addHypothesis('سلام دنیا');
      c.addHypothesis('سلام دنیا'); // locks "سلام"
      expect(c.confirmed, 'سلام');
      // A hypothesis that starts from scratch with the full text:
      final st = c.addHypothesis('سلام دنیا خوب');
      expect(st.confirmed, 'سلام دنیا');
      expect(st.provisional, 'خوب');
    });

    test('punctuation differences still agree', () {
      final c = StreamingCoordinator(agreementCount: 2);
      c.addHypothesis('سلام دنیا');
      final st = c.addHypothesis('سلام، دنیا.');
      // first token differs by punctuation: normalized "سلام" == "سلام"
      expect(st.confirmed, isNotEmpty);
    });

    test('reset clears state', () {
      final c = StreamingCoordinator(agreementCount: 2);
      c.addHypothesis('a b');
      c.addHypothesis('a b');
      c.reset();
      expect(c.confirmed, '');
      expect(c.provisional, '');
      expect(c.hypothesisCount, 0);
    });
  });

  group('MemoryGuard', () {
    test('ok when plenty of RAM', () {
      final v = MemoryGuard.evaluate(modelSizeBytes: 60 * 1024 * 1024, availableRamMb: 3000);
      expect(v.level, MemoryWarningLevel.ok);
      expect(v.shouldWarn, isFalse);
    });

    test('danger when model exceeds free RAM', () {
      final v = MemoryGuard.evaluate(
          modelSizeBytes: 1600 * 1024 * 1024, availableRamMb: 1200);
      expect(v.level, MemoryWarningLevel.danger);
      expect(v.shouldWarn, isTrue);
    });

    test('warning near the limit and unknown when RAM is 0', () {
      final size = 800 * 1024 * 1024; // estimate ~ 1310 MB
      final est = MemoryGuard.estimateRamMb(size);
      final v = MemoryGuard.evaluate(modelSizeBytes: size, availableRamMb: est + 50);
      expect(v.level, MemoryWarningLevel.warning);
      final u = MemoryGuard.evaluate(modelSizeBytes: 1024 * 1024, availableRamMb: 0);
      expect(u.level, MemoryWarningLevel.unknown);
    });
  });

  group('Unbundled engines report honestly', () {
    test('SherpaOnnxEngine throws EngineUnavailableException on load', () async {
      final engine = SherpaOnnxEngine();
      expect(engine.isAvailable, isFalse);
      expect(
        () => engine.load(const InstalledModel(
          id: 'm',
          displayName: 'm',
          path: '/x',
          format: 'onnx',
          runtime: 'onnxRuntime',
          sizeBytes: 1,
          installedAtMs: 0,
        )),
        throwsA(isA<Exception>()),
      );
    });

    test('EngineRegistry routes by runtime key', () {
      final dummy = _DummyWhisper();
      final reg = EngineRegistry(dummy);
      expect(reg.engineFor('whisperCpp'), same(dummy));
      expect(reg.engineFor('onnxRuntime'), isA<SherpaOnnxEngine>());
      expect(reg.engineFor('vosk'), isA<VoskEngine>());
      expect(reg.engineFor('liteRt'), isA<LiteRtEngine>());
      expect(reg.engineFor('none'), isNull);
    });
  });

  group('DeviceBenchmark synthetic probe', () {
    test('produces deterministic non-silent 16k probe', () {
      final a = DeviceBenchmark.syntheticProbe(durationMs: 1000);
      final b = DeviceBenchmark.syntheticProbe(durationMs: 1000);
      expect(a.length, 16000);
      expect(a[100], b[100]);
      var max = 0.0;
      for (final v in a) {
        if (v.abs() > max) max = v.abs();
      }
      expect(max, greaterThan(0.01));
      expect(max, lessThan(0.2));
    });
  });
}

class _DummyWhisper implements InferenceEngine {
  @override
  String get name => 'dummy';
  @override
  bool get isAvailable => true;
  @override
  bool get isLoaded => false;
  @override
  String? get loadedModelId => null;
  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {}
  @override
  Future<InferenceResult> transcribe(dynamic samples,
          {String language = 'auto',
          String initialPrompt = '',
          EngineConfig config = const EngineConfig()}) async =>
      const InferenceResult(text: '');
  @override
  Future<void> unload() async {}
}
