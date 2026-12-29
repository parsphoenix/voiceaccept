/// v2.2.0 — Smart Mixed Persian + English pipeline (Dictagram-style).
///
/// Original Dart implementation written for VoiceAccept's architecture after
/// studying the ideas of Dictagram (https://github.com/Evilenor/Dictagram,
/// GPL-3.0-or-later) and Telegram's TinyASR (`fa.tzf`, GPL-3.0-or-later).
/// No code is copied verbatim; the thresholds and helper structure are ours
/// and fully unit tested in `test/mixed_asr_pipeline_test.dart`.
///
/// TinyASR takes ONE language per recognition. The official `fa.tzf` pack
/// (`fa` language) writes Persian speech in Persian letters and English words
/// in Latin letters — a "judge" pack that can tell the two scripts apart far
/// better than guessing by ear. On top of it this coordinator adds:
///
///  * `latinShare`      — script ratio (ASCII letters / all letters).
///  * `judge()`         — preference of the `fa.tzf` judge over `en-fa.tzf`.
///  * `choose()`        — language decision for a finished stretch:
///                        high-confidence `tinylid` (>= 0.90) or a third
///                        language, else decode with the judge and decide by
///                        `latinShare < 0.5`.
///  * `englishAfterAll` — dual-model check for Persian-accented English when
///                        both the judge and an English companion are
///                        installed.
///  * `readAgain`       — re-read > 2.5 s stretches the first pass skipped
///                        (retry offsets +0.4 s / +1.0 s).
///  * `secondEar` / `fillHoles` — fill > 0.7 s gaps between words with the
///                        companion language's model, keeping only words of
///                        the companion's script.
///  * `movedOn` + `turn`— mid-sentence language switch detection at the
///                        quietest audio dip when the active model starves.
///
/// Everything is platform neutral: Android (MethodChannel) and desktop (FFI)
/// engines only have to implement [MixedAsrRuntime].
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../storage/models.dart';

/// One decoded word with its span in seconds (relative to the decoded slice).
class MixedWord {
  String text;
  double start;
  double end;

  /// True when this word must be glued to the previous one without a space
  /// (punctuation-only tokens from the streaming session).
  bool join;

  MixedWord(this.text, {this.start = 0.0, this.end = 0.0, this.join = false});

  MixedWord shifted(double seconds) => MixedWord(text, start: start + seconds, end: end + seconds, join: join);

  @override
  String toString() => 'MixedWord("$text", $start..$end)';
}

/// tinylid result: the likeliest language among the candidates and how sure.
class MixedLid {
  final String lang;
  final double p;

  const MixedLid(this.lang, this.p);

  @override
  String toString() => 'MixedLid($lang, $p)';
}

/// Output of one full-context decode in a single language.
class MixedDecodeResult {
  final String text;
  final List<MixedWord> words;

  /// Model confidence of the pass (lower = surer, 0 = certain). `null` when
  /// the native build does not expose a score — the confidence gates are then
  /// skipped (the script ratio still decides).
  final double? confidence;

  final String language;

  const MixedDecodeResult({
    required this.text,
    this.words = const [],
    this.confidence,
    this.language = '',
  });
}

/// Platform bridge the pipeline runs on (implemented by the TinyASR engines).
abstract class MixedAsrRuntime {
  /// Whether [lang] can be decoded by an installed pack
  /// (e.g. `fa` from `fa.tzf`, `en` from `en-ru-uk.tzf` / `en-fa.tzf`).
  bool supports(String lang);

  /// Whether the loaded pack is the script judge for [lang] (e.g. `fa.tzf`
  /// for `fa`).
  bool isJudgePack(String lang);

  /// tinylid language detection restricted to [candidates].
  /// Returns `null` when tinylid is unavailable or no speech was heard.
  Future<MixedLid?> detect(Float32List audio, List<String> candidates);

  /// Milliseconds of speech (Silero VAD) inside [audio].
  Future<int> speechMs(Float32List audio);

  /// Full-context decode of [audio] in exactly one language.
  Future<MixedDecodeResult> decode(Float32List audio, String lang);
}

