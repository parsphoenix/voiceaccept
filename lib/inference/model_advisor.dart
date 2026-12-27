/// Simple device-aware model guidance: recommends a starter model from the
/// phone's RAM / CPU and formats speed (RTF) badges in Persian.
class ModelRecommendation {
  final String titleFa;
  final String modelHintFa;
  final String reasonFa;
  final int suggestedMaxSizeMb;

  const ModelRecommendation({
    required this.titleFa,
    required this.modelHintFa,
    required this.reasonFa,
    required this.suggestedMaxSizeMb,
  });
}

class ModelAdvisor {
  ModelAdvisor._();

  /// Picks a starter recommendation from total RAM (MB) and CPU cores.
  static ModelRecommendation recommend({required int totalRamMb, required int cores}) {
    if (totalRamMb <= 0) {
      return const ModelRecommendation(
        titleFa: 'پیشنهاد: Whisper Base فارسی Q8 (آماده و سبک)',
        modelHintFa: 'armantee/whisper-base-persian-ggml · ggml-base-persian-q8_0.bin',
        reasonFa: 'رم دستگاه در دسترس نیست؛ مدل سبک فارسی (حدود ۷۸ مگابایت) کم‌خطرترین انتخاب است.',
        suggestedMaxSizeMb: 120,
      );
    }
    if (totalRamMb < 3500 || cores <= 4) {
      return const ModelRecommendation(
        titleFa: 'پیشنهاد: Whisper Base فارسی Q8 (آماده و سبک)',
        modelHintFa: 'armantee/whisper-base-persian-ggml · ggml-base-persian-q8_0.bin',
        reasonFa: 'رم/پردازندهٔ محدود: مدل‌های سبک زیر ۱۰۰ مگابایت سریع‌ترین دیکتهٔ زنده را می‌دهند.',
        suggestedMaxSizeMb: 120,
      );
    }
    if (totalRamMb < 6500) {
      return const ModelRecommendation(
        titleFa: 'پیشنهاد: Whisper Small فارسی Q5_1',
        modelHintFa: 'C1Tech/whisper_small_persian (بعد از تبدیل به GGML) یا ggerganov/whisper.cpp · ggml-small-q5_1.bin',
        reasonFa: 'رم متوسط: Small Q5_1 حدود ۱۹۰ مگابایت — دقت خوب فارسی با سرعت قابل قبول.',
        suggestedMaxSizeMb: 350,
      );
    }
    return const ModelRecommendation(
      titleFa: 'پیشنهاد: Whisper Large v3 Turbo فارسی Q4_K_M',
      modelHintFa: 'givia/whisper-large-v3-turbo-persian-gguf · whisper-large-v3-turbo-persian-Q4_K_M.gguf',
      reasonFa: 'رم زیاد: Large v3 Turbo فارسی دقیق‌ترین دیکته را می‌دهد (حدود ۵۱۱ مگابایت).',
      suggestedMaxSizeMb: 1200,
    );
  }

  /// Whether a model of [sizeMb] is too large for the device (rough rule: it
  /// would need more than ~60 % of total RAM as weights + compute buffers).
  static bool tooLargeForDevice(int sizeMb, int totalRamMb) {
    if (totalRamMb <= 0) return false;
    return sizeMb * 1.45 + 300 > totalRamMb * 0.6;
  }

  /// Persian text for a Real-Time Factor: `RTF < 1` is faster than real time.
  static String rtfLabel(double rtf) {
    if (rtf <= 0) return 'RTF نامشخص';
    final speedX = 1 / rtf;
    final speed = speedX >= 10 ? speedX.round().toString() : speedX.toStringAsFixed(1);
    return 'RTF ${rtf.toStringAsFixed(2)} · ${speed}× سریع‌تر از زمان واقعی';
  }

  /// Short speed badge text (e.g. `⚡ 4.2×`).
  static String speedBadge(double rtf) {
    if (rtf <= 0) return '';
    final x = 1 / rtf;
    return '⚡ ${x >= 10 ? x.round() : x.toStringAsFixed(1)}×';
  }

  static String speedVerdictFa(double rtf) {
    if (rtf <= 0) return 'اندازه‌گیری نشده';
    if (rtf < 0.35) return 'بسیار سریع';
    if (rtf < 0.7) return 'سریع';
    if (rtf < 1.0) return 'قابل قبول';
    if (rtf < 2.0) return 'کند';
    return 'بسیار کند — مدل کوچک‌تر انتخاب کنید';
  }
}
