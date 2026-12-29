import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../system_integration/desktop_integration.dart';
import '../system_integration/startup_log.dart';
import 'audio_capture.dart';
import 'desktop_mic_recorder.dart';

/// v2.1.1: turns the native runner's `micDiagnostics` map into a precise
/// Persian message (no misleading ffmpeg error when the native bridge exists).
class WindowsMicErrorText {
  WindowsMicErrorText._();

  static bool _noDevice(Map<String, Object?> d) {
    final count = (d['deviceCount'] as num?)?.toInt();
    return d['error'] == 'no_input_device' || count == 0;
  }

  static String describe(Map<String, Object?> d) {
    final error = (d['error'] ?? '').toString();
    final mm = (d['mmresult'] as num?)?.toInt() ?? 0;
    final mmName = (d['mmresultName'] ?? 'MMRESULT($mm)').toString();
    if (_noDevice(d)) {
      return 'هیچ میکروفن یا دستگاه ورودی صدایی در ویندوز پیدا نشد؛ یک میکروفن وصل کنید و '
          'در تنظیمات ویندوز (Settings ← Privacy ← Microphone) دسترسی میکروفون را برای برنامه‌ها روشن کنید.';
    }
    if (error == 'wavein_open_failed' && mm == 4) {
      return 'میکروفن در اختیار برنامهٔ دیگری است یا دسترسی میکروفون توسط ویندوز بسته شده است '
          '(MMSYSERR_ALLOCATED · 4). برنامه‌های ضبط دیگر را ببندید و دسترسی میکروفون را بررسی کنید.';
    }
    if (error == 'wavein_open_failed') {
      return 'باز کردن میکروفن ویندوز ناموفق بود ($mmName). در تنظیمات ویندوز (Privacy ← Microphone) '
          'دسترسی برنامه‌ها را روشن کنید یا از تنظیمات ← دسکتاپ میکروفن دیگری انتخاب کنید.';
    }
    if (error == 'wavein_prepare_failed' || error == 'wavein_add_buffer_failed' || error == 'wavein_start_failed') {
      return 'راه‌اندازی جریان ضبط میکروفن ویندوز ناموفق بود ($error · $mmName). '
          'میکروفن را قطع و دوباره وصل کنید یا برنامه را دوباره باز کنید.';
    }
    if (error.isNotEmpty) {
      return 'راه‌اندازی میکروفن بومی ویندوز ناموفق بود ($error · $mmName).';
    }
    return 'باز کردن میکروفن بومی ویندوز ناموفق بود';
  }
}

/// v2.1.0: native Windows microphone capture through the runner's Win32
/// `waveIn*` bridge (`windows/runner/desktop_native.cpp`).
///
/// The C++ side opens the selected Windows recording device with `waveInOpen`,
/// downmixes to mono and resamples to 16 kHz 16-bit PCM, then streams raw
/// `s16le` bytes over the EventChannel `com.parsgrand.voiceaccept/mic_events`.
/// No `ffmpeg` installation is needed for live dictation on Windows.
///
/// The bytes are packetized with the same [Pcm16Packetizer] (50 ms packets,
/// RMS matching Android) used by the CLI recorder path.
class WindowsNativeMicRecorder {
  static const EventChannel _events = EventChannel('com.parsgrand.voiceaccept/mic_events');

  final int sampleRate;

  /// `winmic:default` (WAVE_MAPPER) or `winmic:<index>` from the native device
  /// list. Empty also means the Windows default device.
  final String deviceId;

  /// Test hooks.
  final Stream<List<int>> Function()? bytesStreamFactory;
  final Future<bool> Function({required String deviceId, required int sampleRate})? startNative;
  final Future<void> Function()? stopNative;
  final Future<Map<String, Object?>> Function()? diagnosticsNative;

  final StreamController<AudioCapturePacket> _packets =
      StreamController<AudioCapturePacket>.broadcast();
  Pcm16Packetizer? _packetizer;
  StreamSubscription<List<int>>? _sub;
  bool _accepting = false;
  bool _disposed = false;

  WindowsNativeMicRecorder({
    this.sampleRate = 16000,
    String? deviceId,
    this.bytesStreamFactory,
    this.startNative,
    this.stopNative,
    this.diagnosticsNative,
  })  : deviceId = (deviceId == null || deviceId.trim().isEmpty) ? 'winmic:default' : deviceId.trim();

