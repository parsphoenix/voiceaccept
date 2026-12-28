import 'dart:typed_data';

import 'audio_capture.dart';
import 'vad.dart';

/// v2.1.0: pure wake-word matching + speech segmentation helpers.
///
/// The matcher normalises Persian/Arabic characters (ي/ك/آ…), removes ZWNJ,
/// diacritics, spaces and punctuation, and compares case-insensitively. For the
/// default phrase (`voice accept`), the natural Persian transliteration
/// «ویس اکسپت» (و «ویساکسپت») is accepted as an equivalent alias.
class WakeWordMatcher {
  WakeWordMatcher._();

  static const String defaultPhrase = 'voice accept';

  static const List<String> defaultAliases = ['voiceaccept', 'ویساکسپت'];

  static const Map<String, String> _charMap = {
    'ي': 'ی', // Arabic yeh → Persian yeh
    'ى': 'ی',
    'ئ': 'ی',
    'ك': 'ک', // Arabic kaf → Persian kaf
    'ة': 'ه',
    'ۀ': 'ه',
    'أ': 'ا',
    'إ': 'ا',
    'آ': 'ا',
    'ٱ': 'ا',
    'ؤ': 'و',
  };

  /// Normalises text for robust phrase comparison.
  static String normalize(String input) {
    if (input.isEmpty) return '';
    final lower = input.toLowerCase();
    final buffer = StringBuffer();
    for (final rune in lower.runes) {
      // Drop diacritics (harakat) U+064B..U+065F and superscript alef.
      if ((rune >= 0x064B && rune <= 0x065F) || rune == 0x0670) continue;
      // Drop ZWNJ / ZWJ / tatweel / directional marks.
      if (rune == 0x200C || rune == 0x200D || rune == 0x0640 || rune == 0x200E || rune == 0x200F) {
        continue;
      }
      final ch = String.fromCharCode(rune);
      final mapped = _charMap[ch] ?? ch;
      // Keep letters (Latin + Persian/Arabic) and digits only; spaces and
      // punctuation are ignored so «ویس، اکسپت!» equals «ویس اکسپت».
      final code = mapped.runes.first;
      final isDigit = code >= 0x30 && code <= 0x39;
      final isLatin = code >= 0x61 && code <= 0x7A;
      final isPersianDigit = code >= 0x0660 && code <= 0x0669;
      // Persian/Arabic letters: include پ چ ژ گ (U+067E/0686/0698/06AF) and
      // the Arabic presentation range, while punctuation (، ؛ ؟ …) is dropped.
      final isPersian = (code >= 0x0621 && code <= 0x063A) ||
          (code >= 0x0641 && code <= 0x064A) ||
          (code >= 0x066E && code <= 0x06D3) ||
          (code >= 0x06FA && code <= 0x06FF);
      if (isDigit || isLatin || isPersianDigit || isPersian) buffer.write(mapped);
    }
    return buffer.toString();
  }

  static bool _isDefaultPhrase(String normalized) =>
      normalized == 'voiceaccept' || normalized == 'ویساکسپت';

  /// True when [transcript] contains the wake [phrase].
  static bool matches(String transcript, String phrase) {
    final normPhrase = normalize(phrase.trim().isEmpty ? defaultPhrase : phrase);
    final normText = normalize(transcript);
    if (normPhrase.isEmpty || normText.isEmpty) return false;
    if (normText.contains(normPhrase)) return true;
    if (_isDefaultPhrase(normPhrase)) {
      for (final alias in defaultAliases) {
        if (normText.contains(alias)) return true;
      }
    }
    return false;
  }
}

/// Accumulates microphone frames into short speech segments suitable for a
/// wake-word transcription pass (VAD based, lightweight, no neural VAD).
///
/// It keeps a small pre-roll (~400 ms) so the start of the wake phrase is not
/// clipped, ends a segment on VAD `speechEnd`, and also flushes segments that
/// reach [maxWindowMs] so speech never grows unbounded.
class WakeWordSegmenter {
  final EnergyVad _vad;
  final int sampleRate;
  final int maxWindowSamples;
  final int minSegmentSamples;
  final int prerollFrames;

  final List<Float32List> _preroll = [];
  int _prerollSamples = 0;
  final List<Float32List> _active = [];
  int _activeSamples = 0;

  WakeWordSegmenter({
    double threshold = 0.018,
    int silenceMs = 450,
    double sensitivity = 1.0,
    this.sampleRate = 16000,
    int maxWindowMs = 6000,
    int minSegmentMs = 200,
    this.prerollFrames = 8,
  })  : _vad = EnergyVad(
          threshold: threshold,
          silenceMs: silenceMs,
          sensitivity: sensitivity,
          sampleRate: sampleRate,
        ),
        maxWindowSamples = (sampleRate * maxWindowMs) ~/ 1000,
        minSegmentSamples = (sampleRate * minSegmentMs) ~/ 1000;

  bool get inSpeech => _vad.inSpeech;

  /// Adds a 20–50 ms frame; returns a completed speech segment when ready.
  Float32List? add(Float32List frame) {
    if (frame.isEmpty) return null;
    final wasInSpeech = _vad.inSpeech;
    final decision = _vad.analyzeFrame(frame);

    if (!wasInSpeech && _vad.inSpeech) {
      // Speech just started: prepend the pre-roll so the onset is preserved.
      _active.addAll(_preroll);
      _activeSamples += _prerollSamples;
      _preroll.clear();
      _prerollSamples = 0;
      _active.add(frame);
      _activeSamples += frame.length;
      return _maybeFlushMaxWindow();
    }

    if (_vad.inSpeech) {
      _active.add(frame);
      _activeSamples += frame.length;
      return _maybeFlushMaxWindow();
    }

    if (decision == VadDecision.speechEnd) {
      if (_active.isNotEmpty) return _finish();
    }

    // Silence: keep a short pre-roll ring.
    _preroll.add(frame);
    _prerollSamples += frame.length;
    while (_preroll.length > prerollFrames) {
      _prerollSamples -= _preroll.first.length;
      _preroll.removeAt(0);
    }
    return null;
  }

  Float32List? _maybeFlushMaxWindow() {
    if (_activeSamples >= maxWindowSamples) {
      final out = _finish();
      _vad.reset();
      return out;
    }
    return null;
  }

  Float32List? _finish() {
    final chunks = List<Float32List>.of(_active);
    final samples = _activeSamples;
    _active.clear();
    _activeSamples = 0;
    if (samples < minSegmentSamples) return null;
    final out = Float32List(samples);
    var offset = 0;
    for (final chunk in chunks) {
      out.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return out;
  }

  void reset() {
    _active.clear();
    _activeSamples = 0;
    _preroll.clear();
    _prerollSamples = 0;
    _vad.reset();
  }
}

/// Convenience: transform a packet stream into wake-word candidate segments.
extension WakeWordPacketSegmenter on WakeWordSegmenter {
  Float32List? addPacket(AudioCapturePacket packet) => add(packet.samples);
}
