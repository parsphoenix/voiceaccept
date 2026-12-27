/// Heuristic Persian-support detection for Whisper / TinyASR models shown in the
/// model hub (HF search results, repo bundles, curated packs, installed models).
///
/// The result distinguishes a Persian fine-tune from a generic multilingual
/// model, from English-only checkpoints and from models whose explicit language
/// codes exclude Persian (e.g. `tinyasr-en-ru-uk-q8_0.gguf`), so the UI can show
/// an explicit badge or «بدون فارسی» instead of a wrong green «فارسی» tag.
enum PersianSupport { fineTune, multilingual, englishOnly, nonPersian, unknown }

class PersianSupportInfo {
  final PersianSupport level;
  final String badgeFa;
  final String lineFa;

  const PersianSupportInfo(this.level, this.badgeFa, this.lineFa);

  bool get supportsPersian =>
      level == PersianSupport.fineTune || level == PersianSupport.multilingual;

  bool get isEnglishOnly => level == PersianSupport.englishOnly;
}

class PersianSupportDetector {
  PersianSupportDetector._();

  static final RegExp _whisperName = RegExp(
    r'(whisper|ggml|gguf|large[-_ ]?v[23]|turbo).*(tiny|base|small|medium|large)',
    caseSensitive: false,
  );

  static final RegExp _englishMarker = RegExp(
    r'(^|[-_.])en([-_.]|$)|english[-_ ]?only|base\.en|small\.en|tiny\.en|medium\.en',
    caseSensitive: false,
  );

  static const Set<String> _faLangCodes = {
    'fa', 'fas', 'per', 'pes', 'fa-ir', 'fa_ir', 'persian', 'farsi', 'فارسی',
  };

  static const Set<String> _enLangCodes = {'en', 'eng', 'en-us', 'en-gb', 'english'};

  /// ISO-639-1/2 language codes that may appear as hyphen-separated tokens in
  /// ASR model file names (TinyASR packs like `tinyasr-en-fa-q4_0.gguf`,
  /// `en-fa.tzf.gz`, and similar multilingual checkpoints).
  static const Set<String> _knownLangTokens = {
    // ASR languages shipped by TinyASR / Whisper
    'af', 'am', 'ar', 'as', 'az', 'ba', 'be', 'bg', 'bn', 'bs', 'ca', 'cs',
    'cy', 'da', 'de', 'el', 'en', 'es', 'et', 'eu', 'fa', 'fi', 'fil', 'fo',
    'fr', 'ga', 'gl', 'gu', 'ha', 'haw', 'he', 'hi', 'hr', 'hu', 'hy', 'id',
    'ig', 'is', 'it', 'ja', 'jv', 'ka', 'kk', 'km', 'kn', 'ko', 'ku', 'ky',
    'lb', 'lo', 'lt', 'lv', 'mg', 'mi', 'mk', 'ml', 'mn', 'mr', 'ms', 'mt',
    'my', 'ne', 'nl', 'nn', 'no', 'nb', 'ny', 'or', 'pa', 'pl', 'ps', 'pt',
    'ro', 'ru', 'sd', 'si', 'sk', 'sl', 'sm', 'sn', 'so', 'sq', 'sr', 'st',
    'su', 'sv', 'sw', 'ta', 'te', 'tg', 'th', 'tk', 'tl', 'tn', 'to', 'tr',
    'tt', 'ug', 'uk', 'ur', 'uz', 've', 'vi', 'xh', 'yo', 'yue', 'zh', 'zu',
    // three-letter / regional forms
    'eng', 'fas', 'per', 'pes', 'cmn', 'zho', 'jpn', 'kor', 'fra', 'fre',
    'deu', 'ger', 'spa', 'ita', 'por', 'rus', 'ara', 'hin', 'tur', 'vie',
  };

  /// Tokens that look like 2–3 letter codes but are model/format words, never
  /// a language pack, when parsing file names.
  static const Set<String> _nonLangTokens = {
    'asr', 'stt', 'tts', 'ai', 'ml', 'gguf', 'ggml', 'bin', 'onnx', 'pt',
    'vad', 'lid', 'par', 'q4', 'q5', 'q6', 'q8', 'f16', 'f32', 'q4k', 'q5k',
    'int4', 'int8',
  };

