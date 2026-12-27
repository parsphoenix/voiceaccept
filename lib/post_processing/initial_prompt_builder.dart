import 'language_mode.dart';

/// Builds the Whisper `initial_prompt` that biases the decoder toward writing
/// English technical terms in Latin script inside Persian sentences.
class InitialPromptBuilder {
  InitialPromptBuilder._();

  static const String codeSwitchExample =
      'این رونویسی فارسی است که واژه‌های انگلیسی را به لاتین می‌نویسد. '
      'نمونه: «لطفاً API را روی Docker دیپلوی کن و با Flutter تست بگیر.» '
      'نمونه: «می‌خوام توی GitHub یه ریپازیتوری جدید بسازم و با Kubernetes مستقرش کنم.»';

  static const String persianOnly =
      'این یک رونویسی روان فارسی با نگارش درست و نیم‌فاصله است.';

  static const String englishOnly =
      'Transcribe the English speech accurately with proper punctuation and capitalization.';

  static const String autoHint =
      'Transcribe speech accurately. برای واژه‌های انگلیسی از حروف لاتین استفاده کن: API, Docker, Flutter.';

  /// v1.6.0: short bilingual sample for cloud STT prompts — steers a single
  /// English word inside a Persian sentence to Latin script without listing
  /// any user-specific vocabulary.
  static const String cloudMixedScriptPrompt =
      'این رونویسی فارسی است و واژه‌های انگلیسی را به حروف لاتین می‌نویسد. '
      'نمونه: «امروز با Flutter یک اپلیکیشن جدید ساختم و بعدش با Docker دیپلوی کردم.»';

  /// [glossaryTerms] = English terms from enabled packs + custom dictionary
  /// targets. [extra] = user's own note appended at the end.
  static String build({
    required LanguageMode mode,
    List<String> glossaryTerms = const [],
    List<String> customTerms = const [],
    String extra = '',
    int maxChars = 700,
  }) {
    final sb = StringBuffer();
    switch (mode) {
      case LanguageMode.auto:
        sb.write(autoHint);
        break;
      case LanguageMode.codeSwitch:
        sb.write(codeSwitchExample);
        break;
      case LanguageMode.persian:
        sb.write(persianOnly);
        break;
      case LanguageMode.english:
        sb.write(englishOnly);
        break;
    }

    final terms = <String>[];
    final seen = <String>{};
    for (final t in [...customTerms, ...glossaryTerms]) {
      final clean = t.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) terms.add(clean);
    }
    if (terms.isNotEmpty && mode != LanguageMode.english) {
      sb.write(' واژه‌ها: ');
      sb.write(terms.take(60).join(', '));
      sb.write('.');
    } else if (terms.isNotEmpty && mode == LanguageMode.english) {
      sb.write(' Terminology: ');
      sb.write(terms.take(60).join(', '));
      sb.write('.');
    }

    final extraText = extra.trim();
    if (extraText.isNotEmpty) {
      sb.write(' ');
      sb.write(extraText);
    }

    var out = sb.toString();
    if (out.length > maxChars) {
      out = out.substring(0, maxChars);
      // cut at last whitespace to avoid a broken word
      final lastSpace = out.lastIndexOf(' ');
      if (lastSpace > maxChars * 0.6) out = out.substring(0, lastSpace);
    }
    return out;
  }
}
