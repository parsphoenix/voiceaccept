/// Pause / resume state machine for dictation (v1.5.0).
///
/// While paused, incoming audio packets are **discarded**: they are never
/// appended to the segment buffer and therefore never transcribed or
/// duplicated. Resuming continues the same segment so the final text
/// concatenates seamlessly. Pure Dart so it is unit-testable.
class PauseGate {
  bool _paused = false;
  int _discardedSamples = 0;
  int _acceptedSamples = 0;

  bool get paused => _paused;
  int get discardedSamples => _discardedSamples;
  int get acceptedSamples => _acceptedSamples;

  /// Enters pause. Returns true when the state actually changed.
  bool pause() {
    if (_paused) return false;
    _paused = true;
    return true;
  }

  /// Leaves pause. Returns true when the state actually changed.
  bool resume() {
    if (!_paused) return false;
    _paused = false;
    return true;
  }

  /// Returns true when a packet of [samples] should be appended to the segment.
  /// While paused the packet is counted as discarded and returns false.
  bool shouldAppend(int samples) {
    if (_paused) {
      _discardedSamples += samples;
      return false;
    }
    _acceptedSamples += samples;
    return true;
  }

  void reset() {
    _paused = false;
    _discardedSamples = 0;
    _acceptedSamples = 0;
  }
}
