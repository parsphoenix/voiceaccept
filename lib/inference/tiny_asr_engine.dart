import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/app_exception.dart';
import '../storage/models.dart';
import 'inference_engine.dart';
import 'mixed_asr_pipeline.dart';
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

  // v2.2.0: Smart Mixed companion (English) pack loaded next to the fa.tzf judge.
  int _companionHandle = 0;
  String _companionPath = '';
  int _companionAttempts = 0;
  List<String> _companionLanguages = const [];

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
      _companionPath = (config.companionModelPath ?? '').trim();
      _companionAttempts = 0;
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
  }) =>
      _decodeNativeOn(_handle, samples, language,
          beams: beams, live: live, context: context, contextScore: contextScore);

  Future<InferenceResult> _decodeNativeOn(
    int handle,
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
      'handle': handle,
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

  /// v2.2.0: the loaded pack is the script judge (`fa.tzf`: `fa` only — it
  /// writes Persian in Persian letters and English words in Latin letters).
  bool get _isJudgePack => _languages.contains('fa') && !_languages.contains('en');

  bool get _hasCompanion => _companionHandle != 0;

  /// Loads the English companion pack (`en-ru-uk.tzf` / `en-fa.tzf`) once.
  Future<bool> _ensureCompanion(String? path, int threads) async {
    if (_companionHandle != 0) return true;
    final target = (path ?? _companionPath).trim();
    if (target.isEmpty) return false;
    // v2.2.1: allow one retry after a failed attempt (e.g. a slow first
    // decompression interrupted), then stop retrying the same broken file.
    if (target == _companionPath && _companionAttempts >= 2) return false;
    _companionPath = target;
    _companionAttempts++; 
    try {
      final res = await _channel.invokeMethod<Map>('init', {
        'path': target,
        'threads': threads,
      });
      final map = (res ?? const {}).cast<Object?, Object?>();
      final h = (map['handle'] as num?)?.toInt() ?? 0;
      if (h == 0) return false;
      final langs = <String>[];
      final raw = map['languages'];
      if (raw is List) {
        for (final l in raw) {
          if (l != null && l.toString().trim().isNotEmpty) langs.add(l.toString());
        }
      }
      _companionHandle = h;
      _companionLanguages = langs;
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool _wantsEnglish(String language) {
    final req = language.trim().toLowerCase();
    return req == 'en' || req == 'english' || req == 'eng' || req == 'en-us' || req == 'en-gb';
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

  /// v2.2.0: Dictagram-style Smart Mixed Persian + English over the `fa.tzf`
  /// judge pack (with the English companion as second ear when installed).
  Future<InferenceResult> _transcribeSmartMixed(
    Float32List samples, {
    required String language,
    required String? resolved,
    required bool wantsEnglish,
    required int beams,
    required String context,
    required double contextScore,
    required int threads,
    required String? companionPath,
    required Stopwatch stopwatch,
  }) async {
    await _ensureCompanion(companionPath, threads);
    // v2.2.1: Dictagram's accurate pass uses TinyASR's DEFAULT_BEAM (4).
    final accurateBeams = beams < MixedAsr.accurateBeam ? MixedAsr.accurateBeam : beams;
    final runtime =
        _TinyAsrMixedRuntime(this, beams: accurateBeams, context: context, contextScore: contextScore);
    final audioMs = (samples.length * 1000 / 16000).round();
    if (resolved == null && wantsEnglish) {
      // English-only request on a fa-only judge pack: the companion writes it.
      if (runtime.supports('en')) {
        final res = await runtime.decode(samples, 'en');
        stopwatch.stop();
        return InferenceResult(
          text: res.text,
          segments: _segmentsOf(res.words),
          language: 'en',
          elapsedMs: stopwatch.elapsedMilliseconds,
          audioMs: audioMs,
        );
      }
      throw AppException(
        'این پک TinyASR زبان درخواستی را پشتیبانی نمی‌کند',
        detail: TinyAsrLanguage.mismatchDetail(language, _languages),
      );
    }
    final pipeline = MixedAsrPipeline(runtime, judgeLang: 'fa', latinFallback: 'en');
    final hint = resolved ?? 'fa';
    final sentence = await pipeline.sentence(samples, hint: hint);
    if (sentence.words.isEmpty) {
      // no VAD speech (or empty pass): fall back to the classic single decode
      final res = await _decodeNativeOn(_handle, samples, hint,
          beams: accurateBeams, live: false, context: context, contextScore: contextScore);
      stopwatch.stop();
      return InferenceResult(
        text: res.text,
        segments: res.segments,
        language: res.language.isNotEmpty ? res.language : hint,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: audioMs,
      );
    }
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
    final beams = config.beamSize <= 0 ? 1 : (config.beamSize > 16 ? 16 : config.beamSize);
    final context = (config.contextPhrases ?? '').trim();
    final contextScore = EngineConfig.clampContextScore(config.contextScore);
    final stopwatch = Stopwatch()..start();

    try {
      // ---- v2.2.0: Smart Mixed Persian + English (fa.tzf judge + companion) --
      final wantsEnglish = _wantsEnglish(language);
      final smartMixed = config.smartMixedEnabled &&
          !config.live &&
          _isJudgePack &&
          (isAutoMixedRequest(language) || resolved == 'fa' || (resolved == null && wantsEnglish));
      if (smartMixed) {
        return await _transcribeSmartMixed(
          samples,
          language: language,
          resolved: resolved,
          wantsEnglish: wantsEnglish,
          beams: beams,
          context: context,
          contextScore: contextScore,
          threads: config.threads,
          companionPath: config.companionModelPath,
          stopwatch: stopwatch,
        );
      }

      if (resolved == null) {
        throw AppException(
          'این پک TinyASR زبان درخواستی را پشتیبانی نمی‌کند',
          detail: TinyAsrLanguage.mismatchDetail(language, _languages),
        );
      }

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
    final companion = _companionHandle;
    _handle = 0;
    _modelId = null;
    _languages = const [];
    _lidHandle = 0;
    _lidTried = false;
    _companionHandle = 0;
    _companionLanguages = const [];
    _companionAttempts = 0;
    _companionPath = '';
    if (companion != 0) {
      try {
        await _channel.invokeMethod('free', {'handle': companion});
      } catch (_) {}
    }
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

/// v2.2.0: [MixedAsrRuntime] over the Android channel — the judge (`fa.tzf`)
/// handle and the optional English companion handle, tinylid detection and
/// Silero VAD speech milliseconds (energy VAD fallback without tinylid).
class _TinyAsrMixedRuntime implements MixedAsrRuntime {
  final TinyAsrEngine engine;
  final int beams;
  final String context;
  final double contextScore;

  _TinyAsrMixedRuntime(this.engine, {required this.beams, required this.context, required this.contextScore});

  @override
  bool supports(String lang) {
    if (lang == 'fa' && engine._languages.contains('fa')) return true;
    return engine._hasCompanion && engine._companionLanguages.contains(lang);
  }

  @override
  bool isJudgePack(String lang) => lang == 'fa' && engine._isJudgePack;

  @override
  Future<MixedLid?> detect(Float32List audio, List<String> candidates) async {
    if (audio.isEmpty) return null;
    final lid = await engine._ensureLid();
    if (lid == 0) return null;
    final probs = await engine._lidPredict(lid, audio, candidates.join(','));
    if (probs.isEmpty) return null;
    String? best;
    var bestP = -1.0;
    probs.forEach((k, v) {
      if (candidates.contains(k) && v > bestP) {
        bestP = v;
        best = k;
      }
    });
    if (best == null) return null;
    return MixedLid(best!, bestP);
  }

  @override
  Future<int> speechMs(Float32List audio) async {
    if (audio.isEmpty) return 0;
    final lid = await engine._ensureLid();
    if (lid != 0) {
      try {
        final ms = await TinyAsrEngine._channel.invokeMethod<int>('lidSpeechMs', {
          'handle': lid,
          'samples': audio,
        });
        if (ms != null) return ms;
      } catch (_) {
        // fall through to the energy VAD
      }
    }
    return MixedVad.speechMs(audio);
  }

  @override
  Future<MixedDecodeResult> decode(Float32List audio, String lang) async {
    final int handle;
    if (lang == 'fa') {
      handle = engine._handle;
    } else if (engine._hasCompanion && engine._companionLanguages.contains(lang)) {
      handle = engine._companionHandle;
    } else {
      handle = 0;
    }
    if (handle == 0 || audio.isEmpty) return MixedDecodeResult(text: '', language: lang);
    try {
      final res = await engine._decodeNativeOn(handle, audio, lang,
          beams: beams, live: false, context: context, contextScore: contextScore);
      final words = <MixedWord>[
        for (final seg in res.segments)
          if (seg.text.trim().isNotEmpty)
            MixedWord(seg.text.trim(), start: seg.t0Ms / 1000.0, end: seg.t1Ms / 1000.0),
      ];
      return MixedDecodeResult(
        text: res.text,
        words: words,
        confidence: null,
        language: res.language.isEmpty ? lang : res.language,
      );
    } catch (_) {
      return MixedDecodeResult(text: '', language: lang);
    }
  }
}
