/// Detects a model file/folder format and the native runtime it needs.
library;

enum ModelFormat { gguf, ggml, tzf, onnx, ort, tflite, task, vosk, safetensors, pytorch, coreml, archive, unknown }

enum ModelRuntime { whisperCpp, tinyAsr, audioCpp, onnxRuntime, vosk, liteRt, coreMl, none }

class ModelFormatInfo {
  final ModelFormat format;
  final ModelRuntime runtime;
  final bool supported; // runtime actually bundled in this APK
  final bool requiresConversion;
  final String titleFa;
  final String noteFa;

  const ModelFormatInfo({
    required this.format,
    required this.runtime,
    required this.supported,
    required this.requiresConversion,
    required this.titleFa,
    required this.noteFa,
  });

  String get formatKey => format.name;
  String get runtimeKey => runtime.name;
}

class ModelFormatRouter {
  ModelFormatRouter._();

  static final RegExp _quantTag = RegExp(
    r'(q[1-8](?:_[0-9k]|_k|_0|_1)?|f16|f32|bf16|fp16|fp32|int8|int4|iq[1-4])',
    caseSensitive: false,
  );

  static final RegExp _quantExact = RegExp(
    r'[-_.](q[1-8](?:_[0-9km]){0,2}|f16|f32|bf16|fp16|fp32|int8|int4|iq[1-4])(?=[-_.]|$)',
    caseSensitive: false,
  );

  /// Extracts the quantization tag from a filename, e.g.
  /// `ggml-base-q5_1.bin` → `Q5_1`, `model.Q4_K_M.gguf` → `Q4_K_M`.
  static String? extractQuantization(String fileName) {
    final base = fileName.split('/').last;
    final m = _quantExact.firstMatch(base) ?? _quantTag.firstMatch(base);
    if (m == null) return null;
    return m.group(1)!.toUpperCase();
  }

  static String _extension(String fileName) {
    final name = fileName.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return '';
    return name.substring(dot).toLowerCase();
  }

