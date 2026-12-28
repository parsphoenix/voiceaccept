import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/env_compat.dart';

/// Pure-Dart desktop path resolution following the OS conventions
/// (XDG Base Directory spec on Linux, Known Folders on Windows/macOS).
///
/// No platform plugin is required, so the Android build is completely
/// untouched (no extra Gradle project, no NDK requirement, no APK bloat).
class DesktopPathsResolver {
  final Map<String, String> env;

  /// `linux`, `macos`, `windows` or anything else (fallback behaviour).
  final String os;

  final bool Function(String path) _dirExists;
  final String? Function(String path) _readText;

  DesktopPathsResolver({
    Map<String, String>? env,
    String? os,
    bool Function(String path)? dirExists,
    String? Function(String path)? readText,
  })  : env = env ?? Platform.environment,
        os = os ?? Platform.operatingSystem,
        _dirExists = dirExists ?? ((path) => Directory(path).existsSync()),
        _readText = readText ?? _defaultReadText;

  static String? _defaultReadText(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) return f.readAsStringSync();
    } catch (_) {}
    return null;
  }

  bool get isWindows => os == 'windows';
  bool get isMacOS => os == 'macos';
  bool get isLinux => os == 'linux';

  /// Case-insensitive on Windows (`UserProfile` vs `USERPROFILE`, `AppData`
  /// vs `APPDATA`) because Dart's environment map keeps the original casing.
  String? _env(String key) => EnvCompat.fromMap(env, key, caseInsensitive: isWindows);

  String get _home => _env(isWindows ? 'USERPROFILE' : 'HOME') ?? _env('HOME') ?? _env('USERPROFILE') ?? '';

  /// Internal app-data root (before appending `VoiceAccept`):
  /// - Linux: `$XDG_DATA_HOME` or `~/.local/share`
  /// - Windows: `%APPDATA%` or `~\AppData\Roaming`
  /// - macOS: `~/Library/Application Support`
  String get dataHome {
    if (isWindows) {
      final appData = _env('APPDATA');
      if (appData != null && appData.isNotEmpty) return appData;
      if (_home.isNotEmpty) return p.join(_home, 'AppData', 'Roaming');
    } else if (isMacOS) {
      if (_home.isNotEmpty) return p.join(_home, 'Library', 'Application Support');
    } else {
      final xdg = _env('XDG_DATA_HOME');
      if (xdg != null && xdg.isNotEmpty && p.isAbsolute(xdg)) return xdg;
      if (_home.isNotEmpty) return p.join(_home, '.local', 'share');
    }
    return Directory.systemTemp.path;
  }

  /// XDG config dir (Linux): `$XDG_CONFIG_HOME` or `~/.config`.
  String get _configHome {
    final xdg = _env('XDG_CONFIG_HOME');
    if (xdg != null && xdg.isNotEmpty && p.isAbsolute(xdg)) return xdg;
    return _home.isEmpty ? '' : p.join(_home, '.config');
  }

  /// Reads a key from `~/.config/user-dirs.dirs` (e.g. `XDG_DOWNLOAD_DIR`).
  String? _xdgUserDir(String key) {
    if (!isLinux || _home.isEmpty) return null;
    final configHome = _configHome;
    if (configHome.isEmpty) return null;
    final content = _readText(p.join(configHome, 'user-dirs.dirs'));
    return parseXdgUserDir(content, key, _home);
  }

  /// Parses `XDG_DOWNLOAD_DIR="$HOME/Downloads"` style lines.
  static String? parseXdgUserDir(String? content, String key, String home) {
    if (content == null || content.isEmpty) return null;
    final re = RegExp('^\\s*$key\\s*=\\s*"?([^"\\n]+)"?\\s*\$', multiLine: true);
    final m = re.firstMatch(content);
    if (m == null) return null;
    var value = m.group(1)!.trim();
    if (value.isEmpty) return null;
    value = value.replaceAll(r'$HOME', home).replaceAll(r'${HOME}', home);
    if (!p.isAbsolute(value)) {
      if (home.isEmpty) return null;
      value = p.join(home, value);
    }
    return value;
  }

  /// User Downloads folder, or `null` when it does not exist on this machine.
  String? get downloadsHome {
    if (isLinux) {
      final xdg = _xdgUserDir('XDG_DOWNLOAD_DIR');
      if (xdg != null && _dirExists(xdg)) return xdg;
      if (_home.isNotEmpty) {
        final candidate = p.join(_home, 'Downloads');
        if (_dirExists(candidate)) return candidate;
      }
      return null;
    }
    if (_home.isEmpty) return null;
    final candidate = p.join(_home, 'Downloads');
    return _dirExists(candidate) ? candidate : null;
  }

  /// User Documents folder, or `null` when it does not exist on this machine.
  String? get documentsHome {
    if (isLinux) {
      final xdg = _xdgUserDir('XDG_DOCUMENTS_DIR');
      if (xdg != null && _dirExists(xdg)) return xdg;
      if (_home.isNotEmpty) {
        final candidate = p.join(_home, 'Documents');
        if (_dirExists(candidate)) return candidate;
      }
      return null;
    }
    if (_home.isEmpty) return null;
    final candidate = p.join(_home, 'Documents');
    return _dirExists(candidate) ? candidate : null;
  }
}

