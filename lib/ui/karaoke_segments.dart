import '../storage/models.dart';

/// One tappable karaoke unit (a timed sentence/segment of a transcript).
class KaraokeSegment {
  final int startMs;
  final int endMs;
  final String text;

  /// True when the timing is NOT real ASR timestamps but a proportional
  /// estimate over the audio duration (labeled honestly as «تقریبی» in UI).
  final bool approximate;

  const KaraokeSegment({
    required this.startMs,
    required this.endMs,
    required this.text,
    this.approximate = false,
  });

  int get durationMs => endMs - startMs;
}

/// v1.7.0 karaoke model: ordered timed segments + pure seek/active-segment
/// lookup used by the History detail view (tap any sentence to seek, live
/// highlight while playing).
class KaraokeIndex {
  final List<KaraokeSegment> segments;
  final bool approximate;

  const KaraokeIndex(this.segments, {this.approximate = false});

  bool get isEmpty => segments.isEmpty;
  int get length => segments.length;

  /// Builds the karaoke index for a history record:
  ///  - real ASR timestamps ([TranscriptionRecord.timedSegments]) when present;
  ///  - otherwise a proportional fallback split by sentence over
  ///    [TranscriptionRecord.durationMs] marked [approximate] = true;
  ///  - otherwise empty (no karaoke — plain text is shown).
  static KaraokeIndex fromRecord(TranscriptionRecord record) {
    final timed = record.timedSegments
        .where((s) => s.text.trim().isNotEmpty && s.endMs >= s.startMs && s.startMs >= 0)
        .toList()
      ..sort((a, b) => a.startMs.compareTo(b.startMs));
    if (timed.isNotEmpty) {
      final out = <KaraokeSegment>[];
      for (var i = 0; i < timed.length; i++) {
        final s = timed[i];
        var start = s.startMs;
        var end = s.endMs;
        if (end <= start) {
          // Zero-length timestamp: borrow the next start or give it 1 ms so
          // it can still be tapped and found by the lookup.
          final nextStart = i + 1 < timed.length ? timed[i + 1].startMs : null;
          if (nextStart != null && nextStart > start) {
            end = nextStart;
          } else {
            end = start + 1;
          }
        }
        // Keep segments strictly ordered and non-overlapping.
        if (out.isNotEmpty && start < out.last.endMs) {
          start = out.last.endMs;
          if (end <= start) continue;
        }
        out.add(KaraokeSegment(startMs: start, endMs: end, text: s.text.trim()));
      }
      if (out.isNotEmpty) return KaraokeIndex(out);
    }
    return KaraokeIndex(
      proportional(record.text, record.durationMs),
      approximate: true,
    );
  }

  /// Splits [text] into sentence-like units (keeps the terminator with its
  /// sentence). Never returns empty strings.
  static List<String> splitSentences(String text) {
    final t = text.trim();
    if (t.isEmpty) return const [];
    final parts = <String>[];
    final buffer = StringBuffer();
    for (var i = 0; i < t.length; i++) {
      final ch = t[i];
      buffer.write(ch);
      final isEnd = ch == '.' || ch == '!' || ch == '?' || ch == '؟' || ch == '…' || ch == '\n' || ch == '؛';
      if (isEnd) {
        // Consume repeated terminators (e.g. «...» or «؟!»).
        while (i + 1 < t.length && const ['.', '!', '?', '؟', '…'].contains(t[i + 1])) {
          i++;
          buffer.write(t[i]);
        }
        final s = buffer.toString().trim();
        if (s.isNotEmpty) parts.add(s);
        buffer.clear();
      }
    }
    final tail = buffer.toString().trim();
    if (tail.isNotEmpty) parts.add(tail);
    return parts;
  }

  /// Proportional fallback timing: each sentence gets a share of [durationMs]
  /// proportional to its (non-whitespace) character length.
  static List<KaraokeSegment> proportional(String text, int durationMs) {
    if (durationMs <= 0) return const [];
    final parts = splitSentences(text);
    if (parts.isEmpty) return const [];
    final weights = [
      for (final p in parts) (p.replaceAll(RegExp(r'\s+'), '').length).clamp(1, 1 << 20),
    ];
    final totalWeight = weights.fold<int>(0, (a, b) => a + b);
    final out = <KaraokeSegment>[];
    var acc = 0;
    var cursor = 0;
    for (var i = 0; i < parts.length; i++) {
      acc += weights[i];
      var end = i == parts.length - 1 ? durationMs : (durationMs * acc / totalWeight).round();
      if (end <= cursor) end = (cursor + 1).clamp(0, durationMs);
      if (end <= cursor) break;
      out.add(KaraokeSegment(
        startMs: cursor,
        endMs: end,
        text: parts[i],
        approximate: true,
      ));
      cursor = end;
    }
    return out;
  }

  /// Index of the segment containing [positionMs] under the strict rule
  /// `startMs <= pos < endMs`; the very end of the last segment is inclusive.
  /// Returns -1 for empty input, negative positions, positions before the
  /// first segment, or positions inside a gap between segments.
  int activeIndexAt(int positionMs) {
    if (segments.isEmpty || positionMs < 0) return -1;
    final i = _lastStartingAtOrBefore(positionMs);
    if (i < 0) return -1;
    final seg = segments[i];
    if (positionMs < seg.endMs) return i;
    if (i == segments.length - 1 && positionMs <= seg.endMs) return i;
    return -1;
  }

  /// Karaoke highlight index: the segment being spoken at [positionMs], i.e.
  /// [activeIndexAt] when inside a segment, or the last segment that already
  /// started during pauses/gaps so the highlight never flickers off.
  int highlightIndexAt(int positionMs) {
    if (segments.isEmpty || positionMs < 0) return -1;
    return _lastStartingAtOrBefore(positionMs);
  }

  /// Binary search: largest index whose startMs <= [positionMs], or -1.
  int _lastStartingAtOrBefore(int positionMs) {
    var lo = 0;
    var hi = segments.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (segments[mid].startMs <= positionMs) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}
