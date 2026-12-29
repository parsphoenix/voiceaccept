import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/inference/desktop_engine_status.dart';
import 'package:voiceaccept/inference/desktop_native_engines.dart';
import 'package:voiceaccept/system_integration/app_paths.dart';
import 'package:voiceaccept/system_integration/startup_log.dart';
import 'package:voiceaccept/update/app_version.dart';
import 'package:voiceaccept/update/semver.dart';
import 'package:voiceaccept/update/update_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('va202_');
    StartupLog.resetForTesting();
  });
  tearDown(() async {
    StartupLog.resetForTesting();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  group('version', () {
    test('AppVersion is 2.1.1+19 and matches pubspec, About text, Runner.rc, build script', () {
      expect(AppVersion.version, '2.1.1');
      expect(AppVersion.build, 19);
      expect(AppVersion.full, '2.1.1+19');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.1.1+19'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.1.1'));
      expect(settings, contains('نسخهٔ 2.1.1 (build 19)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,1,1,19'));
      expect(rc, contains('#define VERSION_AS_STRING "2.1.1"'));
      final buildSh = File('build-apk.sh').readAsStringSync();
      expect(buildSh, contains('VERSION=2.1.1'));
    });

    test('v2.0.2+16 is not older than release v2.0.2 and v2.0.1 sees the update', () {
      expect(VersionComparator.isUpdateAvailable(current: '2.0.2+16', latestTag: 'v2.0.2'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.2+16', latestTag: 'v2.0.3'), isTrue);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.1+15', latestTag: 'v2.0.2'), isTrue);
      expect(SemVer.parse('2.0.2+16')!.compareTo(SemVer.parse('v2.0.2')!), 0);
      const assets = [
        ReleaseAsset(name: 'VoiceAccept-v2.0.2-windows-x64.zip', sizeBytes: 10, downloadUrl: 'u'),
        ReleaseAsset(name: 'VoiceAccept-v2.0.2-linux-x64.tar.gz', sizeBytes: 10, downloadUrl: 'u'),
        ReleaseAsset(name: 'VoiceAccept-v2.0.2-release.apk', sizeBytes: 10, downloadUrl: 'u'),
        ReleaseAsset(name: 'SHA256SUMS.txt', sizeBytes: 1, downloadUrl: 'u'),
      ];
      expect(UpdateAssetSelector.select(assets, 'windows', version: '2.0.2')?.name,
          'VoiceAccept-v2.0.2-windows-x64.zip');
      expect(UpdateAssetSelector.select(assets, 'linux', version: '2.0.2')?.name,
          'VoiceAccept-v2.0.2-linux-x64.tar.gz');
      expect(UpdateAssetSelector.select(assets, 'android', version: '2.0.2')?.name,
          'VoiceAccept-v2.0.2-release.apk');
    });
  });

  group('v2.0.2 startup log', () {
    test('defaultLogPath follows Windows %APPDATA% and Linux XDG paths', () {
      final win = DesktopPathsResolver(
        env: const {'APPDATA': r'C:\Users\Pars\AppData\Roaming', 'USERPROFILE': r'C:\Users\Pars'},
        os: 'windows',
      );
      final winPath = StartupLog.defaultLogPath(resolver: win);
      expect(winPath, isNotNull);
      expect(p.equals(winPath!, p.join(r'C:\Users\Pars\AppData\Roaming', 'VoiceAccept', 'startup.log')), isTrue);

      final linux = DesktopPathsResolver(
        env: const {'HOME': '/home/pars'},
        os: 'linux',
      );
      expect(StartupLog.defaultLogPath(resolver: linux), '/home/pars/.local/share/VoiceAccept/startup.log');

      final xdg = DesktopPathsResolver(
        env: const {'HOME': '/home/pars', 'XDG_DATA_HOME': '/data/xdg'},
        os: 'linux',
      );
      expect(StartupLog.defaultLogPath(resolver: xdg), '/data/xdg/VoiceAccept/startup.log');
    });

    test('beginRun appends a versioned header per run and log appends timestamped lines', () {
      final logFile = File(p.join(tmp.path, 'startup.log'));
      StartupLog.beginRun(now: DateTime(2026, 12, 29, 1, 2, 3, 45), file: logFile);
      StartupLog.log('main() start');
      StartupLog.beginRun(now: DateTime(2026, 12, 29, 1, 5, 0, 0), file: logFile);
      StartupLog.log('second run');
      final content = logFile.readAsStringSync();
      expect(content, contains('===== VoiceAccept 2.1.1+19 startup 2026-12-29 01:02:03.045'));
      expect(content, contains('===== VoiceAccept 2.1.1+19 startup 2026-12-29 01:05:00.000'));
      expect(content, contains('main() start'));
      expect(content, contains('second run'));
      // two runs → two headers (append, never truncate)
      expect(RegExp(r'===== VoiceAccept').allMatches(content).length, 2);
      // each logged line carries a timestamp
      expect(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} main\(\) start$', multiLine: true)
          .hasMatch(content), isTrue);
    });

    test('logError records the real error text and never throws on an unwritable path', () {
      final logFile = File(p.join(tmp.path, 'startup.log'));
      StartupLog.beginRun(file: logFile);
      StartupLog.logError('prepareDatabaseForPlatform failed', StateError('disk is full'));
      final content = logFile.readAsStringSync();
      expect(content, contains('ERROR prepareDatabaseForPlatform failed: Bad state: disk is full'));
      // A directory passed as the log file must not throw.
      final dirAsFile = Directory(p.join(tmp.path, 'not_a_file'))..createSync();
      StartupLog.beginRun(file: File(dirAsFile.path));
      expect(() => StartupLog.log('still safe'), returnsNormally);
      expect(() => StartupLog.logError('ctx', Exception('boom')), returnsNormally);
    });
  });

  group('v2.0.2 deferred desktop engine self-check', () {
    test('self-check does not start before the first frame or synchronously after it', () async {
      final callbacks = <void Function(Duration)>[];
      var calls = 0;
      DesktopEngineSelfCheckResult? received;
      final done = Completer<void>();
      scheduleDesktopEngineSelfCheckAfterFirstFrame(
        addPostFrameCallback: callbacks.add,
        selfCheck: () async {
          calls++;
          return DesktopEngineSelfCheckResult(entries: const [], checkedAt: DateTime.now());
        },
        onResult: (r) {
          received = r;
          if (!done.isCompleted) done.complete();
        },
        delay: const Duration(milliseconds: 15),
      );
      // Registered for after the first frame — nothing ran at scheduling time.
      expect(calls, 0);
      expect(callbacks, hasLength(1));
      callbacks.single(Duration.zero);
      // Even inside the post-frame callback the probe is deferred by a timer.
      expect(calls, 0);
      expect(received, isNull);
      await done.future.timeout(const Duration(seconds: 2));
      expect(calls, 1);
      expect(received, isNotNull);
    });

    test('self-check errors are forwarded to onError, never escape as unhandled', () async {
      final callbacks = <void Function(Duration)>[];
      Object? caught;
      final done = Completer<void>();
      scheduleDesktopEngineSelfCheckAfterFirstFrame(
        addPostFrameCallback: callbacks.add,
        selfCheck: () async => throw StateError('native load failed'),
        onResult: (_) => fail('onResult must not be called on error'),
        onError: (e, st) {
          caught = e;
          if (!done.isCompleted) done.complete();
        },
        delay: Duration.zero,
      );
      callbacks.single(Duration.zero);
      await done.future.timeout(const Duration(seconds: 2));
      expect(caught, isA<StateError>());
      expect('$caught', contains('native load failed'));
    });

    test('main() calls runApp before scheduling the engine self-check', () {
      final src = File('lib/main.dart').readAsStringSync();
      final runAppIndex = src.indexOf('runApp(');
      final scheduleIndex = src.indexOf('scheduleDesktopEngineSelfCheckAfterFirstFrame(');
      expect(runAppIndex, greaterThan(0));
      expect(scheduleIndex, greaterThan(runAppIndex));
      final beforeRunApp = src.substring(0, runAppIndex);
      expect(beforeRunApp, isNot(contains('safeDesktopEngineSelfCheck')));
      expect(beforeRunApp, isNot(contains('DesktopEngineSelfCheck.run')));
      // The first-frame logger is also registered after runApp.
      expect(src.indexOf('first frame rendered'), greaterThan(runAppIndex));
    });

    test('DesktopEngineSelfCheck.run() yields to the event loop before any probe', () async {
      final order = <String>[];
      scheduleMicrotask(() => order.add('microtask'));
      final libs = DesktopEngineLibraries(
        whisperLib: '/tmp/voicewhisper.dll',
        tinyAsrLib: '/tmp/voicetinyasr.dll',
        audioCppLib: '/tmp/voiceaudiocpp.dll',
      );
      final future = DesktopEngineSelfCheck.run(
        libraries: libs,
        probe: (id, path) {
          order.add('probe:$id');
          return const EngineProbeResult.ok('ok');
        },
      );
      // Synchronous part of run() must not probe anything yet.
      expect(order, isEmpty);
      final result = await future;
      expect(result.entries, hasLength(3));
      idx(String value) => order.indexOf(value);
      expect(idx('microtask'), greaterThanOrEqualTo(0));
      expect(idx('probe:whisper'), greaterThan(idx('microtask')));
      expect(idx('probe:tinyasr'), greaterThan(idx('probe:whisper')));
      expect(idx('probe:audiocpp'), greaterThan(idx('probe:tinyasr')));
    });
  });

  group('v2.0.2 Windows runner startup logging', () {
    test('native runner logs wWinMain, window.Create and first-frame Show', () {
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      expect(mainCpp, contains('StartupLogAppend("wWinMain: enter")'));
      expect(mainCpp, contains('StartupLogAppend("wWinMain: before window.Create")'));
      expect(mainCpp, contains('window.Create(L"VoiceAccept", origin, size)'));
      expect(mainCpp, contains('StartupLogAppend("wWinMain: window.Create succeeded")'));
      expect(mainCpp, contains('StartupLogAppend("wWinMain: window.Create FAILED -> EXIT_FAILURE")'));
      // The enter log must be the first native statement in wWinMain.
      expect(mainCpp.indexOf('StartupLogAppend("wWinMain: enter")'),
          lessThan(mainCpp.indexOf('window.Create(L"VoiceAccept"')));

      final flutterWindow = File('windows/runner/flutter_window.cpp').readAsStringSync();
      expect(flutterWindow, contains('SetNextFrameCallback'));
      expect(flutterWindow, contains('StartupLogAppend("FlutterWindow: first frame rendered -> Show()")'));
      // v2.0.3: the window is shown immediately (before SetNextFrameCallback is
      // registered), and the callback remains only as a backup path.
      expect(flutterWindow.indexOf('FlutterWindow::OnCreate: Show() + UpdateWindow() called immediately'),
          lessThan(flutterWindow.indexOf('->SetNextFrameCallback(')));
      expect(flutterWindow.indexOf('first frame rendered -> Show()'),
          lessThan(flutterWindow.lastIndexOf('this->Show();')));

      final utilsCpp = File('windows/runner/utils.cpp').readAsStringSync();
      expect(utilsCpp.contains('%APPDATA%') || utilsCpp.contains('L"APPDATA"'), isTrue);
      expect(utilsCpp, contains('startup.log'));
      expect(utilsCpp, contains('CreateFileW'));
      expect(File('windows/runner/utils.h').readAsStringSync(), contains('void StartupLogAppend(const char* message);'));
    });

    test('Dart main.dart logs every startup milestone', () {
      final src = File('lib/main.dart').readAsStringSync();
      for (final needle in [
        "StartupLog.beginRun()",
        "StartupLog.log('main() start')",
        "StartupLog.log('prepareDatabaseForPlatform: begin')",
        "StartupLog.log('prepareDatabaseForPlatform: done')",
        "StartupLog.log('repo.load: begin')",
        "StartupLog.log('repo.load: done",
        "StartupLog.log('runApp: calling')",
        "StartupLog.log('runApp: returned')",
        "StartupLog.log('first frame rendered",
        'self-check:',
      ]) {
        expect(src, contains(needle), reason: 'missing startup log: $needle');
      }
    });
  });
}