/// Language picked for a stretch plus the words written in it.
class MixedChoice {
  final String lang;
  final List<MixedWord> words;

  const MixedChoice(this.lang, this.words);
}

/// Result of [MixedAsrPipeline.sentence].
class MixedSentence {
  final String lang;
  final List<MixedWord> words;
  final String text;

  const MixedSentence({required this.lang, required this.words, required this.text});
}

/// What [MixedAsrPipeline.movedOn] decided for the open sentence.
class MixedMove {
  /// The whole open sentence is in [lang] — restart from the beginning.
  final bool restartAll;

  /// Sample index where [lang] began (only when [restartAll] is false).
  final int cutSample;

  final String lang;

  const MixedMove.restart(this.lang)
      : restartAll = true,
        cutSample = -1;

  const MixedMove.split(this.cutSample, this.lang) : restartAll = false;

  @override
  String toString() => restartAll ? 'MixedMove.restart($lang)' : 'MixedMove.split($cutSample, $lang)';
}

/// Running state of one open sentence for [MixedAsrPipeline.movedOn].
class MixedStreamState {
  /// Language the open sentence is being decoded in.
  String lang;

  /// Last other language seen for the recent tail (must be seen twice).
  String other = '';

  /// Audio length (samples) when the tail was last judged.
  int recentAtSample = 0;

  /// Returns to the own language inside this sentence.
  int switches = 0;

  MixedStreamState(this.lang);
}

/// Shared thresholds and pure script helpers of the mixed pipeline.
class MixedAsr {
  MixedAsr._();

  static const int sampleRate = 16000;

  /// tinylid must be this sure to be believed without asking the script.
  static const double sure = 0.90;

  /// tinylid confidence needed to leave a language that is already confirmed.
  static const double switchConfidence = 0.80;

  /// Seconds without a word that are worth a second reading.
  static const double lostSeconds = 2.5;

  /// A gap (seconds) between two words that the second ear may fill.
  static const double holeSeconds = 0.7;

  /// Seconds trimmed from the end of a hole when the companion decode comes
  /// back empty: TinyASR's file pass sometimes writes nothing when the slice
  /// ends on the very onset of the next word, and a slightly shorter window
  /// speaks again (v2.2.1).
  static const double holeRetryTrimSeconds = 0.12;

  /// TinyASR's `DEFAULT_BEAM` (4): the full-context accurate passes of the
  /// mixed pipeline use at least this many beams even when the user's quick
  /// decode setting is greedy (1) — Dictagram's accurate pass uses 4 (v2.2.1).
  static const int accurateBeam = 4;

  /// Seconds added after every word's end when looking for gaps.
  static const double wordTailSeconds = 0.2;

  /// Speech (VAD ms) needed inside a hole before the second ear runs.
  static const int holeMinSpeechMs = 350;

  /// Speech (VAD ms) needed inside a > [lostSeconds] hole for `readAgain`.
  static const int lostMinSpeechMs = 1200;

  /// `readAgain` retry offsets (seconds after the hole start).
  static const List<double> readAgainOffsets = [0.4, 1.0];

  /// Languages written in Latin letters. Every other language's pack writes
  /// English in Latin letters and its own language in its own script.
  static const Set<String> latinLanguages = {
    'af', 'az', 'bs', 'cs', 'da', 'de', 'en', 'es', 'et', 'fi', 'fr', 'hr',
    'hu', 'id', 'is', 'it', 'ku', 'lt', 'lv', 'ms', 'nl', 'no', 'pl', 'pt',
    'ro', 'sk', 'sl', 'sq', 'sv', 'sw', 'tk', 'tl', 'tr', 'uz', 'vi',
  };

  static bool latinScript(String lang) => latinLanguages.contains(lang.toLowerCase());

  static bool _isDigit(int r) =>
      (r >= 0x30 && r <= 0x39) || (r >= 0x0660 && r <= 0x0669) || (r >= 0x06F0 && r <= 0x06F9);

