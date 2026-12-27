/// Sliding-window + Local Agreement streaming coordinator.
///
/// The legacy [StreamingCoordinator] re-transcribes the growing utterance
/// buffer every `streamingStepMs` (sliding window capped at
/// `streamingWindowMs`). Each hypothesis is fed here: tokens that agree across
/// the last [agreementCount] hypotheses are locked as **confirmed** (solid
/// text), the rest is **provisional** (gray, still moving).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../post_processing/transcript_dedupe.dart';

class StreamingState {
  final String confirmed;
  final String provisional;
  final int hypothesisCount;

  const StreamingState({
    required this.confirmed,
    required this.provisional,
    required this.hypothesisCount,
  });

  String get fullText {
    if (confirmed.isEmpty) return provisional;
    if (provisional.isEmpty) return confirmed;
    return '$confirmed $provisional';
  }

  bool get isEmpty => confirmed.isEmpty && provisional.isEmpty;
}

class StreamingCoordinator {
  /// Number of consecutive agreeing hypotheses required before locking tokens.
  final int agreementCount;

  /// Never commit everything: keep at least this many trailing tokens of the
  /// newest hypothesis provisional (the speaker is still talking).
  final int keepProvisionalTokens;

  final List<List<String>> _recent = [];
  final List<String> _confirmedTokens = [];
  String _provisional = '';
  int _hypothesisCount = 0;

  StreamingCoordinator({this.agreementCount = 2, this.keepProvisionalTokens = 1})
      : assert(agreementCount >= 1);

  String get confirmed => _confirmedTokens.join(' ');
  String get provisional => _provisional;
  int get hypothesisCount => _hypothesisCount;
  List<String> get confirmedTokens => List.unmodifiable(_confirmedTokens);

  static List<String> tokenize(String text) {
    final t = text.trim();
    if (t.isEmpty) return <String>[];
    return t.split(RegExp(r'\s+'));
  }

  static final RegExp _edgePunct = RegExp(r'^[.,!?;:،؛؟«»\"()\[\]]+|[.,!?;:،؛؟«»\"()\[\]]+$');

  static String _normalizeToken(String token) => token.toLowerCase().replaceAll(_edgePunct, '');

  List<String> _stripConfirmedPrefix(List<String> tokens) {
    final c = _confirmedTokens;
    if (c.isEmpty) return List<String>.of(tokens);
    final limit = tokens.length < c.length ? tokens.length : c.length;
    for (var i = 0; i < limit; i++) {
      if (_normalizeToken(tokens[i]) != _normalizeToken(c[i])) {
        // Hypothesis does not start with the confirmed text: treat as relative.
        return List<String>.of(tokens);
      }
    }
    if (tokens.length <= c.length) {
      // Fully covered by the confirmed text.
      return <String>[];
    }
    return tokens.sublist(c.length);
  }

  int _commonPrefixLength(List<List<String>> lists) {
    if (lists.isEmpty) return 0;
    var n = 0;
    final first = lists.first;
    while (true) {
      if (lists.any((l) => l.length <= n)) break;
      final ref = _normalizeToken(first[n]);
      if (lists.every((l) => _normalizeToken(l[n]) == ref)) {
        n++;
      } else {
        break;
      }
    }
    return n;
  }

  StreamingState addHypothesis(String text) {
    _hypothesisCount++;
    final absolute = tokenize(text);
    final relative = _stripConfirmedPrefix(absolute);
    _recent.add(relative);
    while (_recent.length > agreementCount) {
      _recent.removeAt(0);
    }

    if (_recent.length == agreementCount && _recent.isNotEmpty) {
      final common = _commonPrefixLength(_recent);
      var commit = common;
      final newest = _recent.last;
      // Keep some trailing tokens provisional so we do not lock a half-spoken word.
      final maxCommit = newest.length - keepProvisionalTokens;
      if (commit > maxCommit) commit = maxCommit;
      if (commit > 0) {
        _confirmedTokens.addAll(newest.sublist(0, commit));
        for (final h in _recent) {
          final remove = commit < h.length ? commit : h.length;
          h.removeRange(0, remove);
        }
      }
    }

    _provisional = _recent.isEmpty ? '' : _recent.last.join(' ');
    return currentState();
  }

