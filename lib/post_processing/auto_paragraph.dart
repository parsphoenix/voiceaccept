import '../storage/models.dart';

/// Automatic paragraphing for long transcripts (v1.6.0).
///
/// Inserts clean paragraph breaks (`\n\n`) so long recordings are readable
/// instead of one wall of text:
///  - when timed segments are available, a long pause (≥ [gapMs], default
///    1600 ms) starts a new paragraph, and at most [sentencesPerParagraph]
///    sentences stay in one paragraph;
///  - for plain text, sentences are grouped [sentencesPerParagraph] at a time
///    at real sentence boundaries (existing `\n\n` breaks are preserved).
class AutoParagraph {
  AutoParagraph._();

  static const int defaultGapMs = 1600;
  static const int defaultSentencesPerParagraph = 3;

  static final RegExp _sentenceEnd = RegExp(r'(?<=[.!?؟…])\s+|\n+');

  /// Splits [text] into sentences (punctuation stays with its sentence).
  static List<String> splitSentences(String text) {
    final out = <String>[];
    for (final para in text.split(RegExp(r'\n{2,}'))) {
      final trimmed = para.trim();
      if (trimmed.isEmpty) continue;
      for (final s in trimmed.split(_sentenceEnd)) {
        final t = s.trim();
        if (t.isNotEmpty) out.add(t);
      }
    }
    return out;
  }

  /// Paragraphs plain [text].
  static String apply(
    String text, {
    int sentencesPerParagraph = defaultSentencesPerParagraph,
    int gapMs = defaultGapMs,
  }) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    final per = sentencesPerParagraph < 1 ? 1 : sentencesPerParagraph;
    // Process every existing paragraph block separately.
    final blocks = trimmed.split(RegExp(r'\n{2,}'));
    final outBlocks = <String>[];
    for (final block in blocks) {
      final sentences = block
          .trim()
          .split(_sentenceEnd)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (sentences.isEmpty) continue;
      if (sentences.length <= per) {
        outBlocks.add(sentences.join(' '));
        continue;
      }
      for (var i = 0; i < sentences.length; i += per) {
        outBlocks.add(sentences.sublist(i, i + per > sentences.length ? sentences.length : i + per).join(' '));
      }
    }
    return outBlocks.join('\n\n');
  }

  /// Paragraphs timed segments using both pauses and sentence count.
  /// Returns the paragraphs as a list of strings (joined by `\n\n` with
  /// [applyToSegments]).
  static List<String> paragraphsFromSegments(
    List<StoredTimedSegment> segments, {
    int sentencesPerParagraph = defaultSentencesPerParagraph,
    int gapMs = defaultGapMs,
  }) {
    final clean = segments.where((s) => s.text.trim().isNotEmpty).toList();
    if (clean.isEmpty) return const [];
    final per = sentencesPerParagraph < 1 ? 1 : sentencesPerParagraph;
    final paragraphs = <String>[];
    final cur = <String>[];
    for (var i = 0; i < clean.length; i++) {
      final s = clean[i];
      if (cur.isNotEmpty) {
        final prev = clean[i - 1];
        final gap = s.startMs - prev.endMs;
        if (gap >= gapMs || cur.length >= per) {
          paragraphs.add(cur.join(' '));
          cur.clear();
        }
      }
      cur.add(s.text.trim());
    }
    if (cur.isNotEmpty) paragraphs.add(cur.join(' '));
    return paragraphs;
  }

  static String applyToSegments(
    List<StoredTimedSegment> segments, {
    int sentencesPerParagraph = defaultSentencesPerParagraph,
    int gapMs = defaultGapMs,
  }) =>
      paragraphsFromSegments(segments, sentencesPerParagraph: sentencesPerParagraph, gapMs: gapMs)
          .join('\n\n');
}