  static bool _isAlpha(int r) {
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return true;
    if (r < 0x80) return false;
    // Persian/Arabic block (letters and their presentation forms are > 0x0600)
    if (r >= 0x0600 && r <= 0x08FF) {
      // Arabic-Indic digits and punctuation are not letters
      if (_isDigit(r)) return false;
      // Arabic punctuation block
      if (r == 0x060C || r == 0x061B || r == 0x061F || r == 0x066A || r == 0x066B || r == 0x066C) return false;
      return true;
    }
    // Other alphabetic scripts (Cyrillic, Greek, CJK, Hebrew, Devanagari…)
    if (r >= 0x0370 && r <= 0x1FFF) return r != 0x0387; // Greek/Cyrillic/Hebrew/Arabic ext
    if (r >= 0x2E80 && r <= 0x9FFF) return true; // CJK
    if (r >= 0xAC00 && r <= 0xD7AF) return true; // Hangul
    if (r >= 0xFB50 && r <= 0xFDFF) return true; // Arabic presentation forms
    if (r >= 0xFE70 && r <= 0xFEFF) return true; // Arabic presentation forms B
    return false;
  }

  /// The share of plain ASCII Latin letters among ALL letters, and how many
  /// letters were counted. `null` when there is no letter at all.
  static ({double share, int letters})? latinShare(Iterable<String> words) {
    var latin = 0;
    var all = 0;
    for (final w in words) {
      for (final r in w.runes) {
        if (_isAlpha(r)) {
          all++;
          if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) latin++;
        }
      }
    }
    if (all == 0) return null;
    return (share: latin / all, letters: all);
  }

  /// Number of letters and digits (the "how much was written" measure).
  static int letters(Iterable<MixedWord> words) => lettersOfText(words.map((w) => w.text));

  static int lettersOfText(Iterable<String> words) {
    var n = 0;
    for (final w in words) {
      for (final r in w.runes) {
        if (_isAlpha(r) || _isDigit(r)) n++;
      }
    }
    return n;
  }

  /// Smallest tinylid probability accepted for a stretch with [speechMs] of
  /// speech (short stretches need more certainty).
  static double minConfidence(int speechMs) {
    if (speechMs < 1000) return 2.0;
    if (speechMs < 2000) return 0.85;
    if (speechMs < 5000) return 0.75;
    if (speechMs < 10000) return 0.6;
    return 0.5;
  }

  /// Joins words into text (a space between words unless [MixedWord.join]).
  static String joinWords(Iterable<MixedWord> words) {
    final sb = StringBuffer();
    for (final w in words) {
      final t = w.text;
      if (sb.isNotEmpty && !w.join && !t.startsWith('\n') && !sb.toString().endsWith('\n')) {
        sb.write(' ');
      }
      sb.write(t);
    }
    return sb.toString().trim();
  }

  /// Converts seconds to a sample index clamped to `[0, total]`.
  static int sampleAt(double seconds, int total) => (seconds * sampleRate).round().clamp(0, total);

  /// True for the modes that ask for automatic / mixed Persian+English.
  static bool isAutoMixedRequest(String language) {
    final req = language.trim().toLowerCase();
    return req.isEmpty || req == 'auto' || req == 'fa-en' || req == 'codeswitch';
  }
}

/// The shared mixed-language coordinator (see the library doc comment).
class MixedAsrPipeline {
  final MixedAsrRuntime runtime;

  /// Non-Latin language whose pack also tells scripts apart (`fa`).
  final String judgeLang;

  /// The Latin-script language decoded with the companion pack (`en`).
  final String latinFallback;

  /// Second ear on gaps (mixed speech inside one sentence).
  final bool mixed;

  /// The last non-Latin language seen (Dictagram's `home`).
  String home;

  MixedAsrPipeline(
    this.runtime, {
    this.judgeLang = 'fa',
    this.latinFallback = 'en',
    this.mixed = true,
    this.home = 'fa',
  });

  /// The judge language when its script-judging pack is installed.
  String? judge() {
    if (!runtime.supports(judgeLang)) return null;
    if (runtime.isJudgePack(judgeLang)) return judgeLang;
    return null;
  }

