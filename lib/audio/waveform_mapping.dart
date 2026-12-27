import 'dart:math' as math;

/// v1.8.0 — pure RMS → waveform bar mapping shared by the Studio waveform and
/// the Focus view. The floating bubble / keyboard strip uses the identical
/// formula in Kotlin (`WaveformMath.kt`) so all three surfaces react to the
/// real microphone level and settle flat when the user is silent.
///
/// Previously the bars were driven by a synthetic timer-based travelling wave,
/// which kept moving even during silence. Now every bar height is derived from
/// the measured mic RMS (dBFS scale): silence ≈ flat, speech ≈ tall, and the
/// value never leaves the 0..1 range.
class WaveformMapping {
  WaveformMapping._();

  /// RMS (0..1 of full scale) at or below which the mic is treated as
  /// silence/room noise (≈ -58 dBFS).
  static const double floorRms = 0.0012;

  /// RMS at which a bar reaches full height (≈ -8 dBFS).
  static const double ceilingRms = 0.40;

  static const double floorDb = -58.4; // 20 * log10(floorRms)
  static const double ceilingDb = -7.96; // 20 * log10(ceilingRms)

  /// Maps a raw microphone RMS (0..1 full-scale) to a display level in 0..1
  /// using a logarithmic (dBFS) scale. Silence settles at 0, normal speech
  /// lands in the upper half, and nothing clips past 1.0.
  static double levelFromRms(double rms) {
    if (!rms.isFinite || rms <= floorRms) return 0.0;
    if (rms >= ceilingRms) return 1.0;
    final db = 20 * math.log(rms) / math.ln10;
    final t = (db - floorDb) / (ceilingDb - floorDb);
    return t.clamp(0.0, 1.0).toDouble();
  }

  /// Smooth envelope follower for a single bar: fast attack, slow release.
  static double follow(double previous, double target, {double attack = 0.65, double release = 0.22}) {
    final p = previous.isFinite ? previous.clamp(0.0, 1.0).toDouble() : 0.0;
    final t = target.isFinite ? target.clamp(0.0, 1.0).toDouble() : 0.0;
    return p + (t - p) * (t > p ? attack : release);
  }

  /// Resamples a history of real levels (0..1) into exactly [barCount] bar
  /// heights (0..1): bar 0 is the oldest packet, the last bar is the newest
  /// one. No synthetic oscillation is added — a silent mic produces flat bars.
  static List<double> bars(List<double> levels, int barCount) {
    if (barCount <= 0) return const [];
    final src = <double>[
      for (final v in levels)
        if (v.isFinite) v.clamp(0.0, 1.0).toDouble() else 0.0,
    ];
    if (src.isEmpty) return List<double>.filled(barCount, 0.0);
    final out = List<double>.filled(barCount, 0.0);
    for (var i = 0; i < barCount; i++) {
      if (barCount == 1) {
        out[0] = src.last;
        continue;
      }
      final pos = i * (src.length - 1) / (barCount - 1);
      final lo = pos.floor();
      final hi = pos.ceil();
      final frac = pos - lo;
      out[i] = src[lo] * (1 - frac) + src[hi] * frac;
    }
    return out;
  }

  /// Converts raw RMS packets to display levels.
  static List<double> levelsFromRms(Iterable<double> rmsValues) =>
      [for (final r in rmsValues) levelFromRms(r)];

  /// Fraction of the strip height a bar should occupy for [level] (0..1):
  /// silence stays a calm thin line (~6 %), full level fills the strip.
  static double barHeightFraction(double level) {
    final v = level.isFinite ? level.clamp(0.0, 1.0).toDouble() : 0.0;
    return 0.06 + 0.94 * v;
  }
}
