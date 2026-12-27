import 'dart:math' as math;
import 'dart:typed_data';

import 'inference_engine.dart';

/// One speech chunk of 16 kHz mono PCM (sample indices, `[startSample, endSample)`).
class SpeechChunk {
  final int startSample;
  final int endSample;

  const SpeechChunk(this.startSample, this.endSample);

  int get length => endSample - startSample;
  int get durationMs => length * 1000 ~/ CodeSwitchPass.sampleRate;
  bool get isValid => endSample > startSample;
}

/// Result of one chunk: LID probabilities + the text decoded in its language.
class CodeSwitchChunk {
  final SpeechChunk chunk;
  final String language;
  final Map<String, double> probabilities;
  final String text;
  final List<TranscriptionSegment> segments;
  final int elapsedMs;

  const CodeSwitchChunk({
    required this.chunk,
    required this.language,
    required this.probabilities,
    required this.text,
    this.segments = const [],
    this.elapsedMs = 0,
  });
}

class CodeSwitchResult {
  final String text;
  final List<TranscriptionSegment> segments;
  final List<CodeSwitchChunk> chunks;

  /// True when at least one chunk was decoded as the secondary language.
  final bool usedSecondary;
  final int elapsedMs;
  final int audioMs;

  const CodeSwitchResult({
    required this.text,
    this.segments = const [],
    this.chunks = const [],
    this.usedSecondary = false,
    this.elapsedMs = 0,
    this.audioMs = 0,
  });
}

/// tinylid probability map for one chunk (language code → probability).
typedef LidPredictFn = Future<Map<String, double>> Function(Float32List chunk);

/// Decodes [chunk] in exactly one language (`baseLanguage` or `secondaryLanguage`).
typedef ChunkDecodeFn = Future<InferenceResult> Function(Float32List chunk, String language);

/// Real code-switching pass for TinyASR (which takes ONE language per
/// recognition) using the library's tinylid language-ID model.
///
/// 1. The 16 kHz mono PCM is cut into speech chunks at VAD pauses (chunks are
///    kept ≥ 0.8 s when possible, short gaps are merged, long chunks split).
/// 2. tinylid runs on each chunk (restricted to `fa,en`).
/// 3. A chunk switches to the secondary language only when its probability is
///    high enough ([minEnglishProb]) AND beats the base language by
///    [englishMargin] — one English word in the middle of Persian is too short
///    for reliable LID, so it stays Persian.
/// 4. If no chunk switched, the whole audio is decoded once in the base
///    language (identical to the classic single-pass decode). Otherwise every
///    chunk is decoded in its own language and the texts are spliced with
///    their word/segment timings.
class CodeSwitchPass {
  CodeSwitchPass._();

  static const int sampleRate = 16000;
  static const int pauseMs = 350;

  /// v1.6.0: 0.8 s → 0.45 s so a single isolated English word between pauses
  /// («Flutter.» ≈ 0.5 s, tinylid en ≈ 0.73 on the host test) can be its own
  /// chunk and switch to Latin script. Very short blips (< 0.45 s) still merge.
  /// v1.7.0: 0.45 s → 0.40 s to align with the 0.40 s switch floor so a short
  /// isolated English word after a 0.40–0.80 s pause («post» ≈ 0.42 s) is
  /// never swallowed into the surrounding Persian chunk. Only real blips
  /// below 0.40 s (including the 50 ms padding on each side) still merge.
  static const int minChunkMs = 400;
  static const int maxChunkMs = 12000;
  static const int frameHopMs = 10;
  static const int padMs = 50;

  /// A chunk must reach this probability in the secondary language…
  static const double minEnglishProb = 0.55;

  /// …and beat the base language by at least this factor.
  static const double englishMargin = 1.5;

  /// v1.6.0 strict thresholds for short chunks (0.45–0.8 s). Single-word LID
  /// is much less reliable, so shorter chunks need a clear margin; a single
  /// English word glued inside fluent Persian is still NOT reliably detected
  /// (honest limitation — see the UI help text).
  static const double shortMinProb = 0.60;
  static const double shortMargin = 2.5;
  static const int shortChunkMaxMs = 800;

