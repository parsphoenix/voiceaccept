import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../audio/desktop_audio_decoder.dart';
import '../audio/desktop_audio_player.dart';
import '../storage/history_audio_store.dart';
import 'app_paths.dart';
import 'desktop_support.dart';
import 'desktop_tools.dart';

/// Device / permission snapshot used by the Setup wizard.
class DeviceStatus {
  final bool microphoneGranted;
  final bool notificationsGranted;
  final bool overlayGranted;
  final bool overlayRunning;
  final bool imeEnabled;
  final bool imeSelected;
  final bool batteryOptimizationIgnored;
  final int availableRamMb;
  final int totalRamMb;
  final String deviceModel;
  final String abi;
  final int cores;
  final int sdkInt;
  final String defaultIme;
  final bool accessibilityEnabled;
  final bool accessibilityConnected;
  final String bubbleMode;
  final bool volumeButtonToggle;

  const DeviceStatus({
    required this.microphoneGranted,
    required this.notificationsGranted,
    required this.overlayGranted,
    required this.overlayRunning,
    required this.imeEnabled,
    required this.imeSelected,
    required this.batteryOptimizationIgnored,
    required this.availableRamMb,
    required this.totalRamMb,
    required this.deviceModel,
    required this.abi,
    required this.cores,
    required this.sdkInt,
    required this.defaultIme,
    this.accessibilityEnabled = false,
    this.accessibilityConnected = false,
    this.bubbleMode = 'always',
    this.volumeButtonToggle = false,
  });

  static const DeviceStatus unknown = DeviceStatus(
    microphoneGranted: false,
    notificationsGranted: false,
    overlayGranted: false,
    overlayRunning: false,
    imeEnabled: false,
    imeSelected: false,
    batteryOptimizationIgnored: false,
    availableRamMb: 0,
    totalRamMb: 0,
    deviceModel: '',
    abi: '',
    cores: 0,
    sdkInt: 0,
    defaultIme: '',
  );

  /// Capability-honest snapshot for a desktop host: no Android permissions,
  /// no IME/overlay/battery-optimisation concept; microphone access is handled
  /// by the OS audio server, and the core count drives whisper.cpp threading.
  factory DeviceStatus.desktop({required String osName, required int cores}) => DeviceStatus(
        microphoneGranted: true,
        notificationsGranted: true,
        overlayGranted: false,
        overlayRunning: false,
        imeEnabled: false,
        imeSelected: false,
        batteryOptimizationIgnored: true,
        availableRamMb: 0,
        totalRamMb: 0,
        deviceModel: '$osName desktop',
        abi: '',
        cores: cores,
        sdkInt: 0,
        defaultIme: '',
      );

  factory DeviceStatus.fromMap(Map<Object?, Object?> map) {
    bool b(String k) => map[k] == true;
    int i(String k) => (map[k] as num?)?.toInt() ?? 0;
    String s(String k) => (map[k] ?? '').toString();
    return DeviceStatus(
      microphoneGranted: b('microphone'),
      notificationsGranted: b('notifications'),
      overlayGranted: b('overlay'),
      overlayRunning: b('overlayRunning'),
      imeEnabled: b('imeEnabled'),
      imeSelected: b('imeSelected'),
      batteryOptimizationIgnored: b('batteryOptimized'),
      availableRamMb: i('availableRamMb'),
      totalRamMb: i('totalRamMb'),
      deviceModel: s('deviceModel'),
      abi: s('abi'),
      cores: i('cores'),
      sdkInt: i('sdkInt'),
      defaultIme: s('defaultIme'),
      accessibilityEnabled: b('accessibilityEnabled'),
      accessibilityConnected: b('accessibility'),
      bubbleMode: 'always',
      volumeButtonToggle: b('volumeButtonToggle'),
    );
  }
}

class PickedFile {
  final String path;
  final String name;
  final int sizeBytes;

  const PickedFile({required this.path, required this.name, required this.sizeBytes});
}

class DecodedAudioFile {
  final Float32List samples;
  final int sampleRate;
  final int durationMs;
  final String name;

  const DecodedAudioFile({
    required this.samples,
    required this.sampleRate,
    required this.durationMs,
    required this.name,
  });
}

