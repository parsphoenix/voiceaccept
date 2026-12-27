import 'dart:io';

import 'package:path/path.dart' as p;

import '../system_integration/app_paths.dart';
import '../system_integration/desktop_support.dart';
import '../system_integration/platform_bridge.dart';

/// Saves exported transcripts / subtitles / documents / backups to a writable,
/// user-findable folder on every platform:
///
/// - Android: `<app documents>/<subdir>` (same as before, `exports`/`backups`).
/// - Desktop: `Downloads/VoiceAccept` (fallback `Documents/VoiceAccept`, then
///   app-data dir); files go directly into that folder except [subdir] other
///   than the default `exports` (e.g. `backups` → `Downloads/VoiceAccept/backups`).
///
/// Returns the exact saved path (or `null` when no writable dir exists, e.g.
/// Android without the plugin in widget tests).
class ExportSaver {
  ExportSaver._();

  static Future<Directory?> targetDir({
    String subdir = 'exports',
    DesktopPlatformSupport? support,
    Future<String?> Function()? androidBaseDir,
    Future<Directory> Function()? desktopDirResolver,
  }) async {
    final s = support ?? DesktopPlatformSupport.current();
    if (s.isAndroid || s.isIOS) {
      String? base;
      try {
        base = await (androidBaseDir ?? () => PlatformBridge().getAppDocumentsDir())();
      } catch (_) {
        base = null;
      }
      if (base == null || base.isEmpty) return null;
      final dir = Directory(p.join(base, subdir));
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }

    // Desktop: user-visible export folder.
    final root = desktopDirResolver != null ? await desktopDirResolver() : await AppPaths.exportDir();
    final dir = (subdir == 'exports' || subdir.isEmpty) ? root : Directory(p.join(root.path, subdir));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<String?> saveText(
    String content, {
    required String fileName,
    String subdir = 'exports',
    bool avoidOverwrite = false,
    DesktopPlatformSupport? support,
    Future<String?> Function()? androidBaseDir,
    Future<Directory> Function()? desktopDirResolver,
  }) async {
    try {
      final dir = await targetDir(
        subdir: subdir,
        support: support,
        androidBaseDir: androidBaseDir,
        desktopDirResolver: desktopDirResolver,
      );
      if (dir == null) return null;
      final file = File(await _resolveName(dir, safeFileName(fileName), avoidOverwrite));
      await file.writeAsString(content, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> saveBytes(
    List<int> bytes, {
    required String fileName,
    String subdir = 'exports',
    bool avoidOverwrite = false,
    DesktopPlatformSupport? support,
    Future<String?> Function()? androidBaseDir,
    Future<Directory> Function()? desktopDirResolver,
  }) async {
    try {
      final dir = await targetDir(
        subdir: subdir,
        support: support,
        androidBaseDir: androidBaseDir,
        desktopDirResolver: desktopDirResolver,
      );
      if (dir == null) return null;
      final file = File(await _resolveName(dir, safeFileName(fileName), avoidOverwrite));
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Returns `<dir>/<name>`, or a `_<timestamp>`-suffixed variant when
  /// [avoidOverwrite] is true and the file already exists.
  static Future<String> _resolveName(Directory dir, String name, bool avoidOverwrite) async {
    var candidate = p.join(dir.path, name);
    if (!avoidOverwrite || !await File(candidate).exists()) return candidate;
    final ext = p.extension(name);
    final stem = p.basenameWithoutExtension(name);
    final suffix = DateTime.now().millisecondsSinceEpoch % 100000;
    candidate = p.join(dir.path, '${stem}_$suffix$ext');
    return candidate;
  }

  /// Makes an arbitrary title safe as a single file name component.
  static String safeFileName(String raw, {String fallback = 'voiceaccept'}) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = cleaned.length > 64 ? cleaned.substring(0, 64).trim() : cleaned;
    return short.isEmpty ? fallback : short;
  }

  /// `YYYYMMDD_HHMMSS` local timestamp used in export file names.
  static String timestamp(DateTime now) =>
      '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
      '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}'
      '${now.second.toString().padLeft(2, '0')}';
}
