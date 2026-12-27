/// Deterministic Persian text & BiDi normalizer.
///
/// Order matters: character normalization first, then ZWNJ fixes, then spacing.
class PersianNormalizer {
  PersianNormalizer._();

  static const String zwnj = '\u200C';

  // Persian/Arabic letter ranges used by the regexes.
  static const String _faStart = '\u0621';
  static const String _faEnd = '\u06CC';
  static const String _faRange = '$_faStart-$_faEnd';
  static const String _faAll = '\u0600-\u06FF';
  static const String _zwnjChar = '\u200C';

  /// Arabic Yeh/Kaf → Persian, Arabic Heh forms, tatweel & harakat removal.
  static String normalizeChars(String input) {
    if (input.isEmpty) return input;
    var out = input
        .replaceAll('\u064A', '\u06CC') // ي -> ی
        .replaceAll('\u0643', '\u06A9') // ك -> ک
        .replaceAll('\u06C0', '\u0647\u0654') // ۀ -> هٔ
        .replaceAll('\u0629', '\u0647') // ة -> ه
        .replaceAll('\u0623', '\u0627') // أ -> ا
        .replaceAll('\u0625', '\u0627') // إ -> ا
        .replaceAll('\u0640', '') // tatweel
        .replaceAll('\u200D', '') // ZWJ
        .replaceAll('\u200C\u200C', zwnj);
    // Remove Arabic diacritics (harakat) — whisper occasionally emits them.
    out = out.replaceAll(RegExp('[\u064B-\u0652\u0670]'), '');
    return out;
  }

  static final RegExp _miPrefix =
      RegExp('(^|[^A-Za-z$_faAll$_zwnjChar])(ن?می)[ \\t]+(?=[$_faRange])');

  static final RegExp _pluralSuffix = RegExp(
      '([$_faRange])[ \\t]+(ها(?:ی(?:مان|تان|شان|م|ت|ش)?|یی|مان|تان|شان)?)(?=\$|[^A-Za-z$_faAll])');

  static final RegExp _comparative =
      RegExp('([$_faRange])[ \\t]+(ترین|تر)(?=\$|[^A-Za-z$_faAll])');

  static final RegExp _verbalNoun = RegExp('([$_faRange])[ \\t]+(ها)(?=[$_faRange])');

  /// Smart ZWNJ (نیم‌فاصله) fixer:
  ///  - «می رود» → «می‌رود»
  ///  - «کتاب ها» → «کتاب‌ها»، «کتاب های من» → «کتاب‌های من»
  ///  - «بزرگ تر» → «بزرگ‌تر»
  static String fixZwnj(String input) {
    if (input.isEmpty) return input;
    var out = input;
    out = out.replaceAllMapped(_miPrefix, (m) => '${m[1]}${m[2]}$zwnj');
    out = out.replaceAllMapped(_pluralSuffix, (m) => '${m[1]}$zwnj${m[2]}');
    out = out.replaceAllMapped(_comparative, (m) => '${m[1]}$zwnj${m[2]}');
    // «به کار ها» style is rare; _verbalNoun is intentionally not applied broadly.
    assert(_verbalNoun.pattern.isNotEmpty);
    return out;
  }

  static final RegExp _faThenLatin = RegExp('([$_faAll$_zwnjChar])([A-Za-z])');
  static final RegExp _latinThenFa = RegExp('([A-Za-z])([$_faAll$_zwnjChar])');
  static final RegExp _spaceBeforePunct = RegExp('[ \\t]+([.,!?;:،؛؟»)\\]])');
  static final RegExp _spaceAfterOpen = RegExp('([(\\[«"])[ \\t]+');
  static final RegExp _multiSpace = RegExp('[ \\t]{2,}');

  /// Spacing around LTR (Latin/digit) tokens inside RTL Persian text and
  /// punctuation clean-up.
  static String fixSpacing(String input) {
    if (input.isEmpty) return input;
    var out = input.replaceAll('\u00A0', ' ');
    out = out.replaceAllMapped(_faThenLatin, (m) => '${m[1]} ${m[2]}');
    out = out.replaceAllMapped(_latinThenFa, (m) => '${m[1]} ${m[2]}');
    out = out.replaceAllMapped(_spaceBeforePunct, (m) => m[1]!);
    out = out.replaceAllMapped(_spaceAfterOpen, (m) => m[1]!);
    out = out.replaceAllMapped(_multiSpace, (_) => ' ');
    out = out.split('\n').map((l) => l.trim()).join('\n');
    out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return out.trim();
  }

  /// Complete deterministic normalization (chars → ZWNJ → spacing).
  static String fullNormalize(String input, {bool zwnjFixer = true, bool spacing = true}) {
    var out = normalizeChars(input);
    if (zwnjFixer) out = fixZwnj(out);
    if (spacing) out = fixSpacing(out);
    return out;
  }

  /// True when two strings differ only in Arabic/Persian character variants.
  static bool isSameAfterNormalization(String a, String b) =>
      normalizeChars(a).trim() == normalizeChars(b).trim();
}
