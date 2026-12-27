import '../post_processing/language_mode.dart';

/// v1.7.0 — optional cloud «bilingual second pass».
///
/// When a cloud chat provider is configured and the language mode is
/// auto / فارسی+انگلیسی, an online LLM re-reads the transcript with a strict
/// prompt: keep every Persian word verbatim and only turn Persian-script
/// transliterations of spoken English words back into their proper Latin
/// spelling (e.g. «فلاتر» → «Flutter», «وای‌فای» → «Wi-Fi»).
///
/// All policy (gate, prompt, result guard) lives here as pure functions so it
/// is unit-testable without any network access; [SmartTextService] only runs
/// the actual chat call through it.
class BilingualPolish {
  BilingualPolish._();

  static const String systemPrompt =
      'You are a careful bilingual post-editor for Persian speech transcripts that contain spoken English technical words. '
      'RULES: (1) Do NOT translate, paraphrase, summarize, or rewrite any Persian word, and do not add or remove content. '
      '(2) ONLY replace a Persian-script transliteration of an English word (for example «فلاتر» → «Flutter», «گیت‌هاب» → «GitHub», «وای‌فای» → «Wi-Fi», «کوتلین» → «Kotlin») with its proper original Latin spelling. '
      '(3) Keep the exact same word order, punctuation and Persian words around it. '
      '(4) If a Persian word is a natural Persian word, leave it completely untouched. '
      '(5) Return ONLY the edited text, with no explanation, no quotes and no extra lines.';

  static const String noCloudNotice =
      'اصلاح نهایی دوزبانه به مدل ابری نیاز دارد؛ مدل ابری (چت) در مرکز مدل → آنلاین تنظیم نشده و متن بدون تغییر ماند.';

  static const String changedNotice = 'با مدل آنلاین اصلاح شد';
  static const String unchangedNotice = 'مدل آنلاین تغییری لازم ندید';
  static const String rejectedNotice = 'خروجی مدل آنلاین با متن اصلی هم‌خوانی نداشت؛ متن اصلی حفظ شد.';

  /// Whether the second pass is allowed to call the cloud model at all.
  /// Requires: user toggle ON, a usable cloud chat config, and a mixed-language
  /// mode (auto / codeSwitch) — pure Persian or pure English never needs it.
  static bool shouldRun({
    required bool enabled,
    required bool hasCloudChat,
    required LanguageMode mode,
  }) {
    if (!enabled) return false;
    if (!hasCloudChat) return false;
    return mode == LanguageMode.auto || mode == LanguageMode.codeSwitch;
  }

  /// User message sent with [systemPrompt].
  static String buildUserMessage(String text) {
    return 'Transcript:\n${text.trim()}';
  }

  static final RegExp _persianWord = RegExp(r'[\u0600-\u06FF\u200C]+');
  static final RegExp _latinWord = RegExp(r'[A-Za-z][A-Za-z0-9.+#_-]*');

  static List<String> _persianWords(String text) => _persianWord
      .allMatches(text)
      .map((m) => m.group(0)!)
      .where((w) => w.replaceAll('\u200C', '').trim().length >= 2)
      .toList();

  /// Guard against a model that translates or paraphrases instead of
  /// restoring English words: the candidate is accepted only when
  /// - it is non-empty and not absurdly longer/shorter than the original,
  /// - it keeps at least ~60 % of the original Persian words (verbatim), and
  /// - it does not introduce a flood of new Persian text (which would mean
  ///   rewriting).
  /// Returns the original text when the candidate is rejected.
  static String acceptResult(String original, String candidate) {
    final orig = original.trim();
    final cand = candidate.trim();
    if (orig.isEmpty) return orig;
    if (cand.isEmpty) return orig;
    if (cand == orig) return orig;

    final origPersian = _persianWords(orig);
    final candPersian = _persianWords(cand);
    if (origPersian.isEmpty) {
      // Nothing Persian to protect: only accept a pure diacritic-free swap of
      // Latin words — require the Latin vocabulary to stay comparable and the
      // length to be close.
      if ((cand.length - orig.length).abs() > (orig.length * 0.5).ceil() + 8) return orig;
      return cand;
    }

    // Length sanity: never accept a paraphrase/expansion.
    if (cand.length > (orig.length * 1.6).ceil() + 24) return orig;
    if (cand.length < (orig.length * 0.55).floor() - 12) return orig;

    final origSet = origPersian.toSet();
    var kept = 0;
    for (final w in origSet) {
      if (cand.contains(w)) kept++;
    }
    final retention = kept / origSet.length;
    if (retention < 0.6) return orig;

    // Persian word count must not grow noticeably (no added commentary).
    if (candPersian.length > origPersian.length + 2) return orig;

    // Guard against Persian words being altered: check that the set of
    // Persian words in the candidate is mostly a subset of the original's.
    final candSet = candPersian.toSet();
    var known = 0;
    for (final w in candSet) {
      if (orig.contains(w)) known++;
    }
    if (candSet.isNotEmpty && known / candSet.length < 0.75) return orig;

    // There must be at least one Latin word in the result when the original
    // had Persian transliterations restored, or the model returned identical
    // Persian text (handled above). Reject if candidate removed Latin words.
    final origLatin = _latinWord.allMatches(orig).length;
    final candLatin = _latinWord.allMatches(cand).length;
    if (candLatin < origLatin) return orig;

    return cand;
  }
}
