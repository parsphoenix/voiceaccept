import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/env_compat.dart';
import '../system_integration/app_paths.dart';
import '../system_integration/desktop_shortcut_manager.dart';
import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import 'app_version.dart';
import 'semver.dart';
import 'update_models.dart';

/// Result of applying an update.
class ApplyOutcome {
  final bool ok;
  final bool shouldExit;
  final String message;

  const ApplyOutcome({required this.ok, this.shouldExit = false, this.message = ''});
}

typedef ProcessSpawner = Future<Process> Function(String executable, List<String> arguments,
    {String? workingDirectory, bool detached});
typedef TarRunner = Future<int> Function(List<String> arguments);

/// In-app updater for Android, Windows and Linux (v2.0.1).
///
/// Flow: check GitHub Releases `/latest` → semver compare → download the
/// platform asset with progress → verify SHA-256 against the release's
/// `SHA256SUMS.txt` (delete on mismatch) → platform-specific apply:
///
/// - **Android**: hand the verified APK to the system package installer through
///   `SystemBridge.installApk` (FileProvider `content://` + `ACTION_VIEW`).
///   Android always shows its own "Update/Install" confirmation dialog — a
///   sideloaded app cannot bypass it without root; that is documented.
/// - **Windows**: extract the ZIP into a staging folder and launch the native
///   `voiceaccept_updater.exe` helper that ships beside `voiceaccept.exe`; it
///   waits for this process to exit, swaps the files and relaunches. No
///   PowerShell, no `.bat`/`.cmd`, no shell.
/// - **Linux**: extract the `.tar.gz` and swap the install directory in place
///   (or copy to `~/.local/share/VoiceAccept-bin` when the install directory is
///   not writable), then relaunch the new binary and exit this process.
class UpdateService {
  final DesktopPlatformSupport support;
  final DesktopToolchain toolchain;
  final http.Client Function() clientFactory;
  final Future<Directory> Function() appDataDirProvider;
  final Future<Map<String, Object?>> Function(String path)? androidInstaller;
  final ProcessSpawner spawn;
  final TarRunner tarRunner;
  final void Function(int code) exitApp;
  final int currentPid;
  final String? executablePathOverride;
  final String? installDirOverride;
  final String? homeOverride;
  final bool Function(Directory dir) isWritable;
  final Future<void> Function(String newExePath)? onLinuxInstalled;

  UpdateService({
    DesktopPlatformSupport? support,
    DesktopToolchain? toolchain,
    http.Client Function()? clientFactory,
    Future<Directory> Function()? appDataDirProvider,
    this.androidInstaller,
    ProcessSpawner? spawn,
    TarRunner? tarRunner,
    void Function(int code)? exitApp,
    int? currentPid,
    this.executablePathOverride,
    this.installDirOverride,
    this.homeOverride,
    bool Function(Directory dir)? isWritable,
    this.onLinuxInstalled,
  })  : support = support ?? DesktopPlatformSupport.current(),
        toolchain = toolchain ?? DesktopToolchain.detect(),
        clientFactory = clientFactory ?? http.Client.new,
        appDataDirProvider = appDataDirProvider ?? AppPaths.appDataDir,
        spawn = spawn ?? _defaultSpawn,
        tarRunner = tarRunner ?? _defaultTarRunner,
        exitApp = exitApp ?? ((code) => exit(code)),
        currentPid = currentPid ?? pid,
        isWritable = isWritable ?? _defaultWritable;

