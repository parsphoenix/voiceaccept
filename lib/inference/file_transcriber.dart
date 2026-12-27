import 'dart:math' as math;
import 'dart:typed_data';

import '../post_processing/exporters.dart';
import 'inference_engine.dart';
import 'streaming_coordinator.dart';

/// One transcription chunk over a decoded audio file.
class FileChunkRange {
  final int startSample;
  final int endSample;
  final double progress;

  const FileChunkRange({required this.startSample, required this.endSample, required this.progress});

  int get lengthSamples => endSample - startSample;
}

/// Fixed-window chunk plan for file transcription (≤30 s windows with a small
/// overlap). Progress is defined as `processed audio duration ÷ total duration`,
/// which is monotonic and ends at exactly 1.0.
class FileChunkPlan {
  final int totalSamples;
  final int sampleRate;
  final int windowSamples;
  final int overlapSamples;
  final List<FileChunkRange> chunks;

  FileChunkPlan({
    required this.totalSamples,
    required this.sampleRate,
    required this.windowSamples,
    required this.overlapSamples,
    required this.chunks,
  });

  int get totalMs => (totalSamples * 1000 / sampleRate).round();
  int get chunkCount => chunks.length;

  static FileChunkPlan build({
    required int totalSamples,
    int sampleRate = 16000,
    int windowMs = 18000,
    int overlapMs = 500,
  }) {
    assert(windowMs <= 30000, 'whisper window must be ≤ 30 s');
    final window = sampleRate * windowMs ~/ 1000;
    final overlap = sampleRate * overlapMs ~/ 1000;
    final chunks = <FileChunkRange>[];
    if (totalSamples > 0) {
      var start = 0;
      while (start < totalSamples) {
        var end = math.min(totalSamples, start + window);
        // Absorb a tiny trailing remainder into the current chunk.
        if (end < totalSamples && totalSamples - end <= overlap) end = totalSamples;
        final progress = (end / totalSamples).clamp(0.0, 1.0);
        chunks.add(FileChunkRange(startSample: start, endSample: end, progress: progress));
        if (end >= totalSamples) break;
        start = end - overlap;
      }
      // Guarantee the last chunk reports exactly 100 %.
      final last = chunks.removeLast();
      chunks.add(FileChunkRange(
        startSample: last.startSample,
        endSample: last.endSample,
        progress: 1.0,
      ));
    }
    return FileChunkPlan(
      totalSamples: totalSamples,
      sampleRate: sampleRate,
      windowSamples: window,
      overlapSamples: overlap,
      chunks: chunks,
    );
  }
}

class FileChunkProgress {
  final int chunkIndex;
  final int chunkCount;
  final double progress; // 0..1, monotonic
  final int processedMs;
  final int totalMs;
  final int? etaMs;
  final String chunkText;
  final String textSoFar;
  final double? rtf;
  final int elapsedMs;

  const FileChunkProgress({
    required this.chunkIndex,
    required this.chunkCount,
    required this.progress,
    required this.processedMs,
    required this.totalMs,
    this.etaMs,
    required this.chunkText,
    required this.textSoFar,
    this.rtf,
    required this.elapsedMs,
  });
}

class FileTranscriptionResult {
  final String text;
  final List<TranscriptSegment> segments;
  final int elapsedMs;
  final int audioMs;
  final double rtf;
  final String language;
  final bool canceled;
  final double progress;

  const FileTranscriptionResult({
    required this.text,
    required this.segments,
    required this.elapsedMs,
    required this.audioMs,
    required this.rtf,
    required this.language,
    this.canceled = false,
    this.progress = 1.0,
  });
}

typedef ChunkTranscribeFn = Future<InferenceResult> Function(
  Float32List chunk, {
  required String prompt,
});

/// Runs chunked transcription of a decoded (16 kHz mono) audio file while
/// reporting monotonic per-chunk progress and appending partial text as each
/// chunk finishes. Cancellation is checked between chunks (and during chunk
/// silence trimming) so the user can stop a long file at any time.
class FileTranscriber {
  final int sampleRate;
  final int windowMs;
  final int overlapMs;
  final bool trimSilence;
  final double silenceThreshold;
  final int maxPromptTailChars;

  FileTranscriber({
    this.sampleRate = 16000,
    this.windowMs = 18000,
    this.overlapMs = 500,
    this.trimSilence = true,
    this.silenceThreshold = 0.008,
    this.maxPromptTailChars = 200,
  });

