/// Platform adapter contracts for Windows, Linux and iOS.
///
/// Android is fully implemented in Kotlin (IME service, floating bubble,
/// Quick Settings tile, AudioRecord capture, foreground service). Desktop and
/// iOS need native plugins that cannot be compiled in an Android-only build;
/// these interfaces define the exact contracts so the host integrations can be
/// plugged in without touching the UI or pipeline code. See
/// `platform_specs/README.md` for the per-platform implementation plan.
library;

import 'dart:async';

/// What a platform text injector must do: put finalized text at the cursor of
/// the currently focused application.
abstract class TextInjector {
  String get platformName;
  bool get isSupported;

  /// Injects [text] into the active window (SendInput / XTest / wtype /
  /// insertText via iOS keyboard proxy).
  Future<bool> injectText(String text);

  /// Optional push-to-talk hotkey wiring.
  Future<void> registerHotkey({required String accelerator, required bool holdToTalk});
}

/// Floating pill/HUD contract (Win32 WS_EX_NOACTIVATE, X11 override-redirect,
/// iOS Live Activity / overlay window).
abstract class FloatingHudAdapter {
  Future<void> show({required String status, required double level});
  Stream<double> get levelStream;
  Future<void> updatePartial(String text);
  Future<void> hide();
}

/// Global shortcut / hotkey contract.
abstract class GlobalHotkeyAdapter {
  Stream<void> get onPressed;
  Stream<void> get onReleased;
  Future<void> register({required String accelerator});
  Future<void> unregister();
}

class UnsupportedTextInjector implements TextInjector {
  final String platform;
  final String reasonFa;

  UnsupportedTextInjector(this.platform, this.reasonFa);

  @override
  String get platformName => platform;

  @override
  bool get isSupported => false;

  @override
  Future<bool> injectText(String text) async => false;

  @override
  Future<void> registerHotkey({required String accelerator, required bool holdToTalk}) async {}
}

class UnsupportedHud implements FloatingHudAdapter {
  @override
  Future<void> show({required String status, required double level}) async {}

  @override
  Stream<double> get levelStream => const Stream<double>.empty();

  @override
  Future<void> updatePartial(String text) async {}

  @override
  Future<void> hide() async {}
}

class UnsupportedHotkeys implements GlobalHotkeyAdapter {
  @override
  Stream<void> get onPressed => const Stream<void>.empty();

  @override
  Stream<void> get onReleased => const Stream<void>.empty();

  @override
  Future<void> register({required String accelerator}) async {}

  @override
  Future<void> unregister() async {}
}

/// Platform capability descriptor surfaced in the Settings screen.
class PlatformAdapterSpec {
  final String platform;
  final String injectionMethodFa;
  final String hudMethodFa;
  final String hotkeyMethodFa;
  final List<String> setupStepsFa;
  final bool implementedInThisBuild;

  const PlatformAdapterSpec({
    required this.platform,
    required this.injectionMethodFa,
    required this.hudMethodFa,
    required this.hotkeyMethodFa,
    required this.setupStepsFa,
    this.implementedInThisBuild = false,
  });
}

const List<PlatformAdapterSpec> platformAdapterSpecs = [
  PlatformAdapterSpec(
    platform: 'Android',
    injectionMethodFa: 'کیبورد سفارشی VoiceAccept (InputMethodService) با commitText و setComposingText + حباب شناور',
    hudMethodFa: 'حباب شناور SYSTEM_ALERT_WINDOW + سرویس پیش‌زمینه + کاشی تنظیمات سریع',
    hotkeyMethodFa: 'لمس حباب یا کاشی Quick Settings',
    setupStepsFa: [
      'دسترسی میکروفون را بدهید',
      'VoiceAccept را به‌عنوان کیبورد فعال و انتخاب کنید',
      'برای حباب شناور، مجوز نمایش روی سایر برنامه‌ها را بدهید',
      'اعلان‌ها را اجازه دهید (برای سرویس پیش‌زمینه)',
    ],
    implementedInThisBuild: true,
  ),
  PlatformAdapterSpec(
    platform: 'Windows',
    injectionMethodFa: 'Win32 SendInput با KEYEVENTF_UNICODE + پشتیبان Clipboard Paste با بازگردانی کلیپ‌بورد',
    hudMethodFa: 'پنجرهٔ شناور WS_EX_NOACTIVATE | WS_EX_TOPMOST نزدیک نشانگر',
    hotkeyMethodFa: 'RegisterHotKey سراسری (Ctrl+Space یا Right Alt) — Push-to-Talk و Toggle',
    setupStepsFa: [
      'hotkey سراسری را در تنظیمات تعریف کنید',
      'برای اپ‌هایی که SendInput را مسدود می‌کنند، روش Clipboard Paste را فعال کنید',
    ],
  ),
  PlatformAdapterSpec(
    platform: 'Linux',
    injectionMethodFa: 'X11: XTest/xdotool — Wayland: wtype/ydotool — پشتیبان Clipboard با بازگردانی',
    hudMethodFa: 'پنجرهٔ always-on-top بدون تمرکز (override-redirect)',
    hotkeyMethodFa: 'X11 global grab — Wayland GlobalShortcuts portal یا CLI «voiceaccept --toggle»',
    setupStepsFa: [
      'اگر Wayland هستید، بستهٔ wtype یا ydotool را نصب کنید',
      'برای ydotool دسترسی /dev/uinput لازم است',
    ],
  ),
  PlatformAdapterSpec(
    platform: 'iOS',
    injectionMethodFa: 'کیبورد سفارشی UIInputViewController + App Groups + insertText',
    hudMethodFa: 'Live Activity / نوار وضعیت',
    hotkeyMethodFa: 'دکمهٔ میکروفن کیبورد',
    setupStepsFa: [
      'کیبورد VoiceAccept را در Settings > General > Keyboard اضافه کنید',
      'برای اشتراک مدل و دیکشنری، App Group تنظیم شود',
      'ضبط صدا در کیبورد ممکن نیست؛ اپ اصلی با AVAudioSession ضبط و از طریق App Group متن را برمی‌گرداند',
    ],
  ),
];
