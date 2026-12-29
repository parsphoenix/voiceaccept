import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../core/app_exception.dart';
import '../storage/models.dart';
import '../system_integration/desktop_support.dart';
import 'inference_engine.dart';
import 'mixed_asr_pipeline.dart';
import 'tiny_asr_language.dart';

typedef FileExistsCheck = bool Function(String path);

/// Locates the desktop engine shared libraries bundled beside the executable:
///
/// - Linux: `libvoicewhisper.so`, `libvoicetinyasr.so`, `libvoiceaudiocpp.so`
/// - Windows: `voicewhisper.dll`, `voicetinyasr.dll`, `voiceaudiocpp.dll`
/// - macOS: `libvoicewhisper.dylib`, `libvoicetinyasr.dylib`, `libvoiceaudiocpp.dylib`
///
/// Looked up in `<exe dir>`, `<exe dir>/lib`, `<exe dir>/data/native` and
/// `<exe dir>/../lib`. When a library is missing the caller falls back to
/// `whisper-cli` or Cloud STT (never crashes).
class DesktopEngineLibraries {
  final String? whisperLib;
  final String? tinyAsrLib;
  final String? audioCppLib;

  const DesktopEngineLibraries({this.whisperLib, this.tinyAsrLib, this.audioCppLib});

  static const DesktopEngineLibraries none = DesktopEngineLibraries();

  bool get hasWhisper => whisperLib != null;
  bool get hasTinyAsr => tinyAsrLib != null;
  bool get hasAudioCpp => audioCppLib != null;

  static String libraryFileName(String base, {required bool isWindows, required bool isMacOS}) {
    if (isWindows) return '$base.dll';
    if (isMacOS) return 'lib$base.dylib';
    return 'lib$base.so';
  }

  static List<String> searchDirectories({String? executablePath, String? platformOverride}) {
    final exe = executablePath ?? Platform.resolvedExecutable;
    final dir = p.dirname(exe);
    final os = platformOverride ?? Platform.operatingSystem;
    final isWindows = os == 'windows';
    final isMac = os == 'macos';
    return <String>[
      dir,
      p.join(dir, 'lib'),
      p.join(dir, 'data', 'native'),
      if (isMac) p.join(dir, '..', 'Frameworks'),
      if (!isWindows && !isMac) p.join(dir, '..', 'lib'),
    ];
  }

  static String? findLibrary(
    String base, {
    String? executablePath,
    String? platformOverride,
    FileExistsCheck? exists,
  }) {
    final os = platformOverride ?? Platform.operatingSystem;
    final name = libraryFileName(base, isWindows: os == 'windows', isMacOS: os == 'macos');
    final check = exists ?? (String path) => File(path).existsSync();
    for (final dir in searchDirectories(executablePath: executablePath, platformOverride: os)) {
      final candidate = p.join(dir, name);
      if (check(candidate)) return candidate;
    }
    return null;
  }

  static DesktopEngineLibraries detect({
    String? executablePath,
    String? platformOverride,
    FileExistsCheck? exists,
  }) {
    String? find(String base) => findLibrary(
          base,
          executablePath: executablePath,
          platformOverride: platformOverride,
          exists: exists,
        );
    return DesktopEngineLibraries(
      whisperLib: find('voicewhisper'),
      tinyAsrLib: find('voicetinyasr'),
      audioCppLib: find('voiceaudiocpp'),
    );
  }

  /// Finds the bundled Silero VAD model (`silero_vad.onnx`) required by
  /// TinyASR, next to the model file or inside the app bundle assets.
  static String? findSileroVad({String? modelPath, String? executablePath, FileExistsCheck? exists}) {
    final check = exists ?? (String path) => File(path).existsSync();
    final exe = executablePath ?? Platform.resolvedExecutable;
    final exeDir = p.dirname(exe);
    final candidates = <String>[
      if (modelPath != null) p.join(p.dirname(modelPath), 'silero_vad.onnx'),
      if (modelPath != null) p.join(modelPath, 'silero_vad.onnx'),
      p.join(exeDir, 'data', 'flutter_assets', 'assets', 'models', 'silero_vad.onnx'),
      p.join(exeDir, 'assets', 'models', 'silero_vad.onnx'),
      p.join(exeDir, 'models', 'silero_vad.onnx'),
    ];
    for (final c in candidates) {
      if (check(c)) return c;
    }
    return null;
  }

  /// v2.2.1: finds the bundled tinylid language-ID model (`tinylid.bin`) for
  /// the desktop Smart Mixed pipeline, next to the model file or inside the
  /// app bundle assets (same lookup as [findSileroVad]).
  static String? findTinylid({String? modelPath, String? executablePath, FileExistsCheck? exists}) {
    final check = exists ?? (String path) => File(path).existsSync();
    final exe = executablePath ?? Platform.resolvedExecutable;
    final exeDir = p.dirname(exe);
    final candidates = <String>[
      if (modelPath != null) p.join(p.dirname(modelPath), 'tinylid.bin'),
      if (modelPath != null) p.join(modelPath, 'tinylid.bin'),
      p.join(exeDir, 'data', 'flutter_assets', 'assets', 'models', 'tinylid.bin'),
      p.join(exeDir, 'assets', 'models', 'tinylid.bin'),
      p.join(exeDir, 'models', 'tinylid.bin'),
    ];
    for (final c in candidates) {
      if (check(c)) return c;
    }
    return null;
  }
}

/// Shared JSON parsing helpers for the desktop FFI engines (unit tested).
class DesktopEngineJson {
  DesktopEngineJson._();