  /// Energy-VAD thresholds relative to the running noise floor (quiet-voice
  /// friendly): a frame is speech when `rms > max(floor, noiseFloor * factor)`.
  static const double absoluteFloorRms = 0.0015;
  static const double noiseFloorFactor = 2.5;

  /// 10 ms hop RMS envelope (one value per [frameHopMs]).
  static Float32List frameRms(Float32List samples, {int hopMs = frameHopMs, int rate = sampleRate}) {
    final hop = math.max(1, rate * hopMs ~/ 1000);
    final count = samples.length ~/ hop;
    final out = Float32List(count);
    for (var f = 0; f < count; f++) {
      final s = f * hop;
      var sum = 0.0;
      for (var i = s; i < s + hop; i++) {
        sum += samples[i] * samples[i];
      }
      out[f] = math.sqrt(sum / hop);
    }
    return out;
  }

  static double _percentile(Float32List values, double q) {
    if (values.isEmpty) return 0;
    final sorted = List<double>.of(values)..sort();
    final idx = ((sorted.length - 1) * q).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  /// Cuts [samples] into speech chunks separated by pauses of at least
  /// [pauseMs]. Silent audio yields an empty list.
  static List<SpeechChunk> buildChunks(
    Float32List samples, {
    int rate = sampleRate,
    int pauseMs = pauseMs,
    int minChunkMs = minChunkMs,
    int maxChunkMs = maxChunkMs,
  }) {
    final n = samples.length;
    if (n == 0) return const [];
    final hop = math.max(1, rate * frameHopMs ~/ 1000);
    final rms = frameRms(samples, rate: rate);
    if (rms.isEmpty) return [SpeechChunk(0, n)];

    final noiseFloor = _percentile(rms, 0.20);
    // Cap the floor relative to the loud part of the clip so continuous speech
    // without pauses (no silent frames) is not mistaken for all-noise.
    final loud = _percentile(rms, 0.90);
    final adaptive = math.max(absoluteFloorRms, noiseFloor * noiseFloorFactor);
    final threshold = math.min(adaptive, loud * 0.45);

    // Speech regions (frame indices).
    final regions = <List<int>>[];
    var i = 0;
    while (i < rms.length) {
      if (rms[i] > threshold) {
        final start = i;
        while (i < rms.length && rms[i] > threshold) {
          i++;
        }
        regions.add([start, i]);
      } else {
        i++;
      }
    }
    if (regions.isEmpty) return const [];

    // Merge regions separated by pauses shorter than pauseMs.
    final pauseSamples = rate * pauseMs ~/ 1000;
    final merged = <List<int>>[
      [regions.first[0], regions.first[1]],
    ];
    for (var r = 1; r < regions.length; r++) {
      final gap = (regions[r][0] - merged.last[1]) * hop;
      if (gap < pauseSamples) {
        merged.last[1] = regions[r][1];
      } else {
        merged.add([regions[r][0], regions[r][1]]);
      }
    }

    final pad = rate * padMs ~/ 1000;
    var segments = <List<int>>[];
    for (final m in merged) {
      final s = math.max(0, m[0] * hop - pad);
      final e = math.min(n, m[1] * hop + pad);
      segments.add([s, e]);
    }

    // Merge very short blips (< minChunkMs, i.e. shorter than the 0.40 s
    // switch floor) into their neighbour so chunks stay usable. A chunk that
    // is long enough to be switched (≥ 0.40 s) is never discarded: it stays
    // its own chunk unless it only absorbs a tiny blip neighbour, so a short
    // English word after a 0.40–0.80 s pause keeps its own decode and adjacent
    // Latin/Persian spans are neither dropped nor duplicated.
    final minSamples = rate * minChunkMs ~/ 1000;
    final mergedShort = <List<int>>[];
    for (final seg in segments) {
      if (mergedShort.isNotEmpty) {
        final prev = mergedShort.last;
        final prevShort = prev[1] - prev[0] < minSamples;
        final segShort = seg[1] - seg[0] < minSamples;
        if (prevShort || segShort) {
          prev[1] = seg[1];
          continue;
        }
      }
      mergedShort.add([seg[0], seg[1]]);
    }
    segments = mergedShort;

    // Split chunks longer than maxChunkMs at the quietest frame near the limit.
    final maxSamples = rate * maxChunkMs ~/ 1000;
    final out = <SpeechChunk>[];
    for (final seg in segments) {
      var s = seg[0];
      var e = seg[1];
      while (e - s > maxSamples) {
        final lo = s + (maxSamples * 0.6).round();
        final hi = math.min(e, s + maxSamples);
        final loF = lo ~/ hop;
        final hiF = math.min(rms.length, hi ~/ hop);
        var cut = s + maxSamples;
        if (hiF > loF) {
          var best = loF;
          for (var f = loF + 1; f < hiF; f++) {
            if (rms[f] < rms[best]) best = f;
          }
          cut = best * hop;
        }
        if (cut <= s) cut = s + maxSamples;
        out.add(SpeechChunk(s, cut));
        s = cut;
      }
      out.add(SpeechChunk(s, e));
    }
    return out.where((c) => c.isValid).toList();
  }

  /// Whether a chunk with these LID probabilities should be decoded in the
  /// secondary language (English) instead of the base language (Persian).
  static bool shouldPreferEnglish(
    Map<String, double> probs, {
    double minProb = minEnglishProb,
    double margin = englishMargin,
  }) {
    final en = probs['en'] ?? 0;
    final fa = probs['fa'] ?? 0;
    if (en < minProb) return false;
    return en >= fa * margin;
  }

  /// Whether a plain [chunk] with these probabilities/length is allowed to
  /// switch. Chunks shorter than 0.8 s stay in the base language here (kept
  /// for older callers); [run] uses [shouldSwitchForChunk] so short isolated
  /// English words can switch with stricter thresholds.
  static bool shouldSwitchChunk(
    SpeechChunk chunk,
    Map<String, double> probs, {
    int rate = sampleRate,
    int minSwitchMs = shortChunkMaxMs,
  }) {
    if (chunk.durationMs < minSwitchMs) return false;
    return shouldPreferEnglish(probs);
  }

  /// v1.6.0 decision used by [run]:
  ///  - < 400 ms → never switch (too short for any LID trust);
  ///  - 400–799 ms → switch only with en ≥ 0.60 and en ≥ 2.5× fa;
  ///  - ≥ 800 ms → the standard 0.55 / 1.5× rule.
  static bool shouldSwitchForChunk(
    SpeechChunk chunk,
    Map<String, double> probs, {
    int rate = sampleRate,
  }) {
    if (chunk.durationMs < 400) return false;
    if (chunk.durationMs < shortChunkMaxMs) {
      return shouldPreferEnglish(probs, minProb: shortMinProb, margin: shortMargin);
    }
    return shouldPreferEnglish(probs);
  }

  static String joinTexts(Iterable<String> parts) {
    final out = <String>[];
    for (final p in parts) {
      final t = p.trim();
      if (t.isNotEmpty) out.add(t);
    }
    return out.join(' ');
  }

  /// Runs the full code-switch pass.
  ///
  /// [baseLanguage] is the primary language code for TinyASR (`fa`) and
  /// [secondaryLanguage] the one decoded when LID says so (`en`). [lidPredict]
  /// returns tinylid probabilities restricted to both languages; when it throws
  /// or returns an empty map the pass gracefully falls back to the base
  /// language.
  static Future<CodeSwitchResult> run({
    required Float32List samples,
    required ChunkDecodeFn decode,
    required LidPredictFn lidPredict,
    String baseLanguage = 'fa',
    String secondaryLanguage = 'en',
    int rate = sampleRate,
    bool allowLid = true,
  }) async {
    final audioMs = samples.length * 1000 ~/ rate;
    if (samples.isEmpty) return const CodeSwitchResult(text: '');

    // 1–2) Chunk + LID.
    final chunks = buildChunks(samples, rate: rate);
    var lidUsable = allowLid;
    final chunkSlices = <Float32List>[];
    final chunkProbs = <Map<String, double>>[];
    final chunkLang = <String>[];
    for (final c in chunks) {
      final slice = Float32List.sublistView(samples, c.startSample, c.endSample);
      chunkSlices.add(slice);
      Map<String, double> probs = const {};
      if (lidUsable) {
        try {
          probs = await lidPredict(slice);
          if (probs.isEmpty) lidUsable = false;
        } catch (_) {
          probs = const {};
          lidUsable = false;
        }
      }
      chunkProbs.add(probs);
      final secondary = lidUsable && shouldSwitchForChunk(c, probs, rate: rate);
      chunkLang.add(secondary ? secondaryLanguage : baseLanguage);
    }
    final anySecondary = chunkLang.any((l) => l == secondaryLanguage);

    // 3) Fast path: no chunk switched → one decode of the whole audio.
    if (!anySecondary) {
      final res = await decode(samples, baseLanguage);
      return CodeSwitchResult(
        text: res.text.trim(),
        segments: res.segments,
        chunks: [
          for (var i = 0; i < chunks.length; i++)
            CodeSwitchChunk(
              chunk: chunks[i],
              language: baseLanguage,
              probabilities: chunkProbs[i],
              text: i == 0 ? res.text.trim() : '',
            ),
        ],
        usedSecondary: false,
        elapsedMs: res.elapsedMs,
        audioMs: audioMs,
      );
    }

    // 4) Decode each group of consecutive same-language chunks and splice.
    // Adjacent Persian chunks are decoded together (keeping context and
    // speed); English chunks are decoded separately in their own language.
    final outChunks = <CodeSwitchChunk>[
      for (var i = 0; i < chunks.length; i++)
        CodeSwitchChunk(chunk: chunks[i], language: chunkLang[i], probabilities: chunkProbs[i], text: ''),
    ];
    final outSegments = <TranscriptionSegment>[];
    final texts = <String>[];
    var elapsed = 0;
    var i = 0;
    while (i < chunks.length) {
      final lang = chunkLang[i];
      var j = i;
      // Merge adjacent chunks of the same language.
      while (j + 1 < chunks.length && chunkLang[j + 1] == lang) {
        j++;
      }
      final startSample = chunks[i].startSample;
      final endSample = chunks[j].endSample;
      final span = SpeechChunk(startSample, endSample);
      // Below ~200 ms there is nothing to recognize.
      if (span.durationMs < 200) {
        i = j + 1;
        continue;
      }
      final slice = Float32List.sublistView(samples, startSample.clamp(0, samples.length), endSample.clamp(0, samples.length));
      InferenceResult res;
      try {
        res = await decode(slice, lang);
      } catch (_) {
        res = const InferenceResult(text: '');
      }
      elapsed += res.elapsedMs;
      final offMs = startSample * 1000 ~/ rate;
      final segs = <TranscriptionSegment>[];
      for (final s in res.segments) {
        if (s.text.trim().isEmpty) continue;
        segs.add(TranscriptionSegment(
          t0Ms: offMs + s.t0Ms,
          t1Ms: offMs + s.t1Ms,
          text: s.text.trim(),
        ));
      }
      outSegments.addAll(segs);
      final text = res.text.trim();
      if (text.isNotEmpty) texts.add(text);
      outChunks[i] = CodeSwitchChunk(
        chunk: chunks[i],
        language: lang,
        probabilities: chunkProbs[i],
        text: text,
        segments: segs,
        elapsedMs: res.elapsedMs,
      );
      i = j + 1;
    }

    return CodeSwitchResult(
      text: joinTexts(texts),
      segments: outSegments,
      chunks: outChunks,
      usedSecondary: true,
      elapsedMs: elapsed,
      audioMs: audioMs,
    );
  }
}