  /// Languages automatic detection may answer with: all installed ones.
  List<String> allowed() {
    final out = <String>[];
    for (final l in {judgeLang, latinFallback, 'en', 'fa'}) {
      if (runtime.supports(l) && !out.contains(l)) out.add(l);
    }
    return out;
  }

  Future<MixedLid?> detect(Float32List audio, [List<String>? candidates]) =>
      runtime.detect(audio, candidates ?? allowed());

  /// Decode [audio] in one language (full context, accurate pass).
  Future<MixedDecodeResult> decodeWords(Float32List audio, String lang) => runtime.decode(audio, lang);

  /// The Latin-script language this most sounds like; [latinFallback]
  /// (`en`) when tinylid has no view.
  Future<String?> latinLanguage(Float32List audio) async {
    final c = allowed().where(MixedAsr.latinScript).toList();
    if (c.isEmpty) return null;
    final fallback = c.contains(latinFallback) ? latinFallback : c.first;
    final d = await detect(audio, c);
    if (d != null && d.p >= 0.35 && c.length > 1 && c.contains(d.lang)) return d.lang;
    return fallback;
  }

  /// English that the judge writes in its own letters (a Persian accent does
  /// this): the ear leans to English, however slightly, and the English
  /// reading of the same audio is nearly as full and nearly as sure.
  Future<bool> englishAfterAll(Float32List audio, String judgeLang) async {
    if (judgeLang != 'fa') return false;
    final d = await detect(audio);
    if (d == null || d.lang != 'en') return false;
    if (!runtime.supports(judgeLang) || !runtime.supports(latinFallback)) return false;
    final en = await runtime.decode(audio, latinFallback);
    if (MixedAsr.letters(en.words) < 4) return false;
    final fa = await runtime.decode(audio, judgeLang);
    final lengthOk = MixedAsr.letters(en.words) * 10 >= MixedAsr.letters(fa.words) * 7;
    if (!lengthOk) return false;
    final ce = en.confidence;
    final cf = fa.confidence;
    if (ce == null || cf == null) return true; // confidence not exposed by this build
    return ce - cf >= -0.3;
  }

  /// Which language a finished stretch is in, with its words.
  Future<MixedChoice> choose(Float32List audio, {required String hint, required int ms}) async {
    final j = judge();
    final d = await detect(audio);
    if (d != null) {
      // sure of itself, or a language the script cannot tell apart better
      final third = j == null || (d.lang != j && d.lang != latinFallback);
      if (d.p >= MixedAsr.sure ||
          (third && d.p >= math.min(MixedAsr.minConfidence(ms), 0.6) && runtime.supports(d.lang))) {
        final res = await decodeWords(audio, d.lang);
        return MixedChoice(d.lang, res.words);
      }
    }
    if (j == null) {
      final res = await decodeWords(audio, hint);
      return MixedChoice(hint, res.words);
    }
    if (ms < 15000 && await englishAfterAll(audio, j)) {
      final res = await decodeWords(audio, latinFallback);
      return MixedChoice(latinFallback, res.words);
    }
    final own = await decodeWords(audio, j);
    final share = MixedAsr.latinShare(own.words.map((w) => w.text));
    if (share != null && share.share < 0.5) {
      return MixedChoice(j, own.words);
    }
    // Latin letters, or nothing at all: not the judge's language
    final other = await latinLanguage(audio);
    if (other == null || other == j) return MixedChoice(j, own.words);
    final otherRes = await decodeWords(audio, other);
    if (otherRes.words.isEmpty && own.words.isNotEmpty) {
      return MixedChoice(j, own.words);
    }
    return MixedChoice(other, otherRes.words);
  }