  /// Whisper desktop C API JSON:
  /// `{"text":"…","language":"fa","segments":[{"t0":0,"t1":900,"text":"…"}]}`.
  static ({String text, List<TranscriptionSegment> segments, String language}) parseWhisper(String json) {
    final decoded = jsonDecode(json);
    if (decoded is! Map) return (text: '', segments: const [], language: '');
    final text = (decoded['text'] ?? '').toString().trim();
    final language = (decoded['language'] ?? '').toString().trim();
    final segments = <TranscriptionSegment>[];
    final raw = decoded['segments'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final t = (item['text'] ?? '').toString().trim();
        if (t.isEmpty) continue;
        final t0 = (item['t0'] as num?)?.toInt() ?? 0;
        final t1 = (item['t1'] as num?)?.toInt() ?? t0;
        segments.add(TranscriptionSegment(t0Ms: t0, t1Ms: t1 < t0 ? t0 : t1, text: t));
      }
    }
    return (text: text, segments: segments, language: language);
  }

  /// TinyASR desktop C API JSON:
  /// `{"language":"fa","error":"","pieces":["[{\"text\":\"…\",\"start\":0.5,\"end\":0.9}]"]}`.
  /// Times are in seconds; converted to milliseconds.
  static ({String text, List<TranscriptionSegment> segments, String language, String error}) parseTinyAsr(
    String json, {
    String fallbackLanguage = '',
  }) {
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      return (text: '', segments: const [], language: fallbackLanguage, error: 'invalid json');
    }
    final language = (decoded['language'] ?? fallbackLanguage).toString();
    final error = (decoded['error'] ?? '').toString();
    final words = <String>[];
    final segments = <TranscriptionSegment>[];
    final pieces = decoded['pieces'];
    if (pieces is List) {
      for (final piece in pieces) {
        dynamic parsed;
        if (piece is String) {
          try {
            parsed = jsonDecode(piece);
          } catch (_) {
            continue;
          }
        } else {
          parsed = piece;
        }
        if (parsed is! List) continue;
        for (final word in parsed) {
          if (word is! Map) continue;
          final text = (word['text'] ?? '').toString().trim();
          if (text.isEmpty) continue;
          final start = ((word['start'] as num?)?.toDouble() ?? 0.0) * 1000;
          final end = ((word['end'] as num?)?.toDouble() ?? 0.0) * 1000;
          words.add(text);
          segments.add(TranscriptionSegment(
            t0Ms: start.round().clamp(0, 1 << 31),
            t1Ms: end.round() < start.round() ? start.round() : end.round(),
            text: text,
          ));
        }
      }
    }
    return (text: words.join(' ').trim(), segments: segments, language: language, error: error);
  }

  /// audio.cpp desktop C API JSON:
  /// `{"text":"…","language":"fa","segments":[{"t0":0,"t1":1200,"text":"…"}],"error":""}`.
  static ({String text, List<TranscriptionSegment> segments, String language, String error}) parseAudioCpp(
    String json, {
    String fallbackLanguage = '',
  }) {
    final decoded = jsonDecode(json);
    if (decoded is! Map) {
      return (text: '', segments: const [], language: fallbackLanguage, error: 'invalid json');
    }
    final text = (decoded['text'] ?? '').toString().trim();
    final language = (decoded['language'] ?? fallbackLanguage).toString();
    final error = (decoded['error'] ?? '').toString();
    final segments = <TranscriptionSegment>[];
    final raw = decoded['segments'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final t = (item['text'] ?? '').toString().trim();
        if (t.isEmpty) continue;
        final t0 = (item['t0'] as num?)?.toInt() ?? 0;
        final t1 = (item['t1'] as num?)?.toInt() ?? t0;
        segments.add(TranscriptionSegment(t0Ms: t0, t1Ms: t1 < t0 ? t0 : t1, text: t));
      }
    }
    return (text: text, segments: segments, language: language, error: error);
  }

  static List<String> parseLanguageList(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return [
          for (final l in decoded)
            if (l != null && l.toString().trim().isNotEmpty) l.toString(),
        ];
      }
    } catch (_) {}
    return const [];
  }
}

/// Safe accessors for native `const char*` returns (nullptr-safe).
String _safeString(_StringFnDart? fn) {
  if (fn == null) return '';
  try {
    final ptr = fn();
    return ptr == nullptr ? '' : ptr.toDartString();
  } catch (_) {
    return '';
  }
}

String? _safeHandleString(_HandleStringFnDart? fn, Pointer<Void> handle) {
  if (fn == null || handle == nullptr) return null;
  try {
    final ptr = fn(handle);
    return ptr == nullptr ? null : ptr.toDartString();
  } catch (_) {
    return null;
  }
}

/// TinyASR packs are distributed as `.tzf.gz`; the native loader expects the
/// raw `.tzf`. Android's Kotlin bridge gunzips once next to the original file;
/// desktop does the same in Dart (pure `dart:io` GZipCodec, no shell).
class DesktopTinyAsrFiles {
  DesktopTinyAsrFiles._();

  static String unpackedPathFor(String path) {
    final lower = path.toLowerCase();
    if (!lower.endsWith('.gz') || lower.endsWith('.onnx.gz')) return path;
    return path.substring(0, path.length - 3);
  }

  static Future<String> resolvePackPath(String path, {bool Function(String path)? exists}) async {
    final lower = path.toLowerCase();
    if (!lower.endsWith('.gz') || lower.endsWith('.onnx.gz')) return path;
    final target = unpackedPathFor(path);
    final check = exists ?? (String p) => File(p).existsSync();
    final source = File(path);
    final out = File(target);
    // Reuse an existing unpacked pack if it is at least half the gzip size
    // (a partial previous attempt is smaller than that and is rebuilt).
    try {
      if (check(target)) {
        final srcLen = await source.length();
        final outLen = await out.length();
        if (srcLen > 0 && outLen > srcLen ~/ 2) return target;
      }
      await source.openRead().transform(GZipCodec().decoder).pipe(out.openWrite());
      return target;
    } catch (e) {
      throw AppException(
        'پک فشردهٔ TinyASR (‎.tzf.gz) باز نشد',
        detail: '$e — $path',
      );
    }
  }
}