  /// Endpoint / stop: the final transcript replaces provisional text and all
  /// tokens are locked.
  StreamingState commitFinal(String finalText) {
    final tokens = tokenize(finalText);
    _confirmedTokens
      ..clear()
      ..addAll(tokens);
    _recent.clear();
    _provisional = '';
    return currentState();
  }

  StreamingState currentState() => StreamingState(
        confirmed: confirmed,
        provisional: _provisional,
        hypothesisCount: _hypothesisCount,
      );

  void reset() {
    _recent.clear();
    _confirmedTokens.clear();
    _provisional = '';
    _hypothesisCount = 0;
  }
}

// ---------------------------------------------------------------------------
// Incremental (tail-window) streaming
// ---------------------------------------------------------------------------

/// A slice of the current segment's audio handed to the engine.
class WindowSlice {
  final int startSample;
  final int endSample;
  final Float32List samples;

  const WindowSlice({required this.startSample, required this.endSample, required this.samples});
}

/// Incremental streaming coordinator for live dictation.
///
/// Instead of re-transcribing the whole growing utterance every tick, it only
/// sends the **new tail window** (~1.5–2.5 s with ~0.3–0.5 s overlap, capped at
/// [maxWindowSamples]) to whisper. Hypotheses are aligned back into stream
/// coordinates by trimming the repeated overlap words (word-level agreement),
/// then a Local Agreement rule locks words that repeat across
/// [agreementCount] consecutive hypotheses as **confirmed** while the newest
/// trailing words stay **provisional**.
class IncrementalStreamCoordinator {
  final int sampleRate;
  final int minNewSamples;
  final int overlapSamples;
  final int maxWindowSamples;
  final int agreementCount;
  final int keepProvisionalTokens;

  Float32List _buffer = Float32List(0);
  int _length = 0;
  int _lastWindowEnd = 0;

  /// Stream-aligned token lists of the latest hypotheses (each starts at the
  /// beginning of the current segment).
  final List<List<String>> _recent = [];
  final List<String> _confirmed = [];
  int _hypothesisCount = 0;

  IncrementalStreamCoordinator({
    this.sampleRate = 16000,
    this.minNewSamples = 5600, // 0.35 s
    this.overlapSamples = 6400, // 0.4 s
    this.maxWindowSamples = 40000, // 2.5 s
    this.agreementCount = 2,
    this.keepProvisionalTokens = 1,
  })  : assert(overlapSamples >= 0),
        assert(maxWindowSamples > overlapSamples),
        assert(agreementCount >= 1);

  int get segmentSamples => _length;
  int get segmentDurationMs => (_length * 1000 / sampleRate).round();
  int get lastWindowEnd => _lastWindowEnd;
  int get hypothesisCount => _hypothesisCount;
  List<String> get confirmedTokens => List.unmodifiable(_confirmed);
  String get confirmed => _confirmed.join(' ');
  String get provisional {
    if (_recent.isEmpty) return '';
    final newest = _recent.last;
    if (newest.length <= _confirmed.length) return '';
    return newest.sublist(_confirmed.length).join(' ');
  }

  /// Full text of the current segment (confirmed + provisional).
  String get segmentText {
    final p = provisional;
    if (_confirmed.isEmpty) return p;
    if (p.isEmpty) return confirmed;
    return '$confirmed $p';
  }

  bool get isEmpty => _confirmed.isEmpty && _recent.isEmpty;

  /// True when enough new audio arrived to run another tail inference.
  bool get shouldInfer => _length - _lastWindowEnd >= minNewSamples && _length >= sampleRate ~/ 2;

  void resetSegment() {
    _buffer = Float32List(0);
    _length = 0;
    _lastWindowEnd = 0;
    _recent.clear();
    _confirmed.clear();
    _hypothesisCount = 0;
  }

  void appendSamples(Float32List samples) {
    if (samples.isEmpty) return;
    if (_length + samples.length > _buffer.length) {
      var nextSize = _buffer.isEmpty ? 16000 : _buffer.length * 2;
      while (nextSize < _length + samples.length) {
        nextSize *= 2;
      }
      final next = Float32List(nextSize);
      next.setRange(0, _length, _buffer);
      _buffer = next;
    }
    _buffer.setRange(_length, _length + samples.length, samples);
    _length += samples.length;
  }

