/// Removes hesitation / filler words from Persian and English transcripts.
class FillerRemoval {
  FillerRemoval._();

  static final RegExp _filler = RegExp(
    r'^(امم+|اِم+|اا+|آآ+|آ+|آه+|اِه+|اه+|um+|umm+|uh+|uhh+|hmm+|hm+|erm+|er+|ah+|eh+)$',
    caseSensitive: false,
    unicode: true,
  );

  static bool isFiller(String token) {
    final cleaned = token
        .replaceAll(RegExp(r'^[\s.,!?;:،؛؟«»"()]+'), '')
        .replaceAll(RegExp(r'[\s.,!?;:،؛؟«»"()]+$'), '');
    if (cleaned.isEmpty) return false;
    return _filler.hasMatch(cleaned);
  }

  /// Removes filler tokens while preserving surrounding punctuation and
  /// newlines.
  static String apply(String input) {
    if (input.trim().isEmpty) return input;
    final lines = input.split('\n');
    final outLines = <String>[];
    for (final line in lines) {
      final tokens = line.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      final kept = <String>[];
      for (final t in tokens) {
        if (isFiller(t)) {
          // keep punctuation attached to the filler (e.g. «اممم،» → «،»)
          final punct = RegExp(r'[.,!?;:،؛؟]+$').firstMatch(t)?.group(0);
          if (punct != null && kept.isNotEmpty && !RegExp(r'[.,!?;:،؛؟]$').hasMatch(kept.last)) {
            kept[kept.length - 1] = kept.last + punct;
          }
          continue;
        }
        kept.add(t);
      }
      outLines.add(kept.join(' '));
    }
    var out = outLines.join('\n');
    out = out.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
    out = out.replaceAll(RegExp(r'[ \t]+([.,!?;:،؛؟])'), r'$1');
    return out.trim();
  }
}