// ---------------------------------------------------------------------------
// FFI signatures (shared by the three desktop engines)
// ---------------------------------------------------------------------------
typedef _InitNative = Pointer<Void> Function(Pointer<Utf8>, Int32);
typedef _InitDart = Pointer<Void> Function(Pointer<Utf8>, int);
typedef _Init2Native = Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _Init2Dart = Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _FreeNative = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);
typedef _TranscribeJsonNative = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Int32,
  Int32,
  Float,
  Int32,
  Int32,
);
typedef _TranscribeJsonDart = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Utf8>,
  Pointer<Utf8>,
  int,
  int,
  double,
  int,
  int,
);
/// v2.0.1: TinyASR and audio.cpp C APIs take FIVE arguments
/// (`handle, samples, n, language, beam_size`). v2.0.0 reused the 10-argument
/// whisper signature for them, so `beam_size` received the low 32 bits of the
/// `prompt` pointer — undefined behaviour on every platform.
typedef _TranscribeShortNative = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Utf8>,
  Int32,
);
typedef _TranscribeShortDart = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Utf8>,
  int,
);

/// v2.1.1: `va_tinyasr_transcribe_ctx_json(handle, samples, n, language,
/// beam_size, context, score)` — same as above plus a context-biasing phrase
/// string and a hotword score (clamped to `<= 7.0`).
typedef _TranscribeCtxNative = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Utf8>,
  Int32,
  Pointer<Utf8>,
  Float,
);
typedef _TranscribeCtxDart = Pointer<Utf8> Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Utf8>,
  int,
  Pointer<Utf8>,
  double,
);
typedef _StringFnNative = Pointer<Utf8> Function();
typedef _StringFnDart = Pointer<Utf8> Function();
typedef _HandleStringFnNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _HandleStringFnDart = Pointer<Utf8> Function(Pointer<Void>);

// v2.2.1: desktop tinylid bindings (va_tinylid_init / free / detect / speech_ms).
typedef _LidInitNative = Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _LidInitDart = Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _LidDetectNative = Int32 Function(
  Pointer<Void>,
  Pointer<Float>,
  Int32,
  Pointer<Utf8>,
  Pointer<Uint8>,
  Int32,
  Pointer<Float>,
);
typedef _LidDetectDart = int Function(
  Pointer<Void>,
  Pointer<Float>,
  int,
  Pointer<Utf8>,
  Pointer<Uint8>,
  int,
  Pointer<Float>,
);
typedef _LidSpeechMsNative = Int32 Function(Pointer<Void>, Pointer<Float>, Int32);
typedef _LidSpeechMsDart = int Function(Pointer<Void>, Pointer<Float>, int);

/// Desktop whisper.cpp FFI engine (`libvoicewhisper.so` / `voicewhisper.dll`).
/// Falls back to [WhisperCliEngine] in the router when this library is absent.
class DesktopWhisperFfiEngine implements InferenceEngine {
  final DesktopPlatformSupport support;
  final DesktopEngineLibraries? libraries;
  final String? libraryPathOverride;

  DynamicLibrary? _lib;
  _InitDart? _init;
  _FreeDart? _free;
  _TranscribeJsonDart? _transcribeJson;
  _StringFnDart? _systemInfo;

  Pointer<Void> _handle = nullptr;
  String? _modelId;
  String _info = '';
  String _libPath = '';

  DesktopWhisperFfiEngine({
    DesktopPlatformSupport? support,
    this.libraries,
    this.libraryPathOverride,
  }) : support = support ?? DesktopPlatformSupport.current();

  String? get _resolvedLibPath =>
      libraryPathOverride ?? (libraries ?? DesktopEngineLibraries.detect()).whisperLib;

  bool get hasNativeLibrary => _libPath.isNotEmpty || _resolvedLibPath != null;

  @override
  String get name => 'whisper.cpp (desktop FFI)';

  @override
  bool get isAvailable => _lib != null;

  @override
  bool get isLoaded => _handle != nullptr;

  @override
  String? get loadedModelId => _modelId;