  /// All audio of the current segment (for the final/endpoint pass).
  Float32List get segmentAudio => Float32List.fromList(_buffer.sublist(0, _length));

  /// Builds the next tail window and advances the window cursor.
  ///
  /// Returns `null` when not enough new audio has arrived yet.
  WindowSlice? nextWindow({bool force = false}) {
    if (!force && !shouldInfer) return null;
    if (_length <= 0) return null;
    var start = math.max(0, _lastWindowEnd - overlapSamples);
    // If inference lagged behind, keep at most maxWindowSamples of audio.
    if (_length - start > maxWindowSamples) {
      start = _length - maxWindowSamples;
    }
    final slice = Float32List.fromList(_buffer.sublist(start, _length));
    _lastWindowEnd = _length;
    return WindowSlice(startSample: start, endSample: _length, samples: slice);
  }

  /// Completely discards pending audio (used after a final pass).
  void markFinalized() {
    _lastWindowEnd = _length;
  }

  static List<String> tokenize(String text) {
    final t = text.trim();
    if (t.isEmpty) return <String>[];
    return t.split(RegExp(r'\s+'));
  }

  static final RegExp _edgePunct = RegExp(r'^[.,!?;:،؛؟«»\"()\[\]]+|[.,!?;:،؛؟«»\"()\[\]]+$');

  static String normalizeToken(String token) =>
      token.toLowerCase().replaceAll(_edgePunct, '').replaceAll('\u200C', '');

  /// Largest k such that the last k tokens of [prev] equal the first k tokens
  /// of [next] (normalized). 0 when the windows do not share words.
  static int overlapWords(List<String> prev, List<String> next) =>
      TranscriptDedupe.overlapWords(prev, next);

  /// v1.6.0: overlap that also tolerates a small spelling difference on the
  /// boundary word (the tail window can cut a word in half and make the ASR
  /// write it slightly differently in the next hypothesis).
  static int overlapWordsFuzzy(List<String> prev, List<String> next) =>
      TranscriptDedupe.overlapWordsFuzzy(prev, next);

  /// Resets the whole session (called when a new recording starts, also
  /// back-to-back after a previous recording).
  void beginSession() => resetSegment();

