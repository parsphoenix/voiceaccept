import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/app_exception.dart';
import '../storage/models.dart';
import 'inference_engine.dart';
import 'tiny_asr_language.dart';

/// Real TinyASR GGUF engine bridged to Kotlin (AudioCppNative) → JNI →
/// libaudiocpp.so (0xShug0/audio.cpp, built with only the `tinyasr` family) and
/// its C API. Supports the Zipformer2 TinyASR packs such as `en-fa`
/// (`tinyasr-en-fa-q4_0.gguf`).
class AudioCppEngine implements InferenceEngine {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/audiocpp');

  int _handle = 0;
  String? _modelId;
  List<String> _languages = const [];
  String _nativeInfo = '';

  @override
  String get name => 'audio.cpp (TinyASR GGUF)';

  @override
  bool get isAvailable => true;

  @override
  bool get isLoaded => _handle != 0;

  @override
  String? get loadedModelId => _modelId;

  List<String> get languages => _languages;

  String get nativeInfo => _nativeInfo;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    if (_handle != 0) await unload();
    try {
      final res = await _channel.invokeMethod<Map>('init', {
        'path': model.path,
        'threads': config.threads,
      });
      final map = (res ?? const {}).cast<Object?, Object?>();
      final handle = (map['handle'] as num?)?.toInt() ?? 0;
      final langs = <String>[];
      final rawLangs = map['languages'];
      if (rawLangs is List) {
        for (final l in rawLangs) {
          if (l != null && l.toString().trim().isNotEmpty) langs.add(l.toString());
        }
      }
      if (handle == 0) {
        final err = (map['error'] as String?)?.trim() ?? '';
        throw AppException(
          'بارگذاری مدل TinyASR GGUF ناموفق بود',
          detail: err.isNotEmpty
              ? err
              : 'فایل «${model.displayName}» GGUF سازگار با audio.cpp نیست. '
                  'پک‌های Zipformer2 مانند en-fa پشتیبانی می‌شوند؛ برای پک خالص فارسی از ‎.tzf.gz استفاده کنید.',
        );
      }
      _handle = handle;
      _modelId = model.id;
      _languages = langs;
      _nativeInfo = 'audio.cpp ${map['version'] ?? ''} · ${map['family'] ?? 'tinyasr'} · زبان‌ها: ${langs.join(', ')}';
    } on PlatformException catch (e) {
      throw AppException('بارگذاری مدل TinyASR GGUF ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('موتور بومی audio.cpp فقط روی اندروید در دسترس است');
    }
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == 0) {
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
    try {
      final beams = config.live ? 1 : (config.beamSize <= 0 ? 1 : config.beamSize);
      final result = await _channel.invokeMethod<Map>('transcribe', {
        'handle': _handle,
        'samples': samples,
        'language': resolved,
        'beamSize': beams,
        'live': config.live,
      });
      stopwatch.stop();
      final map = (result ?? const {}).cast<Object?, Object?>();
      final text = (map['text'] as String?)?.trim() ?? '';
      final segments = <TranscriptionSegment>[];
      final rawSegments = map['segments'];
      if (rawSegments is List) {
        for (final item in rawSegments) {
          if (item is Map) {
            final m = item.cast<Object?, Object?>();
            segments.add(TranscriptionSegment(
              t0Ms: (m['t0'] as num?)?.toInt() ?? 0,
              t1Ms: (m['t1'] as num?)?.toInt() ?? 0,
              text: (m['text'] as String?) ?? '',
            ));
          }
        }
      }
      return InferenceResult(
        text: text,
        segments: segments,
        language: (map['language'] as String?) ?? resolved,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } on PlatformException catch (e) {
      throw AppException('رونویسی TinyASR GGUF ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('موتور بومی audio.cpp فقط روی اندروید در دسترس است');
    }
  }

  @override
  Future<void> unload() async {
    final handle = _handle;
    _handle = 0;
    _modelId = null;
    _languages = const [];
    if (handle == 0) return;
    try {
      await _channel.invokeMethod('free', {'handle': handle});
    } on MissingPluginException {
      // non-Android host
    } catch (_) {
      // native free failures should never crash the UI
    }
  }
}
