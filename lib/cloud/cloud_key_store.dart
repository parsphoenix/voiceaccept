import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../system_integration/app_paths.dart';
import '../system_integration/desktop_support.dart';

/// Stores cloud provider API keys encrypted at rest on Android (Keystore) and
/// in a permission-restricted local JSON file on desktop. Values never cross
/// logs or settings JSON.
abstract class CloudKeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Platform-selecting store:
/// - Android: AES-GCM through the Android Keystore (`com.parsgrand.voiceaccept/secure`).
/// - Desktop: [FileCloudKeyStore] — `cloud_keys.json` in the OS app-data
///   directory with `chmod 600` on POSIX (Android Keystore does not exist on
///   desktop; Settings shows an honest notice about this).
class PlatformCloudKeyStore implements CloudKeyStore {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/secure');

  final DesktopPlatformSupport? supportOverride;
  final CloudKeyStore? desktopStore;

  PlatformCloudKeyStore({this.supportOverride, this.desktopStore});

  DesktopPlatformSupport get _support => supportOverride ?? DesktopPlatformSupport.current();
  CloudKeyStore? _cachedDesktop;

  CloudKeyStore get _desktop => _cachedDesktop ??= (desktopStore ?? FileCloudKeyStore());

  @override
  Future<String?> read(String key) async {
    if (_support.isDesktop) return _desktop.read(key);
    try {
      final v = await _channel.invokeMethod<String>('get', {'key': key});
      return (v == null || v.isEmpty) ? null : v;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    if (_support.isDesktop) return _desktop.write(key, value);
    try {
      await _channel.invokeMethod('set', {'key': key, 'value': value});
    } on MissingPluginException {
      // non-Android test host
    }
  }

  @override
  Future<void> delete(String key) async {
    if (_support.isDesktop) return _desktop.delete(key);
    try {
      await _channel.invokeMethod('delete', {'key': key});
    } on MissingPluginException {
      // non-Android test host
    }
  }
}

/// Desktop key store: a small JSON object in the OS app-data directory
/// (`cloud_keys.json`), written atomically and restricted to the owner
/// (`chmod 600`) on Linux/macOS. On Windows the file inherits the user
/// profile's ACL — the UI tells the user honestly that OS Keystore is
/// Android-only.
class FileCloudKeyStore implements CloudKeyStore {
  final Directory? directory;
  final String fileName;

  FileCloudKeyStore({this.directory, this.fileName = 'cloud_keys.json'});

  Future<File> _file() async {
    final dir = directory ?? await AppPaths.appDataDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, fileName));
  }

  Future<Map<String, String>> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return {};
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries) e.key.toString(): e.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, String> map) async {
    final f = await _file();
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(map), flush: true);
    await restrictFilePermissions(tmp);
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
    await restrictFilePermissions(f);
  }

  @override
  Future<String?> read(String key) async {
    final map = await _load();
    final value = map[key];
    return (value == null || value.isEmpty) ? null : value;
  }

  @override
  Future<void> write(String key, String value) async {
    final map = await _load();
    map[key] = value;
    await _write(map);
  }

  @override
  Future<void> delete(String key) async {
    final map = await _load();
    if (map.remove(key) != null) {
      await _write(map);
    }
  }

  /// `chmod 600` on POSIX; no-op on Windows (ACL-based).
  static Future<void> restrictFilePermissions(File file) async {
    if (Platform.isWindows) return;
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {
      // Best effort — never fail a key save because chmod is unavailable.
    }
  }
}

/// In-memory fallback used by unit tests.
class MemoryCloudKeyStore implements CloudKeyStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;

  @override
  Future<void> delete(String key) async => _map.remove(key);
}

String cloudKeyName(String providerId) => 'cloud_key_$providerId';