  static const Set<String> _formatWords = {
    'gguf', 'ggml', 'bin', 'whisper', 'tinyasr', 'tzf', 'gz', 'onnx',
    'safetensors', 'pt', 'pth', 'ckpt', 'h5', 'tflite', 'task', 'zip',
  };

  static bool _hasPersianWords(String text) {
    final t = text.toLowerCase();
    if (t.contains('persian') ||
        t.contains('farsi') ||
        t.contains('پارسی') ||
        t.contains('فارسی') ||
        t.contains('c1tech') ||
        t.contains('paresh')) {
      return true;
    }
    // Token-level check so words like "frank" or "default" never match.
    for (final tok in _tokens(t)) {
      if (_faLangCodes.contains(tok) && tok != 'fa_ir') return true;
    }
    return false;
  }

  static List<String> _tokens(String lowerText) {
    return lowerText
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.isNotEmpty)
        .toList();
  }

  static String _stripModelExtensions(String base) {
    var s = base.toLowerCase();
    for (final ext in const ['.tzf.gz', '.tzf', '.gz', '.gguf', '.ggml', '.bin',
        '.onnx', '.safetensors', '.pt', '.pth', '.ckpt', '.h5', '.tflite', '.task', '.zip']) {
      if (s.endsWith(ext)) {
        s = s.substring(0, s.length - ext.length);
        break;
      }
    }
    return s;
  }

  /// Language tokens explicitly named in a model file name, e.g.
  /// `tinyasr-en-ru-uk-q8_0.gguf` → `['en', 'ru', 'uk']`,
  /// `en-fa.tzf.gz` → `['en', 'fa']`, `fa.tzf.gz` → `['fa']`.
  /// Returns an empty list when the name carries no language codes
  /// (`ggml-small-q5_1.bin`, `ggml-base-persian-q8_0.bin`).
  static List<String> explicitLanguageTokens(String fileName) {
    final base = fileName.split('/').last;
    final stem = _stripModelExtensions(base);
    final out = <String>[];
    for (final raw in _tokens(stem)) {
      final tok = raw.length > 3 && raw.endsWith('s') ? raw : raw; // keep as-is
      if (tok.length > 3) continue; // q4_0 tokenises to q4 / 0; longer words are names
      if (tok.length < 2) continue;
      if (_nonLangTokens.contains(tok)) continue;
      if (_formatWords.contains(tok)) continue;
      if (_knownLangTokens.contains(tok)) {
        if (!out.contains(tok)) out.add(tok);
      }
    }
    // Drop 'en' when it is only the leading `en-` prefix of a repo name? No:
    // `en-fa` and `en-ru-uk` genuinely include English.
    return out;
  }

  static bool isTinyAsrName(String name) {
    final lower = name.toLowerCase();
    final base = lower.split('/').last;
    return lower.contains('tinyasr') ||
        base.endsWith('.tzf') ||
        base.endsWith('.tzf.gz');
  }

  static PersianSupportInfo _fromParts({
    required String nameText,
    String repoText = '',
    required List<String> tags,
    required List<String> languages,
  }) {
    final baseName = nameText.split('/').last;
    final lowerBase = baseName.toLowerCase();
    final lowerTags = tags.map((t) => t.toLowerCase()).toList();
    final lowerLangs = languages.map((t) => t.toLowerCase()).toList();

    final taggedFa = lowerTags.any(_faLangCodes.contains) || lowerLangs.any(_faLangCodes.contains);
    final namedFa = _hasPersianWords(baseName) || _hasPersianWords(repoText);

    // 1) Explicit Persian in the file name (persian / farsi / fa token) or repo
    //    name wins: fine-tunes like ggml-base-persian.bin or Persian packs.
    if (namedFa) {
      return info(PersianSupport.fineTune);
    }

    // 2) Explicit language codes in the file name decide before any repo-wide
    //    HF metadata: a file named en-ru-uk is never tagged Persian just
    //    because its repo also hosts a Persian pack.
    final explicit = explicitLanguageTokens(baseName);
    if (explicit.isNotEmpty) {
      if (explicit.any(_faLangCodes.contains)) {
        return info(PersianSupport.fineTune);
      }
      final allEnglish = explicit.every(_enLangCodes.contains);
      if (allEnglish) return info(PersianSupport.englishOnly);
      return PersianSupportInfo(
        PersianSupport.nonPersian,
        'بدون فارسی',
        'بدون فارسی — زبان‌های این مدل: ${explicit.join(', ')}',
      );
    }

    // 3) TinyASR without explicit language tokens (repo-level cards):
    //    never fall through to the Whisper "multilingual" heuristic.
    if (isTinyAsrName(baseName) || isTinyAsrName(repoText)) {
      if (taggedFa) return info(PersianSupport.fineTune);
      return info(PersianSupport.unknown);
    }

    // 4) Whisper-family heuristics.
    if (taggedFa) {
      return info(PersianSupport.fineTune);
    }

    final englishOnly = (lowerLangs.isNotEmpty &&
            lowerLangs.every(_enLangCodes.contains) &&
            !lowerLangs.any(_faLangCodes.contains)) ||
        _englishMarker.hasMatch(lowerBase);
    if (englishOnly && !_whisperMultilingualName(lowerBase)) {
      return info(PersianSupport.englishOnly);
    }

    if (_whisperMultilingualName(lowerBase) ||
        lowerTags.contains('multilingual') ||
        lowerLangs.contains('multilingual')) {
      return info(PersianSupport.multilingual);
    }

    if (lowerLangs.isNotEmpty && lowerLangs.any(_enLangCodes.contains) && lowerLangs.length == 1) {
      return info(PersianSupport.englishOnly);
    }

    return info(PersianSupport.unknown);
  }

  static bool _whisperMultilingualName(String baseName) {
    final t = baseName.toLowerCase();
    if (_isEnglishOnlyWhisper(t)) return false;
    if (t.contains('tinyasr') || t.endsWith('.tzf') || t.endsWith('.tzf.gz')) return false;
    return _whisperName.hasMatch(t);
  }

  static bool _isEnglishOnlyWhisper(String lower) {
    // whisper checkpoints with `.en` (ggml-base.en.bin, whisper-small.en, base.en-q5_1)
    if (RegExp(r'(tiny|base|small|medium|large)[-_.]en([-_.]|$)', caseSensitive: false).hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'\.en([-_.]|$)', caseSensitive: false).hasMatch(lower)) return true;
    return false;
  }

  /// Detection for a Hugging Face search result.
  static PersianSupportInfo forSummary({
    required String id,
    List<String> tags = const [],
    List<String> languages = const [],
  }) {
    final parts = id.split('/');
    final repoName = parts.isEmpty ? id : parts.last;
    final level = _fromParts(
      nameText: repoName,
      repoText: id,
      tags: tags,
      languages: languages,
    );
    return level;
  }

  /// Detection from a repo id / file name (curated packs, bundles, installed
  /// models). The file name is evaluated on its own (basename) so repo-wide
  /// tokens such as `TinyASR-GGUF` never turn an `en-ru-uk` file into Persian.
  static PersianSupportInfo forName(String name, {String? repoId}) {
    final base = name.split('/').last;
    return _fromParts(
      nameText: base,
      repoText: repoId ?? (name.contains('/') ? name : ''),
      tags: const [],
      languages: const [],
    );
  }

  static PersianSupportInfo info(PersianSupport level) {
    switch (level) {
      case PersianSupport.fineTune:
        return const PersianSupportInfo(
          PersianSupport.fineTune,
          'فارسی',
          'مدل فاین‌تیون / پک فارسی — برای دیکتهٔ فارسی بهینه شده است.',
        );
      case PersianSupport.multilingual:
        return const PersianSupportInfo(
          PersianSupport.multilingual,
          'فارسی',
          'چندزبانه (شامل فارسی) — فارسی و انگلیسی را پشتیبانی می‌کند.',
        );
      case PersianSupport.englishOnly:
        return const PersianSupportInfo(
          PersianSupport.englishOnly,
          'فقط انگلیسی',
          'فقط انگلیسی — برای متن فارسی مناسب نیست.',
        );
      case PersianSupport.nonPersian:
        return const PersianSupportInfo(
          PersianSupport.nonPersian,
          'بدون فارسی',
          'زبان‌های این مدل شامل فارسی نیست.',
        );
      case PersianSupport.unknown:
        return const PersianSupportInfo(
          PersianSupport.unknown,
          '',
          'پشتیبانی از فارسی در اطلاعات مدل مشخص نیست.',
        );
    }
  }
}