  /// One finished sentence: decides its language (unless [forced], or [sure]
  /// from the live pass), writes it, re-reads skipped stretches, fills mixed
  /// gaps with the second ear.
  Future<MixedSentence> sentence(
    Float32List audio, {
    String hint = 'fa',
    bool forced = false,
    bool sure = false,
  }) async {
    final ms = await runtime.speechMs(audio);
    if (ms == 0) return MixedSentence(lang: hint, words: const [], text: '');
    final keep = forced || (sure && (!MixedAsr.latinScript(hint) || judge() == null));
    String lang;
    List<MixedWord> outWords;
    if (keep) {
      lang = hint;
      outWords = List<MixedWord>.of((await decodeWords(audio, hint)).words);
    } else {
      final c = await choose(audio, hint: hint, ms: ms);
      lang = c.lang;
      outWords = List<MixedWord>.of(c.words);
    }
    // a kept language that wrote next to nothing was the wrong one
    if (keep && !forced && MixedAsr.letters(outWords) * 300 < ms) {
      final c = await choose(audio, hint: hint, ms: ms);
      lang = c.lang;
      outWords = List<MixedWord>.of(c.words);
    }
    if (!MixedAsr.latinScript(lang)) home = lang;
    await readAgain(audio, lang, outWords);
    if (mixed) {
      await secondEar(audio, lang, outWords);
    }
    return MixedSentence(lang: lang, words: outWords, text: MixedAsr.joinWords(outWords));
  }

  /// Re-reads stretches longer than [MixedAsr.lostSeconds] that the first pass
  /// left without a word, starting a moment later (the model sometimes writes
  /// nothing when its piece begins at an unlucky point).
  Future<void> readAgain(Float32List audio, String lang, List<MixedWord> words) async {
    final total = audio.length / MixedAsr.sampleRate;
    final holes = <(int at, double a, double b)>[];
    var from = 0.0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (w.start - from > MixedAsr.lostSeconds) holes.add((i, from, w.start));
      from = w.end + MixedAsr.wordTailSeconds;
    }
    if (total - from > MixedAsr.lostSeconds) holes.add((words.length, from, total));

