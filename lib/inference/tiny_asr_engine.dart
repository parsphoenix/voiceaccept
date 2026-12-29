import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/app_exception.dart';
import '../storage/models.dart';
import 'inference_engine.dart';
import 'tiny_asr_language.dart';
import 'tinylid_code_switch.dart';

/// Real TinyASR engine (.tzf.gz / .tzf) bridged to Kotlin (TinyAsrNative) →
/// JNI → libvoicetinyasr.so (the Rust tinyasr library compiled for Android).
///
/// TinyASR needs exactly one language per recognition; the loaded pack lists
/// its languages (e.g. `en`, `fa` for `en-fa.tzf.gz`, or `fa` for `fa.tzf.gz`).
///
/// v1.5.0: real code-switching with the library's own **tinylid** language-ID
/// model (bundled `assets/models/tinylid.bin`). When the user asks for the
/// automatic / mixed mode on a bilingual pack (fa + en), the audio is split at
/// pauses, tinylid classifies each chunk and English chunks are re-decoded in
/// `en`, then spliced back. Single-language packs (e.g. Lombalo Persian) stay
/// on their single language.
class TinyAsrEngine implements InferenceEngine {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/tinyasr');

  int _handle = 0;
  String? _modelId;
  List<String> _languages = const [];
  String _nativeInfo = '';

  int _lidHandle = 0;
  bool _lidTried = false;

  @override
  String get name => 'TinyASR (native .tzf.gz)';

  @override
  bool get isAvailable => true;

  @override
  bool get isLoaded => _handle != 0;

  @override
  String? get loadedModelId => _modelId;

  /// Language codes of the loaded pack (`['en', 'fa']`, `['fa']`, …).
  List<String> get languages => _languages;

  String get nativeInfo => _nativeInfo;

  /// Whether the bundled tinylid model is loaded for this engine.
  bool get hasLanguageId => _lidHandle != 0;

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
          'بارگذاری مدل TinyASR ناموفق بود',
          detail: err.isNotEmpty
              ? err
              : 'فایل «${model.displayName}» قابل خواندن نیست یا پک معتبر TinyASR (‎.tzf.gz) نیست',
        );
      }
      _handle = handle;
      _modelId = model.id;
      _languages = langs;
      _nativeInfo = 'TinyASR ${map['version'] ?? ''} · زبان‌ها: ${langs.join(', ')}';
    } on PlatformException catch (e) {
      throw AppException('بارگذاری مدل TinyASR ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('موتور بومی TinyASR فقط روی اندروید در دسترس است');
    }
  }

  /// Loads the bundled tinylid model once (cached for the engine's lifetime).
  Future<int> _ensureLid() async {
    if (_lidHandle != 0) return _lidHandle;
    if (_lidTried) return 0;
    _lidTried = true;
    try {
      final res = await _channel.invokeMethod<Map>('lidInit', const {});
      final map = (res ?? const {}).cast<Object?, Object?>();
      final h = (map['handle'] as num?)?.toInt() ?? 0;
      if (h != 0) _lidHandle = h;
      return h;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    } catch (_) {
      return 0;
    }
  }

  Future<Map<String, double>> _lidPredict(int lid, Float32List chunk, String candidates) async {
    try {
      final res = await _channel.invokeMethod<Map>('lidPredict', {
        'handle': lid,
        'samples': chunk,
        'candidates': candidates,
        'exact': false,
        'useVad': true,
      });
      final map = (res ?? const {}).cast<Object?, Object?>();
      final raw = map['probs'];
      final out = <String, double>{};
      if (raw is Map) {
        raw.forEach((k, v) {
          if (v is num) out[k.toString().toLowerCase()] = v.toDouble();
        });
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<InferenceResult> _decodeNative(
    Float32List samples,
    String language, {
    required int beams,
    required bool live,
    String? context,
    double contextScore = 0.0,
  }) async {
    final ctx = (context ?? '').trim();
    final score = EngineConfig.clampContextScore(contextScore);
    final args = <String, Object?>{
      'handle': _handle,
      'samples': samples,
      'language': language,
      'beamSize': beams,
      'live': live,
    };
    if (ctx.isNotEmpty && score > 0) {
      args['context'] = ctx.length > 4000 ? ctx.substring(0, 4000) : ctx;
      args['contextScore'] = score;
    }
    final result = await _channel.invokeMethod<Map>('transcribe', args);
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
      language: (map['language'] as String?) ?? language,
      audioMs: (samples.length * 1000 / 16000).round(),
    );
  }

  /// True for the modes that ask for automatic / mixed Persian+English.
  static bool isAutoMixedRequest(String language) {
    final req = language.trim().toLowerCase();
    return req.isEmpty || req == 'auto' || req == 'fa-en' || req == 'codeswitch';
  }

  @override
  Future<InferenceResult> transcribe(
    Float32List samples, {
    String language = 'auto',
    String initialPrompt = '',
    EngineConfig config = const EngineConfig(),
  }) async {
    if (_handle == 0) {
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
    final beams = config.beamSize <= 0 ? 1 : (config.beamSize > 16 ? 16 : config.beamSize);
    final context = (config.contextPhrases ?? '').trim();
    final contextScore = EngineConfig.clampContextScore(config.contextScore);
    final stopwatch = Stopwatch()..start();
    try {
      // ---- v1.5.0: real code-switching via tinylid ------------------------
      final baseLang = TinyAsrLanguage.resolve('fa', _languages);
      final enLang = TinyAsrLanguage.resolve('en', _languages);
      if (config.tinylidEnabled && isAutoMixedRequest(language) && baseLang != null && enLang != null) {
        final lid = await _ensureLid();
        if (lid != 0) {
          final pass = await CodeSwitchPass.run(
            samples: samples,
            baseLanguage: baseLang,
            secondaryLanguage: enLang,
            lidPredict: (chunk) => _lidPredict(lid, chunk, '$baseLang,$enLang'),
            decode: (chunk, lang) => _decodeNative(chunk, lang,
                beams: beams, live: config.live, context: context, contextScore: contextScore),
          );
          stopwatch.stop();
          return InferenceResult(
            text: pass.text,
            segments: pass.segments,
            language: pass.usedSecondary ? 'fa-en' : baseLang,
            elapsedMs: stopwatch.elapsedMilliseconds,
            audioMs: (samples.length * 1000 / 16000).round(),
          );
        }
      }

      // ---- classic single-language decode ---------------------------------
      final res = await _decodeNative(samples, resolved,
          beams: beams, live: config.live, context: context, contextScore: contextScore);
      stopwatch.stop();
      return InferenceResult(
        text: res.text,
        segments: res.segments,
        language: res.language.isNotEmpty ? res.language : resolved,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } on PlatformException catch (e) {
      throw AppException('رونویسی TinyASR ناموفق بود', detail: e.message);
    } on MissingPluginException {
      throw AppException('موتور بومی TinyASR فقط روی اندروید در دسترس است');
    }
  }

  @override
  Future<void> unload() async {
    final handle = _handle;
    final lid = _lidHandle;
    _handle = 0;
    _modelId = null;
    _languages = const [];
    _lidHandle = 0;
    _lidTried = false;
    if (lid != 0) {
      try {
        await _channel.invokeMethod('lidFree', {'handle': lid});
      } catch (_) {}
    }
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
