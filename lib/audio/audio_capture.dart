import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import 'desktop_mic_recorder.dart';

/// Payload emitted by the native AudioRecord thread (or the desktop CLI
/// recorder fallback).
class AudioCapturePacket {
  final Float32List samples;
  final double rms;
  final int sequence;

  const AudioCapturePacket({required this.samples, required this.rms, required this.sequence});
}

class AudioCaptureException implements Exception {
  final String message;
  AudioCaptureException(this.message);
  @override
  String toString() => message;
}

/// 16 kHz mono Float32 live microphone capture.
///
/// - Android: bridged to `AudioRecord` through MethodChannel + EventChannel.
/// - Desktop (Linux/Windows/macOS): an external CLI recorder
///   (`arecord` / `ffmpeg`) is piped into 50 ms packets — no native plugin is
///   bundled, so desktop builds never depend on extra C++ audio libraries.
///   When no recorder is installed a clean [AudioCaptureException] explains
///   what to install (or to use File mode / Cloud STT).
class AudioCaptureService {
  static const MethodChannel _method = MethodChannel('com.parsgrand.voiceaccept/audio');
  static const EventChannel _events = EventChannel('com.parsgrand.voiceaccept/audio_events');

  final DesktopPlatformSupport? supportOverride;
  final DesktopToolchain? toolchainOverride;
  final Future<Process> Function(String executable, List<String> arguments)? processLauncher;
  final String? windowsDeviceOverride;

  /// v2.0.0: selected desktop microphone + enable switch (settings).
  String? _desktopMicDeviceId;
  bool _desktopMicEnabled = true;

  AudioCaptureService({
    this.supportOverride,
    this.toolchainOverride,
    this.processLauncher,
    this.windowsDeviceOverride,
    String? desktopMicDeviceId,
    bool desktopMicEnabled = true,
  })  : _desktopMicDeviceId = desktopMicDeviceId,
        _desktopMicEnabled = desktopMicEnabled;

  /// Applies the chosen desktop microphone/device switch; recreates the
  /// recorder only when it is not running.
  void configureDesktopMic({String? deviceId, bool enabled = true}) {
    final changed = deviceId != _desktopMicDeviceId || enabled != _desktopMicEnabled;
    _desktopMicDeviceId = deviceId;
    _desktopMicEnabled = enabled;
    if (changed && !_running) {
      final old = _desktop;
      _desktop = null;
      // v2.0.1: dispose the old recorder (stop + close its stream) instead of
      // leaking it; an ignored late event from it can no longer reach the UI.
      if (old != null) {
        unawaited(old.dispose().then((_) {}, onError: (_) {}));
      }
    }
  }

  DesktopPlatformSupport get _support => supportOverride ?? DesktopPlatformSupport.current();

  Stream<AudioCapturePacket>? _packetStream;
  DesktopMicRecorder? _desktop;
  StreamSubscription<AudioCapturePacket>? _desktopSub;
  bool _running = false;

  bool get isRunning => _running;

  DesktopMicRecorder? get _desktopRecorder {
    if (!_support.isDesktop) return null;
    return _desktop ??= DesktopMicRecorder(
      support: _support,
      toolchain: toolchainOverride,
      processLauncher: processLauncher,
      windowsDeviceOverride: windowsDeviceOverride,
      deviceId: _desktopMicDeviceId,
      enabled: _desktopMicEnabled,
    );
  }

  Stream<AudioCapturePacket> get packets {
    if (_support.isDesktop) {
      return _desktopRecorder!.packets;
    }
    _packetStream ??= _events.receiveBroadcastStream().map((event) {
      final map = (event as Map).cast<Object?, Object?>();
      final type = map['type'] as String?;
      final data = map['data'];
      final rms = (map['rms'] as num?)?.toDouble() ?? 0;
      final seq = (map['seq'] as num?)?.toInt() ?? 0;
      if (type == 'samples' && data is Float32List) {
        return AudioCapturePacket(samples: data, rms: rms, sequence: seq);
      }
      return AudioCapturePacket(samples: Float32List(0), rms: rms, sequence: seq);
    }).asBroadcastStream();
    return _packetStream!;
  }

  Future<bool> hasPermission() async {
    if (_support.isDesktop) return true; // handled by the OS / audio server
    try {
      return await _method.invokeMethod<bool>('hasPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (_support.isDesktop) return true;
    try {
      return await _method.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      throw AudioCaptureException('پل میکروفن بومی فقط روی اندروید در دسترس است');
    }
  }

  Future<int> start({int sampleRate = 16000}) async {
    final desktop = _desktopRecorder;
    if (desktop != null) {
      try {
        await desktop.start(sampleRate: sampleRate);
      } on AudioCaptureException {
        rethrow;
      } on MissingPluginException {
        throw AudioCaptureException('ضبط صدا روی دسکتاپ به arecord یا ffmpeg نیاز دارد');
      } catch (e) {
        throw AudioCaptureException('شروع ضبط روی دسکتاپ ناموفق بود: $e');
      }
      _running = true;
      return sampleRate;
    }
    try {
      final result = await _method.invokeMethod<int>('start', {'sampleRate': sampleRate});
      _running = true;
      return result ?? sampleRate;
    } on PlatformException catch (e) {
      throw AudioCaptureException(e.message ?? 'شروع ضبط ناموفق بود');
    } on MissingPluginException {
      throw AudioCaptureException('ضبط صدا فقط روی نسخهٔ اندروید فعال است');
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    final desktop = _support.isDesktop ? _desktop : null;
    if (_support.isDesktop) {
      if (desktop != null) {
        try {
          await desktop.stop();
        } catch (_) {}
      }
      try {
        await _desktopSub?.cancel();
      } catch (_) {}
      _desktopSub = null;
      return;
    }
    try {
      await _method.invokeMethod('stop');
    } on MissingPluginException {
      // no-op on non-Android hosts
    }
  }
}
