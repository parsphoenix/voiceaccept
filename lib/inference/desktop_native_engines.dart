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
typedef _StringFnNative = Pointer<Utf8> Function();
typedef _StringFnDart = Pointer<Utf8> Function();
typedef _HandleStringFnNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _HandleStringFnDart = Pointer<Utf8> Function(Pointer<Void>);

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
        _info = _systemInfo != null ? _systemInfo!().toDartString() : '';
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
  _TranscribeJsonDart? _transcribeJson;
  _StringFnDart? _lastError;
  String Function()? _version;

  Pointer<Void> _handle = nullptr;
  String? _modelId;
  List<String> _languages = const [];
  String _info = '';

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
            lib.lookupFunction<_TranscribeJsonNative, _TranscribeJsonDart>('va_tinyasr_transcribe_json');
        _lastError = lib.lookupFunction<_StringFnNative, _StringFnDart>('va_tinyasr_last_error');
        try {
          final v = lib.lookupFunction<Int32 Function(), int Function()>('va_tinyasr_version');
          _version = () => v().toString();
        } catch (_) {
          _version = null;
        }
        _lib = lib;
      }
      final asrPtr = model.path.toNativeUtf8();
      final vadPtr = vad.toNativeUtf8();
      try {
        _handle = _init!(asrPtr, vadPtr, config.threads > 0 ? config.threads : 4);
      } finally {
        malloc.free(asrPtr);
        malloc.free(vadPtr);
      }
      if (_handle == nullptr) {
        final err = _lastError != null ? _lastError!().toDartString() : '';
        throw AppException(
          'بارگذاری مدل TinyASR در موتور بومی دسکتاپ ناموفق بود',
          detail: err.isNotEmpty ? err : model.path,
        );
      }
      _modelId = model.id;
      final langJson = _languagesFn != null ? _languagesFn!(_handle).toDartString() : '[]';
      _languages = DesktopEngineJson.parseLanguageList(langJson);
      _info = 'TinyASR ${_version != null ? _version!() : ''} · زبان‌ها: ${_languages.join(', ')}';
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('بارگذاری کتابخانهٔ بومی TinyASR ناموفق بود', detail: '$e');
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
      throw AppException('هیچ مدل TinyASR بارگذاری نشده است');
    }
    if (samples.isEmpty) return const InferenceResult(text: '');
    final resolved = TinyAsrLanguage.resolve(language, _languages);
    if (resolved == null) {
      throw AppException(
        'این پک TinyASR زبان درخواستی را پشتیبانی نمی‌کند',
        detail: TinyAsrLanguage.mismatchDetail(language, _languages),
      );
    }
    final stopwatch = Stopwatch()..start();
    final n = samples.length;
    final buf = malloc<Float>(n);
    final langPtr = resolved.toNativeUtf8();
    final emptyPrompt = ''.toNativeUtf8();
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = samples[i];
      }
      final beams = config.live ? 1 : (config.beamSize <= 0 ? 1 : config.beamSize);
      final outPtr = _transcribeJson!(_handle, buf, n, langPtr, emptyPrompt, beams, 0, 0, 0, 0);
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
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } finally {
      malloc.free(buf);
      malloc.free(langPtr);
      malloc.free(emptyPrompt);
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
  _TranscribeJsonDart? _transcribeJson;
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
            lib.lookupFunction<_TranscribeJsonNative, _TranscribeJsonDart>('va_audiocpp_transcribe_json');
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
        final err = _lastError != null ? _lastError!().toDartString() : '';
        throw AppException(
          'بارگذاری مدل TinyASR GGUF در موتور audio.cpp دسکتاپ ناموفق بود',
          detail: err.isNotEmpty ? err : model.path,
        );
      }
      _modelId = model.id;
      final langJson = _languagesFn != null ? _languagesFn!(_handle).toDartString() : '[]';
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
    final emptyPrompt = ''.toNativeUtf8();
    try {
      for (var i = 0; i < n; i++) {
        buf[i] = samples[i];
      }
      final beams = config.live ? 1 : (config.beamSize <= 0 ? 1 : config.beamSize);
      final outPtr = _transcribeJson!(_handle, buf, n, langPtr, emptyPrompt, beams, 0, 0, 0, 0);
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
      malloc.free(emptyPrompt);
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
