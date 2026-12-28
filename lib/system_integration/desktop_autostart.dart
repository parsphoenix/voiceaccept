import 'dart:io';

import 'package:path/path.dart' as p;

import 'desktop_integration.dart';
import 'desktop_support.dart';

/// v2.1.0: launch VoiceAccept automatically with the desktop session.
///
/// - **Windows:** HKCU\Software\Microsoft\Windows\CurrentVersion\Run value
///   `VoiceAccept` through the native runner (`setStartup` / `getStartup`) —
///   per-user, no admin/UAC.
/// - **Linux:** an XDG autostart entry in `~/.config/autostart/voiceaccept.desktop`.
/// - Default in settings is OFF (`desktopStartWithWindows = false`).
class DesktopAutostart {
  final DesktopPlatformSupport support;
  final String? executablePath;
  final String? homeDir;
  final Future<bool> Function(bool enabled)? windowsSetter;
  final Future<String> Function()? windowsGetter;

  DesktopAutostart({
    DesktopPlatformSupport? support,
    this.executablePath,
    this.homeDir,
    this.windowsSetter,
    this.windowsGetter,
  }) : support = support ?? DesktopPlatformSupport.current();

  static const String linuxFileName = 'voiceaccept.desktop';
  static const String linuxEntryName = 'VoiceAccept';
  static const String windowsValueName = 'VoiceAccept';

  static String autostartDir({String? homeDir}) {
    final home = (homeDir != null && homeDir.trim().isNotEmpty)
        ? homeDir
        : (Platform.environment['HOME'] ?? '');
    return p.join(home, '.config', 'autostart');
  }

  static String linuxDesktopFilePath({String? homeDir}) =>
      p.join(autostartDir(homeDir: homeDir), linuxFileName);

  /// Content of the XDG autostart entry (pure, unit tested).
  static String linuxDesktopEntry({required String executablePath}) {
    final escaped = executablePath.replaceAll('"', r'\"');
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=$linuxEntryName\n'
        'Comment=VoiceAccept Offline Voice Dictation\n'
        'Exec="$escaped"\n'
        'Terminal=false\n'
        'X-GNOME-Autostart-enabled=true\n';
  }

  Future<bool> setEnabled(bool enabled) async {
    if (support.isWindows) {
      if (windowsSetter != null) return windowsSetter!(enabled);
      try {
        final map = await DesktopNativeBridge.setStartup(enabled);
        return map['ok'] == true;
      } catch (_) {
        return false;
      }
    }
    if (support.isLinux) {
      try {
        final file = File(linuxDesktopFilePath(homeDir: homeDir));
        if (!enabled) {
          if (await file.exists()) await file.delete();
          return true;
        }
        final exe = executablePath ?? Platform.resolvedExecutable;
        await file.parent.create(recursive: true);
        await file.writeAsString(linuxDesktopEntry(executablePath: exe), flush: true);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  Future<bool> isEnabled() async {
    if (support.isWindows) {
      if (windowsGetter != null) return (await windowsGetter!()).trim().isNotEmpty;
      try {
        final path = await DesktopNativeBridge.getStartup();
        return path.trim().isNotEmpty;
      } catch (_) {
        return false;
      }
    }
    if (support.isLinux) {
      try {
        return await File(linuxDesktopFilePath(homeDir: homeDir)).exists();
      } catch (_) {
        return false;
      }
    }
    return false;
  }
}
