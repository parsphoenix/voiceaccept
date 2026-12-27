import 'dart:math' as math;
import 'dart:typed_data';

import '../storage/models.dart';
import 'auto_paragraph.dart';

/// One speaker turn produced by [SpeakerDiarizer].
class DiarizedTurn {
  final int speaker; // 0 = نفر ۱, 1 = نفر ۲
  final int startMs;
  final int endMs;
  final String text;

  const DiarizedTurn({required this.speaker, required this.startMs, required this.endMs, required this.text});

  String get label => speaker == 0 ? 'نفر ۱' : 'نفر ۲';
}

/// Lightweight on-device speaker diarization (v1.6.0).
///
/// Honest heuristic — *not* a neural diarization model:
///  - uses the timed segments of a transcript plus the recorded audio;
///  - per segment it measures pitch (autocorrelation F0), loudness, zero
///    crossing rate and spectral brightness (first-difference energy ratio);
///  - 2-means clustering separates «نفر ۱» and «نفر ۲» only when the two
///    clusters are clearly apart; otherwise the whole note stays «نفر ۱»;
///  - short pauses (< [switchGapMs]) never change the speaker, and a one-
///    segment blip between two segments of the same speaker is smoothed away.
///
/// Works best with two voices that sound different and clear turn pauses. For
/// a real LLM-based refinement the app offers an optional cloud pass when a
/// cloud chat provider is configured.
class SpeakerDiarizer {
  SpeakerDiarizer._();

  static const int sampleRate = 16000;

  /// A speaker change is not accepted inside a very short gap (< 150 ms).
  static const int switchGapMs = 150;
  static const double minClusterSeparation = 1.15;

  /// Formats turns as «نفر ۱: …» / «نفر ۲: …» lines, merging consecutive turns
  /// of the same speaker.
  static String format(List<DiarizedTurn> turns) {
    final out = <String>[];
    int? curSpeaker;
    final buf = <String>[];
    void flush() {
      if (curSpeaker != null && buf.isNotEmpty) {
        final label = curSpeaker == 0 ? 'نفر ۱' : 'نفر ۲';
        out.add('$label: ${buf.join(' ').trim()}');
      }
      buf.clear();
    }

    for (final t in turns) {
      final text = t.text.trim();
      if (text.isEmpty) continue;
      if (curSpeaker != null && t.speaker != curSpeaker) {
        flush();
      }
      curSpeaker = t.speaker;
      buf.add(text);
    }
    flush();
    return out.join('\n');
  }

  /// Estimates F0 (Hz) with normalized autocorrelation; 0 when unclear.
  static double estimatePitch(Float32List samples) {
    final n = samples.length;
    if (n < 512) return 0;
    final start = n > 8000 ? (n - 8000) ~/ 2 : 0;
    final end = math.min(n, start + 8000);
    final len = end - start;
    final minLag = sampleRate ~/ 350; // 45 Hz
    final maxLag = sampleRate ~/ 70; // 70 Hz
    if (len <= maxLag + 8) return 0;
    final corrs = List<double>.filled(maxLag - minLag + 1, 0);
    var bestCorr = 0.0;
    for (var lag = minLag; lag <= maxLag && lag < len; lag++) {
      var num = 0.0;
      var den1 = 0.0;
      var den2 = 0.0;
      for (var i = 0; i < len - lag; i += 2) {
        final a = samples[start + i];
        final b = samples[start + i + lag];
        num += a * b;
        den1 += a * a;
        den2 += b * b;
      }
      final denom = math.sqrt(den1 * den2);
      if (denom <= 1e-9) continue;
      final corr = num / denom;
      corrs[lag - minLag] = corr;
      if (corr > bestCorr) bestCorr = corr;
    }
    if (bestCorr < 0.3) return 0;
    // A periodic signal correlates at every multiple of its period too: take
    // the SMALLEST lag that is almost as strong as the best (shortest period
    // = highest fundamental frequency, not a sub-harmonic octave below).
    final threshold = bestCorr * 0.9;
    for (var lag = minLag; lag <= maxLag; lag++) {
      final c = corrs[lag - minLag];
      if (c >= threshold) return sampleRate / lag;
    }
    return 0;
  }