  String get nativeInfo => _info;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (!support.isDesktop) {
      throw AppException('موتور FFI دسکتاپ فقط در نسخهٔ دسکتاپ استفاده می‌شود');
    }
    final path = _resolvedLibPath;
    if (path == null) {
      throw AppException(
        'کتابخانهٔ بومی whisper.cpp برای دسکتاپ (libvoicewhisper.so / voicewhisper.dll) بسته‌بندی نشده است',
        detail: 'با tool/build_desktop_engines.sh بسازید یا whisper-cli را روی PATH نصب کنید.',
      );
    }
    if (model.format != 'ggml' && model.format != 'gguf') {
      throw AppException('این مدل با موتور Whisper سازگار نیست', detail: 'فرمت ${model.format}');
    }
    final file = File(model.path);
    if (!await file.exists()) {
      throw AppException('فایل مدل «${model.displayName}» پیدا نشد', detail: model.path);
    }
    if (_handle != nullptr) await unload();
    try {
      if (_lib == null) {
        final lib = DynamicLibrary.open(path);
        _init = lib.lookupFunction<_InitNative, _InitDart>('va_whisper_init');
        _free = lib.lookupFunction<_FreeNative, _FreeDart>('va_whisper_free');
        _transcribeJson =
            lib.lookupFunction<_TranscribeJsonNative, _TranscribeJsonDart>('va_whisper_transcribe_json');
        try {
          _systemInfo = lib.lookupFunction<_StringFnNative, _StringFnDart>('va_whisper_system_info');
        } catch (_) {
          _systemInfo = null;
        }
        _lib = lib;
      }
      final modelPathPtr = model.path.toNativeUtf8();
      try {
        _handle = _init!(modelPathPtr, config.threads > 0 ? config.threads : 4);
      } finally {
        malloc.free(modelPathPtr);
      }
      if (_handle == nullptr) {
        throw AppException(
          'بارگذاری مدل whisper.cpp در موتور بومی دسکتاپ ناموفق بود',
          detail: model.path,
        );
      }
      _modelId = model.id;
      _libPath = path;
      try {
        final infoPtr = _systemInfo != null ? _systemInfo!() : nullptr;
        _info = infoPtr == nullptr ? '' : infoPtr.toDartString();
      } catch (_) {
        _info = '';
      }
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('بارگذاری کتابخانهٔ بومی whisper.cpp ناموفق بود', detail: '$e');
    }
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == nullptr || _transcribeJson == null) {
      throw AppException('هیچ مدل Whisper بارگذاری نشده است');
    }
    if (samples.isEmpty) return const InferenceResult(text: '');
    final stopwatch = Stopwatch()..start();
    final n = samples.length;
    final buf = malloc<Float>(n);
    final langPtr = language.toNativeUtf8();
    final promptPtr = initialPrompt.toNativeUtf8();
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = samples[i];
      }
      final threads = config.threads > 0 ? config.threads : 4;
      final beam = config.live ? 1 : (config.beamSize <= 0 ? 1 : config.beamSize);
      final outPtr = _transcribeJson!(
        _handle,
        buf,
        n,
        langPtr,
        promptPtr,
        threads,
        beam,
        config.temperature,
        config.live ? 1 : 0,
        1,
      );
      stopwatch.stop();
      final json = outPtr == nullptr ? '{}' : outPtr.toDartString();
      final parsed = DesktopEngineJson.parseWhisper(json);
      return InferenceResult(
        text: parsed.text,
        segments: parsed.segments,
        language: parsed.language,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } catch (e) {
      if (e is AppException) rethrow;
      throw AppException('رونویسی با موتور بومی whisper.cpp ناموفق بود', detail: '$e');
    } finally {
      malloc.free(buf);
      malloc.free(langPtr);
      malloc.free(promptPtr);
    }
  }

  @override
  Future<void> unload() async {
    if (_handle != nullptr && _free != null) {
      try {
        _free!(_handle);
      } catch (_) {}
    }
    _handle = nullptr;
    _modelId = null;
  }
}

/// Desktop TinyASR FFI engine (`libvoicetinyasr.so` / `voicetinyasr.dll`).
class DesktopTinyAsrFfiEngine implements InferenceEngine {
  final DesktopPlatformSupport support;
  final DesktopEngineLibraries? libraries;
  final String? libraryPathOverride;
  final String? sileroVadPathOverride;

  DynamicLibrary? _lib;
  _Init2Dart? _init;
  _FreeDart? _free;
  _HandleStringFnDart? _languagesFn;
  _TranscribeShortDart? _transcribeJson;
  _TranscribeCtxDart? _transcribeCtxJson;
  _StringFnDart? _lastError;
  String Function()? _version;

  Pointer<Void> _handle = nullptr;
  String? _modelId;
  List<String> _languages = const [];
  String _info = '';

  // v2.2.0: Smart Mixed companion (English) pack next to the fa.tzf judge.
  Pointer<Void> _companionHandle = nullptr;
  String _companionPath = '';
  int _companionAttempts = 0;
  List<String> _companionLanguages = const [];
  String _pendingCompanionPath = '';

  // v2.2.1: optional tinylid (language ID + Silero VAD speech ms) from the
  // same desktop library (va_tinylid_*), when the build exposes it.
  _LidInitDart? _lidInit;
  _FreeDart? _lidFree;
  _LidDetectDart? _lidDetect;
  _LidSpeechMsDart? _lidSpeechMs;
  Pointer<Void> _lidHandle = nullptr;
  bool _lidTried = false;

  DesktopTinyAsrFfiEngine({
    DesktopPlatformSupport? support,
    this.libraries,
    this.libraryPathOverride,
    this.sileroVadPathOverride,
  }) : support = support ?? DesktopPlatformSupport.current();

  String? get _resolvedLibPath =>
      libraryPathOverride ?? (libraries ?? DesktopEngineLibraries.detect()).tinyAsrLib;

  @override
  String get name => 'TinyASR (desktop FFI)';

  @override
  bool get isAvailable => _lib != null || _resolvedLibPath != null;

  @override
  bool get isLoaded => _handle != nullptr;

  @override
  String? get loadedModelId => _modelId;

