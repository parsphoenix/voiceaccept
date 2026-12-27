import 'dart:math' as math;
import 'dart:typed_data';

/// Adaptive pre-ASR gain for quiet / weak voices (v1.5.0 «تقویت صدای ضعیف»).
///
/// Pure Dart and deterministic so it is unit-testable:
///
///  - **noise gate**: frames whose RMS is below [noiseGateRms] (pure silence,
///    very low background hiss) are returned untouched, so background noise is
///    never amplified into hallucinations;
///  - **gain**: quiet-but-real speech is lifted toward [targetRms] (about
///    0.10 ≈ −20 dBFS) with a cap of [maxGainDb] (15 dB by default);
///  - **soft limiter**: samples above a knee are compressed smoothly toward
///    [ceilingRms] (0.95) so loud spikes never clip.
///
/// Loud speech (gain ≈ 1) passes through unchanged.
class AdaptiveGain {
  AdaptiveGain._();

  static const double defaultTargetRms = 0.10;
  static const double defaultMaxGainDb = 15.0;
  static const double defaultNoiseGateRms = 0.0018;
  static const double defaultCeiling = 0.95;

  /// RMS of [samples] (0 for empty input).
  static double rms(Float32List samples) {
    if (samples.isEmpty) return 0;
    var sum = 0.0;
    for (var i = 0; i < samples.length; i++) {
      sum += samples[i] * samples[i];
    }
    return math.sqrt(sum / samples.length);
  }

  /// Peak absolute sample value (0 for empty input).
  static double peak(Float32List samples) {
    var p = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final a = samples[i].abs();
      if (a > p) p = a.toDouble();
    }
    return p;
  }

  /// Gain factor for a frame with the given [rmsValue].
  ///
  /// Returns 1.0 below the noise gate (or for already-loud speech) and at most
  /// `10^(maxGainDb/20)` for quiet speech.
  static double gainFor(
    double rmsValue, {
    double targetRms = defaultTargetRms,
    double maxGainDb = defaultMaxGainDb,
    double noiseGateRms = defaultNoiseGateRms,
  }) {
    if (rmsValue < noiseGateRms || rmsValue <= 1e-7) return 1.0;
    final wanted = targetRms / rmsValue;
    final maxGain = math.pow(10, maxGainDb / 20).toDouble();
    if (wanted <= 1.0) return 1.0;
    return wanted > maxGain ? maxGain : wanted;
  }

  static double _tanh(double x) {
    if (x > 20) return 1.0;
    if (x < -20) return -1.0;
    final e = math.exp(2 * x);
    return (e - 1) / (e + 1);
  }

  /// Smooth soft limiter: linear below the knee (72 % of [ceiling]), then a
  /// tanh shoulder that never exceeds [ceiling].
  static double softLimit(double x, double ceiling) {
    final knee = ceiling * 0.72;
    final a = x.abs();
    if (a <= knee) return x;
    final span = ceiling - knee;
    final limited = knee + span * _tanh((a - knee) / span);
    return x < 0 ? -limited : limited;
  }

  /// Returns a boosted copy of [samples]; the input is never modified.
  ///
  /// Below the noise gate the samples are returned as a plain copy (pure
  /// silence / hiss stays near zero). Loud audio (gain ≤ 1.01) is copied
  /// unchanged. Boosted audio is soft-limited below [ceiling].
  static Float32List process(
    Float32List samples, {
    double targetRms = defaultTargetRms,
    double maxGainDb = defaultMaxGainDb,
    double noiseGateRms = defaultNoiseGateRms,
    double ceiling = defaultCeiling,
  }) {
    if (samples.isEmpty) return Float32List(0);
    final level = rms(samples);
    final gain = gainFor(level, targetRms: targetRms, maxGainDb: maxGainDb, noiseGateRms: noiseGateRms);
    if (gain <= 1.01) return Float32List.fromList(samples);
    final out = Float32List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      out[i] = softLimit(samples[i] * gain, ceiling);
    }
    // Safety: guarantee the output never exceeds the ceiling.
    final outPeak = peak(out);
    if (outPeak > ceiling) {
      final scale = ceiling / outPeak;
      for (var i = 0; i < out.length; i++) {
        out[i] *= scale;
      }
    }
    return out;
  }

  /// Frame level used by the energy VAD: boosts quiet speech frames above the
  /// gate toward [targetRms] so a soft voice still crosses the speech
  /// threshold, while frames below the gate (hiss / silence) stay as-is.
  static Float32List normalizeFrame(
    Float32List frame, {
    double targetRms = defaultTargetRms,
    double maxGainDb = defaultMaxGainDb,
    double noiseGateRms = 0.004,
    double ceiling = defaultCeiling,
  }) {
    if (frame.isEmpty) return frame;
    final level = rms(frame);
    final gain = gainFor(level, targetRms: targetRms, maxGainDb: maxGainDb, noiseGateRms: noiseGateRms);
    if (gain <= 1.01) return frame;
    final out = Float32List(frame.length);
    for (var i = 0; i < frame.length; i++) {
      out[i] = softLimit(frame[i] * gain, ceiling);
    }
    return out;
  }
}
