import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/audio/adaptive_gain.dart';
import 'package:voiceaccept/audio/pause_gate.dart';
import 'package:voiceaccept/audio/vad.dart';
import 'package:voiceaccept/editor/document_exporter.dart';
import 'package:voiceaccept/editor/rich_document.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/tiny_asr_engine.dart';
import 'package:voiceaccept/inference/tiny_asr_language.dart';
import 'package:voiceaccept/inference/tinylid_code_switch.dart';
import 'package:voiceaccept/hf_hub/curated_packs.dart';
import 'package:voiceaccept/post_processing/exporters.dart';
import 'package:voiceaccept/post_processing/glossary_packs.dart';
import 'package:voiceaccept/post_processing/language_mode.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/history_search.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/ui/providers.dart';

Float32List _sine(int samples, double amp, {double freq = 220, int rate = 16000, double offset = 0}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = offset + amp * math.sin(2 * math.pi * freq * i / rate);
  }
  return out;
}

Float32List _concat(List<Float32List> parts) {
  final total = parts.fold<int>(0, (s, p) => s + p.length);
  final out = Float32List(total);
  var off = 0;
  for (final p in parts) {
    out.setRange(off, off + p.length, p);
    off += p.length;
  }
  return out;
}

void main() {
  // ---------------------------------------------------------------------------
  // 1. Quiet-voice adaptive gain
  // ---------------------------------------------------------------------------
  group('AdaptiveGain — quiet voice boost without clipping', () {
    test('quiet speech is boosted toward target RMS and never clips', () {
      final quiet = _sine(16000, 0.02); // RMS ≈ 0.0141, ~7× below target
      final rmsBefore = AdaptiveGain.rms(quiet);
      final boosted = AdaptiveGain.process(quiet);
      final rmsAfter = AdaptiveGain.rms(boosted);
      expect(rmsAfter, greaterThan(rmsBefore * 3));
      expect(rmsAfter, lessThanOrEqualTo(AdaptiveGain.defaultTargetRms * 1.05));
      expect(AdaptiveGain.peak(boosted), lessThanOrEqualTo(AdaptiveGain.defaultCeiling));
      // Input buffer is never modified.
      expect(AdaptiveGain.rms(quiet), closeTo(rmsBefore, 1e-9));
    });

    test('quiet speech with loud spikes is soft-limited below the ceiling', () {
      final quiet = _sine(8000, 0.02);
      final withSpikes = Float32List(16000);
      withSpikes.setRange(0, quiet.length, quiet);
      withSpikes[9000] = 0.95;
      withSpikes[9001] = -0.95;
      final boosted = AdaptiveGain.process(withSpikes);
      expect(AdaptiveGain.peak(boosted), lessThanOrEqualTo(AdaptiveGain.defaultCeiling + 1e-6));
      expect(boosted.every((v) => v.isFinite), isTrue);
      // The spike is attenuated instead of wrapping/clipping.
      expect(boosted[9000].abs(), lessThanOrEqualTo(0.95));
      expect(boosted[9000].abs(), greaterThan(0.5));
    });

    test('loud speech passes through unchanged (gain ≈ 1)', () {
      final loud = _sine(8000, 0.5); // RMS ≈ 0.35 > target
      final out = AdaptiveGain.process(loud);
      expect(AdaptiveGain.gainFor(0.35), 1.0);
      for (var i = 0; i < loud.length; i += 100) {
        expect(out[i], closeTo(loud[i], 1e-6));
      }
    });

    test('pure silence and very low hiss stay near zero (noise gate)', () {
      final silence = Float32List(8000);
      final outSilence = AdaptiveGain.process(silence);
      expect(outSilence.every((v) => v == 0), isTrue);

      final hiss = _sine(8000, 0.0005, freq: 440); // RMS ≈ 0.00035 < gate 0.0018
      expect(AdaptiveGain.rms(hiss), lessThan(AdaptiveGain.defaultNoiseGateRms));
      final outHiss = AdaptiveGain.process(hiss);
      expect(AdaptiveGain.rms(outHiss), closeTo(AdaptiveGain.rms(hiss), 1e-6));
      expect(AdaptiveGain.peak(outHiss), lessThan(0.002));
      expect(AdaptiveGain.gainFor(AdaptiveGain.rms(hiss)), 1.0);
    });

    test('gain is capped at +15 dB and normalizeFrame lifts quiet VAD frames', () {
      final maxGain = math.pow(10, 15 / 20).toDouble();
      expect(AdaptiveGain.gainFor(0.0019, noiseGateRms: 0.001), closeTo(maxGain, 0.01));
      final veryQuiet = _sine(800, 0.02); // RMS ≈ 0.0141, above the 0.004 VAD gate
      final norm = AdaptiveGain.normalizeFrame(veryQuiet);
      expect(AdaptiveGain.rms(norm), greaterThan(AdaptiveGain.rms(veryQuiet) * 2));
      // Below the VAD gate the frame is returned untouched.
      final belowGate = _sine(800, 0.003);
      expect(identical(AdaptiveGain.normalizeFrame(belowGate), belowGate), isTrue);
    });

    test('EnergyVad quietMode adapts threshold to noise floor for soft speech', () {
      // Quiet background hiss (RMS ≈ 0.0021) then soft speech (RMS ≈ 0.0106,
      // far below the 0.018 user threshold — classic mode would drop it).
      final vad = EnergyVad(threshold: 0.018, silenceMs: 500, speechMs: 100, quietMode: true);
      final hiss = _sine(800, 0.003, freq: 440);
      final softSpeech = _sine(800, 0.015);
      for (var i = 0; i < 20; i++) {
        expect(vad.analyzeFrame(hiss), VadDecision.silence);
      }
      expect(vad.inSpeech, isFalse);
      var started = false;
      for (var i = 0; i < 4; i++) {
        if (vad.analyzeFrame(softSpeech) == VadDecision.speechStart) started = true;
      }
      expect(started, isTrue);
      expect(vad.inSpeech, isTrue);
      // Classic mode with the same threshold ignores the same soft speech.
      final classic = EnergyVad(threshold: 0.018, silenceMs: 500, speechMs: 100);
      for (var i = 0; i < 6; i++) {
        classic.analyzeFrame(softSpeech);
      }
      expect(classic.inSpeech, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 2. tinylid code-switch pass (pure Dart, mock LID + mock decode)
  // ---------------------------------------------------------------------------
  group('CodeSwitchPass — chunking, threshold and splice', () {
    // 0.6 s silence + 1.3 s tone + 0.6 s silence + 1.6 s tone + 0.5 s silence
    Float32List twoSpeechChunks() => _concat([
          Float32List(9600),
          _sine(20800, 0.15),
          Float32List(9600),
          _sine(25600, 0.15),
          Float32List(8000),
        ]);

    test('buildChunks cuts at pauses ≥ 350 ms and keeps chunks ≥ 0.8 s', () {
      final audio = twoSpeechChunks();
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 2);
      for (final c in chunks) {
        expect(c.durationMs, greaterThanOrEqualTo(800));
      }
      // The gap between the chunks sits inside the 0.6 s pause.
      expect(chunks[0].endSample, lessThanOrEqualTo(9600 + 20800 + 800));
      expect(chunks[1].startSample, greaterThanOrEqualTo(9600 + 20800 + 9600 - 800));
    });

    test('short isolated blips (< 0.8 s) are merged instead of forming tiny chunks', () {
      final audio = _concat([
        Float32List(8000),
        _sine(3200, 0.2), // 200 ms blip
        Float32List(8000),
        _sine(24000, 0.2), // 1.5 s speech
        Float32List(8000),
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 1);
      expect(chunks.single.durationMs, greaterThanOrEqualTo(1500));
    });

    test('silent audio yields no chunks and a long chunk is split at max size', () {
      expect(CodeSwitchPass.buildChunks(Float32List(16000)), isEmpty);
      final longTone = _sine(16000 * 30, 0.15); // 30 s continuous
      final chunks = CodeSwitchPass.buildChunks(longTone);
      expect(chunks.length, greaterThanOrEqualTo(3));
      for (final c in chunks) {
        expect(c.durationMs, lessThanOrEqualTo(CodeSwitchPass.maxChunkMs + 20));
        expect(c.durationMs, greaterThanOrEqualTo(1000));
      }
    });

    test('threshold: en must reach 0.55 and beat fa by 1.5×', () {
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.05, 'en': 0.90}), isTrue);
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.30, 'en': 0.60}), isTrue); // 0.60 ≥ 0.45
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.45, 'en': 0.56}), isFalse); // margin
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.10, 'en': 0.50}), isFalse); // min prob
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.40, 'en': 0.56}), isFalse);
      expect(CodeSwitchPass.shouldPreferEnglish({'fa': 0.20, 'en': 0.56}), isTrue);
      expect(CodeSwitchPass.shouldPreferEnglish({}), isFalse);
    });

    test('a chunk shorter than 0.8 s never switches even with high en probability', () {
      const short = SpeechChunk(0, 8000); // 0.5 s
      const ok = SpeechChunk(0, 16000); // 1.0 s
      expect(CodeSwitchPass.shouldSwitchChunk(short, {'fa': 0.01, 'en': 0.95}), isFalse);
      expect(CodeSwitchPass.shouldSwitchChunk(ok, {'fa': 0.01, 'en': 0.95}), isTrue);
    });

    test('splices an English chunk back in Latin with word offsets', () async {
      final audio = twoSpeechChunks();
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 2);
      final firstLen = chunks.first.length;
      final calls = <String>[];
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async {
          // First chunk Persian, second English.
          return chunk.length == firstLen ? {'fa': 0.95, 'en': 0.02} : {'fa': 0.01, 'en': 0.92};
        },
        decode: (chunk, language) async {
          calls.add('$language:${chunk.length}');
          if (language == 'en') {
            return InferenceResult(
              text: 'Please check the logs.',
              language: 'en',
              elapsedMs: 5,
              segments: [
                TranscriptionSegment(t0Ms: 100, t1Ms: 900, text: 'Please check'),
                TranscriptionSegment(t0Ms: 900, t1Ms: 1500, text: 'the logs.'),
              ],
            );
          }
          return InferenceResult(
            text: 'سلام دوستان',
            language: 'fa',
            elapsedMs: 4,
            segments: [TranscriptionSegment(t0Ms: 50, t1Ms: 1200, text: 'سلام دوستان')],
          );
        },
      );
      expect(result.usedSecondary, isTrue);
      expect(result.text, 'سلام دوستان Please check the logs.');
      expect(calls, ['fa:$firstLen', 'en:${chunks[1].length}']);
      // English segments are offset by the chunk start.
      final offMs = chunks[1].startSample * 1000 ~/ 16000;
      expect(result.segments.length, 3);
      expect(result.segments[1].t0Ms, offMs + 100);
      expect(result.segments[2].text, 'the logs.');
      expect(result.chunks[1].language, 'en');
      expect(result.chunks[1].probabilities['en'], closeTo(0.92, 1e-9));
    });

    test('when no chunk switches, the whole audio is decoded once in Persian', () async {
      final audio = twoSpeechChunks();
      var decodeCalls = 0;
      String? usedLang;
      int? usedLen;
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async => {'fa': 0.97, 'en': 0.01},
        decode: (chunk, language) async {
          decodeCalls++;
          usedLang = language;
          usedLen = chunk.length;
          return const InferenceResult(text: 'فقط فارسی', language: 'fa');
        },
      );
      expect(decodeCalls, 1);
      expect(usedLang, 'fa');
      expect(usedLen, audio.length);
      expect(result.usedSecondary, isFalse);
      expect(result.text, 'فقط فارسی');
    });

    test('LID failure falls back to a single base-language decode', () async {
      final audio = twoSpeechChunks();
      var decodeCalls = 0;
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async => throw StateError('tinylid unavailable'),
        decode: (chunk, language) async {
          decodeCalls++;
          return InferenceResult(text: 'متن', language: language);
        },
      );
      expect(decodeCalls, 1);
      expect(result.usedSecondary, isFalse);
      expect(result.text, 'متن');
    });

    test('TinyAsrEngine eligibility: auto/fa-en mixed modes only', () {
      expect(TinyAsrEngine.isAutoMixedRequest('auto'), isTrue);
      expect(TinyAsrEngine.isAutoMixedRequest('fa-en'), isTrue);
      expect(TinyAsrEngine.isAutoMixedRequest('CodeSwitch'), isTrue);
      expect(TinyAsrEngine.isAutoMixedRequest('fa'), isFalse);
      expect(TinyAsrEngine.isAutoMixedRequest('en'), isFalse);
      expect(TinyAsrLanguage.resolve('auto', ['en', 'fa']), 'fa');
      expect(TinyAsrLanguage.resolve('auto', ['fa']), 'fa');
    });
  });

  // ---------------------------------------------------------------------------
  // 3. Pause / resume state machine
  // ---------------------------------------------------------------------------
  group('PauseGate — pause/resume state machine', () {
    test('packets before pause are accepted, paused packets discarded, resume continues', () {
      final gate = PauseGate();
      expect(gate.shouldAppend(800), isTrue);
      expect(gate.paused, isFalse);

      expect(gate.pause(), isTrue);
      expect(gate.paused, isTrue);
      expect(gate.pause(), isFalse); // idempotent

      for (var i = 0; i < 5; i++) {
        expect(gate.shouldAppend(800), isFalse);
      }
      expect(gate.discardedSamples, 4000);
      expect(gate.acceptedSamples, 800);

      expect(gate.resume(), isTrue);
      expect(gate.resume(), isFalse);
      expect(gate.shouldAppend(800), isTrue);
      expect(gate.acceptedSamples, 1600);
      expect(gate.discardedSamples, 4000);
    });

    test('reset starts a new session not paused with zeroed counters', () {
      final gate = PauseGate()
        ..pause()
        ..shouldAppend(800);
      gate.reset();
      expect(gate.paused, isFalse);
      expect(gate.discardedSamples, 0);
      expect(gate.acceptedSamples, 0);
    });

    test('DictationState carries the paused flag', () {
      const base = DictationState();
      expect(base.paused, isFalse);
      final paused = base.copyWith(paused: true, status: DictationStatus.listening);
      expect(paused.paused, isTrue);
      expect(paused.isListening, isTrue);
      expect(paused.copyWith(paused: false).paused, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 4. History: schema v4, title, pin, title search
  // ---------------------------------------------------------------------------
  group('History v4 — title, pin and search', () {
    test('schema v4 ships title/pinned/timed-segments columns and index', () {
      expect(AppDatabase.schemaVersion, 5);
      final sql = AppDatabase.v4AlterStatements.join('\n');
      expect(sql, contains('ADD COLUMN title TEXT'));
      expect(sql, contains('ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0'));
      expect(sql, contains('ADD COLUMN timed_segments_json TEXT'));
      expect(sql, contains('idx_transcriptions_pinned_created'));
      expect(AppDatabase.v4AlterStatements.last, contains('pinned DESC, created_at DESC, id DESC'));
    });

    test('TranscriptionRecord round-trips title, pinned and timed segments', () {
      const rec = TranscriptionRecord(
        id: 7,
        text: 'خط اول\nخط دوم',
        createdAtMs: 1700000000000,
        title: 'گزارش جلسه',
        pinned: true,
        timedSegments: [StoredTimedSegment(startMs: 0, endMs: 1500, text: 'خط اول')],
      );
      final row = rec.toRow();
      expect(row['title'], 'گزارش جلسه');
      expect(row['pinned'], 1);
      expect((row['timed_segments_json'] as String), contains('خط اول'));
      final back = TranscriptionRecord.fromRow(row..['id'] = 7);
      expect(back.title, 'گزارش جلسه');
      expect(back.pinned, isTrue);
      expect(back.timedSegments.single.endMs, 1500);
      expect(back.displayTitle, 'گزارش جلسه');
    });

    test('empty title is stored as NULL and displayTitle falls back to the first line', () {
      const rec = TranscriptionRecord(text: '\n  اولین خط متن  \nخط دوم', createdAtMs: 1, title: '   ');
      expect(rec.toRow()['title'], isNull);
      expect(rec.copyWith(clearTitle: true).title, isNull);
      expect(rec.displayTitle, 'اولین خط متن');
      final longRec = TranscriptionRecord(text: 'ا' * 100, createdAtMs: 1);
      expect(longRec.displayTitle.length, 61);
      expect(longRec.displayTitle.endsWith('…'), isTrue);
    });

    test('search covers the title in the same placeholder as the transcript', () {
      const q = HistoryQuery(text: 'گزارش');
      final where = q.whereClause!;
      expect(where, contains('IFNULL(title'));
      expect(where, contains('text'));
      expect('?'.allMatches(where).length, 6);
      expect(q.whereArgs.length, 6);
    });

    test('pin filter and pinned-first effective ordering', () {
      const pinned = HistoryQuery(filter: HistoryFilter.pinned);
      expect(pinned.whereClause, 'pinned = 1');
      expect(HistoryFilter.pinned.labelFa, 'سنجاق‌شده');
      expect(const HistoryQuery().effectiveOrderByClause, 'pinned DESC, created_at DESC, id DESC');
      expect(const HistoryQuery(sort: HistorySort.oldest).effectiveOrderByClause,
          'pinned DESC, created_at ASC, id ASC');
      // The legacy getter is unchanged for existing callers/tests.
      expect(const HistoryQuery().orderByClause, 'created_at DESC, id DESC');
    });
  });

  // ---------------------------------------------------------------------------
  // 5. SRT subtitle export
  // ---------------------------------------------------------------------------
  group('SrtExporter — real .srt with timestamps', () {
    test('real segments produce exact HH:MM:SS,mmm cues (not estimated)', () {
      final built = SrtExporter.build(
        text: 'سلام دنیا',
        segments: const [
          TranscriptSegment(startMs: 1230, endMs: 3500, text: 'سلام'),
          TranscriptSegment(startMs: 3500, endMs: 61005, text: 'دنیا'),
        ],
        durationMs: 61005,
        title: 'تست',
      );
      expect(built.estimated, isFalse);
      expect(built.segmentCount, 2);
      expect(built.content, contains('1\n00:00:01,230 --> 00:00:03,500\nسلام'));
      expect(built.content, contains('2\n00:00:03,500 --> 00:01:01,005\nدنیا'));
    });

    test('plain text falls back to proportional sentence estimates and says so', () {
      final built = SrtExporter.build(
        text: 'جمله اول. جمله دوم! جمله سوم؟',
        durationMs: 9000,
      );
      expect(built.estimated, isTrue);
      expect(built.segmentCount, 3);
      expect(built.content, contains('00:00:00,000 -->'));
      expect(built.content.trim().split('\n').first, '1');
    });

    test('stored timed segments are converted and sorted; empty text gives empty srt', () {
      final segs = SrtExporter.fromStored(const [
        StoredTimedSegment(startMs: 2000, endMs: 3000, text: 'ب'),
        StoredTimedSegment(startMs: 0, endMs: 1500, text: 'الف'),
        StoredTimedSegment(startMs: 0, endMs: 0, text: '   '),
      ]);
      final built = SrtExporter.build(text: 'الف ب', segments: segs, durationMs: 3000);
      expect(built.estimated, isFalse);
      expect(built.segmentCount, 2);
      expect(built.content.indexOf('الف'), lessThan(built.content.indexOf('ب')));
      final empty = SrtExporter.build(text: '   ');
      expect(empty.content, isEmpty);
      expect(empty.segmentCount, 0);
    });

    test('file name uses the sanitized title or falls back to a timestamp', () {
      expect(SrtExporter.fileName(title: 'گزارش/جلسه: هفتگی', now: DateTime(2026, 12, 27, 16, 5, 9)),
          'گزارش جلسه هفتگی.srt');
      expect(SrtExporter.fileName(title: null, now: DateTime(2026, 12, 27, 16, 5, 9)),
          'voiceaccept_20261227_160509.srt');
      expect(SrtExporter.fileName(title: '  ...  ', now: DateTime(2026, 12, 27, 16, 5, 9)).endsWith('.srt'), isTrue);
    });

    test('DOCX export uses the record title as heading', () {
      final doc = RichDocument(blocks: [RichBlock(text: 'متن بدنه')]);
      final bytes = DocxExporter.buildBytes(doc, title: 'عنوان دلخواه');
      final archive = ZipDecoder().decodeBytes(bytes);
      final xml = utf8.decode(archive.findFile('word/document.xml')!.content);
      expect(xml, contains('عنوان دلخواه'));
      expect(xml, contains('متن بدنه'));
      expect(xml.indexOf('عنوان دلخواه'), lessThan(xml.indexOf('متن بدنه')));
    });
  });

  // ---------------------------------------------------------------------------
  // 6. Lombalo pack, help text and glossary confirmation
  // ---------------------------------------------------------------------------
  group('v1.5.0 packs, help text and confirmations', () {
    test('Lombalo Persian pack is listed in the TinyASR curated packs', () {
      final pack = curatedPacks.firstWhere((p) => p.id == 'lombalo-persian-tzf');
      expect(pack.section, 'tinyasr');
      expect(pack.repoId, 'lombalo/persian-lombalo');
      expect(pack.fileName, 'en-fa.tzf');
      expect(pack.approxSizeMb, closeTo(34.6, 0.2));
      expect(pack.titleFa, contains('لومبالو'));
      expect(pack.supported, isTrue);
      expect(pack.language, 'fa');
    });

    test('code-switch help text states the single-word limitation honestly', () {
      final text = LanguageModeX.fromKey('codeSwitch').subtitleFa;
      expect(text, contains('کلمهٔ تکی'));
      expect(text, contains('واژه‌های انگلیسیِ کامل'));
      expect(text, contains('Whisper'));
    });

    test('voiceCommands stays off by default; glossary pack expanded modestly', () {
      expect(const AppSettings().voiceCommands, isFalse);
      expect(const AppSettings().quietBoost, isFalse);
      expect(const AppSettings().micSensitivity, 1.0);
      final devops = glossaryPacks.firstWhere((p) => p.id == 'software_devops');
      expect(devops.terms, containsAll(['Webhook', 'endpoint', 'middleware', 'cache']));
      expect(devops.phonetic.containsKey('وب هوک'), isTrue);
      expect(devops.entryCount, greaterThan(60));
    });
  });
}