  List<String> get languages => _languages;
  String get nativeInfo => _info;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (!support.isDesktop) {
      throw AppException('موتور FFI دسکتاپ فقط در نسخهٔ دسکتاپ استفاده می‌شود');
    }
    final path = _resolvedLibPath;
    if (path == null) {
      throw AppException(
        'موتور TinyASR دسکتاپ (libvoicetinyasr.so / voicetinyasr.dll) بسته‌بندی نشده است',
        detail: 'موتورهای بومی فقط روی اندروید بسته‌بندی شده‌اند؛ با tool/build_desktop_engines.sh کتابخانهٔ دسکتاپ را بسازید.',
      );
    }
    final file = File(model.path);
    if (!await file.exists()) {
      throw AppException('فایل مدل «${model.displayName}» پیدا نشد', detail: model.path);
    }
    final vad = sileroVadPathOverride ??
        DesktopEngineLibraries.findSileroVad(modelPath: model.path);
    if (vad == null) {
      throw AppException(
        'فایل silero_vad.onnx برای TinyASR پیدا نشد',
        detail: 'آن را کنار فایل مدل یا در assets/models قرار دهید.',
      );
    }
    if (_handle != nullptr) await unload();
    try {
      if (_lib == null) {
        final lib = DynamicLibrary.open(path);
        _init = lib.lookupFunction<_Init2Native, _Init2Dart>('va_tinyasr_init');
        _free = lib.lookupFunction<_FreeNative, _FreeDart>('va_tinyasr_free');
        _languagesFn = lib.lookupFunction<_HandleStringFnNative, _HandleStringFnDart>('va_tinyasr_languages_json');
        _transcribeJson =
            lib.lookupFunction<_TranscribeShortNative, _TranscribeShortDart>('va_tinyasr_transcribe_json');
        try {
          _transcribeCtxJson = lib.lookupFunction<_TranscribeCtxNative, _TranscribeCtxDart>(
              'va_tinyasr_transcribe_ctx_json');
        } catch (_) {
          _transcribeCtxJson = null;
        }
        _lastError = lib.lookupFunction<_StringFnNative, _StringFnDart>('va_tinyasr_last_error');
        try {
          final v = lib.lookupFunction<Int32 Function(), int Function()>('va_tinyasr_version');
          _version = () => v().toString();
        } catch (_) {
          _version = null;
        }
        // v2.2.1: tinylid bindings are optional (older libraries lack them).
        try {
          _lidInit = lib.lookupFunction<_LidInitNative, _LidInitDart>('va_tinylid_init');
          _lidFree = lib.lookupFunction<_FreeNative, _FreeDart>('va_tinylid_free');
          _lidDetect = lib.lookupFunction<_LidDetectNative, _LidDetectDart>('va_tinylid_detect');
          _lidSpeechMs = lib.lookupFunction<_LidSpeechMsNative, _LidSpeechMsDart>('va_tinylid_speech_ms');
        } catch (_) {
          _lidInit = null;
          _lidFree = null;
          _lidDetect = null;
          _lidSpeechMs = null;
        }
        _lib = lib;
      }
      final modelPath = await DesktopTinyAsrFiles.resolvePackPath(model.path);
      final asrPtr = modelPath.toNativeUtf8();
      final vadPtr = vad.toNativeUtf8();
      try {
        _handle = _init!(asrPtr, vadPtr, config.threads > 0 ? config.threads : 4);
      } finally {
        malloc.free(asrPtr);
        malloc.free(vadPtr);
      }
      if (_handle == nullptr) {
        final err = _safeString(_lastError);
        throw AppException(
          'بارگذاری مدل TinyASR در موتور بومی دسکتاپ ناموفق بود',
          detail: err.isNotEmpty ? err : model.path,
        );
      }
      _modelId = model.id;
      final langJson = _safeHandleString(_languagesFn, _handle) ?? '[]';
      _languages = DesktopEngineJson.parseLanguageList(langJson);
      _info = 'TinyASR ${_version != null ? _version!() : ''} · زبان‌ها: ${_languages.join(', ')}';
      _pendingCompanionPath = (config.companionModelPath ?? '').trim();
      _companionAttempts = 0;
      _ensureLid(vad);
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('بارگذاری کتابخانهٔ بومی TinyASR ناموفق بود', detail: '$e');
    }
  }

  /// v2.2.1: loads the bundled tinylid model once (optional; the pipeline
  /// falls back to the script ratio and the energy VAD when unavailable).
  void _ensureLid(String vadPath) {
    if (_lidHandle != nullptr || _lidTried) return;
    _lidTried = true;
    final init = _lidInit;
    if (init == null) return;
    final lidPath = DesktopEngineLibraries.findTinylid(
      modelPath: _pendingCompanionPath.isNotEmpty ? _pendingCompanionPath : null,
    );
    if (lidPath == null) return;
    final p = lidPath.toNativeUtf8();
    final v = vadPath.toNativeUtf8();
    try {
      final h = init(p, v);
      if (h != nullptr) _lidHandle = h;
    } catch (_) {
      _lidHandle = nullptr;
    } finally {
      malloc.free(p);
      malloc.free(v);
    }
  }

  bool get _hasLid => _lidHandle != nullptr && _lidDetect != null;

  bool get _isJudgePack => _languages.contains('fa') && !_languages.contains('en');

  static bool _wantsEnglish(String language) {
    final req = language.trim().toLowerCase();
    return req == 'en' || req == 'english' || req == 'eng' || req == 'en-us' || req == 'en-gb';
  }

  /// v2.2.0: loads the English companion pack (en-ru-uk.tzf / en-fa.tzf) once.
  Future<bool> _ensureCompanion(String? path, int threads) async {
    if (_companionHandle != nullptr) return true;
    final target = (path ?? _pendingCompanionPath).trim();
    if (target.isEmpty || _transcribeJson == null || _init == null) return false;
    if (target == _companionPath && _companionAttempts >= 2) return false;
    _companionPath = target;
    _companionAttempts++;
    try {
      final file = File(target);
      if (!await file.exists()) return false;
      final vad = sileroVadPathOverride ?? DesktopEngineLibraries.findSileroVad(modelPath: target);
      if (vad == null) return false;
      final modelPath = await DesktopTinyAsrFiles.resolvePackPath(target);
      final asrPtr = modelPath.toNativeUtf8();
      final vadPtr = vad.toNativeUtf8();
      Pointer<Void> handle;
      try {
        handle = _init!(asrPtr, vadPtr, threads > 0 ? threads : 4);
      } finally {
        malloc.free(asrPtr);
        malloc.free(vadPtr);
      }
      if (handle == nullptr) return false;
      _companionHandle = handle;
      final langJson = _safeHandleString(_languagesFn, handle) ?? '[]';
      _companionLanguages = DesktopEngineJson.parseLanguageList(langJson);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// One full-context decode on [handle] (judge or companion), for the
  /// Smart Mixed pipeline.
  MixedDecodeResult _decodeMixed(Pointer<Void> handle, Float32List samples, String lang,
      {required int beams, required String ctx, required double ctxScore}) {
    if (handle == nullptr || _transcribeJson == null || samples.isEmpty) {
      return MixedDecodeResult(text: '', language: lang);
    }
    final n = samples.length;
    final buf = malloc<Float>(n);
    final langPtr = lang.toNativeUtf8();
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = samples[i];
      }
      final useCtx = ctx.isNotEmpty && ctxScore > 0 && _transcribeCtxJson != null;
      Pointer<Utf8>? ctxPtr;
      if (useCtx) {
        final clipped = ctx.length > 4000 ? ctx.substring(0, 4000) : ctx;
        ctxPtr = clipped.toNativeUtf8();
      }
      final Pointer<Utf8> outPtr;
      try {
        outPtr = useCtx
            ? _transcribeCtxJson!(handle, buf, n, langPtr, beams, ctxPtr!, ctxScore)
            : _transcribeJson!(handle, buf, n, langPtr, beams);
      } finally {
        if (ctxPtr != null) malloc.free(ctxPtr);
      }
      final json = outPtr == nullptr ? '{}' : outPtr.toDartString();
      final parsed = DesktopEngineJson.parseTinyAsr(json, fallbackLanguage: lang);
      final words = <MixedWord>[
        for (final seg in parsed.segments)
          if (seg.text.trim().isNotEmpty)
            MixedWord(seg.text.trim(), start: seg.t0Ms / 1000.0, end: seg.t1Ms / 1000.0),
      ];
      return MixedDecodeResult(
        text: parsed.text,
        words: words,
        confidence: null,
        language: parsed.language.isEmpty ? lang : parsed.language,
      );
    } catch (_) {
      return MixedDecodeResult(text: '', language: lang);
    } finally {
      malloc.free(buf);
      malloc.free(langPtr);
    }
  }

  static List<TranscriptionSegment> _segmentsOf(List<MixedWord> words) => [
        for (final w in words)
          if (w.text.trim().isNotEmpty)
            TranscriptionSegment(
              t0Ms: (w.start * 1000).round().clamp(0, 1 << 31),
              t1Ms: (w.end * 1000).round().clamp(0, 1 << 31),
              text: w.text.trim(),
            ),
      ];

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == nullptr || _transcribeJson == null) {
      throw AppException('هیچ مدل TinyASR بارگذاری نشده است');
    }
    if (samples.isEmpty) return const InferenceResult(text: '');
    final resolved = TinyAsrLanguage.resolve(language, _languages);
    final stopwatch = Stopwatch()..start();
    final beams = config.beamSize <= 0 ? 1 : (config.beamSize > 16 ? 16 : config.beamSize);
    final ctx = (config.contextPhrases ?? '').trim();
    final ctxScore = EngineConfig.clampContextScore(config.contextScore);
    final audioMs = (samples.length * 1000 / 16000).round();

    try {
      // ---- v2.2.0: Smart Mixed Persian + English (fa.tzf judge + companion) --
      final wantsEnglish = _wantsEnglish(language);
      final smartMixed = config.smartMixedEnabled &&
          !config.live &&
          _isJudgePack &&
          (MixedAsr.isAutoMixedRequest(language) || resolved == 'fa' || (resolved == null && wantsEnglish));
      if (smartMixed) {
        await _ensureCompanion(config.companionModelPath, config.threads);
        // v2.2.1: Dictagram's accurate pass uses TinyASR's DEFAULT_BEAM (4).
        final accurateBeams = beams < MixedAsr.accurateBeam ? MixedAsr.accurateBeam : beams;
        final runtime =
            _DesktopMixedRuntime(this, beams: accurateBeams, context: ctx, contextScore: ctxScore);
        if (resolved == null) {
          // English-only request on a fa-only judge pack: the companion writes it.
          if (!runtime.supports('en')) {
            throw AppException(
              'این پک TinyASR زبان درخواستی را پشتیبانی نمی‌کند',
              detail: TinyAsrLanguage.mismatchDetail(language, _languages),
            );
          }
          final en = await runtime.decode(samples, 'en');
          stopwatch.stop();
          return InferenceResult(
            text: en.text,
            segments: _segmentsOf(en.words),
            language: 'en',
            elapsedMs: stopwatch.elapsedMilliseconds,
            audioMs: audioMs,
          );
        }
        final pipeline = MixedAsrPipeline(runtime, judgeLang: 'fa', latinFallback: 'en');
        final sentence = await pipeline.sentence(samples, hint: resolved);
        if (sentence.words.isNotEmpty) {
          final latin = MixedAsr.latinShare(sentence.words.map((w) => w.text))?.share ?? 0.0;
          final tag = sentence.lang == 'fa' && latin > 0.0 && latin < 1.0 ? 'fa-en' : sentence.lang;
          stopwatch.stop();
          return InferenceResult(
            text: sentence.text,
            segments: _segmentsOf(sentence.words),
            language: tag,
            elapsedMs: stopwatch.elapsedMilliseconds,
            audioMs: audioMs,
          );
        }
        // no VAD speech: fall through to the classic decode below
      }

      if (resolved == null) {
        throw AppException(
          'این پک TinyASR زبان درخواستی را پشتیبانی نمی‌کند',
          detail: TinyAsrLanguage.mismatchDetail(language, _languages),
        );
      }
      final n = samples.length;
      final buf = malloc<Float>(n);
      final langPtr = resolved.toNativeUtf8();
      try {
        for (var i = 0; i < n; i++) {
          buf[i] = samples[i];
        }
        final useCtx = ctx.isNotEmpty && ctxScore > 0 && _transcribeCtxJson != null;
        Pointer<Utf8>? ctxPtr;
        if (useCtx) {
          final clipped = ctx.length > 4000 ? ctx.substring(0, 4000) : ctx;
          ctxPtr = clipped.toNativeUtf8();
        }
        final Pointer<Utf8> outPtr;
        try {
          outPtr = useCtx
              ? _transcribeCtxJson!(_handle, buf, n, langPtr, beams, ctxPtr!, ctxScore)
              : _transcribeJson!(_handle, buf, n, langPtr, beams);
        } finally {
          if (ctxPtr != null) malloc.free(ctxPtr);
        }
        stopwatch.stop();
        final json = outPtr == nullptr ? '{}' : outPtr.toDartString();
        final parsed = DesktopEngineJson.parseTinyAsr(json, fallbackLanguage: resolved);
        if (parsed.error.isNotEmpty && parsed.text.isEmpty) {
          throw AppException('رونویسی TinyASR ناموفق بود', detail: parsed.error);
        }
        return InferenceResult(
          text: parsed.text,
          segments: parsed.segments,
          language: parsed.language.isNotEmpty ? parsed.language : resolved,
          elapsedMs: stopwatch.elapsedMilliseconds,
          audioMs: audioMs,
        );
      } finally {
        malloc.free(buf);
        malloc.free(langPtr);
      }
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('رونویسی TinyASR ناموفق بود', detail: '$e');
    }
  }

  @override
  Future<void> unload() async {
    if (_companionHandle != nullptr && _free != null) {
      try {
        _free!(_companionHandle);
      } catch (_) {}
    }
    _companionHandle = nullptr;
    _companionLanguages = const [];
    _companionAttempts = 0;
    _companionPath = '';
    _pendingCompanionPath = '';
    if (_lidHandle != nullptr && _lidFree != null) {
      try {
        _lidFree!(_lidHandle);
      } catch (_) {}
    }
    _lidHandle = nullptr;
    _lidTried = false;
    if (_handle != nullptr && _free != null) {
      try {
        _free!(_handle);
      } catch (_) {}
    }
    _handle = nullptr;
    _modelId = null;
    _languages = const [];
  }
}

