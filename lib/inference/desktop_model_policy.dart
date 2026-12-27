import '../storage/models.dart';
import '../system_integration/desktop_support.dart';
import 'model_format_router.dart';

/// Which installed model runtimes can actually run on a desktop host.
///
/// - Android: every runtime bundled in the APK (whisper.cpp JNI, TinyASR
///   native, audio.cpp TinyASR GGUF) — unchanged.
/// - Desktop: only Whisper models (`.bin` / `.ggml` / Whisper `.gguf`) through
///   the optional `whisper-cli` hook. TinyASR packs (`.tzf.gz`) and TinyASR
///   GGUF need Android `.so` engines that are not bundled for desktop.
class DesktopModelPolicy {
  DesktopModelPolicy._();

  static bool runtimeRunsOnDesktop(InstalledModel model) {
    if (model.runtime == 'cloud') return true; // cloud models are platform-neutral
    return model.runtime == ModelRuntime.whisperCpp.name;
  }

  /// Returns an honest Persian explanation when [model] cannot run on the
  /// current desktop host, or `null` when it can.
  static String? rejectionFa(InstalledModel model, DesktopPlatformSupport support) {
    if (!support.isDesktop) return null;
    if (runtimeRunsOnDesktop(model)) return null;
    final engine = model.runtime == ModelRuntime.audioCpp.name
        ? 'audio.cpp (TinyASR GGUF)'
        : model.runtime == ModelRuntime.tinyAsr.name
            ? 'TinyASR بومی'
            : model.runtime;
    return 'مدل «${model.displayName}» به موتور $engine نیاز دارد که فقط روی اندروید بسته‌بندی شده است. '
        'در نسخهٔ دسکتاپ یک مدل Whisper (فایل ‎.bin، ‎.ggml یا ‎.gguf) انتخاب کنید یا از مدل ابری استفاده کنید.';
  }

  static String get whisperCliMissingFa =>
      'برای رونویسی آفلاین روی دسکتاپ باید whisper.cpp CLI (دستور whisper-cli یا whisper) روی PATH نصب باشد؛ '
      'یا از مدل ابری (مرکز مدل → آنلاین) استفاده کنید.';
}
