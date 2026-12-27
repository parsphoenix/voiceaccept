import 'dart:math' as math;
import 'dart:typed_data';

/// Fixed-capacity circular buffer for 16 kHz mono Float32 PCM samples.
class FloatRingBuffer {
  final int capacity;
  late final Float32List _data;
  int _writeIndex = 0;
  int _length = 0;

  FloatRingBuffer(this.capacity)
      : assert(capacity > 0),
        _data = Float32List(capacity);

  int get length => _length;
  bool get isEmpty => _length == 0;
  bool get isFull => _length == capacity;

  void clear() {
    _writeIndex = 0;
    _length = 0;
  }

  void add(double sample) {
    _data[_writeIndex] = sample;
    _writeIndex = (_writeIndex + 1) % capacity;
    if (_length < capacity) _length++;
  }

  void addAll(Float32List samples) {
    if (samples.isEmpty) return;
    if (samples.length >= capacity) {
      // Keep only the newest `capacity` samples.
      _data.setRange(0, capacity, samples, samples.length - capacity);
      _writeIndex = 0;
      _length = capacity;
      return;
    }
    for (var i = 0; i < samples.length; i++) {
      _data[_writeIndex] = samples[i];
      _writeIndex = (_writeIndex + 1) % capacity;
      if (_length < capacity) _length++;
    }
  }

  /// Returns the last [count] samples in chronological order (or all available
  /// when [count] is null / larger than the filled length).
  Float32List latest([int? count]) {
    final n = math.min(count ?? _length, _length);
    final out = Float32List(n);
    if (n == 0) return out;
    final start = (_writeIndex - n + capacity * 4) % capacity;
    if (start + n <= capacity) {
      out.setRange(0, n, _data, start);
    } else {
      final first = capacity - start;
      out.setRange(0, first, _data, start);
      out.setRange(first, n, _data, 0);
    }
    return out;
  }

  /// Root-mean-square amplitude of the last [lastN] samples.
  double rms({int? lastN}) {
    final n = math.min(lastN ?? _length, _length);
    if (n <= 0) return 0;
    final start = (_writeIndex - n + capacity * 4) % capacity;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final v = _data[(start + i) % capacity];
      sum += v * v;
    }
    return math.sqrt(sum / n);
  }

  double peak({int? lastN}) {
    final n = math.min(lastN ?? _length, _length);
    if (n <= 0) return 0;
    final start = (_writeIndex - n + capacity * 4) % capacity;
    var p = 0.0;
    for (var i = 0; i < n; i++) {
      final v = _data[(start + i) % capacity].abs();
      if (v > p) p = v;
    }
    return p;
  }
}