  Future<FileTranscriptionResult> run({
    required Float32List samples,
    required String language,
    required String basePrompt,
    required ChunkTranscribeFn transcribe,
    bool Function()? isCanceled,
    void Function(FileChunkProgress progress)? onProgress,
  }) async {
    final totalSamples = samples.length;
    final plan = FileChunkPlan.build(
      totalSamples: totalSamples,
      sampleRate: sampleRate,
      windowMs: windowMs,
      overlapMs: overlapMs,
    );
    final totalMs = plan.totalMs;
    final stopwatch = Stopwatch()..start();
    final outText = <String>[];
    final outSegments = <TranscriptSegment>[];
    final prevTailWords = <String>[];
    var elapsed = 0;
    var detectedLang = '';
    var lastProgress = 0.0;
    var finalEmitted = false;
    var canceled = false;

    for (var i = 0; i < plan.chunkCount; i++) {
      if (isCanceled?.call() == true) {
        canceled = true;
        break;
      }
      final range = plan.chunks[i];
      var chunk = Float32List.sublistView(samples, range.startSample, range.endSample);
      // Trim leading/trailing silence before inference (keeps a small pad).
      if (trimSilence && chunk.length > sampleRate ~/ 4) {
        final trimmed = SilenceTrimmer.trim(
          Float32List.fromList(chunk),
          sampleRate: sampleRate,
          threshold: silenceThreshold,
        );
        if (trimmed.isEmpty) {
          // Pure-silence chunk: skip the engine but still report progress.
          final elapsedMs = stopwatch.elapsedMilliseconds;
          if (range.progress > lastProgress || (range.progress >= 1.0 && !finalEmitted)) {
            lastProgress = range.progress;
            if (range.progress >= 1.0) finalEmitted = true;
            onProgress?.call(FileChunkProgress(
              chunkIndex: i,
              chunkCount: plan.chunkCount,
              progress: lastProgress,
              processedMs: (range.endSample * 1000 / sampleRate).round().clamp(0, totalMs),
              totalMs: totalMs,
              etaMs: _eta(elapsedMs, lastProgress),
              chunkText: '',
              textSoFar: outText.join(' ').trim(),
              elapsedMs: elapsedMs,
            ));
          }
          continue;
        }
        chunk = trimmed;
      }

      if (isCanceled?.call() == true) {
        canceled = true;
        break;
      }

      // Give the model the full prompt plus the tail of the previous chunk so
      // vocabulary/casing carries over across chunk boundaries.
      var prompt = basePrompt;
      if (outText.isNotEmpty) {
        final tail = outText.join(' ').trim();
        final shortTail = tail.length > maxPromptTailChars
            ? tail.substring(tail.length - maxPromptTailChars)
            : tail;
        prompt = prompt.isEmpty ? shortTail : '$prompt …$shortTail';
      }

      InferenceResult res;
      try {
        res = await transcribe(chunk, prompt: prompt);
      } catch (e) {
        if (isCanceled?.call() == true) {
          canceled = true;
          break;
        }
        rethrow;
      }
      elapsed += res.elapsedMs;
      if (res.language.isNotEmpty) detectedLang = res.language;
      final audioMsFull = totalMs;
      final chunkOffsetMs = (range.startSample * 1000 / sampleRate).round();

      // Trim words repeated from the overlap with the previous chunk.
      final rawText = res.text.trim();
      var chunkText = rawText;
      if (rawText.isNotEmpty) {
        final words = IncrementalStreamCoordinator.tokenize(rawText);
        if (prevTailWords.isNotEmpty && words.isNotEmpty) {
          final prevTail = prevTailWords.length > 8
              ? prevTailWords.sublist(prevTailWords.length - 8)
              : prevTailWords;
          final curHead = words.length > 8 ? words.sublist(0, 8) : words;
          final k = IncrementalStreamCoordinator.overlapWords(prevTail, curHead);
          if (k > 0 && k < words.length) {
            chunkText = words.sublist(k).join(' ');
          }
        }
        final processedWords = IncrementalStreamCoordinator.tokenize(chunkText);
        prevTailWords
          ..clear()
          ..addAll(processedWords);
      }

      if (chunkText.trim().isNotEmpty) {
        if (res.segments.isNotEmpty) {
          for (final s in res.segments) {
            final t = s.text.trim();
            if (t.isEmpty) continue;
            outSegments.add(TranscriptSegment(
              startMs: chunkOffsetMs + s.t0Ms,
              endMs: chunkOffsetMs + s.t1Ms,
              text: t,
            ));
          }
        } else {
          final approx = Exporters.approximateSegments(chunkText, chunk.length * 1000 ~/ sampleRate);
          for (final s in approx) {
            outSegments.add(TranscriptSegment(
              startMs: chunkOffsetMs + s.startMs,
              endMs: chunkOffsetMs + s.endMs,
              text: s.text,
            ));
          }
        }
        outText.add(chunkText.trim());
      }

      final elapsedMs = stopwatch.elapsedMilliseconds;
      // Monotonic guard: never go backwards, 100 % exactly once.
      var p = range.progress;
      if (p < lastProgress) p = lastProgress;
      if (p >= 1.0) {
        if (finalEmitted) continue;
        p = 1.0;
        finalEmitted = true;
      }
      lastProgress = p;
      final processedMs = (range.endSample * 1000 / sampleRate).round().clamp(0, totalMs);
      onProgress?.call(FileChunkProgress(
        chunkIndex: i,
        chunkCount: plan.chunkCount,
        progress: p,
        processedMs: processedMs,
        totalMs: totalMs,
        etaMs: _eta(elapsedMs, p),
        chunkText: chunkText.trim(),
        textSoFar: outText.join(' ').trim(),
        rtf: audioMsFull <= 0 ? null : elapsed / audioMsFull,
        elapsedMs: elapsedMs,
      ));
    }
    stopwatch.stop();
    final full = outText.join(' ').trim();
    return FileTranscriptionResult(
      text: full,
      segments: outSegments,
      elapsedMs: elapsed,
      audioMs: totalMs,
      rtf: totalMs <= 0 ? 0 : elapsed / totalMs,
      language: detectedLang,
      canceled: canceled,
      progress: canceled ? lastProgress : 1.0,
    );
  }

  /// Remaining time estimate from the average speed so far.
  static int? _eta(int elapsedMs, double progress) {
    if (progress <= 0.02 || progress >= 1.0 || elapsedMs <= 0) return null;
    final remaining = elapsedMs * (1 - progress) / progress;
    if (remaining.isNaN || remaining.isInfinite || remaining < 0) return null;
    return remaining.round().clamp(0, 24 * 3600 * 1000);
  }
}