/// Desktop storage locations.
///
/// - [appDataDir]: internal, stable OS app-data directory holding the SQLite
///   database, downloaded models, saved audio, drafts, session journal and the
///   local cloud-key file:
///   Linux `$XDG_DATA_HOME/VoiceAccept` (default `~/.local/share/VoiceAccept`),
///   Windows `%APPDATA%\VoiceAccept`, macOS
///   `~/Library/Application Support/VoiceAccept`.
/// - [exportDir]: user-visible folder for exports and backups —
///   `Downloads/VoiceAccept`, falling back to `Documents/VoiceAccept`, then
///   the app-data directory when neither exists (e.g. headless servers).
class AppPaths {
  AppPaths._();

  static const String appFolderName = 'VoiceAccept';

  /// Internal OS app-data directory (created on demand).
  static Future<Directory> appDataDir({
    DesktopPathsResolver? resolver,
    String? fallbackRoot,
  }) async {
    try {
      final r = resolver ?? DesktopPathsResolver();
      return await _ensure(Directory(p.join(r.dataHome, appFolderName)));
    } catch (_) {
      return await _ensure(Directory(p.join(fallbackRoot ?? Directory.systemTemp.path, appFolderName)));
    }
  }

  /// User-visible folder for exports / backups (created on demand).
  ///
  /// The providers are injectable so tests can exercise the fallback chain
  /// (Downloads → Documents → app-data) without touching real user folders.
  static Future<Directory> exportDir({
    Future<Directory?> Function()? downloads,
    Future<Directory> Function()? documents,
    Future<Directory> Function()? support,
    String? fallbackRoot,
  }) async {
    final resolver = DesktopPathsResolver();

    Future<Directory?> attempt(Future<Directory?> Function() fn) async {
      try {
        return await fn();
      } catch (_) {
        return null;
      }
    }

    final candidates = <Future<Directory?> Function()>[
      () => attempt(downloads ??
          () async {
            final dir = resolver.downloadsHome;
            return dir == null ? null : Directory(dir);
          }),
      () => attempt(documents ??
          () async {
            final dir = resolver.documentsHome;
            return dir == null ? null : Directory(dir);
          }),
      () => attempt(support ?? () async => Directory(resolver.dataHome)),
    ];
    for (final candidate in candidates) {
      final base = await candidate();
      if (base == null || base.path.isEmpty) continue;
      try {
        return await _ensure(Directory(p.join(base.path, appFolderName)));
      } catch (_) {
        // not writable → try the next candidate
      }
    }
    return _ensure(Directory(p.join(fallbackRoot ?? resolver.dataHome, appFolderName)));
  }

  /// SQLite database path for desktop: `<appDataDir>/voiceaccept.db`.
  static Future<String> databasePath({Directory? directory}) async {
    final dir = directory ?? await appDataDir();
    return p.join(dir.path, 'voiceaccept.db');
  }

  static Future<Directory> _ensure(Directory dir) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}
