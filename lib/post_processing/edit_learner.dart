import 'persian_normalizer.dart';

/// A suggested dictionary rule learned from a user edit of a transcript.
class DictionarySuggestion {
  /// The word/phrase as the engine produced it (what to match).
  final String spoken;

  /// The corrected form the user typed.
  final String replacement;
  final String kind; // 'phonetic' | 'phrase'

  const DictionarySuggestion({
    required this.spoken,
    required this.replacement,
    this.kind = 'phonetic',
  });

  String get key => '${PersianNormalizer.normalizeChars(spoken)}→$replacement';

  @override
  String toString() => '«$spoken» ← $replacement';
}

/// Self-learning dictionary: compares the raw transcript with the user's edited
/// version and proposes small word/phrase corrections as dictionary rules.
class EditLearner {
  EditLearner._();

  static final RegExp _edgePunct = RegExp(r'^[.,!?;:،؛؟«»"()\[\]…]+|[.,!?;:،؛؟«»"()\[\]…]+$');

  static List<String> _words(String text) =>
      text.trim().isEmpty ? <String>[] : text.trim().split(RegExp(r'\s+'));

  static String _norm(String w) => PersianNormalizer.normalizeChars(w)
      .toLowerCase()
      .replaceAll('\u200C', '')
      .replaceAll(_edgePunct, '');

  /// Computes word-level edit hunks with a simple LCS alignment.
  static List<(List<String>, List<String>)> _hunks(List<String> a, List<String> b) {
    final n = a.length;
    final m = b.length;
    // DP table of LCS lengths.
    final dp = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        if (_norm(a[i]) == _norm(b[j])) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
        }
      }
    }
    final hunks = <(List<String>, List<String>)>[];
    var i = 0;
    var j = 0;
    List<String> removed = [];
    List<String> added = [];
    void flush() {
      if (removed.isNotEmpty || added.isNotEmpty) {
        hunks.add((List.of(removed), List.of(added)));
        removed = [];
        added = [];
      }
    }

    while (i < n && j < m) {
      if (_norm(a[i]) == _norm(b[j])) {
        flush();
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        removed.add(a[i]);
        i++;
      } else {
        added.add(b[j]);
        j++;
      }
    }
    while (i < n) {
      removed.add(a[i++]);
    }
    while (j < m) {
      added.add(b[j++]);
    }
    flush();
    return hunks;
  }

  /// Compares [before] (transcript as produced) with [after] (user's edited
  /// text) and returns up to [maxSuggestions] dictionary suggestions for
  /// substitutions of 1–3 words.
  static List<DictionarySuggestion> suggest(
    String before,
    String after, {
    int maxSuggestions = 5,
    int maxSpanWords = 3,
  }) {
    final a = _words(before);
    final b = _words(after);
    if (a.isEmpty || b.isEmpty) return const [];
    if (a.join(' ') == b.join(' ')) return const [];
    final hunks = _hunks(a, b);
    final out = <DictionarySuggestion>[];
    final seen = <String>{};
    for (final (removed, added) in hunks) {
      if (removed.isEmpty || added.isEmpty) continue; // pure insertion/deletion
      if (removed.length > maxSpanWords || added.length > maxSpanWords) continue;
      final spoken = removed.map((w) => w.replaceAll(_edgePunct, '')).join(' ').trim();
      final replacement = added.map((w) => w.replaceAll(_edgePunct, '')).join(' ').trim();
      if (spoken.isEmpty || replacement.isEmpty) continue;
      if (PersianNormalizer.normalizeChars(spoken) == PersianNormalizer.normalizeChars(replacement)) {
        continue; // only character-variant/punctuation change — handled by normalizer
      }
      final kind = removed.length == 1 && added.length == 1 ? 'phonetic' : 'phrase';
      final s = DictionarySuggestion(spoken: spoken, replacement: replacement, kind: kind);
      if (seen.add(s.key)) out.add(s);
      if (out.length >= maxSuggestions) break;
    }
    return out;
  }
}