  /// Feature vector for the audio range [startMs, endMs):
  /// [log2 pitch, loudness dB, zcr, difference-energy ratio].
  static List<double> segmentFeatures(Float32List audio, int startMs, int endMs) {
    final s = (startMs * sampleRate ~/ 1000).clamp(0, audio.length);
    final e = (endMs * sampleRate ~/ 1000).clamp(s, audio.length);
    if (e - s < sampleRate ~/ 10) return const [0, -60, 0, 0];
    final slice = Float32List.sublistView(audio, s, e);
    var sumSq = 0.0;
    var diffSq = 0.0;
    var zc = 0;
    for (var i = 0; i < slice.length; i++) {
      final v = slice[i];
      sumSq += v * v;
      if (i > 0) {
        final d = v - slice[i - 1];
        diffSq += d * d;
        if ((v >= 0) != (slice[i - 1] >= 0)) zc++;
      }
    }
    final rms = math.sqrt(sumSq / slice.length);
    final db = 20 * math.log(rms + 1e-6) / math.ln10;
    final zcr = zc / slice.length;
    final diffRatio = sumSq > 1e-12 ? diffSq / sumSq : 0.0;
    final pitch = estimatePitch(slice);
    final logPitch = pitch > 0 ? math.log(pitch) / math.ln2 : 0.0;
    return [logPitch, db, zcr * 10, diffRatio * 10];
  }

  static List<List<double>> _normalize(List<List<double>> features) {
    final dims = features.first.length;
    final mean = List<double>.filled(dims, 0);
    final std = List<double>.filled(dims, 0);
    for (final f in features) {
      for (var d = 0; d < dims; d++) {
        mean[d] += f[d];
      }
    }
    for (var d = 0; d < dims; d++) {
      mean[d] /= features.length;
    }
    for (final f in features) {
      for (var d = 0; d < dims; d++) {
        std[d] += math.pow(f[d] - mean[d], 2).toDouble();
      }
    }
    for (var d = 0; d < dims; d++) {
      std[d] = math.sqrt(std[d] / features.length);
      if (std[d] < 1e-6) std[d] = 1.0;
    }
    final out = <List<double>>[];
    for (final f in features) {
      out.add([for (var d = 0; d < dims; d++) (f[d] - mean[d]) / std[d]]);
    }
    return out;
  }

