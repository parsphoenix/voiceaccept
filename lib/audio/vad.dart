import 'dart:math' as math;
import 'dart:typed_data';

import 'mic_sensitivity.dart';

enum VadDecision { silence, speech, speechStart, speechEnd }

/// Energy-based Voice Activity Detection with adaptive noise floor.
///
/// Works on 20–30 ms frames of 16 kHz mono Float32 PCM. It skips silence
/// (preventing Whisper hallucinations), detects natural speech endpoints and
/// is deterministic/pure-Dart so it is fully unit-testable.
class EnergyVad {
  final double threshold;
  final int silenceMs;
  final int speechMs;
  final int sampleRate;

  /// v1.5.0 quiet-voice mode (legacy; kept for older callers/tests).
  final bool quietMode;

  /// v1.6.0 microphone sensitivity slider (0.2 … 2.0, default 1.0 =
  /// «استاندارد»). At 1.0 the classic threshold (max(base, 3× noise floor))
  /// applies — room hum no longer starts a recording.
  final double sensitivity;

  bool _inSpeech = false;
  int _speechSamples = 0;
  int _silenceSamples = 0;
  double _noiseFloor = 0.004;

  EnergyVad({
    this.threshold = 0.018,
    this.silenceMs = 700,
    this.speechMs = 120,
    this.sampleRate = 16000,
    this.quietMode = false,
    this.sensitivity = 1.0,
  });

  bool get inSpeech => _inSpeech;
  double get noiseFloor => _noiseFloor;

  void reset() {
    _inSpeech = false;
    _speechSamples = 0;
    _silenceSamples = 0;
  }

  static double frameRms(Float32List frame) {
    if (frame.isEmpty) return 0;
    var sum = 0.0;
    for (final v in frame) {
      sum += v * v;
    }
    return math.sqrt(sum / frame.length);
  }

  VadDecision analyzeFrame(Float32List frame) {
    if (frame.isEmpty) return VadDecision.silence;
    final rms = frameRms(frame);
    // Adaptive noise floor. Default: classic threshold vs 3× noise floor.
    // quietMode (v1.5.0): the user threshold applies at 35 % strength and the
    // noise-floor factor is 2.5×, so soft speech crosses it while a quiet
    // room's hiss stays below.
    final effectiveThreshold = _effectiveThreshold();

    if (!_inSpeech) {
      if (rms > effectiveThreshold) {
        _speechSamples += frame.length;
        _silenceSamples = 0;
        if (_speechSamples >= _msToSamples(speechMs)) {
          _inSpeech = true;
          _speechSamples = 0;
          return VadDecision.speechStart;
        }
      } else {
        _speechSamples = 0;
        _noiseFloor = _noiseFloor * 0.95 + rms * 0.05;
      }
      return VadDecision.silence;
    }

    // Currently in speech.
    if (rms > effectiveThreshold * 0.7) {
      _silenceSamples = 0;
      return VadDecision.speech;
    }
    _silenceSamples += frame.length;
    if (_silenceSamples >= _msToSamples(silenceMs)) {
      _inSpeech = false;
      _silenceSamples = 0;
      _speechSamples = 0;
      return VadDecision.speechEnd;
    }
    return VadDecision.speech;
  }

  double _effectiveThreshold() {
    // Legacy quiet mode (sensitivity left at default) keeps its old formula.
    if (quietMode && (sensitivity - 1.0).abs() < 1e-6) {
      return math.max(threshold * 0.35, _noiseFloor * 2.5);
    }
    final base = threshold * MicSensitivity.vadThresholdScale(sensitivity);
    final floor = _noiseFloor * MicSensitivity.noiseFloorFactor(sensitivity);
    return math.max(base, floor);
  }

  int _msToSamples(int ms) => (sampleRate * ms / 1000).round();
}

/// Interface for a neural VAD (Silero VAD ONNX). Kept pluggable; the ONNX
/// runtime is not bundled in this APK, so [OnnxSileroVad] reports unavailable.
abstract class SileroVadAdapter {
  bool get isAvailable;
  Future<void> load(String onnxPath);
  Future<bool> isSpeech(Float32List samples);
  Future<void> dispose();
}

class OnnxSileroVad implements SileroVadAdapter {
  bool _loaded = false;
  String? _path;

  @override
  bool get isAvailable => false;

  @override
  Future<void> load(String onnxPath) async {
    _path = onnxPath;
    _loaded = false;
    throw UnsupportedError(
        'Silero VAD ONNX به رانتایم ONNX نیاز دارد که در این نسخه از برنامه بسته‌بندی نشده است. '
        'از VAD انرژی‌محور داخلی استفاده کنید.');
  }

  @override
  Future<bool> isSpeech(Float32List samples) async => false;

  @override
  Future<void> dispose() async {
    _loaded = false;
    _path = null;
  }

  bool get isLoaded => _loaded;
  String? get path => _path;
}
