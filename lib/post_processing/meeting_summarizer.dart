/// Offline, deterministic meeting summarizer (v1.4.0).
///
/// Extractive, Persian-aware sentence splitting and keyword scoring produces a
/// short summary and a heuristic action-item list without any model or network.
/// When a cloud chat model is configured, [SmartTextService] uses it first and
/// falls back to this local summarizer.
library;

class MeetingSummary {
  final List<String> keySentences;
  final List<String> actionItems;

  const MeetingSummary({required this.keySentences, required this.actionItems});

  bool get isEmpty => keySentences.isEmpty && actionItems.isEmpty;

  String toEditableText() {
    final sb = StringBuffer();
    sb.writeln('خلاصهٔ جلسه:');
    if (keySentences.isEmpty) {
      sb.writeln('• موردی برای خلاصه پیدا نشد.');
    } else {
      for (final s in keySentences) {
        sb.writeln('• $s');
      }
    }
    if (actionItems.isNotEmpty) {
      sb.writeln();
      sb.writeln('اقدامات:');
      for (final a in actionItems) {
        sb.writeln('☐ $a');
      }
    }
    return sb.toString().trimRight();
  }
}

class MeetingSummarizer {
  MeetingSummarizer._();

  static const Set<String> _stopwords = {
    // Persian function words
    'و', 'در', 'به', 'از', 'که', 'این', 'آن', 'را', 'با', 'برای', 'یک', 'می', 'شود', 'شده',
    'است', 'هست', 'بود', 'هم', 'تا', 'بر', 'اما', 'یا', 'اگر', 'چون', 'پس', 'نه', 'بله',
    'من', 'تو', 'او', 'ما', 'شما', 'آنها', 'آن‌ها', 'خود', 'هر', 'همه', 'خیلی', 'بیشتر',
    'میشه', 'میشود', 'کنیم', 'کرد', 'کند', 'کنند', 'داریم', 'دارد', 'دارند',
    // English function words
    'the', 'a', 'an', 'and', 'or', 'to', 'of', 'in', 'on', 'for', 'is', 'are', 'was',
    'were', 'be', 'been', 'this', 'that', 'it', 'we', 'you', 'they', 'i', 'at', 'as',
    'with', 'by', 'from', 'but', 'not', 'so', 'if', 'then',
  };

  static final RegExp _actionPattern = RegExp(
    r'(باید|لازمه|نیاز داریم|انجام بده|انجام شود|اقدام|مسئول|مهلت|تا فردا|تا هفته|پیگیری|'
    r'\bdeadline\b|\btodo\b|\baction item\b|\bfollow[- ]?up\b|\bmust\b|\bshould\b)',
    caseSensitive: false,
  );

  /// Splits text into sentences on Persian/Latin terminal punctuation and
  /// newlines, trims and drops empty pieces.
  static List<String> splitSentences(String text) {
    final normalized = text.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) return const [];
    final parts = normalized
        .split(RegExp(r'(?<=[.!?؟।؛;])\s+|\n+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.length == 1) {
      // Fallback for long unpunctuated Persian speech: split on 3+ spaces or
      // on «و» only if text is very long (kept simple and predictable).
      if (normalized.length > 260) {
        final chunks = normalized.split(RegExp(r'\s{3,}')).where((s) => s.trim().isNotEmpty);
        if (chunks.length > 1) {
          return chunks.map((s) => s.trim()).toList();
        }
      }
    }
    return parts;
  }

  static List<String> _words(String sentence) => sentence
      .toLowerCase()
      .replaceAll(RegExp(r'[.,!?;:،؛؟«»()\[\]\-–—]'), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.length > 1 || RegExp(r'[0-9۰-۹a-z]').hasMatch(w))
      .toList();

  static MeetingSummary summarize(String text, {int maxSentences = 4}) {
    final sentences = splitSentences(text);
    if (sentences.isEmpty) return const MeetingSummary(keySentences: [], actionItems: []);

    final freq = <String, int>{};
    final tokenized = <List<String>>[];
    for (final s in sentences) {
      final words = _words(s).where((w) => !_stopwords.contains(w)).toList();
      tokenized.add(words);
      for (final w in words) {
        freq[w] = (freq[w] ?? 0) + 1;
      }
    }

    final scores = <double>[];
    for (var i = 0; i < sentences.length; i++) {
      final words = tokenized[i];
      if (words.isEmpty) {
        scores.add(0);
        continue;
      }
      var score = words.fold<double>(0, (sum, w) => sum + (freq[w] ?? 0));
      score /= words.length;
      // Slight boost for early sentences (context/agenda tend to come first).
      if (i == 0) score *= 1.15;
      // Very short fragments are rarely useful key sentences.
      if (words.length < 3) score *= 0.4;
      scores.add(score);
    }

    final indices = List<int>.generate(sentences.length, (i) => i);
    indices.sort((a, b) => scores[b].compareTo(scores[a]));
    final limit = sentences.length <= maxSentences ? sentences.length : maxSentences;
    final picked = indices.take(limit).toList()..sort();
    final key = <String>[];
    for (final i in picked) {
      final s = sentences[i].trim();
      if (s.isNotEmpty && !key.contains(s)) key.add(s);
    }

    final actions = <String>[];
    for (final s in sentences) {
      if (_actionPattern.hasMatch(s) && !actions.contains(s)) actions.add(s.trim());
    }

    return MeetingSummary(keySentences: key, actionItems: actions);
  }
}