/// v2.2.1: [MixedAsrRuntime] for the desktop FFI engine. tinylid detection
/// and Silero VAD speech length are used when the bundled library exposes the
/// `va_tinylid_*` bindings; without them `detect` is unavailable (the script
/// ratio of the fa.tzf judge decides the language) and speech length comes
/// from the shared energy VAD.
class _DesktopMixedRuntime implements MixedAsrRuntime {
  final DesktopTinyAsrFfiEngine engine;
  final int beams;
  final String context;
  final double contextScore;

  _DesktopMixedRuntime(this.engine, {required this.beams, required this.context, required this.contextScore});

  @override
  bool supports(String lang) {
    if (lang == 'fa' && engine._languages.contains('fa')) return true;
    return engine._companionHandle != nullptr && engine._companionLanguages.contains(lang);
  }

  @override
  bool isJudgePack(String lang) => lang == 'fa' && engine._isJudgePack;

  @override
  Future<MixedLid?> detect(Float32List audio, List<String> candidates) async {
    if (audio.isEmpty || candidates.isEmpty || !engine._hasLid) return null;
    final n = audio.length;
    final buf = malloc<Float>(n);
    final cand = candidates.join(',').toNativeUtf8();
    final langOut = malloc<Uint8>(32);
    final pOut = malloc<Float>(1);
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = audio[i];
      }
      pOut.value = 0;
      final rc = engine._lidDetect!(engine._lidHandle, buf, n, cand, langOut, 32, pOut);
      if (rc != 1) return null;
      final raw = langOut.asTypedList(32);
      final codes = <int>[];
      for (final b in raw) {
        if (b == 0) break;
        codes.add(b);
      }
      final lang = String.fromCharCodes(codes).trim().toLowerCase();
      if (lang.isEmpty) return null;
      return MixedLid(lang, pOut.value.toDouble());
    } catch (_) {
      return null;
    } finally {
      malloc.free(buf);
      malloc.free(cand);
      malloc.free(langOut);
      malloc.free(pOut);
    }
  }

  @override
  Future<int> speechMs(Float32List audio) async {
    if (audio.isEmpty) return 0;
    if (engine._lidHandle != nullptr && engine._lidSpeechMs != null) {
      final n = audio.length;
      final buf = malloc<Float>(n);
      try {
        for (var i = 0; i < n; i++) {
          buf[i] = audio[i];
        }
        final ms = engine._lidSpeechMs!(engine._lidHandle, buf, n);
        if (ms >= 0) return ms;
      } catch (_) {
        // fall through to the energy VAD
      } finally {
        malloc.free(buf);
      }
    }
    return MixedVad.speechMs(audio);
  }

  @override
  Future<MixedDecodeResult> decode(Float32List audio, String lang) async {
    final Pointer<Void> handle;
    if (lang == 'fa') {
      handle = engine._handle;
    } else if (engine._companionHandle != nullptr && engine._companionLanguages.contains(lang)) {
      handle = engine._companionHandle;
    } else {
      return MixedDecodeResult(text: '', language: lang);
    }
    return engine._decodeMixed(handle, audio, lang, beams: beams, ctx: context, ctxScore: contextScore);
  }
}

