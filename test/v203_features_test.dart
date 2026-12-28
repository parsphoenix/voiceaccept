import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/inference/desktop_engine_status.dart';
import 'package:voiceaccept/inference/desktop_native_engines.dart';
import 'package:voiceaccept/system_integration/desktop_integration.dart';
import 'package:voiceaccept/system_integration/startup_log.dart';
import 'package:voiceaccept/update/app_version.dart';
import 'package:voiceaccept/update/semver.dart';
import 'package:voiceaccept/update/update_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('va203_');
    StartupLog.resetForTesting();
  });
  tearDown(() async {
    StartupLog.resetForTesting();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  group('v2.0.3 version', () {
    test('AppVersion is 2.0.3+17 and matches pubspec, About text, Runner.rc, build script', () {
      expect(AppVersion.version, '2.0.3');
      expect(AppVersion.build, 17);
      expect(AppVersion.full, '2.0.3+17');
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('version: 2.0.3+17'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.0.3'));
      expect(settings, contains('نسخهٔ 2.0.3 (build 17)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,0,3,17'));
      expect(rc, contains('#define VERSION_AS_STRING "2.0.3"'));
      final buildSh = File('build-apk.sh').readAsStringSync();
      expect(buildSh, contains('VERSION=2.0.3'));
    });

    test('v2.0.3+17 is not older than release v2.0.3 and v2.0.2 sees the update', () {
      expect(VersionComparator.isUpdateAvailable(current: '2.0.3+17', latestTag: 'v2.0.3'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.2+16', latestTag: 'v2.0.3'), isTrue);
    });
  });

  group('v2.0.3 Windows window shown immediately', () {
    test('runner shows the window right after Create and in OnCreate, never waiting for a frame', () {
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      final createIndex = mainCpp.indexOf('window.Create(L"VoiceAccept", origin, size)');
      final showIndex = mainCpp.indexOf('window.Show();');
      expect(createIndex, greaterThan(0));
      expect(showIndex, greaterThan(createIndex));
      expect(mainCpp, contains('::UpdateWindow(window.GetHandle());'));
      expect(mainCpp, contains('::SetForegroundWindow(window.GetHandle());'));
      expect(mainCpp, contains('::BringWindowToTop(window.GetHandle());'));
      expect(mainCpp, contains('wWinMain: window shown immediately'));

      final flutterWindow = File('windows/runner/flutter_window.cpp').readAsStringSync();
      final childIndex = flutterWindow.indexOf('SetChildContent(');
      final onCreateShow = flutterWindow.indexOf('this->Show();');
      expect(onCreateShow, greaterThan(childIndex));
      expect(flutterWindow.indexOf('::UpdateWindow(GetHandle());'), greaterThan(childIndex));
      expect(flutterWindow.indexOf('::UpdateWindow(GetHandle());'),
          lessThan(flutterWindow.indexOf('->SetNextFrameCallback(')));
      // Backup callback still calls Show when the window is hidden.
      expect(flutterWindow, contains('if (!::IsWindowVisible(GetHandle()))'));
    });

    test('native desktop channel handles showWindow and Dart helper calls it from the first frame', () {
      final native = File('windows/runner/desktop_native.cpp').readAsStringSync();
      expect(native, contains('method == "showWindow"'));
      expect(native, contains('::ShowWindow(main_window_, SW_SHOWNORMAL);'));
      expect(native, contains('DesktopNative: showWindow -> visible='));

      final bridge = File('lib/system_integration/desktop_integration.dart').readAsStringSync();
      expect(bridge, contains('static Future<bool> showWindow()'));
      expect(bridge, contains("invokeMethod<bool>('showWindow')"));

      final mainDart = File('lib/main.dart').readAsStringSync();
      final runAppIndex = mainDart.indexOf('runApp(');
      final showWindowCall = mainDart.indexOf('DesktopNativeBridge.showWindow()');
      expect(showWindowCall, greaterThan(runAppIndex));
      expect(mainDart, contains('showWindow (native channel):'));
    });

    test('showWindow bridge returns false without a native plugin instead of throwing', () async {
      final result = await DesktopNativeBridge.showWindow();
      expect(result, isFalse);
    });

    test('native crash handler logs exception codes and WM_CLOSE/WM_DESTROY', () {
      final utils = File('windows/runner/utils.cpp').readAsStringSync();
      expect(utils, contains('SetUnhandledExceptionFilter'));
      expect(utils, contains('CRASH: unhandled native exception code=0x%08lX'));
      expect(utils, contains('0xC000001D illegal instruction'));
      expect(utils, contains('void InstallCrashHandler()'));
      expect(File('windows/runner/utils.h').readAsStringSync(), contains('void InstallCrashHandler();'));
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      expect(mainCpp.indexOf('InstallCrashHandler();'), greaterThan(mainCpp.indexOf('StartupLogAppend("wWinMain: enter")')));
      final flutterWindow = File('windows/runner/flutter_window.cpp').readAsStringSync();
      expect(flutterWindow, contains('FlutterWindow: WM_CLOSE'));
      expect(flutterWindow, contains('FlutterWindow: WM_DESTROY'));
      expect(flutterWindow, contains('FlutterWindow::OnDestroy: enter'));
      expect(mainCpp, contains('wWinMain: message loop ended'));
    });

    test('desktop engine builds are baseline x86-64 (no static AVX/AVX2 instructions)', () {
      final cmake = File('desktop/native/CMakeLists.txt').readAsStringSync();
      for (final flag in [
        'GGML_SSE42 OFF',
        'GGML_AVX OFF',
        'GGML_AVX2 OFF',
        'GGML_BMI2 OFF',
        'GGML_FMA OFF',
        'GGML_F16C OFF',
      ]) {
        expect(cmake, contains(flag), reason: 'missing $flag');
      }
      expect(File('tool/build_desktop_engines.sh').readAsStringSync(), contains('target-cpu=x86-64'));
      expect(File('tool/build_desktop_engines.ps1').readAsStringSync(), contains('target-cpu=x86-64'));
    });
  });

  group('v2.0.3 self-check logging', () {
    test('logs "probing <id> at <path>" before each engine and the result after', () async {
      final lines = <String>[];
      final libs = DesktopEngineLibraries(
        whisperLib: '/app/voicewhisper.dll',
        tinyAsrLib: '/app/voicetinyasr.dll',
        audioCppLib: '/app/voiceaudiocpp.dll',
      );
      final result = await DesktopEngineSelfCheck.run(
        libraries: libs,
        onLog: lines.add,
        probe: (id, path) => EngineProbeResult.ok('ok-$id'),
      );
      expect(result.entries, hasLength(3));
      expect(lines, contains('self-check: probing whisper at /app/voicewhisper.dll'));
      expect(lines, contains('self-check: probing tinyasr at /app/voicetinyasr.dll'));
      expect(lines, contains('self-check: probing audiocpp at /app/voiceaudiocpp.dll'));
      expect(lines.any((l) => l.startsWith('self-check: whisper -> LOADED')), isTrue);
      expect(lines.indexOf('self-check: probing whisper at /app/voicewhisper.dll'),
          lessThan(lines.indexOf('self-check: probing tinyasr at /app/voicetinyasr.dll')));
      expect(lines.indexOf('self-check: probing tinyasr at /app/voicetinyasr.dll'),
          lessThan(lines.indexOf('self-check: probing audiocpp at /app/voiceaudiocpp.dll')));
    });

    test('a failing probe is logged as FAILED with its detail', () async {
      final lines = <String>[];
      await DesktopEngineSelfCheck.run(
        libraries: const DesktopEngineLibraries(whisperLib: '/app/voicewhisper.dll'),
        onLog: lines.add,
        probe: (id, path) => const EngineProbeResult.failed('boom'),
      );
      expect(lines, contains('self-check: probing whisper at /app/voicewhisper.dll'));
      expect(lines.any((l) => l.startsWith('self-check: whisper -> FAILED') && l.contains('boom')), isTrue);
    });

    test('main.dart delays the self-check 1.5 s after the first frame and logs via StartupLog', () {
      final src = File('lib/main.dart').readAsStringSync();
      expect(src, contains('delay: const Duration(milliseconds: 1500)'));
      expect(src, contains('safeDesktopEngineSelfCheck(onLog: StartupLog.log)'));
      final runAppIndex = src.indexOf('runApp(');
      expect(src.indexOf('safeDesktopEngineSelfCheck'), greaterThan(runAppIndex));
    });
  });

  group('v2.0.3 startup log', () {
    test('beginRun writes the 2.0.3+17 header and appends lines', () {
      final logFile = File(p.join(tmp.path, 'startup.log'));
      StartupLog.beginRun(now: DateTime(2026, 12, 29, 2, 3, 4, 5), file: logFile);
      StartupLog.log('self-check: probing whisper at C:\\App\\voicewhisper.dll');
      final content = logFile.readAsStringSync();
      expect(content, contains('===== VoiceAccept 2.0.3+17 startup 2026-12-29 02:03:04.005'));
      expect(content, contains('self-check: probing whisper at C:\\App\\voicewhisper.dll'));
    });
  });

  group('v2.0.3 update asset selection never picks Setup.exe', () {
    const v203 = [
      ReleaseAsset(name: 'VoiceAccept-v2.0.3-windows-x64-Setup.exe', sizeBytes: 12, downloadUrl: 'u'),
      ReleaseAsset(name: 'VoiceAccept-v2.0.3-windows-x64.zip', sizeBytes: 10, downloadUrl: 'u'),
      ReleaseAsset(name: 'VoiceAccept-v2.0.3-linux-x64.tar.gz', sizeBytes: 10, downloadUrl: 'u'),
      ReleaseAsset(name: 'VoiceAccept-v2.0.3-release.apk', sizeBytes: 10, downloadUrl: 'u'),
      ReleaseAsset(name: 'SHA256SUMS.txt', sizeBytes: 1, downloadUrl: 'u'),
    ];

    test('windows picks the portable ZIP, never the Setup.exe (with and without a version hint)', () {
      expect(UpdateAssetSelector.select(v203, 'windows', version: '2.0.3')?.name,
          'VoiceAccept-v2.0.3-windows-x64.zip');
      expect(UpdateAssetSelector.select(v203, 'windows')?.name,
          'VoiceAccept-v2.0.3-windows-x64.zip');
      expect(UpdateAssetSelector.select(v203, 'linux', version: '2.0.3')?.name,
          'VoiceAccept-v2.0.3-linux-x64.tar.gz');
      expect(UpdateAssetSelector.select(v203, 'android', version: '2.0.3')?.name,
          'VoiceAccept-v2.0.3-release.apk');
    });

    test('when only Setup.exe exists for Windows, selection returns null instead of the installer', () {
      const onlySetup = [
        ReleaseAsset(name: 'VoiceAccept-v2.0.3-windows-x64-Setup.exe', sizeBytes: 12, downloadUrl: 'u'),
      ];
      expect(UpdateAssetSelector.select(onlySetup, 'windows', version: '2.0.3'), isNull);
      expect(UpdateAssetSelector.select(onlySetup, 'windows'), isNull);
    });

    test('SHA256SUMS.txt can carry all four assets', () {
      final manifest = ChecksumManifest.parse('''
${'a' * 64}  VoiceAccept-v2.0.3-release.apk
${'b' * 64}  VoiceAccept-v2.0.3-windows-x64.zip
${'c' * 64}  VoiceAccept-v2.0.3-windows-x64-Setup.exe
${'d' * 64}  VoiceAccept-v2.0.3-linux-x64.tar.gz
''');
      expect(manifest, isNotNull);
      expect(manifest!.byName, hasLength(4));
      expect(manifest.hashFor('VoiceAccept-v2.0.3-windows-x64-Setup.exe'), 'c' * 64);
      expect(manifest.hashFor('VoiceAccept-v2.0.3-release.apk'), 'a' * 64);
    });
  });

  group('v2.0.3 slim desktop pipeline (v4 workflow) and RTL release notes', () {
    test('docs and downloads hold the same v4 workflow; it builds Setup.exe without ffmpeg', () {
      final docs = File('docs/voiceaccept-build-desktop-v4.yml');
      expect(docs.existsSync(), isTrue);
      final yml = docs.readAsStringSync();
      expect(yml, contains('Build Desktop v4'));
      expect(yml, contains('Inno Setup'));
      expect(yml, contains('innosetup'));
      expect(yml, contains('windows\\installer\\voiceaccept.iss'));
      expect(yml, contains('-windows-x64-Setup.exe'));
      expect(yml, contains('GH_TOKEN'));
      expect(yml, contains('gh release upload'));
      // Slim: no ffmpeg download/install/bundling in the pipeline.
      expect(yml, isNot(contains('winget install')));
      expect(yml, isNot(contains('ffmpeg-release-amd64-static')));
      expect(yml, isNot(contains('choco install ffmpeg')));
      expect(yml, contains('ffmpeg.exe", "ffplay.exe", "ffprobe.exe"'));
      final committed = File('.github/workflows/build-desktop.yml').readAsStringSync();
      expect(committed, yml);
    });

    test('Inno Setup script installs per user without admin into LOCALAPPDATA', () {
      final iss = File('windows/installer/voiceaccept.iss').readAsStringSync();
      expect(iss, contains('PrivilegesRequired=lowest'));
      expect(iss, contains(r'DefaultDirName={localappdata}\Programs\VoiceAccept'));
      expect(iss, contains('OutputBaseFilename=VoiceAccept-{#AppTag}-windows-x64-Setup'));
      expect(iss, contains('SetupIconFile=..\\runner\\resources\\app_icon.ico'));
      expect(iss, contains('{autoprograms}'));
      expect(iss, contains('{autodesktop}'));
      expect(iss, contains('MinVersion=10.0'));
      final sourceLines = iss.split('\n').where((l) => l.trim().startsWith('Source:'));
      for (final line in sourceLines) {
        expect(line.toLowerCase(), isNot(contains('ffmpeg')));
      }
      expect(iss, isNot(contains('ffmpeg.exe')));
    });

    test('v2.0.3 release notes are RTL-wrapped with LTR spans for file names', () {
      final file = File('docs/voiceaccept-v2.0.3-release-notes.md');
      expect(file.existsSync(), isTrue);
      final notes = file.readAsStringSync();
      expect(notes, contains('<div dir="rtl">'));
      expect(notes, contains('</div>'));
      expect(notes, contains('<span dir="ltr">'));
      expect(notes, contains('VoiceAccept-v2.0.3-windows-x64-Setup.exe'));
      expect(notes, contains('VoiceAccept-v2.0.3-windows-x64.zip'));
      expect(notes, contains('VoiceAccept-v2.0.3-linux-x64.tar.gz'));
      expect(notes, contains('VoiceAccept-v2.0.3-release.apk'));
      // Every line that mentions a release file name wraps it in an LTR span or
      // backticks so GitHub renders the RTL/LTR mix correctly.
      for (final line in notes.split('\n')) {
        if (line.contains('VoiceAccept-v2.0.3-windows-x64-Setup.exe')) {
          expect(
            line.contains('<span dir="ltr">') || line.contains('`'),
            isTrue,
            reason: 'unwrapped LTR file name in: $line',
          );
        }
      }
    });
  });

  group('v2.0.3 scheduling', () {
    test('self-check scheduler waits the configured delay after the frame', () async {
      final callbacks = <void Function(Duration)>[];
      final done = Completer<void>();
      var ran = 0;
      scheduleDesktopEngineSelfCheckAfterFirstFrame(
        addPostFrameCallback: callbacks.add,
        selfCheck: () async {
          ran++;
          return DesktopEngineSelfCheckResult(entries: const [], checkedAt: DateTime.now());
        },
        onResult: (_) {
          if (!done.isCompleted) done.complete();
        },
        delay: const Duration(milliseconds: 10),
      );
      expect(ran, 0);
      callbacks.single(Duration.zero);
      expect(ran, 0);
      await done.future.timeout(const Duration(seconds: 2));
      expect(ran, 1);
    });
  });
}
