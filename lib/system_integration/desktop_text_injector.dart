import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'desktop_integration.dart';
import 'desktop_support.dart';

enum TextInjectionMode { auto, direct, clipboardPaste, clipboardOnly }

extension TextInjectionModeX on TextInjectionMode {
  String get key => switch (this) {
        TextInjectionMode.auto => 'auto',
        TextInjectionMode.direct => 'direct',
        TextInjectionMode.clipboardPaste => 'clipboardPaste',
        TextInjectionMode.clipboardOnly => 'clipboardOnly',
      };

  String get labelFa => switch (this) {
        TextInjectionMode.auto => 'خودکار (تزریق مستقیم → کلیپ‌بورد/Paste)',
        TextInjectionMode.direct => 'فقط تزریق مستقیم',
        TextInjectionMode.clipboardPaste => 'فقط کلیپ‌بورد + Paste',
        TextInjectionMode.clipboardOnly => 'فقط کپی در کلیپ‌بورد',
      };

  String get subtitleFa => switch (this) {
        TextInjectionMode.auto => 'ابتدا متن را مستقیم تایپ می‌کند؛ اگر برنامهٔ مقصد اجازه نداد، خودکار کپی و Ctrl+V می‌زند.',
        TextInjectionMode.direct => 'مثل کیبورد واقعی متن را در فیلد فعال تایپ می‌کند (SendInput / xdotool).',
        TextInjectionMode.clipboardPaste => 'متن را در کلیپ‌بورد می‌گذارد و مثل کاربر Ctrl+V می‌زند.',
        TextInjectionMode.clipboardOnly => 'فقط در کلیپ‌بورد کپی می‌کند تا خودتان Paste کنید.',
      };

  static TextInjectionMode fromKey(String? key) {
    for (final m in TextInjectionMode.values) {
      if (m.key == key) return m;
    }
    return TextInjectionMode.auto;
  }
}

class TextInjectionResult {
  final bool ok;

  /// `direct` | `clipboardPaste` | `clipboard` | `none`
  final String method;
  final String message;

  const TextInjectionResult({required this.ok, required this.method, this.message = ''});

  @override
  String toString() => 'TextInjectionResult(ok: $ok, method: $method, message: $message)';
}

typedef InjectProcessRunner = Future<ProcessResult> Function(String executable, List<String> args, {String? stdin});
typedef ClipboardWriter = Future<void> Function(String text);

/// Cross-platform desktop text injection with clipboard-paste fallback.
///
/// - **Linux**: direct typing with `xdotool type` (X11) or `ydotool type`
///   (Wayland); clipboard via `wl-copy` / `xclip` / `xsel` (falling back to
///   Flutter's clipboard) and paste with `xdotool key ctrl+v` / `ydotool key`.
/// - **Windows**: native runner method `injectText` (Win32 `SendInput`
///   Unicode typing, automatic clipboard + Ctrl+V fallback); if the runner
///   bridge is unavailable → Flutter clipboard + honest message.
/// - **macOS**: clipboard-only fallback.
class DesktopTextInjector {
  final DesktopPlatformSupport support;
  final InjectProcessRunner? runnerOverride;
  final ClipboardWriter? clipboardWriterOverride;
  final Future<Map<String, Object?>> Function(String text, {String mode})? windowsNativeInject;

  DesktopTextInjector({
    DesktopPlatformSupport? support,
    this.runnerOverride,
    this.clipboardWriterOverride,
    this.windowsNativeInject,
  }) : support = support ?? DesktopPlatformSupport.current();

  Future<ProcessResult> _run(String exe, List<String> args, {String? stdin}) async {
    if (runnerOverride != null) return runnerOverride!(exe, args, stdin: stdin);
    try {
      final proc = await Process.start(exe, args);
      if (stdin != null) {
        proc.stdin.write(stdin);
      }
      await proc.stdin.close();
      final outFuture = proc.stdout.transform(utf8.decoder).join();
      final errFuture = proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode.timeout(const Duration(seconds: 10), onTimeout: () {
        try {
          proc.kill();
        } catch (_) {}
        return -1;
      });
      return ProcessResult(proc.pid, code, await outFuture, await errFuture);
    } on ProcessException catch (e) {
      return ProcessResult(-1, 127, '', e.message);
    } catch (e) {
      return ProcessResult(-1, 126, '', '$e');
    }
  }

  Future<void> _writeClipboard(String text) async {
    if (clipboardWriterOverride != null) {
      await clipboardWriterOverride!(text);
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}
  }

  Future<TextInjectionResult> inject(
    String text, {
    TextInjectionMode mode = TextInjectionMode.auto,
  }) async {
    if (text.isEmpty) return const TextInjectionResult(ok: true, method: 'none');
    if (support.isWindows) return _injectWindows(text, mode);
    if (support.isLinux) return _injectLinux(text, mode);
    return _injectClipboardOnly(text);
  }