  /// [ggufFamily] is the optional result of reading the GGUF header
  /// (`GgufProbe.readFamily`): when it is `tinyasr`, a `.gguf` file is routed to
  /// the bundled audio.cpp TinyASR runtime even if its file name has no
  /// `tinyasr` marker.
  static ModelFormatInfo detectFileName(String fileName, {String? ggufFamily}) {
    final lower = fileName.toLowerCase();
    final base = lower.split('/').last;
    final family = (ggufFamily ?? '').toLowerCase();

    // TinyASR native packs: .tzf.gz / .tzf, and plain .gz archives (the format
    // Hugging Face serves TinyASR packs in). Auxiliary gzip files of the same
    // repository (Silero VAD .onnx.gz, language-id .bin.gz, punctuation
    // .tpar.gz) are not models and fall through to unknown.
    final auxGz = base.endsWith('.onnx.gz') || base.endsWith('.tpar.gz') || base.endsWith('.bin.gz');
    if (base.endsWith('.tzf.gz') ||
        base.endsWith('.tzf') ||
        (base.endsWith('.gz') && !auxGz) ||
        family == 'tinyasr-tzf') {
      return const ModelFormatInfo(
        format: ModelFormat.tzf,
        runtime: ModelRuntime.tinyAsr,
        supported: true,
        requiresConversion: false,
        titleFa: 'TinyASR (‎.tzf.gz)',
        noteFa: 'با موتور بومی TinyASR (Rust) روی همین گوشی اجرا می‌شود؛ فایل gz هنگام بارگذاری خودکار باز می‌شود.',
      );
    }

    final ext = _extension(lower);

    switch (ext) {
      case '.gguf':
        if (family == 'tinyasr' || base.contains('tinyasr')) {
          return const ModelFormatInfo(
            format: ModelFormat.gguf,
            runtime: ModelRuntime.audioCpp,
            supported: true,
            requiresConversion: false,
            titleFa: 'GGUF (TinyASR · audio.cpp)',
            noteFa: 'با موتور audio.cpp (خانوادهٔ TinyASR) اجرا می‌شود — پک‌های Zipformer2 مانند en-fa. '
                'پک خالص فارسی (fa) فقط با فرمت ‎.tzf.gz پشتیبانی می‌شود.',
          );
        }
        return const ModelFormatInfo(
          format: ModelFormat.gguf,
          runtime: ModelRuntime.whisperCpp,
          supported: true,
          requiresConversion: false,
          titleFa: 'GGUF (whisper.cpp)',
          noteFa: 'با موتور Whisper بومی (whisper.cpp) روی همین گوشی اجرا می‌شود.',
        );
      case '.ggml':
        return const ModelFormatInfo(
          format: ModelFormat.ggml,
          runtime: ModelRuntime.whisperCpp,
          supported: true,
          requiresConversion: false,
          titleFa: 'GGML (whisper.cpp)',
          noteFa: 'با موتور Whisper بومی (whisper.cpp) روی همین گوشی اجرا می‌شود.',
        );
      case '.bin':
        if (lower.contains('ggml') || lower.contains('whisper') || _quantTag.hasMatch(lower)) {
          return const ModelFormatInfo(
            format: ModelFormat.ggml,
            runtime: ModelRuntime.whisperCpp,
            supported: true,
            requiresConversion: false,
            titleFa: 'GGML Whisper (whisper.cpp)',
            noteFa: 'فایل GGML سازگار با whisper.cpp؛ روی گوشی اجرا می‌شود.',
          );
        }
        return const ModelFormatInfo(
          format: ModelFormat.pytorch,
          runtime: ModelRuntime.none,
          supported: false,
          requiresConversion: true,
          titleFa: 'PyTorch / checkpoint خام',
          noteFa: 'وزن‌های خام PyTorch روی گوشی اجرا نمی‌شوند؛ نسخهٔ GGUF یا ONNX آن را پیدا یا تبدیل کنید.',
        );
      case '.onnx':
        return const ModelFormatInfo(
          format: ModelFormat.onnx,
          runtime: ModelRuntime.onnxRuntime,
          supported: false,
          requiresConversion: false,
          titleFa: 'ONNX (sherpa-onnx)',
          noteFa: 'به رانتایم ONNX Runtime / sherpa-onnx نیاز دارد که در این APK بسته‌بندی نشده است.',
        );
      case '.ort':
        return const ModelFormatInfo(
          format: ModelFormat.ort,
          runtime: ModelRuntime.onnxRuntime,
          supported: false,
          requiresConversion: false,
          titleFa: 'ONNX Runtime (.ort)',
          noteFa: 'به رانتایم ONNX Runtime نیاز دارد که در این APK بسته‌بندی نشده است.',
        );
      case '.tflite':
        return const ModelFormatInfo(
          format: ModelFormat.tflite,
          runtime: ModelRuntime.liteRt,
          supported: false,
          requiresConversion: false,
          titleFa: 'LiteRT / TFLite',
          noteFa: 'به رانتایم LiteRT نیاز دارد که در این APK بسته‌بندی نشده است.',
        );
      case '.task':
        return const ModelFormatInfo(
          format: ModelFormat.task,
          runtime: ModelRuntime.liteRt,
          supported: false,
          requiresConversion: false,
          titleFa: 'LiteRT Task (.task)',
          noteFa: 'به رانتایم LiteRT نیاز دارد که در این APK بسته‌بندی نشده است.',
        );
      case '.safetensors':
      case '.pt':
      case '.pth':
      case '.ckpt':
      case '.h5':
        return const ModelFormatInfo(
          format: ModelFormat.safetensors,
          runtime: ModelRuntime.none,
          supported: false,
          requiresConversion: true,
          titleFa: 'PyTorch / Safetensors',
          noteFa: 'وزن‌های خام PyTorch روی گوشی اجرا نمی‌شوند؛ از جست‌وجوی جایگزین GGUF/ONNX استفاده کنید.',
        );
      case '.mlmodelc':
      case '.mlpackage':
        return const ModelFormatInfo(
          format: ModelFormat.coreml,
          runtime: ModelRuntime.coreMl,
          supported: false,
          requiresConversion: false,
          titleFa: 'Core ML (iOS)',
          noteFa: 'فقط روی iOS با Apple Neural Engine اجرا می‌شود.',
        );
      case '.zip':
        return const ModelFormatInfo(
          format: ModelFormat.archive,
          runtime: ModelRuntime.none,
          supported: false,
          requiresConversion: true,
          titleFa: 'بستهٔ فشرده (ZIP)',
          noteFa: 'مدل‌های Vosk به‌صورت ZIP هستند و باید از حالت فشرده خارج شوند.',
        );
      default:
        return const ModelFormatInfo(
          format: ModelFormat.unknown,
          runtime: ModelRuntime.none,
          supported: false,
          requiresConversion: false,
          titleFa: 'نامشخص',
          noteFa: 'فرمت این فایل شناسایی نشد.',
        );
    }
  }

