import 'dart:io';

/// Case-insensitive environment variable lookup.
///
/// Windows environment blocks are case-insensitive (`Path` vs `PATH`,
/// `Temp` vs `TEMP`, `UserProfile` vs `USERPROFILE`), but Dart's
/// `Platform.environment` map on Windows preserves the original casing and
/// performs case-sensitive lookups. Reading `Platform.environment['PATH']`
/// therefore returned `null` on many Windows machines — which silently broke
/// ffmpeg/whisper-cli discovery, the mic recorder, app-data folders and the
/// updater. Every environment read in the desktop code paths goes through
/// this helper instead.
class EnvCompat {
  EnvCompat._();

  static String? get(String name, {Map<String, String>? env, bool? windows}) {
    final map = env ?? Platform.environment;
    final direct = map[name];
    if (direct != null) return direct;
    final isWindows = windows ?? Platform.isWindows;
    if (!isWindows) return null;
    final upper = name.toUpperCase();
    for (final entry in map.entries) {
      if (entry.key.toUpperCase() == upper) return entry.value;
    }
    return null;
  }

  /// Like [get], but an empty value is treated as missing.
  static String? nonEmpty(String name, {Map<String, String>? env, bool? windows}) {
    final value = get(name, env: env, windows: windows);
    if (value == null || value.trim().isEmpty) return null;
    return value;
  }

  /// Case-insensitive lookup on an explicitly supplied map (used by
  /// [DesktopPathsResolver] which accepts an injected `env`).
  static String? fromMap(Map<String, String> map, String name, {bool caseInsensitive = false}) {
    final direct = map[name];
    if (direct != null) return direct;
    if (!caseInsensitive) return null;
    final upper = name.toUpperCase();
    for (final entry in map.entries) {
      if (entry.key.toUpperCase() == upper) return entry.value;
    }
    return null;
  }
}
