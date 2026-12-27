import 'dart:math' as math;

/// Pure-Dart transcript de-duplication helpers (v1.6.0).
///
/// Fixes the "repeating sentences" bug at two levels:
///  - [join] joins a committed prefix with a new segment without re-adding
///    words that already sit at the end of the prefix (word-level suffix/prefix
///    overlap, exact or fuzzy);
///  - [collapse] removes immediately repeated word sequences / sentences that
///    an ASR engine can emit twice (e.g. when a streaming window overlaps the
///    previous one, or a chunk boundary lands mid-word).
class TranscriptDedupe {
  TranscriptDedupe._();

  static final RegExp _edgePunct = RegExp(r'^[.,!?;:،؛؟«»\"()\[\]]+|[.,!?;:،؛؟«»\"()\[\]]+$');

  static String normalizeToken(String token) =>
      token.toLowerCase().replaceAll(_edgePunct, '').replaceAll('\u200C', '');

  static List<String> tokenize(String text) {
    final t = text.trim();
    if (t.isEmpty) return <String>[];
    return t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// True when two tokens are the same word, or one is a small ASR
  /// spelling/segmentation variation of the other.
  static bool tokensSimilar(String a, String b) {
    final na = normalizeToken(a);
    final nb = normalizeToken(b);
    if (na == nb) return true;
    if (na.isEmpty || nb.isEmpty) return false;
    if (na.length < 3 || nb.length < 3) return false;
    // Persian scripts differ by one character for many boundary mistakes
    // (e.g. «روز» vs «وروز»): tolerate a tiny edit distance on longer words.
    final d = _levenshtein(na, nb);
    final maxLen = math.max(na.length, nb.length);
    if (d == 0) return true;
    if (d == 1 && maxLen >= 4) return true;
    if (d == 2 && maxLen >= 8) return true;
    return false;
  }

  /// Largest k such that the last k tokens of [prev] equal the first k tokens
  /// of [next] (normalized exact match). Returns 0 when no exact overlap.
  static int overlapWords(List<String> prev, List<String> next) {
    final maxK = math.min(prev.length, next.length);
    for (var k = maxK; k >= 1; k--) {
      var ok = true;
      for (var i = 0; i < k; i++) {
        if (normalizeToken(prev[prev.length - k + i]) != normalizeToken(next[i])) {
          ok = false;
          break;
        }
      }
      if (ok) return k;
    }
    return 0;
  }

  /// Like [overlapWords], but tolerates small spelling differences on the
  /// boundary words (never more than one fuzzy token in a 1-word overlap).
  static int overlapWordsFuzzy(List<String> prev, List<String> next) {
    final maxK = math.min(prev.length, next.length);
    for (var k = maxK; k >= 1; k--) {
      var ok = true;
      var fuzzy = 0;
      for (var i = 0; i < k; i++) {
        final a = prev[prev.length - k + i];
        final b = next[i];
        if (normalizeToken(a) == normalizeToken(b)) continue;
        if (tokensSimilar(a, b)) {
          fuzzy++;
          continue;
        }
        ok = false;
        break;
      }
      if (!ok) continue;
      // A single fuzzy word is accepted only when it is reasonably long, so
      // short Persian words («که», «با», «را») never glue onto random audio.
      if (k == 1 && fuzzy == 1) {
        final a = normalizeToken(prev.last);
        final b = normalizeToken(next.first);
        if (math.max(a.length, b.length) < 5) continue;
      }
      return k;
    }
    return 0;
  }

  /// Collapses immediately repeated word sequences and duplicate sentences in
  /// [text]. Legitimate repetition separated by other words is untouched.
  static String collapse(String text) {
    var out = text.trim();
    if (out.isEmpty) return out;

    // 1) Sentence-level: drop a sentence that exactly repeats the one before.
    final sentences = out.split(RegExp(r'(?<=[.!?؟…])\s+|\n+'));
    if (sentences.length > 1) {
      final kept = <String>[];
      String? lastNorm;
      for (final s in sentences) {
        final t = s.trim();
        if (t.isEmpty) continue;
        final norm = t.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
        if (lastNorm != null && norm == lastNorm) continue;
        kept.add(t);
        lastNorm = norm;
      }
      out = kept.join(' ');
    }

    // 2) Word n-gram level: "الف ب ج الف ب ج" → "الف ب ج" (n >= 2).
    var tokens = tokenize(out);
    if (tokens.length < 4) return out.trim();
    var changed = true;
    var guard = 0;
    while (changed && guard < 8) {
      changed = false;
      guard++;
      final n = tokens.length;
      for (var len = math.min(12, n ~/ 2); len >= 2 && !changed; len--) {
        for (var i = 0; i + 2 * len <= n; i++) {
          var same = true;
          for (var j = 0; j < len; j++) {
            if (normalizeToken(tokens[i + j]) != normalizeToken(tokens[i + len + j])) {
              same = false;
              break;
            }
          }
          if (same) {
            tokens = [
              ...tokens.sublist(0, i + len),
              ...tokens.sublist(i + 2 * len),
            ];
            changed = true;
            break;
          }
        }
      }
    }
    return tokens.join(' ').trim();
  }

  /// Joins [prefix] and [segment] without duplicating words at the seam.
  ///
  /// - If [segment] starts with the tail of [prefix] (exact or fuzzy overlap
  ///   of ≥2 words, or ≥1 long word), the repeated leading words are removed.
  /// - If [segment] is already fully present as the tail of [prefix] (or the
  ///   prefix is fully repeated at the head of [segment]), only the new part
  ///   is kept.
  static String join(String prefix, String segment) {
    final a = prefix.trim();
    final b = segment.trim();
    if (a.isEmpty) return collapse(b);
    if (b.isEmpty) return a;
    final ta = tokenize(a);
    final tb = tokenize(b);

    // Prefix fully repeated at the start of segment (e.g. whole-segment
    // re-decode returned with the already committed text in front).
    if (ta.length >= 2 && tb.length >= ta.length) {
      final cp = _commonPrefix([ta, tb.sublist(0, ta.length)]);
      if (cp >= ta.length) {
        return tb.sublist(ta.length).isEmpty ? a : '$a ${tb.sublist(ta.length).join(' ')}';
      }
    }
    // Segment already sits at the end of prefix.
    if (tb.length <= ta.length) {
      var contained = true;
      for (var i = 0; i < tb.length; i++) {
        if (normalizeToken(ta[ta.length - tb.length + i]) != normalizeToken(tb[i])) {
          contained = false;
          break;
        }
      }
      if (contained) return a;
    }

    final tailA = ta.length > 10 ? ta.sublist(ta.length - 10) : ta;
    final headB = tb.length > 10 ? tb.sublist(0, 10) : tb;
    var k = overlapWords(tailA, headB);
    if (k == 0) k = overlapWordsFuzzy(tailA, headB);
    if (k > 0) {
      if (k >= tb.length) return a;
      return '$a ${tb.sublist(k).join(' ')}';
    }
    return '$a $b';
  }

  static int _commonPrefix(List<List<String>> lists) {
    if (lists.isEmpty) return 0;
    var n = 0;
    final first = lists.first;
    while (true) {
      if (lists.any((l) => l.length <= n)) break;
      final ref = normalizeToken(first[n]);
      if (lists.every((l) => normalizeToken(l[n]) == ref)) {
        n++;
      } else {
        break;
      }
    }
    return n;
  }
}
