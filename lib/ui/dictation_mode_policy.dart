/// v1.8.0 — single source of truth for the routing of «زنده» (Live) and
/// «استریمینگ» (Streaming).
///
/// The v1.7.0 controller ran the live incremental decoder for *both* modes, so
/// «زنده» also streamed partial text while speaking and the two modes looked
/// inverted. These pure rules keep the behaviour explicit and unit-testable:
///
///  * Streaming (`streaming == true`): while the user speaks, the incremental
///    decoder runs on every step and provisional (gray) words appear live in
///    the transcription box; VAD silence commits the current segment and
///    listening continues.
///  * Live (`streaming == false`): the microphone is recorded silently and no
///    live text is emitted; the complete transcription appears only after the
///    recording is stopped (`stop()`).
class DictationModePolicy {
  DictationModePolicy._();

  /// Whether the periodic live decoder (`_tick`) may run while listening.
  static bool liveTickWhileListening({required bool streaming}) => streaming;

  /// Whether provisional / partial text is shown during speech.
  static bool showLiveTextWhileListening({required bool streaming}) => streaming;

  /// Whether a VAD speech-end commits the segment in place and keeps listening.
  static bool autoEndpointKeepsListening({required bool streaming}) => streaming;

  /// Whether stopping the session shows the finalized transcript (both modes):
  /// Live shows it after stop, Streaming appends the remaining tail after stop.
  static bool showsTranscriptAfterStop({required bool streaming}) => true;
}