    for (final h in holes.reversed) {
      final (at, a, b) = h;
      final j = math.min(MixedAsr.sampleAt(b, audio.length), audio.length);
      for (final later in MixedAsr.readAgainOffsets) {
        final start = a + later;
        final i = MixedAsr.sampleAt(start, audio.length);
        final spoken = i < j ? await runtime.speechMs(Float32List.sublistView(audio, i, j)) : 0;
        if (spoken < MixedAsr.lostMinSpeechMs) break;
        final extra = List<MixedWord>.of((await decodeWords(Float32List.sublistView(audio, i, j), lang)).words);
        // a few stray letters over a long stretch are noise, not the lost sentence
        if (MixedAsr.letters(extra) * 200 < spoken) continue;
        final shifted = [for (final w in extra) w.shifted(start)];
        final keep = shifted.where((w) => w.start < b - 0.15).toList();
        words.insertAll(at.clamp(0, words.length), keep);
        break;
      }
    }
  }

  /// A model that cannot write the other script leaves holes where the other
  /// language was spoken; the second ear fills them in that script.
  ///
  /// v2.2.1: when no English companion is installed, the judge pack itself
  /// (`fa.tzf` writes English words in Latin letters) is still used as the
  /// second ear, so English words inside Persian speech are never dropped
  /// just because only `fa.tzf` was downloaded.
  Future<void> secondEar(Float32List audio, String lang, List<MixedWord> words) async {
    final j = judge();
    String? second;
    var judgeItself = false;
    if (MixedAsr.latinScript(lang)) {
      second = j;
    } else if (runtime.supports(latinFallback)) {
      // companion English pack fills English holes inside Persian sentences
      second = latinFallback;
    } else if (j == lang && runtime.isJudgePack(lang)) {
      second = j;
      judgeItself = true;
    }
    if (second == null || !runtime.supports(second)) return;
    if (second == lang && !judgeItself) return;
    // The judge writes the other script itself; when the companion comes
    // back empty for a small hole, the judge is asked before giving up.
    final fallback = MixedAsr.latinScript(second) && j != null && j != second ? j : null;
    // When the judge itself fills holes of a Persian sentence, only its Latin
    // (English) words are wanted — the Persian around the hole is already there.
    await fillHoles(audio, second, words,
        fallbackLang: fallback, keepLatin: judgeItself ? true : null);
  }

  /// Runs [companion] only on > [MixedAsr.holeSeconds] gaps between words
  /// with >= [MixedAsr.holeMinSpeechMs] of speech, keeping only words whose
  /// script matches the companion language.
  ///
  /// v2.2.1: if the companion returns nothing for a hole, the slice is retried
  /// trimmed by [MixedAsr.holeRetryTrimSeconds]; if that also comes back empty
  /// and [fallbackLang] is given (the script judge), the judge reads the hole
  /// and only its words of the wanted script are kept (capped to a plausible
  /// count for the amount of speech).
  Future<void> fillHoles(
    Float32List audio,
    String companion,
    List<MixedWord> words, {
    String? fallbackLang,
    bool? keepLatin,
  }) async {
    final total = audio.length / MixedAsr.sampleRate;
    final holes = <(int at, double a, double b)>[];
    var from = 0.0;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (w.start - from > MixedAsr.holeSeconds) holes.add((i, from, w.start));
      from = w.end + MixedAsr.wordTailSeconds;
    }
    if (total - from > MixedAsr.holeSeconds) holes.add((words.length, from, total));

    final wantLatin = keepLatin ?? MixedAsr.latinScript(companion);
    for (final h in holes.reversed) {
      final (at, a, b) = h;
      final i = MixedAsr.sampleAt(a, audio.length);
      final j = math.min(MixedAsr.sampleAt(b, audio.length), audio.length);
      if (i >= j) continue;
      final slice = Float32List.sublistView(audio, i, j);
      final speech = await runtime.speechMs(slice);
      if (speech < MixedAsr.holeMinSpeechMs) continue;
      var extra = _sameScript((await decodeWords(slice, companion)).words, wantLatin);

      // Retry on a slightly shorter window (see holeRetryTrimSeconds).
      if (extra.isEmpty) {
        final b2 = b - MixedAsr.holeRetryTrimSeconds;
        if (b2 - a >= MixedAsr.holeRetryTrimSeconds) {
          final j2 = math.min(MixedAsr.sampleAt(b2, audio.length), audio.length);
          if (j2 > i) {
            extra = _sameScript(
                (await decodeWords(Float32List.sublistView(audio, i, j2), companion)).words, wantLatin);
          }
        }
      }

      // Last resort: the script judge reads the hole itself.
      if (extra.isEmpty &&
          fallbackLang != null &&
          fallbackLang != companion &&
          runtime.supports(fallbackLang)) {
        final fromJudge = _sameScript((await decodeWords(slice, fallbackLang)).words, wantLatin);
        final cap = math.max(1, (speech / 450).round());
        extra = fromJudge.length > cap ? fromJudge.sublist(0, cap) : fromJudge;
      }

      final shifted = [for (final w in extra) w.shifted(a)];
      words.insertAll(at.clamp(0, words.length), shifted);
    }
  }

  /// Only the companion's own script counts, never a second guess at the first.
  static List<MixedWord> _sameScript(List<MixedWord> decoded, bool wantLatin) {
    return decoded.where((w) {
      final s = MixedAsr.latinShare([w.text]);
      return s != null && (s.share >= 0.5) == wantLatin;
    }).toList();
  }

  /// The judge's reading of [audio] in [to] says it is in its own (non-Latin)
  /// script (Persian after English): settles a switch the ear is unsure of.
  Future<bool> ownScript(String currentLang, String to, Float32List audio) async {
    if (!MixedAsr.latinScript(currentLang) || judge() != to) return false;
    final res = await runtime.decode(audio, to);
    final share = MixedAsr.latinShare(res.words.map((w) => w.text));
    return share != null && share.share < 0.2 && share.letters >= 8;
  }

  /// Where in the open sentence [to] began: of its quietest moments, the one
  /// with the old language plainest before it and the new one after it.
  Future<int> turn(Float32List audio, String from, String to) async {
    final len = audio.length;
    final frame = MixedAsr.sampleRate ~/ 10; // 100 ms
    final defaultCut = math.max(0, len - MixedAsr.sampleRate * 5 ~/ 2);
    if (len < MixedAsr.sampleRate * 2) return defaultCut;
    double energy(int i) {
      var sum = 0.0;
      final end = math.min(len, i + frame);
      for (var k = i; k < end; k++) {
        sum += audio[k] * audio[k];
      }
      return sum;
    }

    final lo = math.max(0, len - MixedAsr.sampleRate * 5);
    final hi = len - MixedAsr.sampleRate * 3 ~/ 2;
    final quiet = <(double, int)>[];
    for (var i = lo; i + frame <= hi; i += frame ~/ 2) {
      quiet.add((energy(i), i));
    }
    quiet.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
    final places = <int>[];
    for (final q in quiet) {
      if (places.length >= 6) break;
      final i = q.$2;
      if (places.every((p) => (p - i).abs() > MixedAsr.sampleRate * 3 ~/ 10)) {
        places.add(i + frame ~/ 2);
      }
    }
    Future<double> sounds(int start, int end, String lang) async {
      final s = start.clamp(0, len);
      final e = end.clamp(0, len);
      if (e <= s) return 0.0;
      final d = await detect(Float32List.sublistView(audio, s, e));
      if (d == null || d.lang != lang) return 0.0;
      return d.p;
    }

    var bestScore = double.negativeInfinity;
    var bestAt = defaultCut;
    for (final at in places) {
      final score = await sounds(at - MixedAsr.sampleRate * 2, at, from) +
          await sounds(at, at + MixedAsr.sampleRate * 2, to);
      if (score > bestScore + 0.05) {
        bestScore = score;
        bestAt = at;
      }
    }
    return bestAt.clamp(0, len);
  }

  /// Someone changed language without stopping: the model in use falls silent
  /// or writes noise while the sentence as a whole still sounds like its
  /// first half. The last stretch is judged on its own; if it is plainly
  /// another language, the earlier part is finished and the rest restarts in
  /// that one. Returns `null` when nothing should change.
  Future<MixedMove?> movedOn(
    Float32List audio,
    List<MixedWord> heard,
    MixedStreamState state,
  ) async {
    final rate = MixedAsr.sampleRate;
    final recentSamples = rate * 5 ~/ 2; // 2.5 s
    final len = audio.length;
    if (len < rate * 2 || len > rate * 40 || len < state.recentAtSample + rate ~/ 2) return null;
    state.recentAtSample = len;
    final recentStart = math.max(0, len - recentSamples);
    final recent = Float32List.sublistView(audio, recentStart, len);

    final since = len / rate - 2.5;
    final written = heard.where((w) => w.end > since).toList();
    final recentSpeech = await runtime.speechMs(recent);
    final starved = MixedAsr.letters(written) * 180 < recentSpeech;
    final young = len < recentSamples + rate;
    if (young && !starved) {
      state.other = '';
      return null;
    }
    final needSpeech = starved ? 1200 : 1500;
    final needP = starved ? (young ? 0.75 : 0.55) : MixedAsr.sure;
    if (recentSpeech < needSpeech) {
      state.other = '';
      return null;
    }
    final heardLid = await detect(recent);
    if (heardLid == null || heardLid.lang == state.lang || !runtime.supports(heardLid.lang)) {
      state.other = '';
      return null;
    }
    if (heardLid.p < needP && !await ownScript(state.lang, heardLid.lang, recent)) {
      state.other = '';
      return null;
    }
    if (state.other != heardLid.lang) {
      state.other = heardLid.lang; // twice in a row before anything is cut
      return null;
    }
    if (young) {
      state.switches++;
      state.other = '';
      return MixedMove.restart(heardLid.lang);
    }
    final cut = await turn(audio, state.lang, heardLid.lang);
    final before = await detect(Float32List.sublistView(audio, 0, cut));
    // the first part never sounded like the old language: a wrong first guess
    if (before == null || before.lang != state.lang) {
      state.other = '';
      return MixedMove.restart(heardLid.lang);
    }
    state.other = '';
    return MixedMove.split(cut, heardLid.lang);
  }
}

