/// Microphone sensitivity / pre-ASR gain model (v1.6.0).
///
/// The v1.5.0 «تقویت صدای ضعیف» was ON by default with a 35 % VAD threshold and
/// up to +15 dB gain, which made the microphone so sensitive that room noise
/// and distant chatter triggered speech. v1.6.0 replaces it with ONE explicit
/// slider (0.2 … 2.0, default 1.0 = «استاندارد»):
///
/// | مقدار | برچسب | سقف تقویت | ضریب آستانهٔ VAD |
/// |-------|-------|-----------|------------------|
/// | 0.2   | کم    | 0 dB      | ×1.2             |
/// | 1.0   | استاندارد | 6 dB  | ×1.0             |
/// | 1.6   | زیاد  | 11 dB     | ×0.7             |
/// | 2.0   | بسیار حساس | 15 dB | ×0.5             |
///
/// «استاندارد» در VAD هیچ تقویت فریم ندارد و آستانهٔ عادی را نگه می‌دارد تا
/// صدای محیط باعث شروع اشتباه ضبط نشود؛ تقویت ملایم حداکثر ۶ دسی‌بلی فقط پیش
/// از رونویسی روی صدای آرامِ بالاتر از نویزِ درِ گیت اعمال می‌شود.
class MicSensitivity {
  MicSensitivity._();

  static const double min = 0.2;
  static const double max = 2.0;
  static const double standard = 1.0;

  static double clamp(double value) {
    if (value.isNaN || value.isInfinite) return standard;
    return value.clamp(min, max).toDouble();
  }

  /// Maximum pre-ASR gain (dB) for a sensitivity value.
  static double maxGainDb(double sensitivity) {
    final s = clamp(sensitivity);
    if (s <= standard) {
      // 0.2 → 0 dB, 1.0 → 6 dB (gentle, standard mode).
      final t = ((s - min) / (standard - min)).clamp(0.0, 1.0);
      return 6.0 * t;
    }
    // 1.0 → 6 dB, 2.0 → 15 dB.
    final t = ((s - standard) / (max - standard)).clamp(0.0, 1.0);
    return 6.0 + 9.0 * t;
  }

  /// Multiplier applied to the base VAD threshold (smaller = more sensitive).
  static double vadThresholdScale(double sensitivity) {
    final s = clamp(sensitivity);
    if (s <= standard) {
      final t = ((standard - s) / (standard - min)).clamp(0.0, 1.0);
      return 1.0 + 0.2 * t; // 0.2 → 1.2, 1.0 → 1.0
    }
    final t = ((s - standard) / (max - standard)).clamp(0.0, 1.0);
    return 1.0 - 0.5 * t; // 1.0 → 1.0, 2.0 → 0.5
  }

  /// Multiplier applied to the adaptive noise floor inside the VAD.
  static double noiseFloorFactor(double sensitivity) {
    final s = clamp(sensitivity);
    if (s <= standard) {
      final t = ((standard - s) / (standard - min)).clamp(0.0, 1.0);
      return 3.0 + 0.6 * t; // 3.0 .. 3.6 (standard stays at the classic 3×)
    }
    final t = ((s - standard) / (max - standard)).clamp(0.0, 1.0);
    return 3.0 - 0.5 * t; // 2.5 at the maximum
  }

  /// True when the VAD should normalize frames before measuring energy. Only
  /// above standard: standard keeps raw frames so room hum never triggers.
  static bool normalizesVadFrames(double sensitivity) => clamp(sensitivity) > standard + 0.05;

  /// True when any pre-ASR gain should run at all.
  static bool appliesGain(double sensitivity) => maxGainDb(sensitivity) >= 0.5;

  static String labelFa(double sensitivity) {
    final s = clamp(sensitivity);
    if (s < 0.6) return 'کم';
    if (s < 1.4) return 'استاندارد';
    if (s < 1.8) return 'زیاد';
    return 'بسیار حساس';
  }

  /// All four preset anchors shown as quick chips in Settings.
  static const List<(String, double)> presets = [
    ('کم', 0.4),
    ('استاندارد', 1.0),
    ('زیاد', 1.6),
    ('بسیار حساس', 2.0),
  ];
}