  Future<TextInjectionResult> _injectWindows(String text, TextInjectionMode mode) async {
    switch (mode) {
      case TextInjectionMode.clipboardOnly:
        await _writeClipboard(text);
        return const TextInjectionResult(
          ok: true,
          method: 'clipboard',
          message: 'متن در کلیپ‌بورد کپی شد؛ با Ctrl+V جای‌گذاری کنید.',
        );
      case TextInjectionMode.auto:
      case TextInjectionMode.direct:
      case TextInjectionMode.clipboardPaste:
        final nativeMode = switch (mode) {
          TextInjectionMode.auto => 'auto',
          TextInjectionMode.direct => 'direct',
          TextInjectionMode.clipboardPaste => 'clipboardPaste',
          TextInjectionMode.clipboardOnly => 'clipboardOnly',
        };
        final fn = windowsNativeInject ?? ((t, {String mode = 'auto'}) => DesktopNativeBridge.injectTextNative(t, mode: mode));
        final res = await fn(text, mode: nativeMode);
        final ok = res['ok'] == true;
        final method = (res['method'] ?? 'none').toString();
        if (ok) {
          return TextInjectionResult(
            ok: true,
            method: method,
            message: method == 'direct'
                ? 'متن مستقیم در فیلد فعال تایپ شد.'
                : method == 'clipboardPaste'
                    ? 'متن با کلیپ‌بورد و Ctrl+V جای‌گذاری شد.'
                    : 'متن در کلیپ‌بورد کپی شد؛ با Ctrl+V جای‌گذاری کنید.',
          );
        }
        if (mode == TextInjectionMode.direct) {
          return TextInjectionResult(
            ok: false,
            method: 'none',
            message: (res['message'] ?? '').toString().isEmpty
                ? 'تزریق مستقیم متن ناموفق بود.'
                : 'تزریق مستقیم متن ناموفق بود: ${res['message']}',
          );
        }
        // Native bridge unavailable / failed → clipboard only fallback.
        await _writeClipboard(text);
        return const TextInjectionResult(
          ok: true,
          method: 'clipboard',
          message: 'متن در کلیپ‌بورد کپی شد؛ با Ctrl+V جای‌گذاری کنید.',
        );
    }
  }

  Future<bool> _linuxDirectType(String text) async {
    final xdotool = await _run('xdotool', ['type', '--clearmodifiers', '--delay', '8', text]);
    if (xdotool.exitCode == 0) return true;
    final ydotool = await _run('ydotool', ['type', text]);
    return ydotool.exitCode == 0;
  }

  /// Returns the clipboard tool used (`wl-copy` / `xclip` / `xsel`), or null
  /// when none worked.
  Future<String?> _linuxCopy(String text) async {
    if ((Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty) {
      final wl = await _run('wl-copy', const [], stdin: text);
      if (wl.exitCode == 0) return 'wl-copy';
    }
    final xclip = await _run('xclip', ['-selection', 'clipboard', '-in'], stdin: text);
    if (xclip.exitCode == 0) return 'xclip';
    final xsel = await _run('xsel', ['--clipboard', '--input'], stdin: text);
    if (xsel.exitCode == 0) return 'xsel';
    final wl = await _run('wl-copy', const [], stdin: text);
    if (wl.exitCode == 0) return 'wl-copy';
    await _writeClipboard(text);
    return null;
  }

  Future<bool> _linuxPaste() async {
    final xdo = await _run('xdotool', ['key', '--clearmodifiers', 'ctrl+v']);
    if (xdo.exitCode == 0) return true;
    final ydo = await _run('ydotool', ['key', '29:1', '47:1', '47:0', '29:0']);
    return ydo.exitCode == 0;
  }

  Future<TextInjectionResult> _injectLinux(String text, TextInjectionMode mode) async {
    if (mode == TextInjectionMode.clipboardOnly) return _injectClipboardOnly(text);
    if (mode == TextInjectionMode.direct) {
      final ok = await _linuxDirectType(text);
      return ok
          ? const TextInjectionResult(ok: true, method: 'direct', message: 'متن مستقیم در فیلد فعال تایپ شد.')
          : const TextInjectionResult(
              ok: false,
              method: 'none',
              message: 'تزریق مستقیم نیاز به xdotool (X11) یا ydotool (Wayland) دارد؛ نصب کنید یا روش کلیپ‌بورد را انتخاب کنید.',
            );
    }
    if (mode == TextInjectionMode.auto) {
      final directOk = await _linuxDirectType(text);
      if (directOk) {
        return const TextInjectionResult(ok: true, method: 'direct', message: 'متن مستقیم در فیلد فعال تایپ شد.');
      }
    }
    final tool = await _linuxCopy(text);
    final pasted = await _linuxPaste();
    if (pasted) {
      return TextInjectionResult(
        ok: true,
        method: 'clipboardPaste',
        message: tool == null
            ? 'متن در کلیپ‌بورد کپی شد و Ctrl+V زده شد.'
            : 'متن با $tool کپی و با Ctrl+V جای‌گذاری شد.',
      );
    }
    if (tool == null) {
      return const TextInjectionResult(
        ok: true,
        method: 'clipboard',
        message: 'متن در کلیپ‌بورد کپی شد؛ با Ctrl+V جای‌گذاری کنید.',
      );
    }
    return const TextInjectionResult(
      ok: true,
      method: 'clipboard',
      message: 'متن در کلیپ‌بورد کپی شد؛ برای Paste خودکار xdotool یا ydotool نصب کنید یا خودتان Ctrl+V بزنید.',
    );
  }

  Future<TextInjectionResult> _injectClipboardOnly(String text) async {
    await _writeClipboard(text);
    return const TextInjectionResult(
      ok: true,
      method: 'clipboard',
      message: 'متن در کلیپ‌بورد کپی شد؛ با Ctrl+V جای‌گذاری کنید.',
    );
  }
}