/// Desktop audio.cpp FFI engine (`libvoiceaudiocpp.so` / `voiceaudiocpp.dll`)
/// for TinyASR GGUF packs.
class DesktopAudioCppFfiEngine implements InferenceEngine {
  final DesktopPlatformSupport support;
  final DesktopEngineLibraries? libraries;
  final String? libraryPathOverride;

  DynamicLibrary? _lib;
  _InitDart? _init;
  _FreeDart? _free;
  _HandleStringFnDart? _languagesFn;
  _TranscribeShortDart? _transcribeJson;
  _StringFnDart? _lastError;
  String Function()? _version;

  Pointer<Void> _handle = nullptr;
  String? _modelId;
  List<String> _languages = const [];
  String _info = '';

  DesktopAudioCppFfiEngine({
    DesktopPlatformSupport? support,
    this.libraries,
    this.libraryPathOverride,
  }) : support = support ?? DesktopPlatformSupport.current();

  String? get _resolvedLibPath =>
      libraryPathOverride ?? (libraries ?? DesktopEngineLibraries.detect()).audioCppLib;

  @override
  String get name => 'audio.cpp (desktop FFI)';

  @override
  bool get isAvailable => _lib != null || _resolvedLibPath != null;

  @override
  bool get isLoaded => _handle != nullptr;

