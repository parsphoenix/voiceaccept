import 'dart:typed_data';

import 'inference_engine.dart';
import 'streaming_coordinator.dart';

typedef LiveTranscribeFn = Future<InferenceResult> Function(Float32List samples);

class LiveDecodeOutcome {
  final InferenceResult result;
  final String confirmed;
  final String provisional;
  final Float32List samplesSent;

  const LiveDecodeOutcome({
    required this.result,
    required this.confirmed,
    required this.provisional,
    required this.samplesSent,
  });
}

/// Runs one live streaming window against an inference function and feeds the
/// hypothesis into [coord].
///
/// v1.4.0 fix: the old controller returned early when
/// `vadEnabled && !vad.inSpeech && coord.isEmpty`, while `nextWindow()` had
/// already advanced its cursor. On quiet microphones where the energy VAD never
/// entered speech, streaming therefore emitted NO words until stop() ran the
/// final pass. This decoder never gates on `inSpeech`; silence is only skipped
/// via [SilenceTrimmer] on the window itself, so a quiet speech window still
/// reaches the engine and produces provisional text during recording.
class LiveStreamingDecoder {
  final IncrementalStreamCoordinator coord;
  bool _busy = false;

  LiveStreamingDecoder(this.coord);

  bool get isBusy => _busy;

  Future<LiveDecodeOutcome?> tick({
    required LiveTranscribeFn transcribe,
    bool vadEnabled = true,
    double trimThreshold = 0.006,
    bool force = false,
  }) async {
    if (_busy) return null;
    final slice = coord.nextWindow(force: force);
    if (slice == null) return null;
    var samples = slice.samples;
    if (vadEnabled) {
      final trimmed = SilenceTrimmer.trim(samples, threshold: trimThreshold);
      if (trimmed.isEmpty) {
        // Pure silence: cursor advanced, no hypothesis, no provisional text.
        return null;
      }
      samples = trimmed;
    }
    _busy = true;
    try {
      final res = await transcribe(samples);
      coord.addHypothesis(res.text);
      return LiveDecodeOutcome(
        result: res,
        confirmed: coord.confirmed,
        provisional: coord.provisional,
        samplesSent: samples,
      );
    } finally {
      _busy = false;
    }
  }
}