/// Minimal energy VAD fallback for the mixed pipeline: used only when the
/// native Silero VAD (tinylid_speech) is unavailable — e.g. a desktop build
/// without the tinylid asset. Returns the milliseconds of frames above an
/// adaptive noise floor.
class MixedVad {
  MixedVad._();

  static int speechMs(
    Float32List samples, {
    int rate = MixedAsr.sampleRate,
    int frameMs = 20,
    double minRms = 0.008,
  }) {
    final hop = rate * frameMs ~/ 1000;
    final frames = samples.length ~/ hop;
    if (frames == 0) return 0;
    final rms = Float32List(frames);
    for (var f = 0; f < frames; f++) {
      final start = f * hop;
      var sum = 0.0;
      for (var i = start; i < start + hop; i++) {
        sum += samples[i] * samples[i];
      }
      rms[f] = math.sqrt(sum / hop);
    }
    final sorted = List<double>.of(rms)..sort();
    final floor = sorted[((frames - 1) * 0.2).floor()];
    final loud = sorted[((frames - 1) * 0.9).floor()];
    final threshold = math.min(math.max(minRms, floor * 2.5), loud * 0.45);
    var count = 0;
    for (final r in rms) {
      if (r > threshold && r > 0) count++;
    }
    return count * frameMs;
  }
}

