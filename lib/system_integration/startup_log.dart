import 'dart:io';

import 'package:path/path.dart' as p;

import '../update/app_version.dart';
import 'app_paths.dart';

/// v2.0.2: tiny, best-effort textual startup log written on every launch.
///
/// Location (same app-data root as the database, see [AppPaths]):
/// - Windows: `%APPDATA%\VoiceAccept\startup.log`
/// - Linux: `~/.local/share/VoiceAccept/startup.log` (or `$XDG_DATA_HOME/VoiceAccept`)
/// - macOS: `~/Library/Application Support/VoiceAccept/startup.log`
///
/// If the app-data directory cannot be created/written, the log falls back to
/// `<system temp>/VoiceAccept/startup.log`. Every method is total: it catches
/// all errors and never throws, so logging can never prevent the app starting.
///
/// The native Windows runner (`windows/runner/utils.cpp` →
/// `StartupLogAppend`) appends to the exact same file (wWinMain start,
/// `window.Create` and the first-frame `Show()`), so even a crash before Dart
/// starts leaves a trace.
class StartupLog {
  StartupLog._();

  static File? _file;
  static bool _resolved = false;
  static String? _overridePath;

  /// Forces a specific log file (used by tests). Call [resetForTesting] after.
  static void useFileForTesting(String path) {
    _overridePath = path;
    _file = File(path);
    _resolved = true;
  }

  /// Clears the resolved file so the next [beginRun] resolves the default path.
  static void resetForTesting() {
    _overridePath = null;
    _file = null;
    _resolved = false;
  }

  /// Path of the startup log for the default OS app-data directory (no I/O).
  static String? defaultLogPath({DesktopPathsResolver? resolver}) {
    try {
      final r = resolver ?? DesktopPathsResolver();
      if (!(r.isWindows || r.isLinux || r.isMacOS)) return null;
      return p.join(r.dataHome, AppPaths.appFolderName, 'startup.log');
    } catch (_) {
      return null;
    }
  }

  static File? _resolveFile() {
    if (_resolved) return _file;
    _resolved = true;
    if (_overridePath != null) {
      _file = File(_overridePath!);
      return _file;
    }
    final primary = defaultLogPath();
    if (primary == null) return null;
    try {
      final dir = Directory(p.dirname(primary));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _file = File(primary);
      return _file;
    } catch (_) {
      // App-data directory is not writable → safe fallback in system temp.
      try {
        final fallbackDir = Directory(p.join(Directory.systemTemp.path, AppPaths.appFolderName));
        if (!fallbackDir.existsSync()) fallbackDir.createSync(recursive: true);
        _file = File(p.join(fallbackDir.path, 'startup.log'));
        return _file;
      } catch (_) {
        return null;
      }
    }
  }

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    String three(int n) => n.toString().padLeft(3, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.${three(t.millisecond)}';
  }

  /// Starts a new run: appends a header with version + time + pid.
  ///
  /// Never throws. Pass [file] to log to a specific file (tests) instead of
  /// the OS app-data path.
  static void beginRun({DateTime? now, File? file}) {
    try {
      if (file != null) {
        try {
          if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
        } catch (_) {}
        _file = file;
        _resolved = true;
      } else {
        _resolveFile();
      }
      final f = _file;
      if (f == null) return;
      final t = now ?? DateTime.now();
      _append('');
      _append(
        '===== VoiceAccept ${AppVersion.full} startup ${_stamp(t)} '
        '(pid $pid, ${Platform.operatingSystem}) =====',
      );
    } catch (_) {
      // never throw from logging
    }
  }

  /// Appends one line with a local timestamp. Never throws.
  static void log(String message) {
    try {
      _append('${_stamp(DateTime.now())} $message');
    } catch (_) {}
  }

  /// Logs a caught exception with its real message (and up to 4 stack frames).
  static void logError(String context, Object error, [StackTrace? stack]) {
    try {
      log('ERROR $context: $error');
      if (stack != null) {
        final lines = stack.toString().trim().split('\n');
        for (final line in lines.take(4)) {
          log('  $line');
        }
      }
    } catch (_) {}
  }

  static void _append(String line) {
    final f = _file;
    if (f == null) return;
    try {
      final safe = line.replaceAll('\r', ' ').replaceAll('\n', ' ');
      f.writeAsStringSync('$safe\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // never throw from logging
    }
  }
}
