import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Payload emitted by the native AudioRecord thread.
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

/// 16 kHz mono Float32 live microphone capture bridged to Android AudioRecord
/// through MethodChannel + EventChannel.
class AudioCaptureService {
  static const MethodChannel _method = MethodChannel('com.parsgrand.voiceaccept/audio');
  static const EventChannel _events = EventChannel('com.parsgrand.voiceaccept/audio_events');

  Stream<AudioCapturePacket>? _packetStream;
  bool _running = false;

  bool get isRunning => _running;

  Stream<AudioCapturePacket> get packets {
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
    try {
      return await _method.invokeMethod<bool>('hasPermission') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    try {
      return await _method.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      throw AudioCaptureException('پل میکروفن بومی فقط روی اندروید در دسترس است');
    }
  }

  Future<int> start({int sampleRate = 16000}) async {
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
    try {
      await _method.invokeMethod('stop');
    } on MissingPluginException {
      // no-op on non-Android hosts
    }
  }
}
