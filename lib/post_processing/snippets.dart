/// Voice snippets / shortcuts: «ایمیل من» → user's email address.
class SnippetRule {
  final String trigger;
  final String expansion;
  final bool enabled;

  const SnippetRule({required this.trigger, required this.expansion, this.enabled = true});
}

class SnippetExpander {
  SnippetExpander._();

  static String _escape(String input) =>
      input.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\]'), (m) => '\\${m[0]}');

  static String expand(String input, Iterable<SnippetRule> snippets) {
    if (input.isEmpty) return input;
    final enabled = snippets
        .where((s) => s.enabled && s.trigger.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => b.trigger.length.compareTo(a.trigger.length));
    var out = input;
    for (final s in enabled) {
      final parts = s.trigger
          .trim()
          .split(RegExp(r'\s+'))
          .map(_escape)
          .join(r'[\s\u200C]+');
      final pattern = RegExp(
        '(?<![A-Za-z\\u0621-\\u06CC\\u200C])$parts(?![A-Za-z\\u0621-\\u06CC\\u200C])',
        unicode: true,
      );
      out = out.replaceAll(pattern, s.expansion);
    }
    return out;
  }
}