  static double _dist(List<double> a, List<double> b) {
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      final d = a[i] - b[i];
      s += d * d;
    }
    return math.sqrt(s);
  }

  /// Assigns each segment to speaker 0/1. Returns all zeros when the audio
  /// does not support two clearly different speakers.
  static List<int> assignSpeakers(
    List<StoredTimedSegment> segments,
    Float32List? audio, {
    int switchGapMs = switchGapMs,
  }) {
    final n = segments.length;
    if (n == 0) return const [];
    if (n == 1 || audio == null || audio.isEmpty) return List<int>.filled(n, 0);

    final feats = <List<double>>[
      for (final s in segments) segmentFeatures(audio, s.startMs, s.endMs),
    ];
    final norm = _normalize(feats);
    // Weight pitch (dimension 0) higher: it is the strongest voice cue.
    for (final f in norm) {
      f[0] *= 2.0;
    }

    // Deterministic 2-means init: lowest vs highest pitch.
    var iA = 0;
    var iB = 0;
    for (var i = 1; i < n; i++) {
      if (norm[i][0] < norm[iA][0]) iA = i;
      if (norm[i][0] > norm[iB][0]) iB = i;
    }
    if (iA == iB) {
      return List<int>.filled(n, 0);
    }
    var cA = List<double>.of(norm[iA]);
    var cB = List<double>.of(norm[iB]);
    final labels = List<int>.filled(n, 0);
    for (var iter = 0; iter < 10; iter++) {
      var changed = false;
      for (var i = 0; i < n; i++) {
        final l = _dist(norm[i], cA) <= _dist(norm[i], cB) ? 0 : 1;
        if (labels[i] != l) {
          labels[i] = l;
          changed = true;
        }
      }
      final sumA = List<double>.filled(norm.first.length, 0);
      final sumB = List<double>.filled(norm.first.length, 0);
      var cntA = 0;
      var cntB = 0;
      for (var i = 0; i < n; i++) {
        final target = labels[i] == 0 ? sumA : sumB;
        for (var d = 0; d < norm[i].length; d++) {
          target[d] += norm[i][d];
        }
        if (labels[i] == 0) {
          cntA++;
        } else {
          cntB++;
        }
      }
      if (cntA == 0 || cntB == 0) return List<int>.filled(n, 0);
      cA = [for (var d = 0; d < cA.length; d++) sumA[d] / cntA];
      cB = [for (var d = 0; d < cB.length; d++) sumB[d] / cntB];
      if (!changed) break;
    }

    final separation = _dist(cA, cB);
    final countB = labels.where((l) => l == 1).length;
    if (separation < minClusterSeparation) return List<int>.filled(n, 0);
    if (countB < math.max(1, (n * 0.15).floor()) || n - countB < math.max(1, (n * 0.15).floor())) {
      return List<int>.filled(n, 0);
    }

    // Temporal rules: no switch inside a short pause; smooth ABA blips.
    for (var i = 1; i < n; i++) {
      final gap = segments[i].startMs - segments[i - 1].endMs;
      if (gap < switchGapMs && labels[i] != labels[i - 1]) {
        labels[i] = labels[i - 1];
      }
    }
    for (var i = 1; i < n - 1; i++) {
      final dur = segments[i].endMs - segments[i].startMs;
      if (dur < 400 && labels[i] != labels[i - 1] && labels[i - 1] == labels[i + 1]) {
        labels[i] = labels[i - 1];
      }
    }
    return labels;
  }

  /// Full diarization of timed segments + audio; returns turns in text order.
  static List<DiarizedTurn> diarizeSegments(
    List<StoredTimedSegment> segments,
    Float32List? audio, {
    int switchGapMs = switchGapMs,
  }) {
    final clean = segments.where((s) => s.text.trim().isNotEmpty).toList();
    final labels = assignSpeakers(clean, audio, switchGapMs: switchGapMs);
    final turns = <DiarizedTurn>[];
    for (var i = 0; i < clean.length; i++) {
      final s = clean[i];
      final sp = i < labels.length ? labels[i] : 0;
      if (turns.isNotEmpty && turns.last.speaker == sp) {
        final last = turns.removeLast();
        turns.add(DiarizedTurn(
          speaker: sp,
          startMs: last.startMs,
          endMs: s.endMs,
          text: '${last.text} ${s.text.trim()}'.trim(),
        ));
      } else {
        turns.add(DiarizedTurn(speaker: sp, startMs: s.startMs, endMs: s.endMs, text: s.text.trim()));
      }
    }
    return turns;
  }

  /// Convenience: diarize plain text + optional timings/audio. Without timed
  /// segments the text is split by sentences and kept as «نفر ۱» (honest:
  /// offline diarization needs the timed segments of the recording).
  static String diarizeText(
    String text, {
    List<StoredTimedSegment> segments = const [],
    Float32List? audio,
  }) {
    if (segments.isNotEmpty) {
      final turns = diarizeSegments(segments, audio);
      if (turns.isNotEmpty) return format(turns);
    }
    final sentences = AutoParagraph.splitSentences(text);
    if (sentences.isEmpty) return '';
    return 'نفر ۱: ${sentences.join(' ')}';
  }

  /// Whether the result actually contains more than one speaker.
  static bool hasMultipleSpeakers(String diarized) => diarized.contains('نفر ۲:');
}