  Stream<AudioCapturePacket> get packets => _packets.stream;
  bool get isRunning => _accepting;

  Stream<List<int>> _defaultBytesStream() {
    return _events.receiveBroadcastStream().map((event) {
      if (event is Uint8List) return event;
      if (event is List<int>) return event;
      if (event is List) {
        return event.whereType<int>().toList(growable: false);
      }
      return const <int>[];
    });
  }

  void _onBytes(List<int> bytes) {
    if (!_accepting || _disposed) return;
    final packetizer = _packetizer;
    if (packetizer == null) return;
    try {
      for (final packet in packetizer.add(bytes)) {
        if (!_packets.isClosed) _packets.add(packet);
      }
    } catch (_) {}
  }

  Future<void> start() async {
    if (_disposed) {
      throw AudioCaptureException('ضبط‌کنندهٔ میکروفن بسته شده است؛ برنامه را دوباره باز کنید.');
    }
    if (_accepting) return;
    _packetizer = Pcm16Packetizer(sampleRate: sampleRate);
    _accepting = true;
    try {
      final factory = bytesStreamFactory ?? _defaultBytesStream;
      _sub = factory().listen(
        _onBytes,
        onError: (Object error) {
          if (_accepting && !_packets.isClosed) {
            _packets.addError(AudioCaptureException('جریان صدای میکروفن ویندوز قطع شد: $error'));
          }
        },
        cancelOnError: false,
      );
      final starter = startNative ?? _defaultStart;
      final ok = await starter(deviceId: deviceId, sampleRate: sampleRate);
      if (!ok) {
        Map<String, Object?> diag = const {};
        try {
          final reader = diagnosticsNative ?? DesktopNativeBridge.micDiagnostics;
          diag = await reader();
        } catch (_) {}
        StartupLog.log('mic: native micStart failed device=$deviceId diag=$diag');
        throw AudioCaptureException(WindowsMicErrorText.describe(diag));
      }
    } on AudioCaptureException {
      await _cleanupFailedStart();
      rethrow;
    } on MissingPluginException {
      await _cleanupFailedStart();
      rethrow;
    } on PlatformException catch (e) {
      await _cleanupFailedStart();
      final detail = (e.message ?? '').trim();
      StartupLog.log('mic: native micStart PlatformException code=${e.code} detail=$detail');
      throw AudioCaptureException(
          'ضبط میکروفن بومی ویندوز ناموفق بود${detail.isEmpty ? '' : ': $detail'}');
    } catch (e) {
      await _cleanupFailedStart();
      if (e is AudioCaptureException) rethrow;
      StartupLog.log('mic: native micStart error: $e');
      throw AudioCaptureException('ضبط میکروفن بومی ویندوز ناموفق بود: $e');
    }
  }

  static Future<bool> _defaultStart({required String deviceId, required int sampleRate}) async {
    return DesktopNativeBridge.micStart(deviceId: deviceId, sampleRate: sampleRate);
  }

  Future<void> _cleanupFailedStart() async {
    _accepting = false;
    _packetizer = null;
    try {
      await _sub?.cancel();
    } catch (_) {}
    _sub = null;
    try {
      final stopper = stopNative ?? (() => DesktopNativeBridge.micStop());
      await stopper();
    } catch (_) {}
  }

  Future<void> stop() async {
    if (!_accepting && _sub == null) return;
    _accepting = false;
    final tail = _packetizer?.flush();
    if (tail != null && !_packets.isClosed) {
      try {
        _packets.add(tail);
      } catch (_) {}
    }
    _packetizer = null;
    final sub = _sub;
    _sub = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      final stopper = stopNative ?? (() => DesktopNativeBridge.micStop());
      await stopper();
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    try {
      if (!_packets.isClosed) await _packets.close();
    } catch (_) {}
  }
}

/// Device enumeration + availability helpers for the native Windows mic.
class WindowsNativeMicDevices {
  WindowsNativeMicDevices._();

  /// True only on a real Windows host where the runner channel can exist.
  static bool get isSupportedPlatform => Platform.isWindows;

  /// Lists real Windows recording devices through `waveInGetDevCapsW`.
  /// Returns an empty list when the native bridge is unavailable (tests/Linux).
  static Future<List<Map<String, Object?>>> list() async {
    try {
      return await DesktopNativeBridge.micListDevices();
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }
}
