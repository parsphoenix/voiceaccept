import 'persian_normalizer.dart';

/// A single custom dictionary rule (exact phrase or phonetic transliteration).
class DictionaryRule {
  final String spoken;
  final String replacement;
  final String kind; // 'phrase' | 'phonetic'
  final bool enabled;

  const DictionaryRule({
    required this.spoken,
    required this.replacement,
    this.kind = 'phonetic',
    this.enabled = true,
  });
}

/// Applies user dictionary + glossary phonetic mappings to transcript text.
class CustomDictionary {
  CustomDictionary._();

  static String _escapeRegExp(String input) {
    return input.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\]'), (m) => '\\${m[0]}');
  }

  /// Builds a boundary-aware pattern where whitespace in the spoken phrase can
  /// be any run of spaces (and ZWNJ counts as a boundary).
  static RegExp _patternFor(String spoken) {
    final normalized = PersianNormalizer.normalizeChars(spoken.trim());
    if (normalized.isEmpty) return RegExp(r'(?!x)x');
    final parts = normalized
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .map(_escapeRegExp)
        .join(r'[ \t\u200C]+');
    return RegExp(
      '(?<![A-Za-z\\u0621-\\u06CC\\u200C])$parts(?![A-Za-z\\u0621-\\u06CC\\u200C])',
      unicode: true,
    );
  }

  /// Applies enabled rules, longest spoken phrase first so multi-word rules win.
  static String apply(String text, Iterable<DictionaryRule> rules) {
    if (text.isEmpty) return text;
    final enabled = rules.where((r) => r.enabled && r.spoken.trim().isNotEmpty).toList()
      ..sort((a, b) => b.spoken.length.compareTo(a.spoken.length));
    var out = text;
    for (final rule in enabled) {
      final pattern = _patternFor(rule.spoken);
      out = out.replaceAll(pattern, rule.replacement);
    }
    return out;
  }

  /// Converts a phonetic map (from glossary packs) into rules.
  static List<DictionaryRule> fromMap(Map<String, String> map) {
    return map.entries
        .map((e) => DictionaryRule(spoken: e.key, replacement: e.value, kind: 'phonetic'))
        .toList();
  }
}