  static Future<Process> _defaultSpawn(String executable, List<String> arguments,
          {String? workingDirectory, bool detached = false}) =>
      Process.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        mode: detached ? ProcessStartMode.detached : ProcessStartMode.normal,
      );

  static Future<int> _defaultTarRunner(List<String> arguments) async {
    final res = await Process.run('tar', arguments).timeout(const Duration(seconds: 120));
    return res.exitCode;
  }

  static bool _defaultWritable(Directory dir) {
    try {
      final probe = File(p.join(dir.path, '.voiceaccept_write_test_${DateTime.now().microsecondsSinceEpoch}'));
      probe.writeAsStringSync('ok', flush: true);
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  String get platformKey => UpdateAssetSelector.platformKey(operatingSystem: Platform.operatingSystem);

  Future<File> _cacheFile() async {
    final dir = await appDataDirProvider();
    return File(p.join(dir.path, 'update_check.json'));
  }

  Future<Directory> updatesDirectory() async {
    final dir = await appDataDirProvider();
    final updates = Directory(p.join(dir.path, 'updates'));
    if (!await updates.exists()) await updates.create(recursive: true);
    return updates;
  }

  /// Checks GitHub Releases for the latest version.
  ///
  /// Network errors, timeouts and non-200 responses become an
  /// [UpdateException] with the real status/text; callers show it verbatim.
  Future<UpdateState> check({
    String currentVersion = AppVersion.version,
    UpdateState previous = const UpdateState(),
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final client = clientFactory();
    http.Response response;
    try {
      response = await client.get(
        Uri.parse(AppVersion.latestReleaseApi),
        headers: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': AppVersion.userAgent,
        },
      ).timeout(timeout);
    } on TimeoutException {
      throw const UpdateException('بررسی به‌روزرسانی به پایان نرسید (اتصال اینترنت قطع است یا GitHub در دسترس نیست)');
    } catch (e) {
      throw UpdateException('بررسی به‌روزرسانی ناموفق بود', detail: '$e');
    } finally {
      try {
        client.close();
      } catch (_) {}
    }
    // GitHub returns UTF-8 JSON with Persian release notes; http's `body`
    // decodes as Latin-1 unless a charset is present (and throws on Persian
    // characters), so decode the raw bytes explicitly as UTF-8.
    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode != 200) {
      final snippet = bodyText.length > 200 ? bodyText.substring(0, 200) : bodyText;
      throw UpdateException(
        'GitHub Releases پاسخ HTTP ${response.statusCode} داد',
        detail: snippet.trim(),
      );
    }
    Map<String, Object?> decoded;
    try {
      decoded = (jsonDecode(bodyText) as Map).cast<String, Object?>();
    } catch (e) {
      throw UpdateException('پاسخ GitHub قابل خواندن نبود', detail: '$e');
    }
    final release = ReleaseInfo.fromJson(decoded);
    if (release == null || release.version == null) {
      throw UpdateException('تگ نسخه در پاسخ GitHub معتبر نبود', detail: release?.tagName ?? '');
    }
    final now = DateTime.now();
    final hasUpdate = VersionComparator.isUpdateAvailable(current: currentVersion, latestTag: release.tagName);
    final asset = hasUpdate ? release.assetFor(platformKey) : null;
    final state = UpdateState(
      phase: hasUpdate ? UpdatePhase.available : UpdatePhase.upToDate,
      currentVersion: currentVersion,
      release: release,
      asset: asset,
      lastCheckedAt: now,
      message: hasUpdate
          ? 'نسخهٔ ${release.tagName} موجود است'
          : 'برنامه به‌روز است (آخرین نسخه ${release.tagName})',
    );
    await _writeCache(state);
    return state;
  }

  Future<void> _writeCache(UpdateState state) async {
    try {
      final file = await _cacheFile();
      await file.writeAsString(jsonEncode(state.toJson()), flush: true);
    } catch (_) {}
  }

  /// Loads the cached last check (for showing the latest known version before
  /// the network answers). Returns null when there is no fresh cache.
  Future<UpdateState?> loadCached({Duration maxAge = const Duration(hours: 24)}) async {
    try {
      final file = await _cacheFile();
      if (!await file.exists()) return null;
      final state = updateStateFromCache(await file.readAsString());
      if (state == null) return null;
      final checked = state.lastCheckedAt;
      if (checked != null && DateTime.now().difference(checked) > maxAge) return null;
      return state;
    } catch (_) {
      return null;
    }
  }

  /// Downloads [asset], verifies its SHA-256 against the release's
  /// `SHA256SUMS.txt`, and deletes the file on any failure.
  Future<UpdateState> downloadAndVerify(
    ReleaseInfo release,
    ReleaseAsset asset, {
    void Function(int received, int total)? onProgress,
    UpdateState previous = const UpdateState(),
    String currentVersion = AppVersion.version,
  }) async {
    final checksumsAsset = release.checksumsAsset;
    if (checksumsAsset == null) {
      throw UpdateException(
        'ریلیز ${release.tagName} فایل SHA256SUMS.txt ندارد؛ برای امنیت، به‌روزرسانی انجام نشد.',
      );
    }
    final dir = await updatesDirectory();
    final target = File(p.join(dir.path, asset.name));
    final part = File('${target.path}.part');
    try {
      if (await part.exists()) await part.delete();
      if (await target.exists()) await target.delete();
    } catch (_) {}

    final client = clientFactory();
    try {
      // 1) checksums first (small) so an unusable release fails early.
      final manifest = await _fetchChecksums(client, checksumsAsset);
      final expected = manifest.hashFor(asset.name);

      // 2) stream the asset to disk with progress.
      final request = http.Request('GET', Uri.parse(asset.downloadUrl))
        ..headers['User-Agent'] = AppVersion.userAgent;
      final http.StreamedResponse response;
      try {
        response = await client.send(request).timeout(const Duration(seconds: 20));
      } on TimeoutException {
        throw const UpdateException('شروع دانلود به‌روزرسانی به پایان نرسید (اتصال اینترنت)');
      }
      if (response.statusCode != 200) {
        throw UpdateException('دانلود ${asset.name} ناموفق بود (HTTP ${response.statusCode})',
            detail: asset.downloadUrl);
      }
      final total = response.contentLength != null && response.contentLength! > 0
          ? response.contentLength!
          : asset.sizeBytes;
      final sink = part.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
      } catch (e) {
        await sink.close();
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        throw UpdateException('دانلود به‌روزرسانی قطع شد', detail: '$e');
      }
      await sink.close();

      if (response.contentLength != null && response.contentLength! > 0 && received != response.contentLength) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        throw UpdateException('فایل دانلودشده ناقص است',
            detail: 'دریافت $received از ${response.contentLength} بایت');
      }
      if (asset.sizeBytes > 0 && received != asset.sizeBytes) {
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
        throw UpdateException('حجم فایل دانلودشده با ریلیز نمی‌خواند',
            detail: 'دریافت $received بایت، انتظار ${asset.sizeBytes} بایت');
      }
      await part.rename(target.path);

      // 3) SHA-256 verification — delete on mismatch, never apply unverified.
      final actual = await sha256OfFile(target);
      try {
        UpdateVerifier.verifySha256(assetName: asset.name, expected: expected, actual: actual);
      } catch (_) {
        try {
          if (await target.exists()) await target.delete();
        } catch (_) {}
        rethrow;
      }
      return previous.copyWith(
        phase: UpdatePhase.ready,
        currentVersion: currentVersion,
        release: release,
        asset: asset,
        progress: 1.0,
        downloadedBytes: received,
        totalBytes: total,
        verifiedSha256: actual,
        stagedPath: target.path,
        message: 'دانلود ${asset.name} کامل شد و SHA-256 تأیید شد.',
        error: '',
      );
    } catch (e) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (e is UpdateException) rethrow;
      throw UpdateException('دانلود به‌روزرسانی ناموفق بود', detail: '$e');
    } finally {
      try {
        client.close();
      } catch (_) {}
    }
  }

  Future<ChecksumManifest> _fetchChecksums(http.Client client, ReleaseAsset checksumsAsset) async {
    http.Response res;
    try {
      res = await client.get(
        Uri.parse(checksumsAsset.downloadUrl),
        headers: {'User-Agent': AppVersion.userAgent},
      ).timeout(const Duration(seconds: 12));
    } catch (e) {
      throw UpdateException('دریافت SHA256SUMS.txt ناموفق بود', detail: '$e');
    }
    if (res.statusCode != 200) {
      throw UpdateException('دریافت SHA256SUMS.txt ناموفق بود (HTTP ${res.statusCode})');
    }
    final manifest = ChecksumManifest.parse(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (manifest == null) {
      throw const UpdateException('محتوای SHA256SUMS.txt ریلیز قابل خواندن نبود');
    }
    return manifest;
  }

  static Future<String> sha256OfFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// Applies a verified update (state must be [UpdatePhase.ready] with a
  /// [UpdateState.stagedPath]). Throws [UpdateException] with the real reason.
  Future<ApplyOutcome> apply(UpdateState state) async {
    final release = state.release;
    final staged = state.stagedPath;
    if (release == null || staged == null || staged.isEmpty) {
      throw const UpdateException('فایل به‌روزرسانی آماده نیست؛ ابتدا دانلود و تأیید را انجام دهید.');
    }
    if (!await File(staged).exists()) {
      throw UpdateException('فایل به‌روزرسانی پیدا نشد (شاید حذف شده باشد)', detail: staged);
    }
    if (support.isAndroid) return _applyAndroid(staged);
    if (support.isWindows) return _applyWindows(release, staged);
    if (support.isLinux) return _applyLinux(release, staged);
    throw const UpdateException('به‌روزرسانی خودکار روی این پلتفرم پشتیبانی نمی‌شود.');
  }

  // ---- Android -------------------------------------------------------------

  Future<ApplyOutcome> _applyAndroid(String apkPath) async {
    final installer = androidInstaller ?? _defaultAndroidInstaller;
    Map<String, Object?> res;
    try {
      res = await installer(apkPath);
    } catch (e) {
      throw UpdateException('ارسال APK به نصب‌کنندهٔ اندروید ناموفق بود', detail: '$e');
    }
    final ok = res['ok'] == true;
    final msg = (res['message'] ?? '').toString();
    if (!ok) {
      throw UpdateException(
        msg.isNotEmpty ? msg : 'نصب‌کنندهٔ سیستم باز نشد',
        detail: (res['detail'] ?? '').toString(),
      );
    }
    return ApplyOutcome(ok: true, message: msg.isNotEmpty ? msg : 'صفحهٔ نصب سیستم باز شد؛ برای تکمیل روی «نصب» بزنید.');
  }

  Future<Map<String, Object?>> _defaultAndroidInstaller(String apkPath) async {
    // Implemented in PlatformBridge to keep the MethodChannel name in one place.
    final bridge = await AndroidApkInstaller.install(apkPath);
    return bridge;
  }

  // ---- Windows -------------------------------------------------------------

  Future<ApplyOutcome> _applyWindows(ReleaseInfo release, String zipPath) async {
    final appDir = await appDataDirProvider();
    final stage = Directory(p.join(appDir.path, 'updates', 'stage-${_safeVersion(release.tagName)}'));
    if (await stage.exists()) await stage.delete(recursive: true);
    await stage.create(recursive: true);

    final zipBytes = await File(zipPath).readAsBytes();
    Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (e) {
      throw UpdateException('باز کردن بستهٔ ZIP به‌روزرسانی ناموفق بود', detail: '$e');
    }
    final stagedExe = await extractZipToDirectory(archive, stage, expectedExecutable: 'voiceaccept.exe');

    final exePath = executablePathOverride ?? Platform.resolvedExecutable;
    final installDir = installDirOverride ?? p.dirname(exePath);
    final updater = p.join(installDir, 'voiceaccept_updater.exe');
    if (!await File(updater).exists()) {
      throw UpdateException(
        'فایل به‌روزرسان بومی (voiceaccept_updater.exe) در پوشهٔ نصب پیدا نشد؛ '
        'این فایل در نسخهٔ v2.0.1 ویندوز همراه برنامه است. بستهٔ جدید در $stagedExe آماده است؛ '
        'می‌توانید VoiceAccept-${release.tagName}-windows-x64.zip را دستی از گیت‌هاب نصب کنید.',
      );
    }
    try {
      await spawn(
        updater,
        ['--pid', '$currentPid', '--source', stage.path, '--target', installDir],
        workingDirectory: installDir,
        detached: true,
      );
    } catch (e) {
      throw UpdateException('اجرای به‌روزرسان ویندوز ناموفق بود', detail: '$e');
    }
    scheduleMicrotask(() => exitApp(0));
    return ApplyOutcome(
      ok: true,
      shouldExit: true,
      message: 'به‌روزرسان بومی شروع شد؛ فایل‌ها پس از بسته‌شدن برنامه جایگزین و VoiceAccept دوباره باز می‌شود.',
    );
  }

  /// Extracts every file entry of [archive] under [stage] (Zip Slip safe) and
  /// returns the full path of [expectedExecutable]. Exposed for unit tests.
  static Future<String> extractZipToDirectory(Archive archive, Directory stage,
      {String expectedExecutable = 'voiceaccept.exe'}) async {
    String? exePath;
    for (final entry in archive) {
      final rawName = entry.name.replaceAll('\\', '/');
      if (rawName.isEmpty) continue;
      final cleanedParts = <String>[];
      for (final part in rawName.split('/')) {
        if (part.isEmpty || part == '.') continue;
        if (part == '..') {
          throw const UpdateException('بستهٔ ZIP شامل مسیر ناامن (‏..‏) است و باز نشد.');
        }
        cleanedParts.add(part);
      }
      if (cleanedParts.isEmpty) continue;
      // Reject Windows drive/absolute paths.
      if (rawName.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(rawName)) {
        throw const UpdateException('بستهٔ ZIP شامل مسیر مطلق ناامن است و باز نشد.');
      }
      final destPath = p.joinAll([stage.path, ...cleanedParts]);
      if (entry.isDirectory || rawName.endsWith('/')) {
        await Directory(destPath).create(recursive: true);
        continue;
      }
      final file = File(destPath);
      await file.parent.create(recursive: true);
      final data = entry.readBytes();
      if (data != null) {
        await file.writeAsBytes(data, flush: true);
      } else {
        await file.writeAsBytes(const <int>[], flush: true);
      }
      if (p.basename(destPath).toLowerCase() == expectedExecutable.toLowerCase() && exePath == null) {
        // Prefer the top-most voiceaccept.exe (the bundle root), not a nested copy.
        exePath = destPath;
      }
    }
    final found = exePath ?? await findExecutable(stage, expectedExecutable);
    if (found == null) {
      throw UpdateException('فایل اجرایی $expectedExecutable در بستهٔ به‌روزرسانی پیدا نشد.');
    }
    return found;
  }

  static Future<String?> findExecutable(Directory dir, String name) async {
    final wanted = name.toLowerCase();
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && p.basename(entity.path).toLowerCase() == wanted) {
          return entity.path;
        }
      }
    } catch (_) {}
    return null;
  }

  // ---- Linux ---------------------------------------------------------------

  Future<ApplyOutcome> _applyLinux(ReleaseInfo release, String tarGzPath) async {
    final appDir = await appDataDirProvider();
    final stage = Directory(p.join(appDir.path, 'updates', 'stage-${_safeVersion(release.tagName)}'));
    if (await stage.exists()) await stage.delete(recursive: true);
    await stage.create(recursive: true);

    int tarCode;
    try {
      tarCode = await tarRunner(['-xzf', tarGzPath, '-C', stage.path]);
    } catch (e) {
      throw UpdateException('باز کردن بستهٔ tar.gz ناموفق بود', detail: '$e');
    }
    if (tarCode != 0) {
      throw UpdateException('باز کردن بستهٔ tar.gz ناموفق بود', detail: 'tar exit code $tarCode');
    }
    final exeName = p.basename(executablePathOverride ?? Platform.resolvedExecutable);
    final stagedExe = await findExecutable(stage, exeName);
    if (stagedExe == null) {
      throw UpdateException('فایل اجرایی $exeName در بستهٔ به‌روزرسانی پیدا نشد.');
    }
    final stagedBinDir = Directory(p.dirname(stagedExe));
    final currentExe = executablePathOverride ?? Platform.resolvedExecutable;
    final installDir = Directory(installDirOverride ?? p.dirname(currentExe));

    Directory targetDir;
    String note = '';
    if (await installDir.exists() && isWritable(installDir)) {
      targetDir = installDir;
      final backup = Directory('${installDir.path}.old-${DateTime.now().millisecondsSinceEpoch}');
      try {
        await installDir.rename(backup.path);
        try {
          await _copyDirectory(stagedBinDir, installDir);
        } catch (e) {
          // Roll back the previous installation.
          try {
            if (await installDir.exists()) await installDir.delete(recursive: true);
            if (await backup.exists()) await backup.rename(installDir.path);
          } catch (_) {}
          throw UpdateException('جایگزینی پوشهٔ نصب ناموفق بود و نسخهٔ قبلی بازگردانده شد', detail: '$e');
        }
        try {
          await backup.delete(recursive: true);
        } catch (_) {}
      } catch (e) {
        if (e is UpdateException) rethrow;
        throw UpdateException('به‌روزرسانی پوشهٔ نصب ناموفق بود', detail: '$e');
      }
    } else {
      // Not writable (e.g. installed under /opt): install for the current user.
      final home = homeOverride ?? EnvCompat.nonEmpty('HOME') ?? '';
      if (home.isEmpty) {
        throw const UpdateException('پوشهٔ نصب قابل نوشتن نیست و پوشهٔ خانه (HOME) پیدا نشد.');
      }
      targetDir = Directory(p.join(home, '.local', 'share', 'VoiceAccept-bin'));
      note = 'پوشهٔ نصب فعلی قابل نوشتن نبود؛ نسخهٔ جدید در ${targetDir.path} نصب شد. '
          'برای اجرا از میان‌بر یا فایل اجرایی جدید استفاده کنید.';
      try {
        if (await targetDir.exists()) await targetDir.delete(recursive: true);
        await _copyDirectory(stagedBinDir, targetDir);
      } catch (e) {
        throw UpdateException('نصب به‌روزرسانی در پوشهٔ کاربر ناموفق بود', detail: '$e');
      }
    }

    final newExe = p.join(targetDir.path, exeName);
    try {
      final stat = File(newExe).statSync();
      // Make sure the new executable stays executable on Linux.
      final mode = stat.mode;
      if (mode & 0x49 == 0) {
        await Process.run('chmod', ['+x', newExe]);
      }
    } catch (_) {}

    try {
      if (onLinuxInstalled != null) {
        await onLinuxInstalled!(newExe);
      } else {
        // Refresh the application menu entry so it points at the new binary.
        await DesktopShortcutManager(executablePathOverride: newExe).create();
      }
    } catch (_) {}

    try {
      await spawn(newExe, const [], workingDirectory: targetDir.path, detached: true);
    } catch (e) {
      throw UpdateException('اجرای نسخهٔ جدید ناموفق بود؛ فایل جدید در $newExe آماده است', detail: '$e');
    }
    scheduleMicrotask(() => exitApp(0));
    return ApplyOutcome(
      ok: true,
      shouldExit: true,
      message: note.isNotEmpty
          ? '$note نسخهٔ جدید اجرا شد.'
          : 'نسخهٔ جدید نصب و اجرا شد؛ این پنجره بسته می‌شود.',
    );
  }

  Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(recursive: true, followLinks: false)) {
      final relative = p.relative(entity.path, from: source.path);
      final dest = p.join(target.path, relative);
      if (entity is Directory) {
        await Directory(dest).create(recursive: true);
      } else if (entity is File) {
        await File(dest).parent.create(recursive: true);
        await entity.copy(dest);
      } else if (entity is Link) {
        try {
          await Link(dest).create(await entity.target());
        } catch (_) {}
      }
    }
  }

  static String _safeVersion(String tag) => tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}

/// Android side of the updater: hands the verified APK to `SystemBridge` via
/// the existing `com.parsgrand.voiceaccept/system` MethodChannel.
class AndroidApkInstaller {
  AndroidApkInstaller._();

  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/system');

  static Future<Map<String, Object?>> install(String apkPath) async {
    try {
      final map = await _channel.invokeMethod<Map>('installApk', {'path': apkPath});
      return (map ?? const {}).cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'message': 'پل نصب اندروید در دسترس نیست'};
    } on PlatformException catch (e) {
      return {'ok': false, 'message': e.message ?? 'خطای نصب‌کننده', 'detail': e.details?.toString() ?? ''};
    } catch (e) {
      return {'ok': false, 'message': '$e'};
    }
  }
}
