import 'dart:math' as math;
import 'dart:typed_data';

/// Growable 16 kHz PCM accumulator with a maximum window. Used by the streaming
/// coordinator to hold the utterance audio and extract sliding windows.
class PcmAccumulator {
  final int maxSamples;
  Float32List _buffer;
  int _length = 0;

  PcmAccumulator({this.maxSamples = 16000 * 30})
      : _buffer = Float32List(math.min(maxSamples, 16000 * 10));

  int get length => _length;
  int get durationMs => (_length / 16.0).round(); // 16 samples per ms at 16 kHz
  bool get isEmpty => _length == 0;

  void add(Float32List samples) {
    if (samples.isEmpty) return;
    _ensureCapacity(_length + samples.length);
    if (_length + samples.length > maxSamples) {
      // Drop oldest audio to make room (sliding window).
      final overflow = _length + samples.length - maxSamples;
      final keep = _length - overflow;
      if (keep > 0) {
        _buffer.setRange(0, keep, _buffer, overflow);
        _length = keep;
      } else {
        _length = 0;
      }
    }
    _buffer.setRange(_length, _length + samples.length, samples);
    _length += samples.length;
  }

  void _ensureCapacity(int needed) {
    if (needed <= _buffer.length) return;
    final target = math.min(maxSamples, math.max(needed, _buffer.length * 2));
    final next = Float32List(target);
    next.setRange(0, _length, _buffer);
    _buffer = next;
  }

  /// Last [ms] milliseconds (defaults to everything up to [maxSamples]).
  Float32List window({int? ms}) {
    if (_length == 0) return Float32List(0);
    final n = ms == null ? _length : math.min(_length, (ms * 16));
    final out = Float32List(n);
    out.setRange(0, n, _buffer, _length - n);
    return out;
  }

  /// Samples from [startSample] to the end.
  Float32List fromSample(int startSample) {
    final start = startSample.clamp(0, _length);
    final out = Float32List(_length - start);
    out.setRange(0, out.length, _buffer, start);
    return out;
  }

  Float32List get all {
    final out = Float32List(_length);
    out.setRange(0, _length, _buffer);
    return out;
  }

  void clear() {
    _length = 0;
  }

  /// Drops the first [count] samples (used when a window slides forward).
  void dropFirst(int count) {
    if (count <= 0) return;
    if (count >= _length) {
      _length = 0;
      return;
    }
    _buffer.setRange(0, _length - count, _buffer, count);
    _length -= count;
  }
}
