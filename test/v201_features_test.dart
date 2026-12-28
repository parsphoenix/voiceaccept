import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/desktop_audio_decoder.dart';
import 'package:voiceaccept/audio/desktop_audio_player.dart';
import 'package:voiceaccept/audio/desktop_mic_recorder.dart';
import 'package:voiceaccept/core/env_compat.dart';
import 'package:voiceaccept/hf_hub/curated_packs.dart';
import 'package:voiceaccept/inference/desktop_engine_status.dart';
import 'package:voiceaccept/inference/desktop_model_policy.dart';
import 'package:voiceaccept/inference/desktop_native_engines.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/app_paths.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';
import 'package:voiceaccept/system_integration/desktop_integration.dart';
import 'package:voiceaccept/system_integration/desktop_shortcut_manager.dart';
import 'package:voiceaccept/system_integration/desktop_tools.dart';
import 'package:voiceaccept/update/app_version.dart';
import 'package:voiceaccept/update/semver.dart';
import 'package:voiceaccept/update/update_models.dart';
import 'package:voiceaccept/update/update_service.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/update_provider.dart';

// ---------------------------------------------------------------------------
// Fakes
// ---------------------------------------------------------------------------

class _FakeProcess implements Process {
  final StreamController<List<int>> stdoutC = StreamController<List<int>>();
  final StreamController<List<int>> stderrC = StreamController<List<int>>();
  final StreamController<List<int>> stdinC = StreamController<List<int>>();
  final Completer<int> exitC = Completer<int>();
  bool killed = false;
  ProcessSignal? lastSignal;
  late final IOSink _stdin = IOSink(_NullSink());

  @override
  Stream<List<int>> get stdout => stdoutC.stream;

  @override
  Stream<List<int>> get stderr => stderrC.stream;

  @override
  IOSink get stdin => _stdin;

  @override
  Future<int> get exitCode => exitC.future;

  @override
  int get pid => 4242;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    lastSignal = signal;
    if (!exitC.isCompleted) exitC.complete(-15);
    return true;
  }

  void exit(int code) {
    if (!exitC.isCompleted) exitC.complete(code);
  }

  Future<void> closeStreams() async {
    try {
      await stdoutC.close();
    } catch (_) {}
    try {
      await stderrC.close();
    } catch (_) {}
  }
}

class _NullSink implements StreamConsumer<List<int>> {
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    try {
      await stream.drain<void>();
    } catch (_) {}
  }

  @override
  Future<void> close() async {}
}

class _FakeUpdateService extends UpdateService {
  UpdateState Function()? onCheck;
  Future<UpdateState> Function(ReleaseInfo release, ReleaseAsset asset)? onDownload;
  ApplyOutcome Function(UpdateState state)? onApply;
  int checkCalls = 0;
  int downloadCalls = 0;
  int applyCalls = 0;

  _FakeUpdateService()
      : super(
          support: DesktopPlatformSupport.linux,
          toolchain: DesktopToolchain.empty,
          exitApp: (_) {},
        );

  @override
  Future<UpdateState> check({
    String currentVersion = AppVersion.version,
    UpdateState previous = const UpdateState(),
    Duration timeout = const Duration(seconds: 12),
  }) async {
    checkCalls++;
    return onCheck!();
  }

  @override
  Future<UpdateState> downloadAndVerify(
    ReleaseInfo release,
    ReleaseAsset asset, {
    void Function(int received, int total)? onProgress,
    UpdateState previous = const UpdateState(),
    String currentVersion = AppVersion.version,
  }) async {
    downloadCalls++;
    onProgress?.call(50, 100);
    onProgress?.call(100, 100);
    return (await onDownload!(release, asset)).copyWith(
      phase: UpdatePhase.ready,
      stagedPath: '/tmp/staged.zip',
      verifiedSha256: _hex64('a'),
      progress: 1.0,
    );
  }

  @override
  Future<ApplyOutcome> apply(UpdateState state) async {
    applyCalls++;
    return onApply!(state);
  }
}

