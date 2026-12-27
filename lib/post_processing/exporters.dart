/// Exporters for transcripts: plain text (.txt), Markdown (.md) and SRT (.srt).
library;

class TranscriptSegment {
  final int startMs;
  final int endMs;
  final String text;

  const TranscriptSegment({required this.startMs, required this.endMs, required this.text});
}

class Exporters {
  Exporters._();

  /// `00:00:01,230` — SRT timestamp format.
  static String srtTimestamp(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final hours = clamped ~/ 3600000;
    final minutes = (clamped % 3600000) ~/ 60000;
    final seconds = (clamped % 60000) ~/ 1000;
    final millis = clamped % 1000;
    String two(int n) => n.toString().padLeft(2, '0');
    String three(int n) => n.toString().padLeft(3, '0');
    return '${two(hours)}:${two(minutes)}:${two(seconds)},${three(millis)}';
  }

  static String toSrt(List<TranscriptSegment> segments) {
    final sb = StringBuffer();
    var index = 1;
    for (final seg in segments) {
      final text = seg.text.trim();
      if (text.isEmpty) continue;
      final end = seg.endMs > seg.startMs ? seg.endMs : seg.startMs + 500;
      sb.writeln(index++);
      sb.writeln('${srtTimestamp(seg.startMs)} --> ${srtTimestamp(end)}');
      sb.writeln(text);
      sb.writeln();
    }
    return sb.toString().trimRight();
  }

  static String toTxt(String text) => text.trim();

  static String toMarkdown(
    String text, {
    String? title,
    String? modelName,
    String? language,
    DateTime? date,
  }) {
    final now = date ?? DateTime.now();
    final sb = StringBuffer();
    sb.writeln('# ${title ?? 'رونویسی VoiceAccept'}');
    sb.writeln();
    final meta = <String>[];
    if (modelName != null && modelName.isNotEmpty) meta.add('مدل: `$modelName`');
    if (language != null && language.isNotEmpty) meta.add('زبان: `$language`');
    meta.add('تاریخ: ${now.toIso8601String().substring(0, 16).replaceAll('T', ' ')}');
    sb.writeln('_${meta.join(' · ')}_');
    sb.writeln();
    sb.writeln(text.trim());
    return sb.toString();
  }

  /// Building segments for whole-text transcription without model timestamps:
  /// split on sentence boundaries and space timestamps evenly across duration.
  static List<TranscriptSegment> approximateSegments(String text, int durationMs) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const [];
    final pieces = trimmed
        .split(RegExp(r'(?<=[.!?؟।])\s+|\n+'))
        .where((p) => p.trim().isNotEmpty)
        .toList();
    if (pieces.isEmpty) return const [];
    final totalChars = pieces.fold<int>(0, (sum, p) => sum + p.length);
    var cursor = 0;
    final out = <TranscriptSegment>[];
    for (final piece in pieces) {
      final share = totalChars == 0 ? 1 / pieces.length : piece.length / totalChars;
      final dur = (durationMs * share).round().clamp(200, durationMs == 0 ? 200 : durationMs);
      out.add(TranscriptSegment(
        startMs: cursor,
        endMs: cursor + dur,
        text: piece.trim(),
      ));
      cursor += dur;
    }
    return out;
  }
}
