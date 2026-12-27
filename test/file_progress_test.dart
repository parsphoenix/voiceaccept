import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/inference/file_transcriber.dart';
import 'package:voiceaccept/inference/inference_engine.dart';

Float32List _tone(int samples, {double amp = 0.2}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = amp * ((i % 200) - 100) / 100.0;
  }
  return out;
}

void main() {
  group('FileChunkPlan (A1 progress)', () {
    test('chunks are ≤ 30 s, monotonic and reach exactly 100 % once', () {
      const sampleRate = 16000;
      final total = sampleRate * 65; // 65 seconds
      final plan = FileChunkPlan.build(totalSamples: total, sampleRate: sampleRate, windowMs: 18000, overlapMs: 500);
      expect(plan.chunkCount, greaterThan(1));
      var last = -1.0;
      var hundredCount = 0;
      for (final c in plan.chunks) {
        expect(c.lengthSamples, lessThanOrEqualTo(30000 * 16));
        expect(c.progress, greaterThan(last)); // strictly increasing → per-event monotonic
        if (c.progress >= 1.0) hundredCount++;
        expect(c.progress, lessThanOrEqualTo(1.0));
        last = c.progress;
      }
      expect(hundredCount, 1);
      expect(plan.chunks.last.progress, 1.0);
      expect(plan.chunks.last.endSample, total);
      // Consecutive chunks overlap by ~0.5 s (or are the final short chunk).
      for (var i = 1; i < plan.chunkCount; i++) {
        final overlap = plan.chunks[i - 1].endSample - plan.chunks[i].startSample;
        expect(overlap, greaterThanOrEqualTo(0));
        expect(overlap, lessThanOrEqualTo(16000));
      }
    });

    test('short file is one chunk at 100 %', () {
      final plan = FileChunkPlan.build(totalSamples: 16000 * 4);
      expect(plan.chunkCount, 1);
      expect(plan.chunks.single.progress, 1.0);
      expect(plan.chunks.single.startSample, 0);
      expect(plan.chunks.single.endSample, 16000 * 4);
    });

    test('tiny remainder is absorbed so there is no extra sliver chunk', () {
      // window 18s + 0.2s remainder → single chunk
      final plan = FileChunkPlan.build(totalSamples: 16000 * 18 + 3200);
      expect(plan.chunkCount, 1);
      expect(plan.chunks.single.progress, 1.0);
    });
  });

  group('FileTranscriber (A1)', () {
    test('reports monotonic progress, exact 100 % once and appends partial text', () async {
      final samples = _tone(16000 * 40); // 40 s → 3 chunks (18s, 18s, 4+ s)
      final events = <FileChunkProgress>[];
      var calls = 0;
      final transcriber = FileTranscriber(windowMs: 18000, overlapMs: 500);
      final result = await transcriber.run(
        samples: samples,
        language: 'fa',
        basePrompt: 'prompt',
        transcribe: (chunk, {required prompt}) async {
          calls++;
          expect(chunk.length, greaterThan(16000));
          return InferenceResult(
            text: 'بخش $calls',
            segments: const [],
            language: 'fa',
            elapsedMs: 100,
            audioMs: (chunk.length * 1000 / 16000).round(),
          );
        },
        onProgress: events.add,
      );
      expect(calls, 3);
      expect(events.length, 3);
      var last = 0.0;
      var hundred = 0;
      for (final e in events) {
        expect(e.progress, greaterThan(last));
        expect(e.progress, lessThanOrEqualTo(1.0));
        if (e.progress == 1.0) hundred++;
        last = e.progress;
        // processed position never exceeds total
        expect(e.processedMs, lessThanOrEqualTo(e.totalMs));
      }
      expect(hundred, 1);
      expect(events.last.progress, 1.0);
      expect(events.last.processedMs, events.last.totalMs);
      expect(events.last.textSoFar, contains('بخش 1'));
      expect(events.last.textSoFar, contains('بخش 3'));
      expect(result.progress, 1.0);
      expect(result.canceled, isFalse);
      expect(result.audioMs, 40000);
      expect(result.rtf, closeTo(300 / 40000, 0.001));
    });

    test('cancel between chunks stops early and keeps partial text', () async {
      final samples = _tone(16000 * 60);
      var canceled = false;
      var calls = 0;
      final events = <FileChunkProgress>[];
      final transcriber = FileTranscriber(windowMs: 18000, overlapMs: 500);
      final result = await transcriber.run(
        samples: samples,
        language: 'fa',
        basePrompt: '',
        isCanceled: () => canceled,
        transcribe: (chunk, {required prompt}) async {
          calls++;
          if (calls == 2) canceled = true; // request cancel during chunk 2
          return InferenceResult(text: 'piece$calls', elapsedMs: 10, audioMs: 18000);
        },
        onProgress: events.add,
      );
      expect(result.canceled, isTrue);
      expect(calls, 2);
      expect(result.progress, lessThan(1.0));
      expect(events.any((e) => e.progress == 1.0), isFalse);
      expect(result.text, contains('piece1'));
    });

    test('duplicate overlap words between chunks are trimmed', () async {
      final samples = _tone(16000 * 30);
      var calls = 0;
      final transcriber = FileTranscriber(windowMs: 18000, overlapMs: 500, trimSilence: false);
      final result = await transcriber.run(
        samples: samples,
        language: 'fa',
        basePrompt: '',
        transcribe: (chunk, {required prompt}) async {
          calls++;
          // Chunk 2 repeats the last words of chunk 1 due to the overlap.
          final text = calls == 1 ? 'سلام دنیای من' : 'دنیای من امروز خوب است';
          return InferenceResult(text: text, elapsedMs: 10, audioMs: 18000);
        },
      );
      expect(calls, 2);
      expect(result.text, 'سلام دنیای من امروز خوب است');
    });

    test('a pure-silence chunk still advances progress to 100 %', () async {
      final silence = Float32List(16000 * 45); // all zeros
      var calls = 0;
      final events = <FileChunkProgress>[];
      final transcriber = FileTranscriber(windowMs: 18000, overlapMs: 500);
      final result = await transcriber.run(
        samples: silence,
        language: 'fa',
        basePrompt: '',
        transcribe: (chunk, {required prompt}) async {
          calls++;
          return InferenceResult(text: 'x', elapsedMs: 1);
        },
        onProgress: events.add,
      );
      expect(calls, 0, reason: 'silence is trimmed before inference');
      expect(events.last.progress, 1.0);
      expect(events.where((e) => e.progress == 1.0).length, 1);
      expect(result.text, isEmpty);
      expect(result.progress, 1.0);
    });
  });
}