const _releaseJson = '''
{
  "tag_name": "v2.0.2",
  "name": "VoiceAccept v2.0.2",
  "body": "رفع کرش و به‌روزرسانی خودکار",
  "published_at": "2026-12-29T10:00:00Z",
  "assets": [
    {"name": "VoiceAccept-v2.0.2-windows-x64.zip", "size": 30000000, "browser_download_url": "https://example.com/win.zip"},
    {"name": "VoiceAccept-v2.0.2-linux-x64.tar.gz", "size": 25000000, "browser_download_url": "https://example.com/linux.tar.gz"},
    {"name": "VoiceAccept-v2.0.2-release.apk", "size": 42000000, "browser_download_url": "https://example.com/app.apk"},
    {"name": "SHA256SUMS.txt", "size": 300, "browser_download_url": "https://example.com/SHA256SUMS.txt"}
  ]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('va201_');
  });
  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  // -------------------------------------------------------------------------
  // 1. Version + release/asset/semver/checksum logic
  // -------------------------------------------------------------------------
  group('v2.0.1 version & update logic', () {
    test('AppVersion matches pubspec.yaml (2.0.1+15) and About screen text', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: ${AppVersion.version}+${AppVersion.build}'));
      expect(AppVersion.full, '2.0.1+15');
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.0.1'));
      expect(settings, contains('نسخهٔ 2.0.1 (build 15)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,0,1,15'));
      expect(rc, contains('#define VERSION_AS_STRING "2.0.1"'));
    });

    test('SemVer parses tags, build metadata and pre-releases', () {
      expect(SemVer.parse('v2.0.1'), const SemVer(2, 0, 1));
      expect(SemVer.parse('2.0.1+15'), const SemVer(2, 0, 1, build: 15));
      expect(SemVer.parse('V2.3'), const SemVer(2, 3, 0));
      expect(SemVer.parse('2.0.1-rc.1')?.isPrerelease, isTrue);
      expect(SemVer.parse('not-a-version'), isNull);
      expect(SemVer.parse('v1.2.3.4'), isNull);
      expect(SemVer.parse(''), isNull);
      expect(SemVer.parse(null), isNull);
      // build metadata ignored in ordering
      expect(SemVer.parse('2.0.1+15')!.compareTo(SemVer.parse('v2.0.1')!), 0);
      expect(SemVer.parse('v2.0.2')!.isNewerThan(SemVer.parse('2.0.1+15')!), isTrue);
      expect(SemVer.parse('v2.0.1')!.isNewerThan(SemVer.parse('2.0.1+15')!), isFalse);
      expect(SemVer.parse('2.0.1')!.isNewerThan(SemVer.parse('2.0.1-rc.1')!), isTrue);
      expect(SemVer.parse('2.0.1-rc.1')!.isNewerThan(SemVer.parse('2.0.1-rc.2')!), isFalse);
      expect(SemVer.parse('2.0.1-alpha.1')!.isNewerThan(SemVer.parse('2.0.1-alpha.beta')!), isFalse);
    });

    test('VersionComparator.isUpdateAvailable edge cases', () {
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1+15', latestTag: 'v2.0.1'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'v2.0.2'), isTrue);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'v2.1.0'), isTrue);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'v3.0.0'), isTrue);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'v2.0.0'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'v2.0.1-beta'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: null), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1', latestTag: 'garbage'), isFalse);
    });

    test('ReleaseInfo parses GitHub JSON: tag, notes, date, assets, checksums', () {
      final release = ReleaseInfo.fromJson((jsonDecode(_releaseJson) as Map).cast<String, Object?>());
      expect(release, isNotNull);
      expect(release!.tagName, 'v2.0.2');
      expect(release.version, const SemVer(2, 0, 2));
      expect(release.notes, contains('به‌روزرسانی خودکار'));
      expect(release.publishedAt, isNotNull);
      expect(release.assets.length, 4);
      expect(release.checksumsAsset?.name, 'SHA256SUMS.txt');
      expect(release.assetFor('windows')?.name, 'VoiceAccept-v2.0.2-windows-x64.zip');
      expect(release.assetFor('linux')?.name, 'VoiceAccept-v2.0.2-linux-x64.tar.gz');
      expect(release.assetFor('android')?.name, 'VoiceAccept-v2.0.2-release.apk');
      // round-trip through the cache JSON
      final cached = ReleaseInfo.fromJson(release.toJson());
      expect(cached?.tagName, 'v2.0.2');
      // missing tag → null
      expect(ReleaseInfo.fromJson(const {'assets': []}), isNull);
    });

    test('asset selection handles tagged + legacy names and ignores debug/text files', () {
      final tagged = [
        const ReleaseAsset(name: 'VoiceAccept-v2.0.1-windows-x64.zip', sizeBytes: 10, downloadUrl: 'u'),
        const ReleaseAsset(name: 'VoiceAccept-v2.0.1-linux-x64.tar.gz', sizeBytes: 10, downloadUrl: 'u'),
        const ReleaseAsset(name: 'VoiceAccept-v2.0.1-release.apk', sizeBytes: 20, downloadUrl: 'u'),
        const ReleaseAsset(name: 'SHA256SUMS.txt', sizeBytes: 1, downloadUrl: 'u'),
      ];
      expect(UpdateAssetSelector.select(tagged, 'windows')?.name, 'VoiceAccept-v2.0.1-windows-x64.zip');
      expect(UpdateAssetSelector.select(tagged, 'linux')?.name, 'VoiceAccept-v2.0.1-linux-x64.tar.gz');
      expect(UpdateAssetSelector.select(tagged, 'android')?.name, 'VoiceAccept-v2.0.1-release.apk');
      expect(UpdateAssetSelector.select(tagged, 'macos'), isNull);

      final legacy = [
        const ReleaseAsset(name: 'VoiceAccept-debug.apk', sizeBytes: 99, downloadUrl: 'u'),
        const ReleaseAsset(name: 'VoiceAccept-release.apk', sizeBytes: 50, downloadUrl: 'u'),
        const ReleaseAsset(name: 'VoiceAccept-windows-x64.zip', sizeBytes: 60, downloadUrl: 'u'),
        const ReleaseAsset(name: 'VoiceAccept-linux-x64.tar.gz', sizeBytes: 60, downloadUrl: 'u'),
      ];
      expect(UpdateAssetSelector.select(legacy, 'android')?.name, 'VoiceAccept-release.apk');
      expect(UpdateAssetSelector.select(legacy, 'windows')?.name, 'VoiceAccept-windows-x64.zip');
      expect(UpdateAssetSelector.select(legacy, 'linux')?.name, 'VoiceAccept-linux-x64.tar.gz');
      expect(UpdateAssetSelector.platformKey(operatingSystem: 'windows'), 'windows');
      expect(UpdateAssetSelector.platformKey(operatingSystem: 'linux'), 'linux');
      expect(UpdateAssetSelector.platformKey(operatingSystem: 'android'), 'android');
      expect(UpdateAssetSelector.select(const [], 'linux'), isNull);
    });

    test('ChecksumManifest parses sha256sum output (two spaces, *, ./path, CRLF) and UpdateVerifier rejects mismatch', () {
      final hashA = _hex64('a');
      final hashB = _hex64('b');
      final manifest = ChecksumManifest.parse(
          '# comment\n$hashA  VoiceAccept-v2.0.1-windows-x64.zip\r\n'
          '${hashB.toUpperCase()} *./VoiceAccept-v2.0.1-linux-x64.tar.gz\n'
          'garbage line\n');
      expect(manifest, isNotNull);
      expect(manifest!.hashFor('VoiceAccept-v2.0.1-windows-x64.zip'), hashA);
      expect(manifest.hashFor('VoiceAccept-v2.0.1-linux-x64.tar.gz'), hashB);
      expect(manifest.hashFor('C:\\tmp\\VoiceAccept-v2.0.1-windows-x64.zip'), hashA);
      expect(manifest.hashFor('missing.zip'), isNull);
      expect(ChecksumManifest.parse('no hashes here'), isNull);

      expect(UpdateVerifier.verifySha256(assetName: 'a.zip', expected: hashA.toUpperCase(), actual: hashA), isTrue);
      expect(
        () => UpdateVerifier.verifySha256(assetName: 'a.zip', expected: hashA, actual: hashB),
        throwsA(isA<UpdateException>().having((e) => e.toString(), 'text', contains('مطابقت ندارد'))),
      );
      expect(
        () => UpdateVerifier.verifySha256(assetName: 'a.zip', expected: null, actual: hashA),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('SHA256SUMS'))),
      );
    });

    test('AppSettings persists the new update toggles and defaults are on', () {
      const d = AppSettings();
      expect(d.updateCheckOnStartup, isTrue);
      expect(d.updateAutoApply, isTrue);
      final changed = d.copyWith(updateCheckOnStartup: false, updateAutoApply: false);
      final restored = AppSettings.fromJson(changed.toJson());
      expect(restored.updateCheckOnStartup, isFalse);
      expect(restored.updateAutoApply, isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // 2. UpdateService download + verify + apply
  // -------------------------------------------------------------------------
  group('v2.0.1 UpdateService', () {
    test('check() parses a mocked GitHub response and compares versions', () async {
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        clientFactory: () =>
            MockClient((request) async => http.Response.bytes(utf8.encode(_releaseJson), 200)),
      );
      final state = await service.check(currentVersion: '2.0.1');
      expect(state.phase, UpdatePhase.available);
      expect(state.release?.tagName, 'v2.0.2');
      expect(state.asset?.name, isNotNull);
      // cached state survives a reload
      final cached = await UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
      ).loadCached();
      expect(cached?.release?.tagName, 'v2.0.2');
    });

    test('check() reports HTTP errors verbatim and never pretends success', () async {
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        clientFactory: () => MockClient((request) async => http.Response('rate limited', 403)),
      );
      await expectLater(
        () => service.check(currentVersion: '2.0.1'),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('403'))),
      );
    });

    test('downloadAndVerify verifies SHA-256 against SHA256SUMS.txt and stages the file', () async {
      final bytes = utf8.encode('fake-update-binary');
      final hash = sha256.convert(bytes).toString();
      var release = ReleaseInfo.fromJson((jsonDecode(_releaseJson) as Map).cast<String, Object?>())!;
      final baseAsset = release.assetFor('linux')!;
      final asset = ReleaseAsset(name: baseAsset.name, sizeBytes: bytes.length, downloadUrl: baseAsset.downloadUrl);
      release = ReleaseInfo(tagName: release.tagName, assets: [asset, release.checksumsAsset!]);
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        clientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('SHA256SUMS.txt')) {
            return http.Response('$hash  ${asset.name}\n', 200);
          }
          return http.Response.bytes(bytes, 200);
        }),
      );
      final progress = <double>[];
      final ready = await service.downloadAndVerify(release, asset, onProgress: (r, t) {
        if (t > 0) progress.add(r / t);
      });
      expect(ready.phase, UpdatePhase.ready);
      expect(ready.verifiedSha256, hash);
      expect(ready.stagedPath, isNotNull);
      expect(File(ready.stagedPath!).existsSync(), isTrue);
      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
    });

    test('downloadAndVerify deletes the file and throws on SHA-256 mismatch', () async {
      final bytes = utf8.encode('tampered');
      var release = ReleaseInfo.fromJson((jsonDecode(_releaseJson) as Map).cast<String, Object?>())!;
      final baseAsset = release.assetFor('windows')!;
      final asset = ReleaseAsset(name: baseAsset.name, sizeBytes: bytes.length, downloadUrl: baseAsset.downloadUrl);
      release = ReleaseInfo(tagName: release.tagName, assets: [asset, release.checksumsAsset!]);
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        clientFactory: () => MockClient((request) async {
          if (request.url.path.endsWith('SHA256SUMS.txt')) {
            return http.Response('${_hex64('f')}  ${asset.name}\n', 200);
          }
          return http.Response.bytes(bytes, 200);
        }),
      );
      await expectLater(
        () => service.downloadAndVerify(release, asset),
        throwsA(isA<UpdateException>().having((e) => e.toString(), 'text', contains('مطابقت ندارد'))),
      );
      final updatesDir = Directory(p.join(tmp.path, 'updates'));
      final leftovers = updatesDir.existsSync()
          ? updatesDir.listSync().where((e) => e.path.contains(asset.name)).toList()
          : <FileSystemEntity>[];
      expect(leftovers, isEmpty, reason: 'بررسی‌نشده/نامعتبر نباید باقی بماند');
    });

    test('downloadAndVerify refuses a release without SHA256SUMS.txt', () async {
      const release = ReleaseInfo(tagName: 'v9.9.9', assets: [
        ReleaseAsset(name: 'VoiceAccept-v9.9.9-linux-x64.tar.gz', sizeBytes: 1, downloadUrl: 'https://e/x'),
      ]);
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        clientFactory: () => MockClient((request) async => http.Response('unexpected', 200)),
      );
      await expectLater(
        () => service.downloadAndVerify(release, release.assets.first),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('SHA256SUMS'))),
      );
    });

    test('Windows apply extracts ZIP (Zip-Slip safe) and launches voiceaccept_updater.exe', () async {
      // Build a zip with voiceaccept.exe + data/app.so + a traversal entry.
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('voiceaccept.exe', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('data/app.so', [4, 5, 6]))
        ..addFile(ArchiveFile.bytes('data/flutter_assets/a.txt', utf8.encode('hi')));
      final zipBytes = ZipEncoder().encodeBytes(archive);
      final zipPath = p.join(tmp.path, 'VoiceAccept-v2.0.2-windows-x64.zip');
      await File(zipPath).writeAsBytes(zipBytes);

      final installDir = Directory(p.join(tmp.path, 'install'))..createSync();
      await File(p.join(installDir.path, 'voiceaccept.exe')).writeAsString('old');
      await File(p.join(installDir.path, 'voiceaccept_updater.exe')).writeAsString('updater');

      final spawned = <List<String>>[];
      var exitCode = -1;
      final service = UpdateService(
        support: DesktopPlatformSupport.windows,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        executablePathOverride: p.join(installDir.path, 'voiceaccept.exe'),
        currentPid: 1234,
        exitApp: (code) => exitCode = code,
        spawn: (exe, args, {String? workingDirectory, bool detached = false}) async {
          spawned.add([exe, ...args]);
          return _FakeProcess();
        },
      );
      final state = UpdateState(
        phase: UpdatePhase.ready,
        release: const ReleaseInfo(tagName: 'v2.0.2'),
        stagedPath: zipPath,
      );
      final outcome = await service.apply(state);
      await Future<void>.delayed(Duration.zero);
      expect(outcome.ok, isTrue);
      expect(outcome.shouldExit, isTrue);
      expect(spawned.length, 1);
      expect(spawned.first.first, p.join(installDir.path, 'voiceaccept_updater.exe'));
      expect(spawned.first, containsAll(['--pid', '1234', '--source', '--target', installDir.path]));
      expect(exitCode, 0);
      final stagedDir = spawned.first[spawned.first.indexOf('--source') + 1];
      expect(File(p.join(stagedDir, 'voiceaccept.exe')).existsSync(), isTrue);
      expect(File(p.join(stagedDir, 'data', 'app.so')).existsSync(), isTrue);

      // Zip-Slip entry is rejected.
      final evil = Archive()..addFile(ArchiveFile.bytes('../evil.txt', [1]));
      final evilZip = ZipEncoder().encodeBytes(evil);
      final evilStage = Directory(p.join(tmp.path, 'evil_stage'))..createSync();
      await expectLater(
        () => UpdateService.extractZipToDirectory(ZipDecoder().decodeBytes(evilZip), evilStage),
        throwsA(isA<UpdateException>()),
      );
      expect(File(p.join(tmp.path, 'evil.txt')).existsSync(), isFalse);
    });

    test('Windows apply reports honestly when voiceaccept_updater.exe is missing', () async {
      final archive = Archive()..addFile(ArchiveFile.bytes('voiceaccept.exe', [1, 2, 3]));
      final zipPath = p.join(tmp.path, 'upd.zip');
      await File(zipPath).writeAsBytes(ZipEncoder().encodeBytes(archive));
      final installDir = Directory(p.join(tmp.path, 'install2'))..createSync();
      final service = UpdateService(
        support: DesktopPlatformSupport.windows,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        executablePathOverride: p.join(installDir.path, 'voiceaccept.exe'),
        exitApp: (_) {},
      );
      await expectLater(
        () => service.apply(UpdateState(
          phase: UpdatePhase.ready,
          release: const ReleaseInfo(tagName: 'v2.0.2'),
          stagedPath: zipPath,
        )),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('voiceaccept_updater.exe'))),
      );
    });

    test('Linux apply swaps the install dir, relaunches the new binary and exits', () async {
      final installDir = Directory(p.join(tmp.path, 'opt', 'voiceaccept-linux-x64'))..createSync(recursive: true);
      await File(p.join(installDir.path, 'voiceaccept')).writeAsString('old-bin');
      File(p.join(installDir.path, 'lib', 'libvoicewhisper.so')).createSync(recursive: true);
      final tarPath = p.join(tmp.path, 'VoiceAccept-v2.0.2-linux-x64.tar.gz');
      await File(tarPath).writeAsString('fake-tar');
      // Prepare the extracted tree that the fake `tar` will copy.
      final prepared = Directory(p.join(tmp.path, 'prepared', 'voiceaccept-linux-x64'))..createSync(recursive: true);
      await File(p.join(prepared.path, 'voiceaccept')).writeAsString('new-bin');
      File(p.join(prepared.path, 'lib', 'libvoicetinyasr.so')).createSync(recursive: true);

      final spawned = <String>[];
      var exitCode = -1;
      String? newExeArg;
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        executablePathOverride: p.join(installDir.path, 'voiceaccept'),
        isWritable: (_) => true,
        exitApp: (code) => exitCode = code,
        onLinuxInstalled: (newExe) async => newExeArg = newExe,
        tarRunner: (args) async {
          final dest = Directory(args[args.indexOf('-C') + 1]);
          await _copyDir(prepared, dest);
          return 0;
        },
        spawn: (exe, args, {String? workingDirectory, bool detached = false}) async {
          spawned.add(exe);
          return _FakeProcess();
        },
      );
      final outcome = await service.apply(UpdateState(
        phase: UpdatePhase.ready,
        release: const ReleaseInfo(tagName: 'v2.0.2'),
        stagedPath: tarPath,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(outcome.ok, isTrue);
      expect(spawned, [p.join(installDir.path, 'voiceaccept')]);
      expect(File(p.join(installDir.path, 'voiceaccept')).readAsStringSync(), 'new-bin');
      expect(File(p.join(installDir.path, 'lib', 'libvoicetinyasr.so')).existsSync(), isTrue);
      expect(newExeArg, p.join(installDir.path, 'voiceaccept'));
      expect(exitCode, 0);
    });

    test('Linux apply falls back to ~/.local/share/VoiceAccept-bin when the install dir is read-only', () async {
      final installDir = Directory(p.join(tmp.path, 'readonly'))..createSync(recursive: true);
      await File(p.join(installDir.path, 'voiceaccept')).writeAsString('old');
      final tarPath = p.join(tmp.path, 'upd.tar.gz');
      await File(tarPath).writeAsString('fake');
      final prepared = Directory(p.join(tmp.path, 'prep2', 'voiceaccept-linux-x64'))..createSync(recursive: true);
      await File(p.join(prepared.path, 'voiceaccept')).writeAsString('new');
      final home = Directory(p.join(tmp.path, 'home'))..createSync();
      final spawned = <String>[];
      final service = UpdateService(
        support: DesktopPlatformSupport.linux,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        executablePathOverride: p.join(installDir.path, 'voiceaccept'),
        installDirOverride: installDir.path,
        homeOverride: home.path,
        isWritable: (_) => false,
        exitApp: (_) {},
        onLinuxInstalled: (_) async {},
        tarRunner: (args) async {
          await _copyDir(prepared, Directory(args[args.indexOf('-C') + 1]));
          return 0;
        },
        spawn: (exe, args, {String? workingDirectory, bool detached = false}) async {
          spawned.add(exe);
          return _FakeProcess();
        },
      );
      final outcome = await service.apply(UpdateState(
        phase: UpdatePhase.ready,
        release: const ReleaseInfo(tagName: 'v2.0.2'),
        stagedPath: tarPath,
      ));
      expect(outcome.ok, isTrue);
      expect(outcome.message, contains('VoiceAccept-bin'));
      expect(spawned.single, p.join(home.path, '.local', 'share', 'VoiceAccept-bin', 'voiceaccept'));
      expect(File(p.join(installDir.path, 'voiceaccept')).readAsStringSync(), 'old');
    });

    test('Android apply forwards the APK path to the system installer and reports refusal verbatim', () async {
      String? installedPath;
      final okService = UpdateService(
        support: DesktopPlatformSupport.android,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        androidInstaller: (path) async {
          installedPath = path;
          return {'ok': true, 'message': 'صفحهٔ نصب باز شد'};
        },
      );
      final apk = File(p.join(tmp.path, 'app.apk'))..writeAsStringSync('apk');
      final outcome = await okService.apply(UpdateState(
        phase: UpdatePhase.ready,
        release: const ReleaseInfo(tagName: 'v2.0.2'),
        stagedPath: apk.path,
      ));
      expect(outcome.ok, isTrue);
      expect(installedPath, apk.path);
      expect(outcome.shouldExit, isFalse);

      final failing = UpdateService(
        support: DesktopPlatformSupport.android,
        toolchain: DesktopToolchain.empty,
        appDataDirProvider: () async => tmp,
        androidInstaller: (path) async => {'ok': false, 'message': 'اجازهٔ نصب ناشناس روشن نیست'},
      );
      await expectLater(
        () => failing.apply(UpdateState(
          phase: UpdatePhase.ready,
          release: const ReleaseInfo(tagName: 'v2.0.2'),
          stagedPath: apk.path,
        )),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('اجازهٔ نصب'))),
      );
    });

    test('UpdateController state machine: available → downloading → ready → applied, and error path', () async {
      final fake = _FakeUpdateService();
      final release = ReleaseInfo.fromJson((jsonDecode(_releaseJson) as Map).cast<String, Object?>())!;
      final asset = release.assetFor('linux')!;
      final container = ProviderContainer(overrides: [
        initialSettingsProvider.overrideWithValue(const AppSettings(updateAutoApply: false)),
        updateServiceProvider.overrideWithValue(fake),
      ]);
      addTearDown(container.dispose);
      final notifier = container.read(updateControllerProvider.notifier);

      fake.onCheck = () => UpdateState(
            phase: UpdatePhase.available,
            currentVersion: AppVersion.version,
            release: release,
            asset: asset,
            lastCheckedAt: DateTime.now(),
          );
      fake.onDownload = (r, a) async => UpdateState(phase: UpdatePhase.downloading, release: r, asset: a);
      fake.onApply = (_) => const ApplyOutcome(ok: true, message: 'انجام شد');

      final afterCheck = await notifier.checkNow();
      expect(afterCheck.phase, UpdatePhase.available);
      expect(fake.checkCalls, 1);
      expect(fake.downloadCalls, 0, reason: 'autoApply=false → only notify');

      await notifier.downloadAndApply();
      final finalState = container.read(updateControllerProvider);
      expect(fake.downloadCalls, 1);
      expect(fake.applyCalls, 1);
      expect(finalState.phase, UpdatePhase.applied);
      expect(finalState.verifiedSha256, _hex64('a'));
      expect(finalState.message, 'انجام شد');

      // Error path keeps the real error verbatim.
      fake.onCheck = () => throw const UpdateException('بررسی ناموفق', detail: 'socket refused');
      final failed = await notifier.checkNow();
      expect(failed.phase, UpdatePhase.failed);
      expect(failed.error, contains('socket refused'));
    });
  });

  // -------------------------------------------------------------------------
  // 3. Desktop mic recorder crash guards (item 1)
  // -------------------------------------------------------------------------
  group('v2.0.1 DesktopMicRecorder crash guards', () {
    DesktopToolchain winTools() => const DesktopToolchain(
          ffmpegPath: r'C:\tools\ffmpeg.exe',
          ffplayPath: r'C:\tools\ffplay.exe',
          ffprobePath: r'C:\tools\ffprobe.exe',
        );

    test('Pcm16Packetizer never throws on empty/odd/garbage input and flushes the tail', () {
      final p = Pcm16Packetizer();
      expect(p.add(const []), isEmpty);
      expect(p.add([1]), isEmpty); // single odd byte buffered
      expect(p.add([2]), isEmpty); // now 1 sample, still < 800
      final tail = p.flush();
      expect(tail, isNotNull);
      expect(tail!.samples.length, 1);
      expect(p.flush(), isNull);
      // garbage sized frame: 1600 bytes = exactly one packet
      final frames = List<int>.generate(1600, (i) => i % 256);
      final packets = p.add(frames);
      expect(packets.length, 1);
      expect(packets.first.samples.length, 800);
      expect(packets.first.rms.isFinite, isTrue);
    });

    test('ffmpeg capture args include -nostdin and the dshow device', () {
      final args = DesktopMicRecorder.ffmpegCaptureArgs(inputFormat: 'dshow', inputDevice: 'audio=Microphone (Realtek)');
      expect(args, contains('-nostdin'));
      expect(args, contains('audio=Microphone (Realtek)'));
      expect(args.last, '-');
      final win = DesktopMicRecorder.ffmpegCaptureArgs(inputFormat: 'dshow', inputDevice: 'Mic');
      expect(win, containsAll(['-f', 'dshow', '-i', 'audio=Mic', '-ac', '1', '-ar', '16000']));
    });

    test('missing ffmpeg / missing device give honest Persian errors instead of crashing', () async {
      final noTool = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: DesktopToolchain.empty,
        windowsDeviceOverride: 'Mic',
      );
      await expectLater(
        noTool.start,
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('ffmpeg'))),
      );

      final noDevice = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        processLauncher: (exe, args) async => _FakeProcess(), // probe returns no device
      );
      await expectLater(
        noDevice.start,
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('دستگاه ورودی'))),
      );

      final disabled = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        enabled: false,
      );
      await expectLater(disabled.start, throwsA(isA<AudioCaptureException>()));
    });

    test('garbage stdout chunks never throw and the packet stream stays alive', () async {
      final proc = _FakeProcess();
      final rec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        windowsDeviceOverride: 'Mic',
        processLauncher: (exe, args) async => proc,
      );
      final packets = <AudioCapturePacket>[];
      final errors = <Object>[];
      final sub = rec.packets.listen(packets.add, onError: errors.add);
      await rec.start();
      expect(rec.isRunning, isTrue);
      // Garbage, an odd-sized chunk, a huge zero chunk and garbage binary.
      proc.stdoutC.add([0xFF]);
      proc.stdoutC.add(List<int>.generate(1023, (i) => i % 7));
      proc.stdoutC.add(Uint8List(3200));
      proc.stdoutC.add(Uint8List.fromList(List<int>.generate(7, (i) => i * 3 % 256)));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(errors, isEmpty);
      expect(packets, isNotEmpty);
      await rec.stop();
      await sub.cancel();
      await proc.closeStreams();
      await rec.dispose();
    });

    test('non-zero process exit surfaces one clear error and stops the recorder', () async {
      final proc = _FakeProcess();
      final rec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        windowsDeviceOverride: 'Mic',
        processLauncher: (exe, args) async => proc,
      );
      final errors = <Object>[];
      final sub = rec.packets.listen((_) {}, onError: errors.add);
      await rec.start();
      proc.stderrC.add(utf8.encode('Could not find audio only device'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      proc.exit(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.isRunning, isFalse);
      expect(errors.length, 1);
      expect(errors.single.toString(), contains('کد 1'));
      expect(errors.single.toString(), contains('Could not find audio only device'));
      await sub.cancel();
      await proc.closeStreams();
      await rec.dispose();
    });

    test('rapid start/stop/start: the stale process exit does not corrupt the new session', () async {
      final p1 = _FakeProcess();
      final p2 = _FakeProcess();
      var launches = 0;
      final rec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        windowsDeviceOverride: 'Mic',
        processLauncher: (exe, args) async => (launches++ == 0) ? p1 : p2,
      );
      final errors = <Object>[];
      final sub = rec.packets.listen((_) {}, onError: errors.add);
      await rec.start();
      await rec.stop();
      await rec.stop(); // double stop is a no-op
      await rec.start();
      expect(rec.isRunning, isTrue);
      p1.exit(1); // stale exit callback from the previous process
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.isRunning, isTrue, reason: 'the old process exiting must not stop the new run');
      expect(errors, isEmpty);
      p2.stdoutC.add(Uint8List(1600));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await rec.stop();
      await sub.cancel();
      await p1.closeStreams();
      await p2.closeStreams();
      await rec.dispose();
    });

    test('dispose is idempotent and closes the stream exactly once', () async {
      final proc = _FakeProcess();
      final rec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        windowsDeviceOverride: 'Mic',
        processLauncher: (exe, args) async => proc,
      );
      await rec.start();
      await rec.dispose();
      await rec.dispose();
      expect(rec.isDisposed, isTrue);
      expect(rec.isRunning, isFalse);
      await expectLater(rec.start(), throwsA(isA<AudioCaptureException>()));
      await proc.closeStreams();
    });

    test('stream error on stdout becomes an honest recorder failure, not an unhandled error', () async {
      final proc = _FakeProcess();
      final rec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: winTools(),
        windowsDeviceOverride: 'Mic',
        processLauncher: (exe, args) async => proc,
      );
      final errors = <Object>[];
      final sub = rec.packets.listen((_) {}, onError: errors.add);
      await rec.start();
      proc.stdoutC.addError(StateError('broken pipe'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.isRunning, isFalse);
      expect(errors.length, 1);
      await sub.cancel();
      await proc.closeStreams();
      await rec.dispose();
    });

    test('AudioCaptureService.stop() on desktop before start does not construct a recorder', () async {
      final svc = AudioCaptureService(
        supportOverride: DesktopPlatformSupport.windows,
        toolchainOverride: DesktopToolchain.empty,
      );
      await svc.stop(); // must be a silent no-op
      expect(svc.isRunning, isFalse);
      await expectLater(
        svc.start(),
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('ffmpeg'))),
      );
    });

    test('WindowsAudioDeviceProbe parses ffmpeg list_devices output safely', () async {
      expect(
        WindowsAudioDeviceProbe.parseFirstAudioDevice(
            '[dshow @ 000] "Microphone (Realtek(R) Audio)" (audio)\n  Alternative name "..."'),
        'Microphone (Realtek(R) Audio)',
      );
      expect(WindowsAudioDeviceProbe.parseFirstAudioDevice(''), isNull);
      expect(WindowsAudioDeviceProbe.parseFirstAudioDevice('no devices'), isNull);

      final probeProc = _FakeProcess();
      final found = await WindowsAudioDeviceProbe.firstAudioInput('ffmpeg',
          launcher: (exe, args) async {
        probeProc.stderrC.add(utf8.encode('[dshow @ 1]  "USB Mic" (audio)'));
        probeProc.exit(1);
        return probeProc;
      });
      expect(found, 'USB Mic');
    });
  });

  // -------------------------------------------------------------------------
  // 4. Env compat + toolchain discovery (Windows)
  // -------------------------------------------------------------------------
  group('v2.0.1 Windows environment & toolchain discovery', () {
    test('EnvCompat reads Windows env vars case-insensitively', () {
      final env = {'Path': r'C:\Windows', 'UserProfile': r'C:\Users\me', 'AppData': r'C:\Users\me\AppData\Roaming'};
      expect(EnvCompat.get('PATH', env: env, windows: true), r'C:\Windows');
      expect(EnvCompat.get('USERPROFILE', env: env, windows: true), r'C:\Users\me');
      expect(EnvCompat.nonEmpty('APPDATA', env: env, windows: true), isNotNull);
      expect(EnvCompat.get('PATH', env: env, windows: false), isNull);
    });

    test('DesktopPathsResolver resolves lowercase Windows env keys', () {
      final resolver = DesktopPathsResolver(
        env: {'userprofile': r'C:\Users\me', 'appdata': r'C:\Users\me\AppData\Roaming'},
        os: 'windows',
        dirExists: (_) => false,
      );
      expect(resolver.dataHome, r'C:\Users\me\AppData\Roaming');
    });

    test('DesktopToolchain finds bundled ffmpeg/ffplay/ffprobe beside the executable', () {
      final bin = Directory(p.join(tmp.path, 'app'))..createSync();
      final files = {
        p.join(bin.path, 'ffmpeg.exe'),
        p.join(bin.path, 'ffplay.exe'),
        p.join(bin.path, 'ffprobe.exe'),
      };
      final tools = DesktopToolchain.detect(
        pathEnv: '',
        windows: true,
        exists: files.contains,
        bundledDirectories: [bin.path],
      );
      expect(tools.ffmpegPath, p.join(bin.path, 'ffmpeg.exe'));
      expect(tools.ffplayPath, p.join(bin.path, 'ffplay.exe'));
      expect(tools.ffprobePath, p.join(bin.path, 'ffprobe.exe'));
    });
  });

  // -------------------------------------------------------------------------
  // 5. Audio formats / decoder / playback (item 3)
  // -------------------------------------------------------------------------
  group('v2.0.1 desktop audio formats & playback', () {
    test('format detection covers every Android-parity container', () {
      for (final ext in ['wav', 'mp3', 'm4a', 'aac', 'ogg', 'opus', 'flac', 'wma', 'webm', 'mp4', 'mkv', 'amr', 'aiff']) {
        expect(DesktopAudioFormat.detect('clip.$ext'), isNotNull, reason: ext);
        expect(DesktopAudioFormat.isSupported('clip.$ext'), isTrue, reason: ext);
      }
      expect(DesktopAudioFormat.detect('clip.wav'), 'wav');
      expect(DesktopAudioFormat.detect('CLIP.MP3'), 'mp3');
      expect(DesktopAudioFormat.detect('clip.txt'), isNull);
      expect(DesktopAudioFormat.detect('noext'), isNull);
      expect(DesktopAudioFormat.needsFfmpeg('a.wav'), isFalse);
      expect(DesktopAudioFormat.needsFfmpeg('a.mp3'), isTrue);
      expect(DesktopAudioFormat.needsFfmpeg('a.m4a'), isTrue);
      expect(DesktopAudioFormat.needsFfmpeg('a.webm'), isTrue);
    });

    test('header sniffing identifies wav/mp3/ogg/flac/m4a/webm/wma without a name', () {
      expect(DesktopAudioFormat.sniffHeader([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45]), 'wav');
      expect(DesktopAudioFormat.sniffHeader([0x49, 0x44, 0x33, 4]), 'mp3');
      expect(DesktopAudioFormat.sniffHeader([0xFF, 0xFB, 0x90, 0x00]), 'mp3');
      expect(DesktopAudioFormat.sniffHeader([0x4F, 0x67, 0x67, 0x53, 0]), 'ogg');
      expect(DesktopAudioFormat.sniffHeader([0x66, 0x4C, 0x61, 0x43, 0]), 'flac');
      expect(DesktopAudioFormat.sniffHeader([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D]), 'm4a');
      expect(DesktopAudioFormat.sniffHeader([0x1A, 0x45, 0xDF, 0xA3, 0]), 'webm');
      expect(DesktopAudioFormat.sniffHeader([0x30, 0x26, 0xB2, 0x75, 0]), 'wma');
      expect(DesktopAudioFormat.sniffHeader([1, 2]), isNull);
    });

    test('ffmpeg decode args are built with -nostdin and 16 kHz mono f32le', () {
      final args = DesktopAudioDecoder.ffmpegDecodeArgs('/tmp/a.mp3');
      expect(args, containsAll(['-nostdin', '-v', 'error', '-i', '/tmp/a.mp3', '-f', 'f32le', '-ac', '1', '-ar', '16000', '-']));
      expect(args.first, '-nostdin');
    });

    test('decodeWithFfmpeg decodes f32le PCM and returns honest errors on non-zero exit', () async {
      final samples = Float32List.fromList([0.25, -0.5, 0.75, 0.0]);
      final bytes = samples.buffer.asUint8List();
      final okProc = _FakeProcess();
      scheduleMicrotask(() {
        okProc.stdoutC.add(bytes);
        okProc.exit(0);
        okProc.closeStreams();
      });
      final decoded = await DesktopAudioDecoder.decodeWithFfmpeg('ffmpeg', '/tmp/a.mp3',
          launcher: (exe, args) async => okProc);
      expect(decoded.decoder, 'ffmpeg');
      expect(decoded.samples.length, 4);
      expect(decoded.samples[0], closeTo(0.25, 1e-5));
      expect(decoded.samples[2], closeTo(0.75, 1e-5));

      final badProc = _FakeProcess();
      scheduleMicrotask(() {
        badProc.stderrC.add(utf8.encode('Invalid data found when processing input'));
        badProc.exit(1);
        badProc.closeStreams();
      });
      await expectLater(
        () => DesktopAudioDecoder.decodeWithFfmpeg('ffmpeg', '/tmp/bad.mp3', launcher: (exe, args) async => badProc),
        throwsA(isA<DesktopAudioDecodeException>()
            .having((e) => e.detail ?? '', 'detail', contains('Invalid data found'))),
      );
    });

    test('DesktopAudioPlayer builds ffplay args, parses ffprobe duration and WAV header duration', () {
      final args = DesktopAudioPlayer.ffplayArgs('/tmp/a.ogg', startMs: 1500);
      expect(args, containsAll(['-nodisp', '-autoexit', '-loglevel', 'error', '-nostdin', '-ss', '1.500', '/tmp/a.ogg']));
      expect(DesktopAudioPlayer.ffplayArgs('/tmp/a.wav'), isNot(contains('-ss')));
      expect(DesktopAudioPlayer.parseFfprobeDurationSeconds('12.345000\n'), 12345);
      expect(DesktopAudioPlayer.parseFfprobeDurationSeconds('N/A'), -1);
      expect(DesktopAudioPlayer.parseFfprobeDurationSeconds(''), -1);

      // 1 second of 16 kHz 16-bit mono WAV
      final wav = _WavFixture.build(seconds: 1);
      expect(DesktopAudioFormat.wavDurationMs(Uint8List.fromList(wav)), closeTo(1000, 30));
      expect(DesktopAudioFormat.wavDurationMs(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('DesktopAudioPlayer returns -1 when ffplay/ffprobe are missing and reports position while playing', () async {
      final empty = DesktopAudioPlayer(
        toolchain: DesktopToolchain.empty,
        launcher: (exe, args) async => _FakeProcess(),
      );
      final wavFile = File(p.join(tmp.path, 'x.wav'))..writeAsBytesSync(_WavFixture.build(seconds: 1));
      expect(await empty.play(wavFile.path), -1);

      final proc = _FakeProcess();
      final player = DesktopAudioPlayer(
        toolchain: const DesktopToolchain(ffplayPath: 'ffplay', ffprobePath: 'ffprobe'),
        launcher: (exe, args) async => proc,
        probeRunner: (exe, args) async => 2000,
      );
      expect(await player.play(wavFile.path), 2000);
      expect(player.isPlaying, isTrue);
      expect(player.positionMs, greaterThanOrEqualTo(0));
      expect(await player.seek(500), 2000);
      await player.stop();
      expect(player.isPlaying, isFalse);
      await proc.closeStreams();
      await player.dispose();
    });
  });

  // -------------------------------------------------------------------------
  // 6. Desktop engines self-check + TinyASR model support (item 2)
  // -------------------------------------------------------------------------
  group('v2.0.1 desktop engines & TinyASR', () {
    test('DesktopEngineSelfCheck reports active/absent engines with real details', () async {
      final dir = Directory(p.join(tmp.path, 'bundle'))..createSync();
      final whisper = File(p.join(dir.path, 'voicewhisper.dll'))..writeAsStringSync('x');
      final tiny = File(p.join(dir.path, 'voicetinyasr.dll'))..writeAsStringSync('x');
      final result = await DesktopEngineSelfCheck.run(
        executablePath: p.join(dir.path, 'voiceaccept.exe'),
        platformOverride: 'windows',
        probe: (id, path) {
          if (id == 'whisper') return const EngineProbeResult.ok('whisper 1.9.6');
          if (id == 'tinyasr') return const EngineProbeResult.failed('LoadLibrary failed: 193');
          return const EngineProbeResult.ok('unused');
        },
      );
      expect(result.entry('whisper').active, isTrue);
      expect(result.entry('whisper').path, whisper.path);
      expect(result.entry('tinyasr').filePresent, isTrue);
      expect(result.entry('tinyasr').active, isFalse);
      expect(result.entry('tinyasr').detail, contains('193'));
      expect(result.entry('audiocpp').filePresent, isFalse);
      expect(result.entry('audiocpp').active, isFalse);
      expect(result.logLines.first, contains('whisper'));
      expect(result.summaryFa, contains('TinyASR: غیرفعال'));
      expect(describeDesktopEngineSelfCheck(result), contains('TinyASR'));
      expect(tiny.existsSync(), isTrue);
    });

    test('DesktopModelPolicy accepts TinyASR/audio.cpp only when the desktop FFI library exists', () {
      InstalledModel model(String runtime, String format, String path) => InstalledModel(
            id: runtime,
            displayName: 'm',
            path: path,
            format: format,
            runtime: runtime,
            sizeBytes: 10,
            installedAtMs: 0,
          );
      const withTiny = DesktopEngineLibraries(tinyAsrLib: '/app/libvoicetinyasr.so');
      const withAudio = DesktopEngineLibraries(audioCppLib: '/app/libvoiceaudiocpp.so');
      final tiny = model('tinyAsr', 'tzf', '/tmp/fa.tzf');
      final audio = model('audioCpp', 'gguf', '/tmp/tinyasr.gguf');
      expect(DesktopModelPolicy.rejectionFa(tiny, DesktopPlatformSupport.linux, libraries: withTiny), isNull);
      expect(DesktopModelPolicy.rejectionFa(tiny, DesktopPlatformSupport.linux, libraries: DesktopEngineLibraries.none),
          contains('فقط روی اندروید'));
      expect(DesktopModelPolicy.rejectionFa(audio, DesktopPlatformSupport.windows, libraries: withAudio), isNull);
      expect(DesktopModelPolicy.rejectionFa(audio, DesktopPlatformSupport.windows), contains('فقط روی اندروید'));
    });

    test('DesktopTinyAsrFiles gunzips a .tzf.gz pack once and reuses the unpacked file', () async {
      final gz = File(p.join(tmp.path, 'en-fa.tzf.gz'));
      final payload = utf8.encode('TZF3-test-pack');
      await gz.writeAsBytes(GZipCodec().encode(payload));
      final resolved = await DesktopTinyAsrFiles.resolvePackPath(gz.path);
      expect(resolved, p.join(tmp.path, 'en-fa.tzf'));
      expect(await File(resolved).readAsBytes(), payload);
      // Second call reuses the existing file without error.
      final again = await DesktopTinyAsrFiles.resolvePackPath(gz.path, exists: (p) => File(p).existsSync());
      expect(again, resolved);
      // Non-gz paths are returned untouched.
      expect(await DesktopTinyAsrFiles.resolvePackPath('/tmp/fa.tzf'), '/tmp/fa.tzf');
      expect(await DesktopTinyAsrFiles.resolvePackPath('/tmp/model.onnx.gz'), '/tmp/model.onnx.gz');
    });

    test('bundled Lombalo Persian TinyASR pack + tinylid model are present for desktop', () {
      final lombalo = curatedPacks.where((p) => p.id == 'lombalo-persian-tzf').toList();
      expect(lombalo, hasLength(1));
      expect(lombalo.first.fileName, 'en-fa.tzf');
      expect(File('assets/models/tinylid.bin').existsSync(), isTrue);
      expect(File('assets/models/silero_vad.onnx').existsSync(), isTrue);
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('assets/models/'));
    });

    test('desktop engine build fixes are present (aneforge, Windows system libs, required artifacts, updater)', () {
      final cmake = File('desktop/native/CMakeLists.txt').readAsStringSync();
      expect(cmake, contains('whisper-aneforge.cpp'));
      expect(cmake, contains('ws2_32 ntdll userenv bcrypt'));
      final ps1 = File('tool/build_desktop_engines.ps1').readAsStringSync();
      expect(ps1, contains('Assert-LastExit'));
      expect(ps1, contains('REQUIRED artifact'));
      final sh = File('tool/build_desktop_engines.sh').readAsStringSync();
      expect(sh, contains('required'));
      expect(sh, contains('ERROR: required artifact'));
      final runnerCmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      expect(runnerCmake, contains('voiceaccept_updater'));
      expect(File('windows/updater/updater_main.cpp').existsSync(), isTrue);
      final updater = File('windows/updater/updater_main.cpp').readAsStringSync();
      expect(updater, contains('--source'));
      expect(updater, contains('voiceaccept.exe'));
      expect(updater.toLowerCase(), isNot(contains('powershell.exe')));
      expect(updater.toLowerCase(), isNot(contains('cmd.exe')));
      final workflow = File('docs/voiceaccept-build-desktop-v3.yml').readAsStringSync();
      expect(workflow, contains('voiceaccept_updater.exe'));
      expect(workflow, contains('{ echo "::error::libvoicetinyasr.so missing"; exit 1; }'));
      expect(workflow, contains('voicetinyasr.dll was not built'));
      expect(workflow, isNot(contains('tinyasr\n        continue-on-error')));
      final native = File('windows/runner/desktop_native.cpp').readAsStringSync();
      expect(native, contains('"done"'));
      expect(native, contains('REC'));
      expect(native, contains('IPersistFile::Save failed'));
      expect(native, contains('GetPath'));
      expect(native, contains('CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)'));
      final linuxBridge = File('linux/runner/desktop_bridge.cc').readAsStringSync();
      expect(linuxBridge, contains('kPillDone'));
    });

    test('platform_bridge exposes the desktop player and Android installApk bridge in Kotlin', () {
      final bridge = File('lib/system_integration/platform_bridge.dart').readAsStringSync();
      expect(bridge, contains('DesktopAudioPlayer'));
      final systemBridge = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/SystemBridge.kt').readAsStringSync();
      expect(systemBridge, contains('"installApk"'));
      expect(systemBridge, contains('application/vnd.android.package-archive'));
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android.permission.REQUEST_INSTALL_PACKAGES'));
      // Hard Android constraints never regressed.
      expect(manifest, contains('android:extractNativeLibs="true"'));
      expect(manifest.toLowerCase(), isNot(contains('accessibilityservice')));
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('targetSdk = 34'));
      expect(gradle, contains('minSdk = 24'));
      final updateService = File('lib/update/update_service.dart').readAsStringSync();
      expect(updateService.toLowerCase(), isNot(contains('powershell.exe')));
      expect(updateService, isNot(contains('ExecutionPolicy')));
      expect(updateService, contains('SHA256SUMS'));
    });

    test('Windows shortcut result handling surfaces created .lnk paths and real COM errors', () async {
      final ok = await DesktopShortcutManager(
        support: DesktopPlatformSupport.windows,
        executablePathOverride: r'C:\Apps\VoiceAccept\voiceaccept.exe',
        windowsCreate: ({
          required String executablePath,
          String? iconPath,
          bool includeDesktop = true,
          bool includeStartMenu = true,
        }) async =>
            {
              'ok': true,
              'message': '',
              'path': r'C:\Users\me\Desktop\VoiceAccept.lnk',
              'desktopPath': r'C:\Users\me\Desktop\VoiceAccept.lnk',
              'startMenuPath': r'C:\Users\me\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\VoiceAccept.lnk',
            },
      ).create();
      expect(ok.ok, isTrue);
      expect(ok.path, contains('Desktop'));
      expect(ok.message, contains('تأیید شد'));
      expect(ok.message, contains('Start Menu'));

      final fail = await DesktopShortcutManager(
        support: DesktopPlatformSupport.windows,
        executablePathOverride: r'C:\Apps\VoiceAccept\voiceaccept.exe',
        windowsCreate: ({
          required String executablePath,
          String? iconPath,
          bool includeDesktop = true,
          bool includeStartMenu = true,
        }) async =>
            {'ok': false, 'message': 'IPersistFile::Save failed 0x80004005'},
      ).create();
      expect(fail.ok, isFalse);
      expect(fail.message, contains('0x80004005'));
    });

    test('pill state machine: listening/paused/transcribing/done/hidden', () {
      expect(desktopPillStateFor(status: 'listening'), 'listening');
      expect(desktopPillStateFor(status: 'loadingModel'), 'listening');
      expect(desktopPillStateFor(status: 'listening', paused: true), 'paused');
      expect(desktopPillStateFor(status: 'transcribing'), 'transcribing');
      expect(
        desktopPillStateFor(status: 'idle', startedByDesktop: true, hasText: true),
        'done',
      );
      expect(
        desktopPillStateFor(status: 'idle', startedByDesktop: true, hasText: true, hasError: true),
        'hidden',
      );
      expect(desktopPillStateFor(status: 'idle', startedByDesktop: true, hasText: false), 'hidden');
      expect(desktopPillStateFor(status: 'idle', hasText: true), 'hidden');
      expect(desktopPillStateFor(status: 'error'), 'hidden');
    });

    test('local model import already supports TinyASR packs via the import dialog', () {
      final modelHub = File('lib/ui/model_hub_screen.dart').readAsStringSync();
      expect(modelHub, contains('_importLocalModel'));
      expect(modelHub, contains("kind: 'model'"));
      final router = File('lib/inference/inference_router.dart').readAsStringSync();
      expect(router, contains('DesktopTinyAsrFfiEngine'));
      expect(router, contains('DesktopAudioCppFfiEngine'));
    });
  });
}

Future<void> _copyDir(Directory source, Directory target) async {
  await target.create(recursive: true);
  await for (final entity in source.list(recursive: true, followLinks: false)) {
    final rel = p.relative(entity.path, from: source.path);
    final dest = p.join(target.path, rel);
    if (entity is Directory) {
      await Directory(dest).create(recursive: true);
    } else if (entity is File) {
      await File(dest).parent.create(recursive: true);
      await entity.copy(dest);
    }
  }
}

/// Minimal 16 kHz mono 16-bit PCM WAV builder for playback/duration tests.
class _WavFixture {
  static List<int> build({required int seconds, int sampleRate = 16000}) {
    final samples = Float32List(sampleRate * seconds);
    final pcm = Int16List(samples.length);
    final dataBytes = pcm.length * 2;
    final b = BytesBuilder();
    void ascii(String s) => b.add(asciiBytesOf(s));
    ascii('RIFF');
    b.add(_u32(36 + dataBytes));
    ascii('WAVE');
    ascii('fmt ');
    b.add(_u32(16));
    b.add(_u16(1)); // PCM
    b.add(_u16(1)); // mono
    b.add(_u32(sampleRate));
    b.add(_u32(sampleRate * 2));
    b.add(_u16(2));
    b.add(_u16(16));
    ascii('data');
    b.add(_u32(dataBytes));
    b.add(pcm.buffer.asUint8List());
    return b.takeBytes();
  }

  static List<int> _u32(int v) =>
      [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

  static List<int> _u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
}

List<int> asciiBytesOf(String s) => s.codeUnits;

String _hex64(String ch) => List.filled(64, ch).join();