  @override
  String? get loadedModelId => _modelId;

  List<String> get languages => _languages;
  String get nativeInfo => _info;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (!support.isDesktop) {
      throw AppException('موتور FFI دسکتاپ فقط در نسخهٔ دسکتاپ استفاده می‌شود');
    }
    final path = _resolvedLibPath;
    if (path == null) {
      throw AppException(
        'موتور audio.cpp دسکتاپ (libvoiceaudiocpp.so / voiceaudiocpp.dll) بسته‌بندی نشده است',
        detail: 'موتورهای بومی فقط روی اندروید بسته‌بندی شده‌اند؛ با tool/build_desktop_engines.sh کتابخانهٔ دسکتاپ را بسازید.',
      );
    }
    final file = File(model.path);
    if (!await file.exists()) {
      throw AppException('فایل مدل «${model.displayName}» پیدا نشد', detail: model.path);
    }
    if (_handle != nullptr) await unload();
    try {
      if (_lib == null) {
        final lib = DynamicLibrary.open(path);
        _init = lib.lookupFunction<_InitNative, _InitDart>('va_audiocpp_init');
        _free = lib.lookupFunction<_FreeNative, _FreeDart>('va_audiocpp_free');
        _languagesFn = lib.lookupFunction<_HandleStringFnNative, _HandleStringFnDart>('va_audiocpp_languages_json');
        _transcribeJson =
            lib.lookupFunction<_TranscribeShortNative, _TranscribeShortDart>('va_audiocpp_transcribe_json');
        _lastError = lib.lookupFunction<_StringFnNative, _StringFnDart>('va_audiocpp_last_error');
        try {
          final v = lib.lookupFunction<_StringFnNative, _StringFnDart>('va_audiocpp_version');
          _version = () => v().toDartString();
        } catch (_) {
          _version = null;
        }
        _lib = lib;
      }
      final modelPtr = model.path.toNativeUtf8();
      try {
        _handle = _init!(modelPtr, config.threads > 0 ? config.threads : 4);
      } finally {
        malloc.free(modelPtr);
      }
      if (_handle == nullptr) {
        final err = _safeString(_lastError);
        throw AppException(
          'بارگذاری مدل TinyASR GGUF در موتور audio.cpp دسکتاپ ناموفق بود',
          detail: err.isNotEmpty ? err : model.path,
        );
      }
      _modelId = model.id;
      final langJson = _safeHandleString(_languagesFn, _handle) ?? '[]';
      _languages = DesktopEngineJson.parseLanguageList(langJson);
      _info = 'audio.cpp ${_version != null ? _version!() : ''} · زبان‌ها: ${_languages.join(', ')}';
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('بارگذاری کتابخانهٔ بومی audio.cpp ناموفق بود', detail: '$e');
    }
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == nullptr || _transcribeJson == null) {
      throw AppException('هیچ مدل audio.cpp بارگذاری نشده است');
    }
    if (samples.isEmpty) return const InferenceResult(text: '');
    final resolved = TinyAsrLanguage.resolve(language, _languages);
    if (resolved == null) {
      throw AppException(
        'این پک TinyASR GGUF زبان درخواستی را پشتیبانی نمی‌کند',
        detail: TinyAsrLanguage.mismatchDetail(language, _languages),
      );
    }
    final stopwatch = Stopwatch()..start();
    final n = samples.length;
    final buf = malloc<Float>(n);
    final langPtr = resolved.toNativeUtf8();
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = samples[i];
      }
      final beams = config.live ? 1 : (config.beamSize <= 0 ? 1 : config.beamSize > 16 ? 16 : config.beamSize);
      final outPtr = _transcribeJson!(_handle, buf, n, langPtr, beams);
      stopwatch.stop();
      final json = outPtr == nullptr ? '{}' : outPtr.toDartString();
      final parsed = DesktopEngineJson.parseAudioCpp(json, fallbackLanguage: resolved);
      if (parsed.error.isNotEmpty && parsed.text.isEmpty) {
        throw AppException('رونویسی audio.cpp ناموفق بود', detail: parsed.error);
      }
      return InferenceResult(
        text: parsed.text,
        segments: parsed.segments,
        language: parsed.language.isNotEmpty ? parsed.language : resolved,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } finally {
      malloc.free(buf);
      malloc.free(langPtr);
    }
  }

  @override
  Future<void> unload() async {
    if (_handle != nullptr && _free != null) {
      try {
        _free!(_handle);
      } catch (_) {}
    }
    _handle = nullptr;
    _modelId = null;
    _languages = const [];
  }
}
