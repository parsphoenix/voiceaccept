/// v1.7.0 — optional offline restoration pass for unambiguous English
/// technical / brand / acronym loanwords that Whisper / TinyASR sometimes
/// writes in Persian script inside a Persian sentence
/// (e.g. «فلاتر» → «Flutter», «وای‌فای» → «Wi-Fi», «ای‌پی‌آی» → «API»).
///
/// Only standalone tokens from a fixed, curated table of *clearly Latin*
/// product / acronym names are touched. Natural Persian prose (پروژه، سرور،
/// لپ‌تاپ، اندروید، گوگل، تلگرام، …) is intentionally NOT in the table so it is
/// never mangled.
///
/// Matching is tolerant to ZWNJ / space / hyphen / "no separator" variants
/// («گیت‌هاب»، «گیت هاب»، «گیتهاب»، «گیت-هاب» all match) and to Arabic
/// ي/ك/ة forms. [apply] is idempotent: the Latin output never matches a
/// Persian pattern again.
class EnglishTermRestorer {
  EnglishTermRestorer._();

  /// (Persian written parts, Latin replacement). Multi-part words allow any
  /// ZWNJ / whitespace / hyphen / nothing between their parts.
  static const List<(List<String>, String)> entries = [
    (['جاوا', 'اسکریپت'], 'JavaScript'),
    (['تایپ', 'اسکریپت'], 'TypeScript'),
    (['اچ', 'تی', 'تی', 'پی', 'اس'], 'HTTPS'),
    (['چت', 'جی', 'پی', 'تی'], 'ChatGPT'),
    (['اچ', 'تی', 'ام', 'ال'], 'HTML'),
    (['اوپن', 'ای', 'آی'], 'OpenAI'),
    (['گیت', 'هاب'], 'GitHub'),
    (['وای', 'فای'], 'Wi-Fi'),
    (['اس', 'اس', 'دی'], 'SSD'),
    (['یو', 'اس', 'بی'], 'USB'),
    (['ای', 'پی', 'آی'], 'API'),
    (['یو', 'ای', 'ایکس'], 'UX'),
    (['یو', 'آی'], 'UI'),
    (['وی', 'پی', 'ان'], 'VPN'),
    (['پی', 'دی', 'اف'], 'PDF'),
    (['اچ', 'تی', 'تی', 'پی'], 'HTTP'),
    (['اس', 'کیو', 'ال'], 'SQL'),
    (['اس', 'کیوال'], 'SQL'),
    (['مای', 'اس', 'کیو', 'ال'], 'MySQL'),
    (['نود', 'جی', 'اس'], 'Node.js'),
    (['سی', 'اس', 'اس'], 'CSS'),
    (['پی', 'اچ', 'پی'], 'PHP'),
    (['وی', 'پی', 'اس'], 'VPS'),
    (['دی', 'ان', 'اس'], 'DNS'),
    (['جی', 'پی', 'تی'], 'GPT'),
    (['ری', 'اکت'], 'React'),
    (['فلاتر'], 'Flutter'),
    (['کوتلین'], 'Kotlin'),
    (['پایتون'], 'Python'),
    (['داکر'], 'Docker'),
    (['جیسون'], 'JSON'),
    (['فیگما'], 'Figma'),
    (['دیسکورد'], 'Discord'),
    (['اوبونتو'], 'Ubuntu'),
    (['جمینای'], 'Gemini'),
    (['ویسپر'], 'Whisper'),
    (['لینوکس'], 'Linux'),
  ];

  /// Letters that may not touch a match (Persian letters, ZWNJ, Latin, digits).
  static const String _tokenChars =
      'A-Za-z0-9\\u0621-\\u064A\\u0660-\\u0669\\u066E-\\u06D3\\u200C\\u200D';

  static String _tolerant(String part) {
    final out = StringBuffer();
    for (final rune in part.runes) {
      final ch = String.fromCharCode(rune);
      switch (ch) {
        case 'ی':
          out.write('[\u06CC\u064A\u0649]');
          break;
        case 'ک':
          out.write('[کك]');
          break;
        case 'ه':
          out.write('[هة]');
          break;
        default:
          out.write(RegExp.escape(ch));
      }
    }
    return out.toString();
  }

  static String _patternFor(List<String> parts) {
    const sep = r'[\s\u200C\u200D\-]*';
    final body = parts.map(_tolerant).join(sep);
    // A part written without a separator (e.g. «جاوااسکریپت») also matches
    // because [sep]* allows zero occurrences.
    return '(?<![$_tokenChars])$body(?![$_tokenChars])';
  }

  static final List<(RegExp, String)> _compiled = () {
    final list = entries.map((e) => (RegExp(_patternFor(e.$1)), e.$2)).toList();
    // Longer / more specific patterns first (HTTPS before HTTP, OpenAI before
    // API, MySQL before SQL).
    list.sort((a, b) => b.$1.pattern.length.compareTo(a.$1.pattern.length));
    return list;
  }();

  /// Restores unambiguous English tech/brand/acronym terms written in Persian
  /// script. Idempotent and safe for natural Persian prose.
  static String apply(String text) {
    if (text.isEmpty) return text;
    var out = text;
    for (final (pattern, latin) in _compiled) {
      if (pattern.hasMatch(out)) {
        out = out.replaceAll(pattern, latin);
      }
    }
    return out;
  }
}