/// Helpers that pick the judge pack (`fa.tzf`) and its English companion
/// (`en-ru-uk.tzf` → `en-fa.tzf` → any other English TinyASR pack).
class MixedAsrCompanion {
  MixedAsrCompanion._();

  static const String judgeRepo = 'TelegramMessenger/TinyASR';
  static const String judgeFileName = 'fa.tzf';
  static const String preferredCompanionFileName = 'en-ru-uk.tzf';
  static const List<String> companionPreference = ['en-ru-uk.tzf', 'en-fa.tzf', 'en-es-it-pt.tzf', 'en-km.tzf'];

  /// Lower-cased file name without a trailing `.gz` (e.g. `.../fa.tzf.gz` → `fa.tzf`).
  static String packFileName(String path) {
    final norm = path.replaceAll('\\', '/');
    var base = norm.substring(norm.lastIndexOf('/') + 1).toLowerCase();
    if (base.endsWith('.gz')) base = base.substring(0, base.length - 3);
    return base;
  }

  static bool _isTinyAsrPack(InstalledModel m) {
    final rt = m.runtime.toLowerCase();
    final fmt = m.format.toLowerCase();
    final name = packFileName(m.path);
    return rt == 'tinyasr' || fmt == 'tzf' || name.endsWith('.tzf');
  }

  /// Whether [path] is the official `fa.tzf` judge pack (Persian + English
  /// mixed, `fa` language only).
  static bool isJudgePackPath(String path) => packFileName(path) == judgeFileName;

  /// Whether [model] is the official `fa.tzf` judge pack.
  static bool isJudgePackModel(InstalledModel m) => _isTinyAsrPack(m) && isJudgePackPath(m.path);

  /// The English companion to use next to the judge: prefers `en-ru-uk.tzf`,
  /// then `en-fa.tzf`, then other English packs; never the judge itself.
  static InstalledModel? findCompanion(Iterable<InstalledModel> models, {String? judgeModelId}) {
    final candidates = <InstalledModel>[];
    for (final m in models) {
      if (!_isTinyAsrPack(m)) continue;
      if (judgeModelId != null && m.id == judgeModelId) continue;
      if (isJudgePackPath(m.path)) continue; // fa.tzf is the judge, not a companion
      candidates.add(m);
    }
    for (final wanted in companionPreference) {
      for (final m in candidates) {
        if (packFileName(m.path) == wanted) return m;
      }
    }
    // any pack naming `en` in its file name (en-fa, en-ru-uk, en-km…)
    for (final m in candidates) {
      final name = packFileName(m.path);
      if (name.split(RegExp(r'[-.]')).contains('en')) return m;
    }
    return null;
  }

  /// Path of [findCompanion] (or `null` when no companion is installed).
  static String? companionPath(Iterable<InstalledModel> models, {String? judgeModelId}) =>
      findCompanion(models, judgeModelId: judgeModelId)?.path;

  /// Whether smart mixed mode applies to the [model] selected by the user.
  static bool appliesTo(InstalledModel? model) => model != null && isJudgePackModel(model);
}