/// Bridge to the host platform.
///
/// Android uses the Kotlin `SystemBridge` MethodChannel (permissions, settings
/// deep links, file picker, audio decoding, overlay service, IME sync).
///
/// On Linux / Windows / macOS (`DesktopPlatformSupport.isDesktop`) **no
/// platform channel is ever invoked**: every method returns a clean typed
/// fallback (desktop app-data directory, pure-Dart / ffmpeg WAV decoding,
/// file-manager reveal, desktop DeviceStatus) so a `MissingPluginException` can
/// never escape to the UI.
class PlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/system');

  final DesktopPlatformSupport? supportOverride;
  final DesktopToolchain? toolchainOverride;
  final HistoryAudioStore? audioStoreOverride;

  PlatformBridge({this.supportOverride, this.toolchainOverride, this.audioStoreOverride});

  HistoryAudioStore? _audioStore;
  HistoryAudioStore get _audioStoreOrCreate => _audioStore ??= (audioStoreOverride ?? HistoryAudioStore());
  String? _playbackTempPath;
  String? _playbackOriginalPath;

  DesktopPlatformSupport get support => supportOverride ?? DesktopPlatformSupport.current();

  DesktopToolchain? _toolchain;
  DesktopToolchain get toolchain => _toolchain ??= (toolchainOverride ?? DesktopToolchain.detect());

  bool get isAndroid => support.isAndroid;

  Future<DeviceStatus> getStatus() async {
    if (!isAndroid) {
      return DeviceStatus.desktop(
        osName: Platform.operatingSystem == 'linux'
            ? 'Linux'
            : Platform.operatingSystem == 'windows'
                ? 'Windows'
                : Platform.operatingSystem == 'macos'
                    ? 'macOS'
                    : Platform.operatingSystem,
        cores: Platform.numberOfProcessors,
      );
    }
    try {
      final map = await _channel.invokeMethod<Map>('getStatus');
      if (map == null) return DeviceStatus.unknown;
      return DeviceStatus.fromMap(map.cast<Object?, Object?>());
    } on MissingPluginException {
      return DeviceStatus.unknown;
    } on PlatformException {
      return DeviceStatus.unknown;
    }
  }

  Future<bool> requestPermission(String name) async {
    if (!isAndroid) {
      // Desktop: the OS audio server grants capture implicitly (or the CLI
      // recorder fails with a clear message); Android-only permissions are moot.
      return name == 'microphone';
    }
    try {
      return await _channel.invokeMethod<bool>('requestPermission', {'name': name}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openSettings(String target) async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openSettings', {'target': target}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<PickedFile?> pickFile({String kind = 'audio'}) async {
    if (!isAndroid) return null; // desktop uses the in-app path picker dialog
    try {
      final map = await _channel.invokeMethod<Map>('pickFile', {'kind': kind});
      if (map == null) return null;
      final m = map.cast<Object?, Object?>();
      return PickedFile(
        path: (m['path'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        sizeBytes: (m['size'] as num?)?.toInt() ?? 0,
      );
    } on MissingPluginException {
      return null;
    }
  }

  Future<bool> shareText(String text) async {
    if (!isAndroid) return false; // UI falls back to clipboard + snack
    try {
      return await _channel.invokeMethod<bool>('shareText', {'text': text}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Shares an exported file (.docx/.pdf/.srt) through the Android share sheet.
  /// On desktop it reveals the file in the OS file manager instead.
  Future<bool> shareFile(String path, {String? mimeType}) async {
    if (!isAndroid) return revealFile(path);
    try {
      return await _channel.invokeMethod<bool>('shareFile', {
            'path': path,
            if (mimeType != null) 'mimeType': mimeType,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Opens the folder containing [path] in the OS file manager (desktop only).
  Future<bool> revealFile(String path) async {
    if (!isAndroid) {
      try {
        if (Platform.isWindows) {
          await Process.start('explorer.exe', ['/select,', path]);
          return true;
        }
        if (Platform.isMacOS) {
          await Process.start('open', ['-R', path]);
          return true;
        }
        if (Platform.isLinux) {
          final file = File(path);
          final target = await file.exists() ? file.parent.path : path;
          await Process.start('xdg-open', [target]);
          return true;
        }
      } catch (_) {
        return false;
      }
      return false;
    }
    return false;
  }

  Future<bool> startOverlay() async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('startOverlay') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> stopOverlay() async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('stopOverlay') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Persists the active model / language / prompt for the IME, overlay bubble
  /// and Quick Settings tile (same app process, SharedPreferences).
  Future<void> syncDictationConfig(Map<String, Object?> config) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod('syncConfig', config);
    } on MissingPluginException {
      // non-Android host
    } catch (_) {}
  }

  /// Plays a saved audio file with the native MediaPlayer; returns duration ms
  /// (or -1 when playback could not start). Android-only; desktop returns -1.
  /// v2.0.0: encrypted `VAAU1` files are transparently decrypted to a temp
  /// file for playback, and that temp file is deleted on [stopAudio].
  Future<int> playAudio(String path) async {
    await _cleanupPlaybackTemp();
    var playPath = path;
    try {
      final resolved = await _audioStoreOrCreate.resolveReadablePath(path);
      if (resolved != null && resolved != path) {
        playPath = resolved;
        _playbackTempPath = resolved;
        _playbackOriginalPath = path;
      }
    } catch (_) {
      return -1;
    }
    if (!isAndroid) {
      // Desktop (v2.0.1): play through ffplay so wav/mp3/m4a/ogg/opus/flac/wma/
      // webm history recordings all play back in the History screen.
      final exists = await File(playPath).exists();
      if (!exists) {
        await _cleanupPlaybackTemp();
        return -1;
      }
      final duration = await _desktopPlayerOrCreate.play(playPath, fallbackDurationMs: fallbackDurationMs ?? 0);
      if (duration <= 0) await _cleanupPlaybackTemp();
      return duration;
    }
    try {
      return await _channel.invokeMethod<int>('audioPlay', {'path': playPath}) ?? -1;
    } on MissingPluginException {
      await _cleanupPlaybackTemp();
      return -1;
    } on PlatformException {
      await _cleanupPlaybackTemp();
      return -1;
    }
  }

  /// Optional duration hint when neither ffprobe nor a WAV header is available.
  int? fallbackDurationMs;

  DesktopAudioPlayer? _desktopPlayer;
  DesktopAudioPlayer get _desktopPlayerOrCreate =>
      _desktopPlayer ??= DesktopAudioPlayer(toolchain: toolchain);

  Future<void> _cleanupPlaybackTemp() async {
    final temp = _playbackTempPath;
    final original = _playbackOriginalPath;
    _playbackTempPath = null;
    _playbackOriginalPath = null;
    if (temp != null) {
      await _audioStoreOrCreate.cleanupTemp(temp, original ?? temp);
    }
  }

  /// Seeks the current playback position (milliseconds) — waveform scrubbing.
  Future<int> seekAudio(int positionMs) async {
    if (!isAndroid) {
      try {
        return await _desktopPlayerOrCreate.seek(positionMs);
      } catch (_) {
        return -1;
      }
    }
    try {
      return await _channel.invokeMethod<int>('audioSeek', {'positionMs': positionMs}) ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  /// Current native playback position in milliseconds (-1 when stopped).
  Future<int> audioPosition() async {
    if (!isAndroid) {
      try {
        return _desktopPlayer?.positionMs ?? -1;
      } catch (_) {
        return -1;
      }
    }
    try {
      return await _channel.invokeMethod<int>('audioPosition') ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  Future<void> stopAudio() async {
    if (!isAndroid) {
      try {
        await _desktopPlayer?.stop();
      } catch (_) {}
      await _cleanupPlaybackTemp();
      return;
    }
    try {
      await _channel.invokeMethod('audioStop');
    } on MissingPluginException {
      // non-Android host
    } catch (_) {}
    await _cleanupPlaybackTemp();
  }

  /// App-specific data directory used for downloaded models, saved audio,
  /// drafts, the session journal and logs.
  /// - Android: external files dir (host channel).
  /// - Desktop: `AppPaths.appDataDir()` (e.g. `~/.local/share/VoiceAccept`).
  Future<String?> getAppDocumentsDir() async {
    if (!isAndroid) {
      try {
        final dir = await AppPaths.appDataDir();
        return dir.path;
      } catch (_) {
        return null;
      }
    }
    try {
      return await _channel.invokeMethod<String>('getAppDocumentsDir');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<DecodedAudioFile?> decodeAudioFile(PickedFile file) async {
    if (!isAndroid) {
      try {
        final decoded = await DesktopAudioDecoder.decodeFile(
          file.path,
          name: file.name,
          toolchain: toolchain,
        );
        return DecodedAudioFile(
          samples: decoded.samples,
          sampleRate: decoded.sampleRate,
          durationMs: decoded.durationMs,
          name: decoded.name,
        );
      } on DesktopAudioDecodeException catch (e) {
        final msg = e.detail == null || e.detail!.isEmpty ? e.message : '${e.message} — ${e.detail}';
        throw Exception(msg);
      } catch (e) {
        throw Exception('رمزگشایی فایل صوتی روی دسکتاپ ناموفق بود: $e');
      }
    }
    try {
      final map = await _channel.invokeMethod<Map>('decodeAudioFile', {'path': file.path});
      if (map == null) return null;
      final m = map.cast<Object?, Object?>();
      final samples = m['samples'];
      if (samples is! Float32List) return null;
      return DecodedAudioFile(
        samples: samples,
        sampleRate: (m['sampleRate'] as num?)?.toInt() ?? 16000,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? (samples.length / 16).round(),
        name: (m['name'] ?? file.name).toString(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      throw Exception(e.message ?? 'رمزگشایی فایل صوتی ناموفق بود');
    }
  }

  /// v1.6.0 «Share-to-VoiceAccept»: returns the audio file shared into the app
  /// (copied to the cache dir by MainActivity), or null when there is none.
  Future<PickedFile?> getSharedAudio() async {
    if (!isAndroid) return null;
    try {
      final map = await _channel.invokeMethod<Map>('getSharedAudio');
      if (map == null) return null;
      final m = map.cast<Object?, Object?>();
      final path = (m['path'] ?? '').toString();
      if (path.isEmpty) return null;
      return PickedFile(
        path: path,
        name: (m['name'] ?? 'shared_audio').toString(),
        sizeBytes: 0,
      );
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// v1.6.0 «افزودن به تقویم»: opens the calendar insert screen
  /// (ACTION_INSERT) — no calendar permission needed. Android-only; on desktop
  /// the UI copies a structured event text to the clipboard instead (see
  /// `CalendarEventText`), so this returns false without touching a channel.
  Future<bool> addCalendarEvent({
    required String title,
    String notes = '',
    int? beginMs,
    int? endMs,
    bool allDay = false,
  }) async {
    if (!isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('addCalendarEvent', {
            'title': title,
            'notes': notes,
            if (beginMs != null) 'beginMs': beginMs,
            if (endMs != null) 'endMs': endMs,
            'allDay': allDay,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