  static int _commonPrefixNormalized(List<List<String>> lists) {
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

  static int commonPrefixLength(List<List<String>> lists) {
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

  /// Feeds a tail-window hypothesis into the coordinator.
  ///
  /// The repeated overlap words are trimmed by word agreement with the
  /// previous hypothesis; the hypothesis is then mapped into stream
  /// coordinates and the longest common prefix of the last
  /// [agreementCount] hypotheses is committed (minus [keepProvisionalTokens]
  /// trailing words).
  List<String> addHypothesis(String text) {
    _hypothesisCount++;
    final next = tokenize(text);
    if (next.isEmpty) {
      // Empty hypothesis on silence: keep prior state, but do not poison
      // alignment with an empty list.
      return _confirmed;
    }
    List<String> stream;
    if (_recent.isEmpty) {
      stream = List<String>.of(next);
      // Make sure the stream always starts with the already confirmed words,
      // without ever duplicating them when the hypothesis already includes
      // the confirmed prefix.
      if (_confirmed.isNotEmpty) {
        final c = _commonPrefixNormalized([
          _confirmed,
          stream.length >= _confirmed.length ? stream.sublist(0, _confirmed.length) : stream,
        ]);
        if (stream.length < _confirmed.length || c < _confirmed.length) {
          // Hypothesis is relative to the segment (does not repeat the
          // confirmed words): append it after the confirmed prefix.
          stream = <String>[..._confirmed, ...stream];
        }
      }
    } else {
      final prev = _recent.last;
      var k = overlapWords(prev, next);
      if (k == 0) k = overlapWordsFuzzy(prev, next);
      if (k > 0) {
        stream = <String>[
          ...prev.sublist(0, prev.length - k),
          ...next,
        ];
        // Never lose already confirmed words because of a mis-aligned start.
        if (_confirmed.isNotEmpty) {
          final c = _commonPrefixNormalized([
            _confirmed,
            stream.length >= _confirmed.length ? stream.sublist(0, _confirmed.length) : stream,
          ]);
          if (stream.length < _confirmed.length || c < _confirmed.length) {
            final keep = math.min(_confirmed.length, stream.length);
            stream = <String>[..._confirmed, ...stream.sublist(keep)];
          }
        }
      } else if (next.length >= 2 &&
          _commonPrefixNormalized([prev, next.length >= prev.length ? next.sublist(0, prev.length) : next]) >=
              math.min(prev.length, math.max(2, prev.length ~/ 2))) {
        // The engine re-decoded the segment from its beginning (its text
        // starts with most of the previous hypothesis): use it instead of
        // appending it, otherwise the whole sentence would repeat.
        stream = List<String>.of(next);
      } else {
        // No word-level overlap at all: the new window is a continuation after
        // the previous hypothesis. `prev` already starts at the segment start
        // (it contains the confirmed prefix), so appending to `prev` is enough
        // — prepending `_confirmed` here was the v1.5.0 duplicate-sentence bug.
        stream = <String>[...prev, ...next];
      }
    }

    _recent.add(stream);
    while (_recent.length > agreementCount) {
      _recent.removeAt(0);
    }

    if (_recent.length == agreementCount) {
      var commit = _commonPrefixNormalized(_recent);
      final newest = _recent.last;
      final maxCommit = newest.length - keepProvisionalTokens;
      if (commit > maxCommit) commit = maxCommit;
      if (commit < _confirmed.length) commit = _confirmed.length;
      if (commit > _confirmed.length) {
        _confirmed
          ..clear()
          ..addAll(newest.sublist(0, math.min(commit, newest.length)));
      }
    }
    return _confirmed;
  }

  /// Endpoint of a speech segment: locks [finalText] (the final pass over the
  /// whole segment) or the current segment text when [finalText] is empty,
  /// returns it, and resets the coordinator for the next segment.
  String endSegment([String finalText = '']) {
    final tokens = tokenize(finalText);
    final result = tokens.isNotEmpty
        ? TranscriptDedupe.collapse(tokens.join(' '))
        : TranscriptDedupe.collapse(segmentText.trim());
    resetSegment();
    return result;
  }

  /// Forces a window even below the min-new-audio threshold (used right
  /// before an endpoint so the last words get shown).
  WindowSlice? forceWindow() => nextWindow(force: true);
}

/// Energy-based silence trimming used before running whisper on live slices
/// and file chunks (cuts leading/trailing near-silence, keeps a small pad).
class SilenceTrimmer {
  SilenceTrimmer._();

  /// Returns the sub-range `[start, end)` of samples that contains speech.
  /// When the whole slice is silent, returns an empty range.
  static (int, int) speechRange(
    Float32List samples, {
    int sampleRate = 16000,
    double threshold = 0.012,
    int frameMs = 20,
    int padMs = 80,
    int minSpeechMs = 80,
  }) {
    final n = samples.length;
    if (n == 0) return (0, 0);
    final frame = math.max(1, sampleRate * frameMs ~/ 1000);
    final frames = (n + frame - 1) ~/ frame;
    var first = -1;
    var last = -1;
    var speechFrames = 0;
    for (var f = 0; f < frames; f++) {
      final s = f * frame;
      final e = math.min(n, s + frame);
      var sum = 0.0;
      for (var i = s; i < e; i++) {
        sum += samples[i] * samples[i];
      }
      final rms = math.sqrt(sum / (e - s));
      if (rms >= threshold) {
        if (first < 0) first = f;
        last = f;
        speechFrames++;
      }
    }
    final minSpeechFrames = math.max(1, minSpeechMs ~/ frameMs);
    if (first < 0 || speechFrames < minSpeechFrames) return (0, 0);
    final pad = sampleRate * padMs ~/ 1000;
    final start = math.max(0, first * frame - pad);
    final end = math.min(n, (last + 1) * frame + pad);
    return (start, end);
  }

  /// Returns the trimmed copy; empty when the slice is pure silence.
  static Float32List trim(
    Float32List samples, {
    int sampleRate = 16000,
    double threshold = 0.012,
  }) {
    final (s, e) = speechRange(samples, sampleRate: sampleRate, threshold: threshold);
    if (e <= s) return Float32List(0);
    return Float32List.fromList(samples.sublist(s, e));
  }
}
