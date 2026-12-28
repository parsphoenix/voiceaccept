import '../storage/models.dart';
import '../system_integration/desktop_support.dart';
import 'desktop_native_engines.dart';
import 'model_format_router.dart';

/// Which installed model runtimes can actually run on a desktop host.
///
/// - Android: every runtime bundled in the APK (whisper.cpp JNI, TinyASR
///   native, audio.cpp TinyASR GGUF) — unchanged.
/// - Desktop v2.0.1: Whisper models (`.bin` / `.ggml` / Whisper `.gguf`) run
///   through the bundled FFI library or `whisper-cli`; TinyASR packs
///   (`.tzf.gz` / `.tzf`) and TinyASR GGUF run when the desktop TinyASR /
///   audio.cpp FFI libraries are present beside the executable
///   ([libraries]). Without those libraries the model is rejected with an
///   honest Persian explanation.
class DesktopModelPolicy {
  DesktopModelPolicy._();

  static bool runtimeRunsOnDesktop(InstalledModel model, {DesktopEngineLibraries? libraries}) {
    if (model.runtime == 'cloud') return true; // cloud models are platform-neutral
    if (model.runtime == ModelRuntime.whisperCpp.name) return true;
    if (model.runtime == ModelRuntime.tinyAsr.name) return libraries?.hasTinyAsr ?? false;
    if (model.runtime == ModelRuntime.audioCpp.name) return libraries?.hasAudioCpp ?? false;
    return false;
  }

  /// Returns an honest Persian explanation when [model] cannot run on the
  /// current desktop host, or `null` when it can.
  static String? rejectionFa(
    InstalledModel model,
    DesktopPlatformSupport support, {
    DesktopEngineLibraries? libraries,
  }) {
    if (!support.isDesktop) return null;
    if (runtimeRunsOnDesktop(model, libraries: libraries)) return null;
    final engine = model.runtime == ModelRuntime.audioCpp.name
        ? 'audio.cpp (TinyASR GGUF)'
        : model.runtime == ModelRuntime.tinyAsr.name
            ? 'TinyASR بومی'
            : model.runtime;
    final lib = model.runtime == ModelRuntime.audioCpp.name
        ? 'voiceaudiocpp.dll / libvoiceaudiocpp.so'
        : 'voicetinyasr.dll / libvoicetinyasr.so';
    return 'مدل «${model.displayName}» به موتور $engine نیاز دارد و کتابخانهٔ دسکتاپ آن ($lib) در این ساخت پیدا نشد. '
        'این موتور قبلاً فقط روی اندروید بسته‌بندی شده بود؛ نسخهٔ v2.0.1 ویندوز/لینوکس آن را همراه دارد — '
        'اگر این پیام را می‌بینید یعنی بستهٔ نصب کامل نیست. در غیر این صورت یک مدل Whisper '
        '(فایل ‎.bin، ‎.ggml یا ‎.gguf) انتخاب کنید یا از مدل ابری استفاده کنید.';
  }

  static String get whisperCliMissingFa =>
      'برای رونویسی آفلاین روی دسکتاپ باید whisper.cpp CLI (دستور whisper-cli یا whisper) روی PATH نصب باشد؛ '
      'یا از مدل ابری (مرکز مدل → آنلاین) استفاده کنید.';
}
