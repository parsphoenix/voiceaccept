import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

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

/// Bridge to the Android host (permissions, settings deep links, file picker,
/// audio decoding, overlay service, IME sync).
class PlatformBridge {
  static const MethodChannel _channel = MethodChannel('com.parsgrand.voiceaccept/system');

  bool get isAndroid => true;

  Future<DeviceStatus> getStatus() async {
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
    try {
      return await _channel.invokeMethod<bool>('requestPermission', {'name': name}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> openSettings(String target) async {
    try {
      return await _channel.invokeMethod<bool>('openSettings', {'target': target}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<PickedFile?> pickFile({String kind = 'audio'}) async {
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
    try {
      return await _channel.invokeMethod<bool>('shareText', {'text': text}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Shares an exported file (.docx/.pdf) through the Android share sheet.
  Future<bool> shareFile(String path, {String? mimeType}) async {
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

  Future<bool> startOverlay() async {
    try {
      return await _channel.invokeMethod<bool>('startOverlay') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> stopOverlay() async {
    try {
      return await _channel.invokeMethod<bool>('stopOverlay') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Persists the active model / language / prompt for the IME, overlay bubble
  /// and Quick Settings tile (same app process, SharedPreferences).
  Future<void> syncDictationConfig(Map<String, Object?> config) async {
    try {
      await _channel.invokeMethod('syncConfig', config);
    } on MissingPluginException {
      // non-Android host
    } catch (_) {}
  }

  /// Plays a saved audio file with the native MediaPlayer; returns duration ms
  /// (or -1 when playback could not start).
  Future<int> playAudio(String path) async {
    try {
      return await _channel.invokeMethod<int>('audioPlay', {'path': path}) ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  /// Seeks the current playback position (milliseconds) — waveform scrubbing.
  Future<int> seekAudio(int positionMs) async {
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
    try {
      return await _channel.invokeMethod<int>('audioPosition') ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  Future<void> stopAudio() async {
    try {
      await _channel.invokeMethod('audioStop');
    } on MissingPluginException {
      // non-Android host
    } catch (_) {}
  }

  /// App-specific documents directory (external files dir on Android) used
  /// for downloaded models and exported transcripts.
  Future<String?> getAppDocumentsDir() async {
    try {
      return await _channel.invokeMethod<String>('getAppDocumentsDir');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<DecodedAudioFile?> decodeAudioFile(PickedFile file) async {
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
  /// (ACTION_INSERT) — no calendar permission needed.
  Future<bool> addCalendarEvent({
    required String title,
    String notes = '',
    int? beginMs,
    int? endMs,
    bool allDay = false,
  }) async {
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
