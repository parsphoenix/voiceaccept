import 'package:flutter/foundation.dart';

/// Capability descriptor for the platform VoiceAccept is currently running on.
///
/// Android ships native Kotlin integrations (FlorisBoard-based IME, floating
/// bubble, Quick Settings tile, JNI whisper.cpp / TinyASR / audio.cpp engines,
/// Android Keystore, FileProvider share sheet and the calendar intent). On
/// Linux / Windows / macOS those plugins do not exist, so every feature that
/// depends on them is gated behind these flags and replaced with a clean
/// desktop fallback instead of calling a missing `MethodChannel`.
///
/// Uses [defaultTargetPlatform] (not `dart:io` `Platform`), so widget tests
/// keep their historical Android default and can opt into desktop with
/// `debugDefaultTargetPlatformOverride = TargetPlatform.linux`.
class DesktopPlatformSupport {
  final TargetPlatform targetPlatform;

  const DesktopPlatformSupport(this.targetPlatform);

  factory DesktopPlatformSupport.current() => DesktopPlatformSupport(defaultTargetPlatform);

  static const DesktopPlatformSupport android = DesktopPlatformSupport(TargetPlatform.android);
  static const DesktopPlatformSupport ios = DesktopPlatformSupport(TargetPlatform.iOS);
  static const DesktopPlatformSupport linux = DesktopPlatformSupport(TargetPlatform.linux);
  static const DesktopPlatformSupport windows = DesktopPlatformSupport(TargetPlatform.windows);
  static const DesktopPlatformSupport macOS = DesktopPlatformSupport(TargetPlatform.macOS);
  static const DesktopPlatformSupport fuchsia = DesktopPlatformSupport(TargetPlatform.fuchsia);

  TargetPlatform get platform => targetPlatform;

  bool get isAndroid => targetPlatform == TargetPlatform.android;
  bool get isIOS => targetPlatform == TargetPlatform.iOS;
  bool get isLinux => targetPlatform == TargetPlatform.linux;
  bool get isWindows => targetPlatform == TargetPlatform.windows;
  bool get isMacOS => targetPlatform == TargetPlatform.macOS;
  bool get isDesktop => isLinux || isWindows || isMacOS;

  /// FlorisBoard-based dictation keyboard (InputMethodService).
  bool get supportsIme => isAndroid;

  /// Floating microphone bubble (SYSTEM_ALERT_WINDOW + foreground service).
  bool get supportsOverlayBubble => isAndroid;

  /// Quick Settings tile.
  bool get supportsTile => isAndroid;

  /// Bundled JNI engines (whisper.cpp, TinyASR native, audio.cpp).
  bool get supportsNativeJni => isAndroid;

  /// ACTION_INSERT calendar intent (no calendar permission needed).
  bool get supportsAndroidCalendarIntent => isAndroid;

  /// Android share sheet through FileProvider.
  bool get supportsShareSheet => isAndroid;

  /// Android Keystore-backed encrypted key storage.
  bool get supportsAndroidKeystore => isAndroid;

  /// Native MediaPlayer playback / seeking of saved recordings.
  bool get supportsNativeAudioPlayback => isAndroid;

  /// Native AudioRecord microphone bridge (MethodChannel + EventChannel).
  bool get supportsNativeAudioCapture => isAndroid;

  /// TinyASR native/TinyASR-GGUF runtimes ship only as Android `.so` libraries.
  bool get supportsBundledTinyAsr => isAndroid;

  /// Human readable platform name (Persian) for badges and settings cards.
  String get displayNameFa => switch (targetPlatform) {
        TargetPlatform.android => 'اندروید',
        TargetPlatform.iOS => 'آی‌اواس',
        TargetPlatform.linux => 'لینوکس',
        TargetPlatform.windows => 'ویندوز',
        TargetPlatform.macOS => 'مک',
        TargetPlatform.fuchsia => 'Fuchsia',
      };

  /// Stable English key used in logs and tests.
  String get key => switch (targetPlatform) {
        TargetPlatform.android => 'android',
        TargetPlatform.iOS => 'ios',
        TargetPlatform.linux => 'linux',
        TargetPlatform.windows => 'windows',
        TargetPlatform.macOS => 'macos',
        TargetPlatform.fuchsia => 'fuchsia',
      };
}
