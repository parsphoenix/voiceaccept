import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/audio_input_devices.dart';
import 'package:voiceaccept/audio/desktop_audio_decoder.dart';
import 'package:voiceaccept/audio/wake_word.dart';
import 'package:voiceaccept/audio/windows_native_mic.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/desktop_autostart.dart';
import 'package:voiceaccept/system_integration/desktop_integration.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';
import 'package:voiceaccept/ui/desktop_file_picker.dart';
import 'package:voiceaccept/update/app_version.dart';
import 'package:voiceaccept/update/semver.dart';
import 'package:voiceaccept/update/update_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v2.1.0 settings defaults + JSON', () {
    test('new desktop/wake settings default as agreed', () {
      const s = AppSettings();
      expect(s.desktopHotkeyMode, 'toggle');
      expect(s.desktopTypingMode, 'end');
      expect(s.desktopPillAutoHideSeconds, 10);
      expect(s.desktopStartWithWindows, isFalse);
      expect(s.wakeWordEnabled, isFalse);
      expect(s.wakeWordPhrase, 'voice accept');
    });

    test('JSON roundtrip keeps new values and sanitises invalid ones', () {
      const s = AppSettings(
        desktopHotkeyMode: 'pushToTalk',
        desktopTypingMode: 'live',
        desktopPillAutoHideSeconds: 25,
        desktopStartWithWindows: true,
        wakeWordEnabled: true,
        wakeWordPhrase: 'ویس اکسپت',
      );
      final back = AppSettings.fromJson(s.toJson());
      expect(back.desktopHotkeyMode, 'pushToTalk');
      expect(back.desktopTypingMode, 'live');
      expect(back.desktopPillAutoHideSeconds, 25);
      expect(back.desktopStartWithWindows, isTrue);
      expect(back.wakeWordEnabled, isTrue);
      expect(back.wakeWordPhrase, 'ویس اکسپت');

      final bad = AppSettings.fromJson({
        'desktopHotkeyMode': 'telepathy',
        'desktopTypingMode': 'sometimes',
        'desktopPillAutoHideSeconds': 9999,
        'wakeWordPhrase': '   ',
      });
      expect(bad.desktopHotkeyMode, 'toggle');
      expect(bad.desktopTypingMode, 'end');
      expect(bad.desktopPillAutoHideSeconds, 300);
      expect(bad.wakeWordPhrase, 'voice accept');

      final low = AppSettings.fromJson({'desktopPillAutoHideSeconds': 0});
      expect(low.desktopPillAutoHideSeconds, 1);
    });

    test('resetSection(desktop) resets the new fields too', () {
      const s = AppSettings(
        desktopHotkeyMode: 'pushToTalk',
        desktopTypingMode: 'live',
        desktopPillAutoHideSeconds: 40,
        desktopStartWithWindows: true,
        wakeWordEnabled: true,
        wakeWordPhrase: 'سلام',
        desktopHotkey: 'Alt+D',
      );
      final d = s.resetSection(SettingsSection.desktop);
      expect(d.desktopHotkeyMode, 'toggle');
      expect(d.desktopTypingMode, 'end');
      expect(d.desktopPillAutoHideSeconds, 10);
      expect(d.desktopStartWithWindows, isFalse);
      expect(d.wakeWordEnabled, isFalse);
      expect(d.wakeWordPhrase, 'voice accept');
      expect(d.desktopHotkey, 'Ctrl+Shift+Space');
    });
  });

  group('v2.1.0 hotkey recorder + Push-to-Talk', () {
    test('HotkeySpec parses F-keys alone and recorder combinations', () {
      expect(HotkeySpec.parse('F9')?.toString(), 'F9');
      expect(HotkeySpec.parse('Ctrl+Shift+Space')?.toString(), 'Ctrl+Shift+Space');
      expect(HotkeySpec.parse('Alt+D')?.toString(), 'Alt+D');
      expect(HotkeySpec.parse('A'), isNull);
      expect(HotkeySpec.parse('Space'), isNull);
      expect(HotkeySpec.parse('Ctrl+A+B'), isNull);
      expect(HotkeySpec.parse('Alt+F13'), isNull);
    });

    test('fromRecorded normalises captured modifiers and keys', () {
      expect(
        HotkeySpec.fromRecorded(ctrl: true, shift: true, alt: false, meta: false, keyName: 'Space')
            ?.toString(),
        'Ctrl+Shift+Space',
      );
      expect(HotkeySpec.fromRecorded(ctrl: false, shift: false, alt: true, meta: false, keyName: 'D')
          ?.toString(),
        'Alt+D');
      expect(
        HotkeySpec.fromRecorded(ctrl: false, shift: false, alt: false, meta: false, keyName: 'F9')
            ?.toString(),
        'F9');
      expect(
        HotkeySpec.fromRecorded(ctrl: false, shift: false, alt: false, meta: false, keyName: 'A'),
        isNull,
        reason: 'a letter needs at least one modifier',
      );
      expect(
        HotkeySpec.fromRecorded(ctrl: true, shift: false, alt: false, meta: false, keyName: 'Banana'),
        isNull,
      );
      expect(HotkeySpec.keyTokenFromLogical(LogicalKeyboardKey.space), 'SPACE');
      expect(HotkeySpec.keyTokenFromLogical(LogicalKeyboardKey.f9), 'F9');
      expect(HotkeySpec.keyTokenFromLogical(LogicalKeyboardKey.enter), 'ENTER');
    });
  });

  group('v2.1.0 live typing delta', () {
    test('deltaFor appends only a growing prefix', () {
      expect(LiveTextDelta.deltaFor(previous: '', current: 'سلام'), 'سلام');
      expect(LiveTextDelta.deltaFor(previous: 'سلام', current: 'سلام دنیا'), ' دنیا');
      expect(LiveTextDelta.deltaFor(previous: 'سلام دنیا', current: 'سلام'), '');
      expect(LiveTextDelta.deltaFor(previous: 'ab', current: 'xy'), '');
      expect(LiveTextDelta.deltaFor(previous: 'same', current: 'same'), '');
    });

    test('finalDelta handles the committed text after live typing', () {
      expect(LiveTextDelta.finalDelta(previous: '', finalText: 'متن کامل'), 'متن کامل');
      expect(LiveTextDelta.finalDelta(previous: 'متن کامل', finalText: 'متن کامل'), '');
      expect(LiveTextDelta.finalDelta(previous: 'سلام دنیا', finalText: 'سلام دنیا!'), '!');
      expect(LiveTextDelta.finalDelta(previous: 'provisional word', finalText: 'different words'), '');
    });
  });

  group('v2.1.0 capsule auto-hide', () {
    test('default auto-hide is 10 seconds and clamped 1..300', () {
      expect(kDefaultDesktopPillAutoHideSeconds, 10);
      expect(desktopPillAutoHideSecondsOrDefault(null), 10);
      expect(desktopPillAutoHideSecondsOrDefault(0), 1);
      expect(desktopPillAutoHideSecondsOrDefault(500), 300);
      expect(desktopPillAutoHideSecondsOrDefault(15), 15);
    });
  });

  group('v2.1.0 wake word', () {
    test('matcher accepts Persian/English aliases, punctuation and spaces', () {
      expect(WakeWordMatcher.matches('ویس اکسپت', 'voice accept'), isTrue);
      expect(WakeWordMatcher.matches('ویساکسپت', 'voice accept'), isTrue);
      expect(WakeWordMatcher.matches('Voice, Accept!', 'voice accept'), isTrue);
      expect(WakeWordMatcher.matches('سلام ویس اکسپت الان', 'voice accept'), isTrue);
      expect(WakeWordMatcher.matches('سلام دنیا', 'voice accept'), isFalse);
      expect(WakeWordMatcher.matches('سلام، دنيا!', 'سلام دنیا'), isTrue); // Arabic yeh
      expect(WakeWordMatcher.matches('voice accept', '   '), isTrue, reason: 'blank uses default');
      expect(WakeWordMatcher.matches('', 'voice accept'), isFalse);
    });

    test('WakeWordSegmenter cuts a speech segment on silence and ignores silence', () {
      final segmenter = WakeWordSegmenter(threshold: 0.015, silenceMs: 350, maxWindowMs: 4000);
      Float32List frame(double amp) {
        final f = Float32List(800);
        if (amp > 0) {
          for (var i = 0; i < f.length; i++) {
            f[i] = amp * ((i % 20) < 10 ? 1.0 : -1.0);
          }
        }
        return f;
      }

      Float32List? result;
      for (var i = 0; i < 20; i++) {
        result ??= segmenter.add(frame(0));
      }
      expect(result, isNull, reason: 'silence never yields a segment');
      for (var i = 0; i < 8; i++) {
        result ??= segmenter.add(frame(0.2));
      }
      for (var i = 0; i < 12 && result == null; i++) {
        result = segmenter.add(frame(0));
      }
      expect(result, isNotNull);
      expect(result!.length, greaterThan(800 * 4));
      expect(result.any((s) => s.abs() > 0.1), isTrue);
    });
  });

  group('v2.1.0 autostart', () {
    test('Linux XDG autostart entry content and file lifecycle', () async {
      final tmp = await Directory.systemTemp.createTemp('va210_autostart_');
      addTearDown(() async {
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      });
      final entry = DesktopAutostart.linuxDesktopEntry(executablePath: '/opt/VoiceAccept/voiceaccept');
      expect(entry, contains('[Desktop Entry]'));
      expect(entry, contains('Type=Application'));
      expect(entry, contains('Exec="/opt/VoiceAccept/voiceaccept"'));
      expect(entry, contains('X-GNOME-Autostart-enabled=true'));
      expect(DesktopAutostart.linuxDesktopFilePath(homeDir: tmp.path),
          p.join(tmp.path, '.config', 'autostart', 'voiceaccept.desktop'));

      final autostart = DesktopAutostart(
        support: DesktopPlatformSupport.linux,
        homeDir: tmp.path,
        executablePath: '/opt/VoiceAccept/voiceaccept',
      );
      expect(await autostart.isEnabled(), isFalse, reason: 'default OFF');
      expect(await autostart.setEnabled(true), isTrue);
      expect(await autostart.isEnabled(), isTrue);
      final file = File(DesktopAutostart.linuxDesktopFilePath(homeDir: tmp.path));
      expect(await file.exists(), isTrue);
      expect(await file.readAsString(), entry);
      expect(await autostart.setEnabled(false), isTrue);
      expect(await autostart.isEnabled(), isFalse);
    });
  });

  group('v2.1.0 native file picker helpers', () {
    test('zenity/kdialog command builders and path parser', () {
      expect(DesktopFileDialogCommands.zenityArgs('audio'), contains('--file-selection'));
      expect(DesktopFileDialogCommands.zenityArgs('audio').join(' '), contains('*.mp3'));
      expect(DesktopFileDialogCommands.kdialogArgs('backup').first, '--getopenfilename');
      expect(DesktopFileDialogCommands.kdialogArgs('backup').join(' '), contains('*.vab'));
      expect(DesktopFileDialogCommands.parsePath('/tmp/a b.wav\n'), '/tmp/a b.wav');
      expect(DesktopFileDialogCommands.parsePath('  "/tmp/quoted file.wav"  \r\n'), '/tmp/quoted file.wav');
      expect(DesktopFileDialogCommands.parsePath('   \n'), isNull);
    });

    test('DesktopNativeFilePicker uses the Windows native result and validates it', () async {
      final tmp = await Directory.systemTemp.createTemp('va210_picker_');
      addTearDown(() async {
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      });
      final file = File(p.join(tmp.path, 'clip.mp3'))..writeAsBytesSync([1, 2, 3, 4, 5]);
      final picker = DesktopNativeFilePicker(
        support: DesktopPlatformSupport.windows,
        windowsPicker: ({String kind = 'audio'}) async => {
          'path': file.path,
          'name': 'clip.mp3',
          'sizeBytes': 5,
        },
      );
      final picked = await picker.pick(kind: 'audio');
      expect(picked?.path, file.path);
      expect(picked?.name, 'clip.mp3');
      expect(picked?.sizeBytes, 5);

      final cancelled = DesktopNativeFilePicker(
        support: DesktopPlatformSupport.windows,
        windowsPicker: ({String kind = 'audio'}) async => null,
      );
      expect(await cancelled.pick(), isNull);
    });
  });

  group('v2.1.0 native Windows microphone bridge (Dart side)', () {
    test('packetizes native s16le bytes into 50 ms packets with real RMS', () async {
      final values = Int16List(1600);
      for (var i = 0; i < values.length; i++) {
        values[i] = 16384; // ~ +0.5 full scale
      }
      final bytes = Uint8List.view(values.buffer);
      var started = '';
      var stopped = 0;
      final mic = WindowsNativeMicRecorder(
        sampleRate: 16000,
        deviceId: 'winmic:0',
        bytesStreamFactory: () => Stream<List<int>>.value(bytes),
        startNative: ({required String deviceId, required int sampleRate}) async {
          started = '$deviceId@$sampleRate';
          return true;
        },
        stopNative: () async {
          stopped++;
        },
      );
      final packets = <AudioCapturePacket>[];
      final sub = mic.packets.listen(packets.add);
      await mic.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(started, 'winmic:0@16000');
      expect(packets.length, 2);
      expect(packets.first.samples.length, 800);
      expect(packets.first.rms, closeTo(0.5, 0.01));
      await mic.dispose();
      await sub.cancel();
      expect(stopped, greaterThanOrEqualTo(1));
    });

    test('native device list parser adds the default device + real waveIn devices', () {
      final devices = AudioInputDeviceParser.parseWindowsNative([
        {'index': 0, 'name': 'Microphone (Realtek Audio)'},
        {'index': 2, 'name': 'USB Mic'},
        {'index': 3, 'name': '  '},
      ]);
      expect(devices.first.id, 'winmic:default');
      expect(devices.first.isDefault, isTrue);
      expect(devices.map((d) => d.id), containsAll(['winmic:0', 'winmic:2']));
      expect(devices.any((d) => d.id == 'winmic:3'), isFalse);
    });
  });

  group('v2.1.0 Windows Media Foundation decode map', () {
    test('converts float32 LE bytes to clamped samples', () {
      final floats = Float32List.fromList([0.0, 0.5, -0.5, 1.5, -2.0, double.nan]);
      final bytes = Uint8List.view(floats.buffer).sublist(0);
      final decoded = DesktopAudioDecoder.decodeWindowsNativeMap(
        {
          'ok': true,
          'samples': bytes,
          'sampleRate': 16000,
          'durationMs': 1,
          'decoder': 'mf',
        },
        'clip.mp3',
      );
      expect(decoded, isNotNull);
      expect(decoded!.decoder, 'mf');
      expect(decoded.sampleRate, 16000);
      expect(decoded.samples.length, 6);
      expect(decoded.samples[1], closeTo(0.5, 1e-6));
      expect(decoded.samples[3], 1.0);
      expect(decoded.samples[4], -1.0);
      expect(decoded.samples[5], 0.0);
      expect(
        DesktopAudioDecoder.decodeWindowsNativeMap({'ok': false, 'error': 'x'}, 'a.mp3'),
        isNull,
      );
    });

    test('Media Foundation path is tried before ffmpeg on Windows (source check)', () {
      final src = File('lib/audio/desktop_audio_decoder.dart').readAsStringSync();
      expect(src, contains('DesktopNativeBridge.decodeAudioNative'));
      expect(src.indexOf('decodeAudioNative'), lessThan(src.indexOf('final ffmpeg = tools.ffmpegPath;')));
      expect(src, contains("decoder: (map['decoder'] ?? 'mf').toString()"));
    });
  });

  group('v2.1.0 Windows native implementation source checks', () {
    test('C++ runner implements waveIn, Media Foundation, picker, tray, startup, PTT', () {
      final native = File('windows/runner/desktop_native.cpp').readAsStringSync();
      expect(native, contains('waveInOpen'));
      expect(native, contains('waveInGetNumDevs'));
      expect(native, contains('waveInGetDeviceCapsW'));
      expect(native, contains('com.parsgrand.voiceaccept/mic_events'));
      expect(native, contains('MFCreateSourceReaderFromURL'));
      expect(native, contains('MFStartup'));
      expect(native, contains('MFAudioFormat_PCM'));
      expect(native, contains('GetOpenFileNameW'));
      expect(native, contains('Shell_NotifyIconW'));
      expect(native, contains('RegCreateKeyExW'));
      expect(native, contains('RegSetValueExW'));
      expect(native, contains('RegDeleteValueW'));
      expect(native, contains('RegisterHotKey'));
      expect(native, contains('UnregisterHotKey'));
      expect(native, contains('GetAsyncKeyState'));
      expect(native, contains('SendInput'));
      expect(native, contains('WS_EX_NOACTIVATE'));
      expect(native, contains('history[10] = clamped;'));
      expect(native, contains('method == "micStart"'));
      expect(native, contains('method == "micListDevices"'));
      expect(native, contains('method == "decodeAudioFile"'));
      expect(native, contains('method == "pickFile"'));
      expect(native, contains('method == "setStartup"'));
      expect(native, contains('method == "getStartup"'));
      expect(native, contains('method == "setTrayState"'));
      expect(native, contains('method == "setLastText"'));
      expect(native, contains('method == "setTrayLanguage"'));
      expect(native, contains('onGlobalHotkeyUp'));
      expect(native, contains('onTrayToggle'));
      expect(native, contains('onTrayLanguage'));
      expect(native, contains('onOpenSettings'));
      expect(native, contains('L"کپی آخرین متن"'));
      expect(native, contains('L"تغییر زبان"'));
      expect(native, contains('L"خروج"'));
      // No heavyweight keyboard hook (AV-friendly PTT via RegisterHotKey + GetAsyncKeyState).
      expect(native, isNot(contains('WH_KEYBOARD_LL')));
      expect(native, isNot(contains('SetWindowsHookEx')));
      expect(native, isNot(contains('powershell')));
    });

    test('CMake links winmm, Media Foundation, comdlg32 and advapi32', () {
      final cmake = File('windows/runner/CMakeLists.txt').readAsStringSync();
      for (final lib in [
        'winmm.lib',
        'mfplat.lib',
        'mfreadwrite.lib',
        'mfuuid.lib',
        'ole32.lib',
        'comdlg32.lib',
        'shell32.lib',
        'user32.lib',
        'gdi32.lib',
        'advapi32.lib',
      ]) {
        expect(cmake, contains(lib));
      }
    });

    test('window default size is clamped with SPI_GETWORKAREA and still shown immediately', () {
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      expect(mainCpp, contains('SPI_GETWORKAREA'));
      expect(mainCpp, contains('ResolveInitialWindowSize'));
      expect(mainCpp, contains('wWinMain: window shown immediately'));
      expect(mainCpp.indexOf('window.Show();'), greaterThan(mainCpp.indexOf('window.Create(')));
    });

    test('Dart settings UI exposes recorder, PTT/Toggle, live typing, auto-hide, wake word, startup', () {
      final cards = File('lib/ui/widgets/desktop_v2_cards.dart').readAsStringSync();
      expect(cards, contains('کلیدها را فشار دهید'));
      expect(cards, contains('Push-to-Talk'));
      expect(cards, contains('desktopHotkeyMode'));
      expect(cards, contains('desktopTypingMode'));
      expect(cards, contains('بسته‌شدن خودکار کپسول'));
      expect(cards, contains('بیدارباش صوتی'));
      expect(cards, contains('WakeWordMatcher.matches'));
      expect(cards, contains('desktopPillAutoHideSecondsOrDefault'));
      expect(cards, contains('desktopStartWithWindows'));
      expect(cards, contains('LiveTextDelta.deltaFor'));
      expect(cards, contains('onGlobalHotkeyUp'));
      expect(cards, contains('onTrayToggle'));
      final picker = File('lib/ui/desktop_file_picker.dart').readAsStringSync();
      expect(picker, contains('انتخاب فایل از کامپیوتر'));
      expect(picker, contains('DesktopNativeFilePicker'));
      final integration = File('lib/system_integration/desktop_integration.dart').readAsStringSync();
      expect(integration, contains('decodeAudioNative'));
      expect(integration, contains('pickFileNative'));
      expect(integration, contains('micListDevices'));
      expect(integration, contains('setStartup'));
      expect(integration, contains('onTrayLanguage'));
    });
  });

  group('v2.1.0 version + workflow', () {
    test('AppVersion is 2.1.0+18 and matches pubspec, About text, Runner.rc, build script', () {
      expect(AppVersion.version, '2.1.0');
      expect(AppVersion.build, 18);
      expect(AppVersion.full, '2.1.0+18');
      expect(File('pubspec.yaml').readAsStringSync(), contains('version: 2.1.0+18'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.1.0'));
      expect(settings, contains('نسخهٔ 2.1.0 (build 18)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,1,0,18'));
      expect(rc, contains('#define VERSION_AS_STRING "2.1.0"'));
      expect(File('build-apk.sh').readAsStringSync(), contains('VERSION=2.1.0'));
      expect(VersionComparator.isUpdateAvailable(current: '2.1.0+18', latestTag: 'v2.1.0'), isFalse);
      expect(VersionComparator.isUpdateAvailable(current: '2.0.3+17', latestTag: 'v2.1.0'), isTrue);
      expect(SemVer.parse('2.1.0+18')!.compareTo(SemVer.parse('v2.1.0')!), 0);
    });

    test('desktop workflow accepts the release tag input and docs/downloads copies match it', () {
      final yml = File('.github/workflows/build-desktop.yml').readAsStringSync();
      // The workflow file under .github/workflows/ is managed/committed by the
      // user (the app token cannot push workflow edits); the release job is
      // dispatched with `-f tag=v2.1.0`, which resolves the tag in every job.
      expect(yml, contains('workflow_dispatch:'));
      expect(yml, contains('description: "Release tag to attach artifacts to'));
      expect(yml, contains('inputs.tag'));
      expect(yml, contains('Build Desktop v4'));
      expect(yml, contains('-windows-x64-Setup.exe'));
      expect(yml, contains('gh release upload'));
      expect(File('docs/voiceaccept-build-desktop-v4.yml').readAsStringSync(), yml);
      final downloadCopy = File('/workspace/downloads/voiceaccept-build-desktop-v4.yml');
      if (downloadCopy.existsSync()) {
        expect(downloadCopy.readAsStringSync(), yml);
      }
    });

    test('update asset selection still prefers the portable ZIP over Setup.exe', () {
      const assets = [
        ReleaseAsset(name: 'VoiceAccept-v2.1.0-windows-x64-Setup.exe', sizeBytes: 12, downloadUrl: 'u'),
        ReleaseAsset(name: 'VoiceAccept-v2.1.0-windows-x64.zip', sizeBytes: 10, downloadUrl: 'u'),
        ReleaseAsset(name: 'VoiceAccept-v2.1.0-linux-x64.tar.gz', sizeBytes: 10, downloadUrl: 'u'),
        ReleaseAsset(name: 'VoiceAccept-v2.1.0-release.apk', sizeBytes: 10, downloadUrl: 'u'),
      ];
      expect(UpdateAssetSelector.select(assets, 'windows', version: '2.1.0')?.name,
          'VoiceAccept-v2.1.0-windows-x64.zip');
      expect(UpdateAssetSelector.select(assets, 'linux', version: '2.1.0')?.name,
          'VoiceAccept-v2.1.0-linux-x64.tar.gz');
      expect(UpdateAssetSelector.select(assets, 'android', version: '2.1.0')?.name,
          'VoiceAccept-v2.1.0-release.apk');
    });
  });
}