  /// Detects the format of a model folder from its relative file list.
  static ModelFormatInfo detectDirectory(List<String> relativeFiles) {
    final lower = relativeFiles.map((f) => f.toLowerCase()).toList();
    if (lower.any((f) => f.endsWith('final.mdl') || f.endsWith('model.conf') || f.contains('/am/'))) {
      return const ModelFormatInfo(
        format: ModelFormat.vosk,
        runtime: ModelRuntime.vosk,
        supported: false,
        requiresConversion: false,
        titleFa: 'Vosk (پوشهٔ مدل)',
        noteFa: 'به کتابخانهٔ libvosk نیاز دارد که در این APK بسته‌بندی نشده است.',
      );
    }
    if (lower.any((f) => f.endsWith('.tzf.gz') || f.endsWith('.tzf'))) {
      return const ModelFormatInfo(
        format: ModelFormat.tzf,
        runtime: ModelRuntime.tinyAsr,
        supported: true,
        requiresConversion: false,
        titleFa: 'پوشهٔ TinyASR (‎.tzf.gz)',
        noteFa: 'با موتور بومی TinyASR (Rust) اجرا می‌شود.',
      );
    }
    if (lower.any((f) => f.endsWith('.gguf')) || lower.any((f) => f.contains('ggml'))) {
      final hasTinyAsr = lower.any((f) => f.endsWith('.gguf') && f.split('/').last.contains('tinyasr'));
      return ModelFormatInfo(
        format: ModelFormat.gguf,
        runtime: hasTinyAsr ? ModelRuntime.audioCpp : ModelRuntime.whisperCpp,
        supported: true,
        requiresConversion: false,
        titleFa: hasTinyAsr ? 'پوشهٔ GGUF (TinyASR · audio.cpp)' : 'پوشهٔ GGUF/GGML',
        noteFa: hasTinyAsr
            ? 'با موتور audio.cpp (خانوادهٔ TinyASR) اجرا می‌شود.'
            : 'با whisper.cpp اجرا می‌شود.',
      );
    }
    if (lower.any((f) => f.endsWith('.onnx')) || lower.any((f) => f.endsWith('.ort'))) {
      return const ModelFormatInfo(
        format: ModelFormat.onnx,
        runtime: ModelRuntime.onnxRuntime,
        supported: false,
        requiresConversion: false,
        titleFa: 'پوشهٔ ONNX (sherpa-onnx)',
        noteFa: 'به رانتایم ONNX Runtime / sherpa-onnx نیاز دارد که در این APK بسته‌بندی نشده است.',
      );
    }
    if (lower.any((f) => f.endsWith('.tflite') || f.endsWith('.task'))) {
      return const ModelFormatInfo(
        format: ModelFormat.tflite,
        runtime: ModelRuntime.liteRt,
        supported: false,
        requiresConversion: false,
        titleFa: 'پوشهٔ LiteRT',
        noteFa: 'به رانتایم LiteRT نیاز دارد که در این APK بسته‌بندی نشده است.',
      );
    }
    return const ModelFormatInfo(
      format: ModelFormat.unknown,
      runtime: ModelRuntime.none,
      supported: false,
      requiresConversion: false,
      titleFa: 'فایل مدل پیدا نشد',
      noteFa: 'در این پوشه فایل مدل شناخته‌شده‌ای وجود ندارد.',
    );
  }

  static ModelFormatInfo infoForKeys(String formatKey, String runtimeKey) {
    // Used when reconstructing info from a persisted InstalledModel.
    for (final f in ModelFormat.values) {
      if (f.name == formatKey) {
        final runtime = ModelRuntime.values.firstWhere(
          (r) => r.name == runtimeKey,
          orElse: () => ModelRuntime.none,
        );
        final supported = runtime == ModelRuntime.whisperCpp ||
            runtime == ModelRuntime.tinyAsr ||
            runtime == ModelRuntime.audioCpp;
        final note = switch (runtime) {
          ModelRuntime.whisperCpp => 'با موتور Whisper بومی اجرا می‌شود.',
          ModelRuntime.tinyAsr => 'با موتور بومی TinyASR (‎.tzf.gz) اجرا می‌شود.',
          ModelRuntime.audioCpp => 'با موتور audio.cpp (TinyASR GGUF) اجرا می‌شود.',
          _ => 'رانتایم این فرمت در این نسخه بسته‌بندی نشده است.',
        };
        final title = switch (runtime) {
          ModelRuntime.tinyAsr => 'TinyASR',
          ModelRuntime.audioCpp => 'GGUF · audio.cpp',
          _ => f.name.toUpperCase(),
        };
        return ModelFormatInfo(
          format: f,
          runtime: runtime,
          supported: supported,
          requiresConversion: f == ModelFormat.pytorch || f == ModelFormat.safetensors,
          titleFa: title,
          noteFa: note,
        );
      }
    }
    return detectFileName('unknown');
  }
}
