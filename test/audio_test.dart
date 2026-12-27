import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/audio/pcm_accumulator.dart';
import 'package:voiceaccept/audio/ring_buffer.dart';
import 'package:voiceaccept/audio/vad.dart';
import 'package:voiceaccept/audio/wav_codec.dart';

Float32List sine(int samples, double amplitude, {double freq = 220, int rate = 16000}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = amplitude * math.sin(2 * math.pi * freq * i / rate);
  }
  return out;
}

void main() {
  group('FloatRingBuffer', () {
    test('keeps newest samples in chronological order', () {
      final rb = FloatRingBuffer(4);
      rb.addAll(Float32List.fromList([1, 2, 3]));
      expect(rb.length, 3);
      expect(rb.latest(), [1, 2, 3]);
      rb.addAll(Float32List.fromList([4, 5]));
      expect(rb.length, 4);
      expect(rb.latest(4), [2, 3, 4, 5]);
      expect(rb.latest(2), [4, 5]);
      expect(rb.latest(10), [2, 3, 4, 5]);
    });

    test('handles bulk larger than capacity', () {
      final rb = FloatRingBuffer(3);
      rb.addAll(Float32List.fromList([1, 2, 3, 4, 5, 6]));
      expect(rb.latest(), [4, 5, 6]);
    });

    test('rms and peak of last samples', () {
      final rb = FloatRingBuffer(10);
      rb.addAll(Float32List.fromList([1, -1, 1, -1]));
      expect(rb.rms(), closeTo(1.0, 1e-6));
      expect(rb.peak(), 1.0);
      rb.addAll(Float32List.fromList([0, 0]));
      expect(rb.rms(lastN: 2), 0);
      expect(rb.rms(), closeTo(math.sqrt(4 / 6), 1e-6));
    });

    test('clear works', () {
      final rb = FloatRingBuffer(3)..addAll(Float32List.fromList([1, 2]));
      rb.clear();
      expect(rb.isEmpty, isTrue);
      expect(rb.latest(), isEmpty);
    });
  });

  group('PcmAccumulator', () {
    test('tracks duration and sliding windows', () {
      final acc = PcmAccumulator(maxSamples: 16000 * 2);
      for (var i = 0; i < 3; i++) {
        acc.add(Float32List(800)); // 50 ms each
      }
      expect(acc.durationMs, 150);
      expect(acc.window(ms: 50).length, 800);
      expect(acc.window().length, 2400);
      expect(acc.all.every((v) => v == 0), isTrue);
    });

    test('drops oldest samples when maxSamples exceeded', () {
      final acc = PcmAccumulator(maxSamples: 1000);
      acc.add(Float32List.fromList(List.generate(800, (i) => i.toDouble())));
      acc.add(Float32List.fromList(List.generate(800, (i) => 1000.0 + i)));
      expect(acc.length, 1000);
      final all = acc.all;
      // First sample should be the 600th of the first block (800 + 800 - 1000 = 600 dropped)
      expect(all.first, 600);
      expect(all.last, 1799);
    });

    test('dropFirst shifts the buffer', () {
      final acc = PcmAccumulator();
      acc.add(Float32List.fromList([1, 2, 3, 4]));
      acc.dropFirst(2);
      expect(acc.all, [3, 4]);
      acc.dropFirst(10);
      expect(acc.isEmpty, isTrue);
    });
  });

  group('EnergyVad', () {
    test('detects speech start and silence endpoint', () {
      final vad = EnergyVad(threshold: 0.018, silenceMs: 700, speechMs: 120);
      final speech = sine(800, 0.2);
      final silence = Float32List(800);

      expect(vad.analyzeFrame(silence), VadDecision.silence);
      // 50ms frames: 50, 100 → still silence; 150ms → speechStart
      expect(vad.analyzeFrame(speech), VadDecision.silence);
      expect(vad.analyzeFrame(speech), VadDecision.silence);
      expect(vad.analyzeFrame(speech), VadDecision.speechStart);
      expect(vad.inSpeech, isTrue);
      expect(vad.analyzeFrame(speech), VadDecision.speech);

      // 14 frames × 50ms = 700ms silence → speechEnd on the 14th
      for (var i = 0; i < 13; i++) {
        expect(vad.analyzeFrame(silence), VadDecision.speech);
      }
      expect(vad.analyzeFrame(silence), VadDecision.speechEnd);
      expect(vad.inSpeech, isFalse);
    });

    test('adapts noise floor so steady background noise does not trigger speech', () {
      final vad = EnergyVad(threshold: 0.02, silenceMs: 500, speechMs: 100);
      final noise = Float32List.fromList(List.generate(800, (i) => (i % 2 == 0 ? 0.012 : -0.012)));
      for (var i = 0; i < 40; i++) {
        expect(vad.analyzeFrame(noise), VadDecision.silence);
      }
      expect(vad.inSpeech, isFalse);
      expect(vad.noiseFloor, greaterThan(0.01));
    });

    test('reset clears state', () {
      final vad = EnergyVad();
      final speech = sine(800, 0.2);
      for (var i = 0; i < 3; i++) {
        vad.analyzeFrame(speech);
      }
      expect(vad.inSpeech, isTrue);
      vad.reset();
      expect(vad.inSpeech, isFalse);
    });
  });

  group('WavCodec', () {
    test('encodes and decodes PCM16 mono round-trip', () {
      final original = sine(1600, 0.5);
      final wav = WavCodec.encodeWav16(original, sampleRate: 16000);
      expect(wav.length, 44 + 1600 * 2);
      final decoded = WavCodec.decodeTo16kMono(wav)!;
      expect(decoded.samples.length, 1600);
      expect(decoded.sampleRate, 16000);
      expect(decoded.originalSampleRate, 16000);
      expect(decoded.originalChannels, 1);
      expect(decoded.bitsPerSample, 16);
      for (var i = 0; i < 50; i++) {
        expect(decoded.samples[i], closeTo(original[i], 0.001));
      }
      expect(decoded.durationMs, 100);
    });

    test('resamples 32k stereo to 16k mono (averaging channels)', () {
      const frames = 3200;
      final bytes = Uint8List(44 + frames * 4); // 16-bit stereo
      final bd = ByteData.sublistView(bytes);
      bytes.setRange(0, 4, 'RIFF'.codeUnits);
      bd.setUint32(4, 36 + frames * 4, Endian.little);
      bytes.setRange(8, 12, 'WAVE'.codeUnits);
      bytes.setRange(12, 16, 'fmt '.codeUnits);
      bd.setUint32(16, 16, Endian.little);
      bd.setUint16(20, 1, Endian.little);
      bd.setUint16(22, 2, Endian.little); // stereo
      bd.setUint32(24, 32000, Endian.little);
      bd.setUint32(28, 32000 * 4, Endian.little);
      bd.setUint16(32, 4, Endian.little);
      bd.setUint16(34, 16, Endian.little);
      bytes.setRange(36, 40, 'data'.codeUnits);
      bd.setUint32(40, frames * 4, Endian.little);
      for (var i = 0; i < frames; i++) {
        bd.setInt16(44 + i * 4, 16384, Endian.little); // left 0.5
        bd.setInt16(44 + i * 4 + 2, -16384, Endian.little); // right -0.5 → avg 0
      }
      final decoded = WavCodec.decodeTo16kMono(bytes)!;
      expect(decoded.samples.length, 1600);
      expect(decoded.samples.every((v) => v.abs() < 0.001), isTrue);
      expect(decoded.originalChannels, 2);
      expect(decoded.originalSampleRate, 32000);
    });

    test('returns null for non-WAV bytes', () {
      expect(WavCodec.decodeTo16kMono(Uint8List.fromList(List.filled(100, 1))), isNull);
      expect(WavCodec.decodeTo16kMono(Uint8List(10)), isNull);
    });
  });
}
