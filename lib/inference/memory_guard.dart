/// Automatic memory guard: warns before loading a model whose estimated RAM
/// footprint exceeds the free memory reported by the device.
class MemoryGuard {
  MemoryGuard._();

  /// Rough whisper.cpp RAM estimate: weights + compute buffers + ~150 MB base.
  static int estimateRamMb(int modelSizeBytes) {
    final sizeMb = modelSizeBytes / (1024 * 1024);
    return (sizeMb * 1.45 + 150).round();
  }

  static MemoryVerdict evaluate({
    required int modelSizeBytes,
    required int availableRamMb,
    int safetyMarginMb = 120,
  }) {
    final estimated = estimateRamMb(modelSizeBytes);
    if (availableRamMb <= 0) {
      return MemoryVerdict(
        estimatedRamMb: estimated,
        availableRamMb: availableRamMb,
        level: MemoryWarningLevel.unknown,
        messageFa: 'حافظهٔ آزاد دستگاه در دسترس نیست؛ مصرف تخمینی حدود ${estimated} مگابایت است.',
      );
    }
    if (estimated + safetyMarginMb <= availableRamMb) {
      return MemoryVerdict(
        estimatedRamMb: estimated,
        availableRamMb: availableRamMb,
        level: MemoryWarningLevel.ok,
        messageFa: 'حافظه کافی است (نیاز تخمینی ${estimated} مگابایت از ${availableRamMb} مگابایت آزاد).',
      );
    }
    if (estimated <= availableRamMb) {
      return MemoryVerdict(
        estimatedRamMb: estimated,
        availableRamMb: availableRamMb,
        level: MemoryWarningLevel.warning,
        messageFa: 'حافظه کم است: نیاز تخمینی ${estimated} مگابایت از ${availableRamMb} مگابایت آزاد. '
            'ممکن است برنامه هنگام اجرای مدل بسته شود.',
      );
    }
    return MemoryVerdict(
      estimatedRamMb: estimated,
      availableRamMb: availableRamMb,
      level: MemoryWarningLevel.danger,
      messageFa: 'حافظه کافی نیست: این مدل حدود ${estimated} مگابایت رم می‌خواهد اما فقط ${availableRamMb} مگابایت آزاد است. '
          'مدل کوچک‌تری (مثلاً Q5_1) انتخاب کنید.',
    );
  }
}

enum MemoryWarningLevel { ok, warning, danger, unknown }

class MemoryVerdict {
  final int estimatedRamMb;
  final int availableRamMb;
  final MemoryWarningLevel level;
  final String messageFa;

  const MemoryVerdict({
    required this.estimatedRamMb,
    required this.availableRamMb,
    required this.level,
    required this.messageFa,
  });

  bool get shouldWarn =>
      level == MemoryWarningLevel.warning || level == MemoryWarningLevel.danger;
}
