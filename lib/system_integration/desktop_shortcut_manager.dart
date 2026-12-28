import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../core/env_compat.dart';

import 'desktop_integration.dart';
import 'desktop_support.dart';

class ShortcutResult {
  final bool ok;
  final String message;
  final String? path;

  const ShortcutResult({required this.ok, required this.message, this.path});
}

/// Creates / removes desktop shortcuts for VoiceAccept.
///
/// - **Linux**: pure Dart — writes `~/.local/share/applications/voiceaccept.desktop`
///   pointing at the running executable, copies the bundled PNG icon to
///   `~/.local/share/icons/voiceaccept.png`, and an optional executable
///   `~/Desktop/VoiceAccept.desktop`.
/// - **Windows**: calls the native runner via MethodChannel
///   (`createShortcut` / `removeShortcut`) which uses the Win32 COM
///   `IShellLinkW` + `IPersistFile` API to create `%USERPROFILE%\Desktop\VoiceAccept.lnk`
///   and a Start Menu shortcut. It never spawns PowerShell or any shell.
class DesktopShortcutManager {
  final DesktopPlatformSupport support;
  final String? homeOverride;
  final String? executablePathOverride;
  final Future<Map<String, Object?>> Function({
    required String executablePath,
    String? iconPath,
    bool includeDesktop,
    bool includeStartMenu,
  })? windowsCreate;
  final Future<Map<String, Object?>> Function({
    bool includeDesktop,
    bool includeStartMenu,
  })? windowsRemove;
  final Future<void> Function(String path)? chmodExecutable;

  DesktopShortcutManager({
    DesktopPlatformSupport? support,
    this.homeOverride,
    this.executablePathOverride,
    this.windowsCreate,
    this.windowsRemove,
    this.chmodExecutable,
  }) : support = support ?? DesktopPlatformSupport.current();

  String get _home =>
      homeOverride ?? EnvCompat.nonEmpty('HOME') ?? EnvCompat.nonEmpty('USERPROFILE') ?? '';

  String get _executable => executablePathOverride ?? Platform.resolvedExecutable;

  String get _xdgDataHome {
    final env = EnvCompat.nonEmpty('XDG_DATA_HOME');
    if (env != null && env.isNotEmpty && p.isAbsolute(env)) return env;
    return p.join(_home, '.local', 'share');
  }

  String get applicationDesktopFilePath => p.join(_xdgDataHome, 'applications', 'voiceaccept.desktop');

  String get iconTargetPath => p.join(_xdgDataHome, 'icons', 'voiceaccept.png');

  String get looseDesktopFilePath => p.join(_home, 'Desktop', 'VoiceAccept.desktop');

  /// Content of the `.desktop` launcher (exposed for unit tests).
  String buildDesktopEntry({required String execPath, required String iconPath}) {
    final quotedExec = execPath.contains(' ') ? '"$execPath"' : execPath;
    return [
      '[Desktop Entry]',
      'Type=Application',
      'Version=1.0',
      'Name=VoiceAccept',
      'Name[fa]=VoiceAccept',
      'Comment=Offline Persian/English voice dictation',
      'Comment[fa]=دیکتهٔ صوتی آفلاین فارسی و انگلیسی',
      'Exec=$quotedExec %U',
      'Icon=$iconPath',
      'Terminal=false',
      'Categories=Utility;Accessibility;',
      'StartupNotify=true',
      'StartupWMClass=com.parsgrand.voiceaccept',
      '',
    ].join('\n');
  }

  Future<bool> isInstalled() async {
    if (support.isLinux) {
      return File(applicationDesktopFilePath).exists();
    }
    return false; // Windows install state is reported by the native create/remove call
  }

  Future<ShortcutResult> create() async {
    if (support.isWindows) return _createWindows();
    if (support.isLinux) return _createLinux();
    return const ShortcutResult(
      ok: false,
      message: 'ساخت میان‌بر فقط روی لینوکس و ویندوز پشتیبانی می‌شود.',
    );
  }

  Future<ShortcutResult> remove() async {
    if (support.isWindows) return _removeWindows();
    if (support.isLinux) return _removeLinux();
    return const ShortcutResult(
      ok: false,
      message: 'حذف میان‌بر فقط روی لینوکس و ویندوز پشتیبانی می‌شود.',
    );
  }

  Future<ShortcutResult> _createWindows() async {
    final fn = windowsCreate ??
        ({required String executablePath, String? iconPath, bool includeDesktop = true, bool includeStartMenu = true}) =>
            DesktopNativeBridge.createShortcut(
              executablePath: executablePath,
              iconPath: iconPath,
              includeDesktop: includeDesktop,
              includeStartMenu: includeStartMenu,
            );
    final res = await fn(
      executablePath: _executable,
      iconPath: _executable,
      includeDesktop: true,
      includeStartMenu: true,
    );
    final ok = res['ok'] == true;
    final techMsg = (res['message'] ?? '').toString().trim();
    final created = <String>[
      if ((res['desktopPath'] ?? '').toString().trim().isNotEmpty) (res['desktopPath'] as String).trim(),
      if ((res['startMenuPath'] ?? '').toString().trim().isNotEmpty) (res['startMenuPath'] as String).trim(),
    ];
    String message;
    if (ok) {
      message = created.isNotEmpty
          ? 'میان‌بر ساخته شد و نقطهٔ هدف آن تأیید شد: ${created.join(' · ')}'
          : 'میان‌بر VoiceAccept در دسکتاپ و منوی Start ساخته شد.';
      if (techMsg.isNotEmpty) message = '$message (هشدار: $techMsg)';
    } else {
      message = techMsg.isNotEmpty
          ? 'ساخت میان‌بر ویندوز ناموفق بود: $techMsg'
          : 'ساخت میان‌بر ویندوز ناموفق بود (COM IShellLinkW خطا برگرداند).';
    }
    return ShortcutResult(
      ok: ok,
      message: message,
      path: (res['path']?.toString().isNotEmpty ?? false)
          ? res['path']!.toString()
          : (created.isNotEmpty ? created.first : null),
    );
  }

  Future<ShortcutResult> _removeWindows() async {
    final fn = windowsRemove ??
        ({bool includeDesktop = true, bool includeStartMenu = true}) =>
            DesktopNativeBridge.removeShortcut(includeDesktop: includeDesktop, includeStartMenu: includeStartMenu);
    final res = await fn(includeDesktop: true, includeStartMenu: true);
    final ok = res['ok'] == true;
    final techMsg = (res['message'] ?? '').toString().trim();
    return ShortcutResult(
      ok: ok,
      message: ok
          ? 'میان‌برهای ویندوز حذف شدند.'
          : (techMsg.isNotEmpty ? 'حذف میان‌بر ویندوز ناموفق بود: $techMsg' : 'میان‌بری برای حذف پیدا نشد.'),
    );
  }

  /// Copies a PNG icon (from [iconBytes] / [iconSourcePath]) to the XDG icon
  /// directory. Returns the icon path when ready, else null (entry still works
  /// without an icon).
  Future<String?> _installLinuxIcon({Uint8List? iconBytes, String? iconSourcePath}) async {
    try {
      final dest = File(iconTargetPath);
      await dest.parent.create(recursive: true);
      if (iconBytes != null) {
        await dest.writeAsBytes(iconBytes, flush: true);
        return dest.path;
      }
      final candidates = <String>[
        if (iconSourcePath != null && iconSourcePath.isNotEmpty) iconSourcePath,
        // Flutter Linux bundle: <exe dir>/data/flutter_assets/assets/images/app_logo.png
        p.join(p.dirname(_executable), 'data', 'flutter_assets', 'assets', 'images', 'app_logo.png'),
        p.join(p.dirname(Platform.resolvedExecutable), 'data', 'flutter_assets', 'assets', 'images', 'app_logo.png'),
      ];
      for (final c in candidates) {
        final f = File(c);
        if (await f.exists()) {
          await f.copy(dest.path);
          return dest.path;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<ShortcutResult> _createLinux({Uint8List? iconBytes, String? iconSourcePath}) async {
    try {
      final icon = await _installLinuxIcon(iconBytes: iconBytes, iconSourcePath: iconSourcePath) ??
          p.join(_xdgDataHome, 'icons', 'voiceaccept.png');
      final entry = buildDesktopEntry(execPath: _executable, iconPath: icon);
      final appFile = File(applicationDesktopFilePath);
      await appFile.parent.create(recursive: true);
      await appFile.writeAsString(entry, flush: true);
      // Optional shortcut on the user's Desktop if that folder exists.
      final desktopDir = Directory(p.join(_home, 'Desktop'));
      String? loosePath;
      if (await desktopDir.exists()) {
        final loose = File(looseDesktopFilePath);
        await loose.writeAsString(entry, flush: true);
        loosePath = loose.path;
        try {
          if (chmodExecutable != null) {
            await chmodExecutable!(loose.path);
          } else {
            await Process.run('chmod', ['+x', loose.path]);
          }
        } catch (_) {
          // Desktop environments may require "Trust and Launch" once.
        }
      }
      return ShortcutResult(
        ok: true,
        message: loosePath != null
            ? 'میان‌بر در منوی برنامه‌ها و دسکتاپ ساخته شد.'
            : 'میان‌بر در منوی برنامه‌ها ساخته شد (~/.local/share/applications).',
        path: appFile.path,
      );
    } catch (e) {
      return ShortcutResult(ok: false, message: 'ساخت میان‌بر لینوکس ناموفق بود: $e');
    }
  }

  Future<ShortcutResult> _removeLinux() async {
    var removed = 0;
    for (final path in [applicationDesktopFilePath, looseDesktopFilePath]) {
      try {
        final f = File(path);
        if (await f.exists()) {
          await f.delete();
          removed++;
        }
      } catch (_) {}
    }
    return ShortcutResult(
      ok: removed > 0,
      message: removed > 0 ? 'میان‌بر VoiceAccept حذف شد.' : 'میان‌بری برای حذف پیدا نشد.',
    );
  }

  /// Public wrappers used by tests that want to pass custom icon bytes.
  Future<ShortcutResult> createLinuxWithIcon(Uint8List iconBytes) => _createLinux(iconBytes: iconBytes);
}
