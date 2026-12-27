import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/audio/adaptive_gain.dart';
import 'package:voiceaccept/audio/mic_sensitivity.dart';
import 'package:voiceaccept/audio/noise_reduction.dart';
import 'package:voiceaccept/audio/vad.dart';
import 'package:voiceaccept/cloud/translation_gate.dart';
import 'package:voiceaccept/hf_hub/curated_packs.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/streaming_coordinator.dart';
import 'package:voiceaccept/inference/tinylid_code_switch.dart';
import 'package:voiceaccept/post_processing/action_extractor.dart';
import 'package:voiceaccept/post_processing/auto_paragraph.dart';
import 'package:voiceaccept/post_processing/post_processing_pipeline.dart';
import 'package:voiceaccept/post_processing/smart_formatting.dart';
import 'package:voiceaccept/post_processing/speaker_diarization.dart';
import 'package:voiceaccept/post_processing/transcript_dedupe.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/history_search.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/storage/session_journal.dart';

Float32List _tone(int samples, double amp, {double freq = 220, int rate = 16000}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = amp * math.sin(2 * math.pi * freq * i / rate);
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
  // Fix 1 — duplicate sentence prevention
  // ---------------------------------------------------------------------------
  group('v1.6.0 dedupe — streaming coordinator never repeats sentences', () {
    test('a window with no word overlap no longer prepends the confirmed prefix again', () {
      final c = IncrementalStreamCoordinator();
      c.addHypothesis('سلام خوبی');
      c.addHypothesis('سلام خوبی امروز');
      expect(c.confirmed, 'سلام خوبی');
      expect(c.provisional, 'امروز');
      // The tail window starts mid-word → zero exact word overlap.
      c.addHypothesis('روز هوا خوبه');
      final text = c.segmentText;
      // «سلام خوبی» must appear only once in the segment.
      expect('سلام خوبی'.allMatches(text).length, 1);
      expect(text, 'سلام خوبی امروز روز هوا خوبه');
    });

    test('mid-word boundary spelling variant still aligns (fuzzy overlap)', () {
      final c = IncrementalStreamCoordinator();
      c.addHypothesis('امروز با فلاتر کار');
      c.addHypothesis('با فلاتر کار کردم');
      expect(c.confirmed, 'امروز با فلاتر کار');
      expect(c.provisional, 'کردم');
      // Next window overlaps «کردم» but writes «کردمو»/«کردن» style variant.
      c.addHypothesis('کردن و خسته شدم');
      final text = c.segmentText;
      expect('امروز با فلاتر کار'.allMatches(text).length, 1);
      expect(text, contains('خسته شدم'));
      return;
    });

    test('an engine re-decoding the whole segment replaces instead of appending', () {
      final c = IncrementalStreamCoordinator(agreementCount: 2);
      c.addHypothesis('یک دو سه');
      c.addHypothesis('یک دو سه چهار');
      c.addHypothesis('یک دو سه چهار پنج');
      expect(c.confirmed, 'یک دو سه چهار');
      expect(c.provisional, 'پنج');
      expect(c.segmentText, 'یک دو سه چهار پنج');
    });

    test('beginSession (back-to-back recordings) clears every buffer', () {
      final c = IncrementalStreamCoordinator();
      c.addHypothesis('سلام دنیا');
      c.addHypothesis('سلام دنیا امروز');
      c.beginSession();
      expect(c.segmentText, isEmpty);
      expect(c.confirmed, isEmpty);
      expect(c.provisional, isEmpty);
      c.addHypothesis('ضبط دوم');
      expect(c.segmentText, 'ضبط دوم');
      expect(c.segmentText.contains('سلام'), isFalse);
    });

    test('simulated live session: start → partials → commit → stop has no duplicates', () {
      final c = IncrementalStreamCoordinator();
      final committed = <String>[];
      // Partial windows (some without word overlap) during one utterance.
      c.addHypothesis('امروز رفتم');
      c.addHypothesis('امروز رفتم بیرون');
      c.addHypothesis('رفتم بیرون و قهوه');
      c.addHypothesis('خوردن قهوه خیلی');
      final live = c.segmentText;
      // Stop: final full pass over the segment audio replaces the live text.
      committed.add(c.endSegment('امروز رفتم بیرون و قهوه خوردن خیلی!'));
      final finalText = TranscriptDedupe.collapse(committed.join(' '));
      expect(finalText, 'امروز رفتم بیرون و قهوه خوردن خیلی!');
      expect('بیرون'.allMatches(finalText).length, 1);
      expect(live.length, greaterThan(0));
    });

    test('TranscriptDedupe.collapse removes repeated sentences and n-grams', () {
      expect(
        TranscriptDedupe.collapse('سلام دنیا. سلام دنیا. حالا خوبی؟'),
        'سلام دنیا. حالا خوبی؟',
      );
      expect(
        TranscriptDedupe.collapse('الف ب ج الف ب ج د'),
        'الف ب ج د',
      );
      // legitimate non-adjacent repetition is kept
      expect(TranscriptDedupe.collapse('خیلی خوب بود، خیلی هم بد نبود'), 'خیلی خوب بود، خیلی هم بد نبود');
    });

    test('TranscriptDedupe.join trims word overlap at the segment seam', () {
      expect(TranscriptDedupe.join('سلام خوبی', 'خوبی امروز چطوری'), 'سلام خوبی امروز چطوری');
      expect(TranscriptDedupe.join('امروز کار کردم', 'کار کردم و خسته شدم'), 'امروز کار کردم و خسته شدم');
      expect(TranscriptDedupe.join('سلام دنیا', 'خوبم'), 'سلام دنیا خوبم');
      // segment already contained at the end of the prefix
      expect(TranscriptDedupe.join('سلام خوبی امروز', 'خوبی امروز'), 'سلام خوبی امروز');
    });
  });

  // ---------------------------------------------------------------------------
  // Fix 2 — short isolated English chunks
  // ---------------------------------------------------------------------------
  group('v1.6.0 code-switch — short isolated English chunk support', () {
    test('a 0.5 s isolated speech region is kept as its own chunk', () {
      final audio = _concat([
        Float32List(9600), // 0.6 s silence
        _tone(8000, 0.15), // 0.5 s word
        Float32List(9600), // 0.6 s silence
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 1);
      expect(chunks.single.durationMs, inInclusiveRange(450, 700));
    });

    test('short chunk switching requires strict confidence, long chunks keep old rule', () {
      const short = SpeechChunk(0, 8000); // 0.5 s
      const tiny = SpeechChunk(0, 5600); // 0.35 s
      const ok = SpeechChunk(0, 16000); // 1.0 s
      expect(CodeSwitchPass.shouldSwitchForChunk(tiny, {'fa': 0.01, 'en': 0.99}), isFalse);
      expect(CodeSwitchPass.shouldSwitchForChunk(short, {'fa': 0.10, 'en': 0.65}), isTrue);
      expect(CodeSwitchPass.shouldSwitchForChunk(short, {'fa': 0.01, 'en': 0.57}), isFalse); // < 0.60
      expect(CodeSwitchPass.shouldSwitchForChunk(short, {'fa': 0.30, 'en': 0.65}), isFalse); // margin < 2.5
      expect(CodeSwitchPass.shouldSwitchForChunk(ok, {'fa': 0.30, 'en': 0.60}), isTrue); // standard rule
    });

    test('run() switches an isolated short English word and keeps adjacent Persian merged', () async {
      final faChunk = _tone(16000, 0.15, freq: 200);
      final enChunk = _tone(8000, 0.15, freq: 300);
      final gap = Float32List(9600);
      final audio = _concat([gap, faChunk, gap, enChunk, gap]);
      final calls = <String>[];
      var lidCall = 0;
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async {
          lidCall++;
          return lidCall == 2 ? {'fa': 0.05, 'en': 0.72} : {'fa': 0.95, 'en': 0.02};
        },
        decode: (chunk, language) async {
          calls.add('$language:${chunk.length}');
          return InferenceResult(text: language == 'en' ? 'Flutter' : 'امروز با', language: language);
        },
      );
      expect(result.usedSecondary, isTrue);
      expect(result.text, 'امروز با Flutter');
      expect(calls.length, 2);
      expect(calls.first.startsWith('fa:'), isTrue);
      expect(calls.last.startsWith('en:'), isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Fix 4 — mic sensitivity (standard default + slider)
  // ---------------------------------------------------------------------------
  group('v1.6.0 mic sensitivity', () {
    test('standard = gentle 6 dB cap and classic VAD threshold', () {
      expect(MicSensitivity.maxGainDb(1.0), closeTo(6.0, 1e-6));
      expect(MicSensitivity.maxGainDb(0.2), closeTo(0.0, 1e-6));
      expect(MicSensitivity.maxGainDb(2.0), closeTo(15.0, 1e-6));
      expect(MicSensitivity.vadThresholdScale(1.0), closeTo(1.0, 1e-6));
      expect(MicSensitivity.noiseFloorFactor(1.0), closeTo(3.0, 1e-6));
      expect(MicSensitivity.normalizesVadFrames(1.0), isFalse);
      expect(MicSensitivity.normalizesVadFrames(2.0), isTrue);
      expect(MicSensitivity.vadThresholdScale(2.0), lessThan(1.0));
      expect(MicSensitivity.labelFa(0.4), 'کم');
      expect(MicSensitivity.labelFa(1.0), 'استاندارد');
      expect(MicSensitivity.labelFa(1.6), 'زیاد');
      expect(MicSensitivity.labelFa(2.0), 'بسیار حساس');
    });

    test('default settings use standard sensitivity and old JSON migrates to standard', () {
      const d = AppSettings();
      expect(d.micSensitivity, 1.0);
      expect(d.quietBoost, isFalse);
      // Old v1.5 settings had quietBoost: true and no micSensitivity.
      final old = AppSettings.fromJson({'quietBoost': true, 'languageMode': 'codeSwitch'});
      expect(old.micSensitivity, 1.0);
      final saved = AppSettings.fromJson({'micSensitivity': 1.6}).micSensitivity;
      expect(saved, closeTo(1.6, 1e-9));
      final clamped = AppSettings.fromJson({'micSensitivity': 9.0}).micSensitivity;
      expect(clamped, 2.0);
    });

    test('standard VAD does not trigger on room-level hum; sensitive mode lowers threshold', () {
      final hum = _tone(800, 0.016, freq: 120);
      final standard = EnergyVad(threshold: 0.018, sensitivity: 1.0);
      var decision = VadDecision.silence;
      for (var i = 0; i < 20; i++) {
        decision = standard.analyzeFrame(hum);
      }
      expect(decision, VadDecision.silence);
      expect(standard.inSpeech, isFalse);

      // Above standard the controller normalizes the VAD frame with the
      // sensitivity gain before the energy VAD.
      final sensitive = EnergyVad(threshold: 0.018, sensitivity: 2.0);
      final normalized = AdaptiveGain.normalizeFrame(hum, maxGainDb: MicSensitivity.maxGainDb(2.0));
      final decisions = <VadDecision>[];
      for (var i = 0; i < 20; i++) {
        decisions.add(sensitive.analyzeFrame(normalized));
      }
      expect(decisions, contains(VadDecision.speechStart));
      expect(sensitive.inSpeech, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 2 — smart Persian number/time/currency formatting
  // ---------------------------------------------------------------------------
  group('v1.6.0 smart formatting — numbers, time, currency', () {
    test('currency', () {
      expect(SmartFormatter.apply('دو میلیون و پانصد هزار تومان'), '۲٬۵۰۰٬۰۰۰ تومان');
      expect(SmartFormatter.apply('سه هزار و دویست ریال'), '۳٬۲۰۰ ریال');
      expect(SmartFormatter.apply('پنجاه هزار تومن'), '۵۰٬۰۰۰ تومن');
      expect(SmartFormatter.apply('2500000 تومان'), '۲٬۵۰۰٬۰۰۰ تومان');
      expect(SmartFormatter.apply('یک میلیون دلار'), '۱٬۰۰۰٬۰۰۰ دلار');
    });

    test('percentage', () {
      expect(SmartFormatter.apply('بیست و پنج درصد'), '۲۵ درصد');
      expect(SmartFormatter.apply('نود و نه درصد'), '۹۹ درصد');
    });

    test('clock time after ساعت', () {
      expect(SmartFormatter.apply('ساعت سه و نیم'), 'ساعت ۳:۳۰');
      expect(SmartFormatter.apply('پنجشنبه ساعت ده'), 'پنجشنبه ساعت ۱۰:۰۰');
      expect(SmartFormatter.apply('ساعت ده و بیست دقیقه'), 'ساعت ۱۰:۲۰');
      expect(SmartFormatter.apply('ساعت هشت عصر'), 'ساعت ۲۰:۰۰');
      expect(SmartFormatter.apply('ساعت هشت صبح'), 'ساعت ۸:۰۰');
      expect(SmartFormatter.apply('ساعت سه و ربع'), 'ساعت ۳:۱۵');
    });

    test('ordinary prose is not mangled and the pass is idempotent', () {
      const prose = 'یک کتاب و دو روز وقت دارم و سه بار رفتم';
      expect(SmartFormatter.apply(prose), prose);
      expect(SmartFormatter.apply('ساعت شنی'), 'ساعت شنی');
      const timed = 'فردا ساعت نه و نیم جلسه داریم و دو میلیون تومان بودجه است';
      final once = SmartFormatter.apply(timed);
      expect(once, 'فردا ساعت ۹:۳۰ جلسه داریم و ۲٬۰۰۰٬۰۰۰ تومان بودجه است');
      expect(SmartFormatter.apply(once), once);
    });

    test('pipeline applies smart formatting from settings and can be turned off', () {
      final on = PostProcessingPipeline(PostProcessingConfig(
        smartFormatting: true,
        fillerRemoval: false,
        snippetExpansion: false,
        voiceCommands: false,
        customDictionaryEnabled: false,
        zwnjFixer: false,
        bidiSpacing: false,
      ));
      expect(on.process('ساعت سه و نیم'), 'ساعت ۳:۳۰');
      final off = PostProcessingPipeline(PostProcessingConfig(
        smartFormatting: false,
        fillerRemoval: false,
        snippetExpansion: false,
        voiceCommands: false,
        customDictionaryEnabled: false,
        zwnjFixer: false,
        bidiSpacing: false,
      ));
      expect(off.process('ساعت سه و نیم'), 'ساعت سه و نیم');
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 3 — crash-safe session journal
  // ---------------------------------------------------------------------------
  group('v1.6.0 session journal — write, recover, discard', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('va_journal_');
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('writes audio chunks + transcript and recovers them on next launch', () async {
      final j = await SessionJournal.start(tmp, id: 'sess1', now: DateTime(2026, 12, 27, 20, 0));
      final chunkA = _tone(16000, 0.2, freq: 300); // 1 s
      final chunkB = _tone(8000, 0.2, freq: 300); // 0.5 s
      expect(j.appendAudio(chunkA), isFalse); // below the 20 s interval
      expect(j.appendAudio(chunkB), isFalse);
      await j.flushAudio();
      await j.appendTranscript('سلام این یک ضبط طولانی است', provisional: 'ادامه');
      // Simulated crash: no complete() called.
      final list = await SessionJournal.listRecoverable(tmp);
      expect(list.length, 1);
      expect(list.single.id, 'sess1');
      expect(list.single.text, contains('سلام این یک ضبط طولانی است'));
      expect(list.single.durationMs, 1500);
      expect(list.single.audioChunks.length, 1);

      final wavPath = await SessionJournal.recoverAudio(tmp, list.single);
      expect(wavPath, isNotNull);
      final wav = File(wavPath!);
      expect(await wav.exists(), isTrue);
      expect(await wav.length(), greaterThan(44));

      await SessionJournal.discardSession(tmp, 'sess1');
      expect(await SessionJournal.listRecoverable(tmp), isEmpty);
    });

    test('a completed session is not offered for recovery; multiple chunks concat', () async {
      final j = await SessionJournal.start(tmp, id: 'sess2', now: DateTime(2026, 12, 27, 20, 5));
      j.appendAudio(_tone(16000, 0.2));
      await j.flushAudio();
      j.appendAudio(_tone(16000, 0.2));
      await j.flushAudio();
      await j.appendTranscript('پایان ضبط');
      expect((await SessionJournal.listRecoverable(tmp)).single.audioChunks.length, 2);
      await j.complete();
      expect(await SessionJournal.listRecoverable(tmp), isEmpty);
    });

    test('appendAudio flags a flush when the buffer reaches the interval', () async {
      final j = await SessionJournal.start(tmp, id: 'sess3');
      final big = Float32List(SessionJournal.flushIntervalSamples);
      expect(j.appendAudio(big), isTrue);
      await j.discard();
      expect(await SessionJournal.listRecoverable(tmp), isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // Features 4 + 9 — bookmarks, folders, schema v5
  // ---------------------------------------------------------------------------
  group('v1.6.0 bookmarks + colored folders (schema v5)', () {
    test('schema v5 ships bookmarks/folder_id columns, folders table and 3 seeds', () {
      expect(AppDatabase.schemaVersion, 5);
      final sql = AppDatabase.v5Statements.join('\n');
      expect(sql, contains('ADD COLUMN bookmarks_json TEXT'));
      expect(sql, contains('ADD COLUMN folder_id TEXT'));
      expect(sql, contains('CREATE TABLE IF NOT EXISTS folders'));
      expect(sql, contains('idx_transcriptions_folder_created'));
      expect(AppDatabase.defaultFolders.map((f) => f.$2).toList(), ['کاری', 'جلسه', 'ایده']);
    });

    test('TranscriptionRecord round-trips bookmarks and folderId', () {
      const rec = TranscriptionRecord(
        id: 9,
        text: 'متن',
        createdAtMs: 123,
        bookmarks: [StoredBookmark(atMs: 1200, note: 'تصمیم مهم'), StoredBookmark(atMs: 5400)],
        folderId: 'work',
      );
      final row = rec.toRow();
      expect(row['bookmarks_json'], contains('تصمیم مهم'));
      expect(row['folder_id'], 'work');
      final back = TranscriptionRecord.fromRow(row..['id'] = 9);
      expect(back.bookmarks.length, 2);
      expect(back.bookmarks.first.atMs, 1200);
      expect(back.bookmarks.first.note, 'تصمیم مهم');
      expect(back.bookmarks.last.note, isNull);
      expect(back.folderId, 'work');
      expect(back.copyWith(clearFolder: true).folderId, isNull);
    });

    test('folder filter adds folder_id = ? and binds the folder id after search args', () {
      const q = HistoryQuery(folderId: 'meeting');
      expect(q.whereClause, 'folder_id = ?');
      expect(q.whereArgs, ['meeting']);
      const q2 = HistoryQuery(text: 'جلسه', folderId: 'meeting');
      expect(q2.whereClause, contains('folder_id = ?'));
      expect(q2.whereArgs.length, 7);
      expect(q2.whereArgs.last, 'meeting');
      expect(q.copyWith(clearFolder: true).folderId, isNull);
    });

    test('Folder row round-trip', () {
      const f = Folder(id: 'idea', name: 'ایده', colorHex: '#F59E0B', sortOrder: 2, createdAtMs: 5);
      final back = Folder.fromRow(f.toRow());
      expect(back.id, 'idea');
      expect(back.name, 'ایده');
      expect(back.colorHex, '#F59E0B');
      expect(back.sortOrder, 2);
      expect(f.copyWith(name: 'ایده‌ها').name, 'ایده‌ها');
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 6 — auto-paragraphing
  // ---------------------------------------------------------------------------
  group('v1.6.0 auto paragraphing', () {
    test('groups plain text every N sentences with blank lines', () {
      const text = 'جمله یک. جمله دو. جمله سه. جمله چهار. جمله پنج. جمله شش. جمله هفت.';
      final out = AutoParagraph.apply(text, sentencesPerParagraph: 3);
      final parts = out.split('\n\n');
      expect(parts.length, 3);
      expect(parts.first, 'جمله یک. جمله دو. جمله سه.');
      expect(parts.last, 'جمله هفت.');
      // idempotent
      expect(AutoParagraph.apply(out, sentencesPerParagraph: 3), out);
    });

    test('breaks on long pauses in timed segments', () {
      const segs = [
        StoredTimedSegment(startMs: 0, endMs: 1000, text: 'سلام.'),
        StoredTimedSegment(startMs: 1100, endMs: 2000, text: 'حالا شروع می‌کنیم.'),
        StoredTimedSegment(startMs: 4000, endMs: 5000, text: 'بخش دوم.'),
      ];
      final out = AutoParagraph.applyToSegments(segs, gapMs: 1600, sentencesPerParagraph: 10);
      expect(out.split('\n\n').length, 2);
      expect(out.split('\n\n').first, 'سلام. حالا شروع می‌کنیم.');
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 7 — action items & appointments
  // ---------------------------------------------------------------------------
  group('v1.6.0 action items & appointments (local Persian heuristics)', () {
    final now = DateTime(2026, 12, 27, 10, 0); // Sunday

    test('Jalali conversion matches known dates', () {
      expect(ActionExtractor.jalaliOf(DateTime(2026, 12, 27)), (1405, 10, 6));
      expect(ActionExtractor.jalaliToGregorian(1405, 10, 6), (2026, 12, 27));
    });

    test('extracts a task with a relative day and an appointment with time', () {
      const text = 'باید فردا زنگ بزنم به علی. فردا ساعت ده جلسه با تیم داریم. هوا خوب است.';
      final items = ActionExtractor.extract(text, now: now);
      expect(items.length, 2);
      expect(items[0].kind, ActionKind.task);
      expect(items[0].text, contains('زنگ بزنم'));
      expect(items[0].due, DateTime(2026, 12, 28, 9, 0));
      expect(items[0].hasTime, isFalse);
      expect(items[1].kind, ActionKind.appointment);
      expect(items[1].due, DateTime(2026, 12, 28, 10, 0));
      expect(items[1].hasTime, isTrue);
    });

    test('weekday and clock time', () {
      final items = ActionExtractor.extract('پنجشنبه ساعت سه و نیم عصر قرار دارم.', now: now);
      expect(items.length, 1);
      expect(items.single.due, DateTime(2026, 12, 31, 15, 30));
      expect(items.single.hasTime, isTrue);
    });

    test('Persian calendar date (Jalali)', () {
      final items = ActionExtractor.extract('دهم دی ساعت دو عصر جلسه داریم.', now: now);
      expect(items.length, 1);
      expect(items.single.due, DateTime(2026, 12, 31, 14, 0));
      final items2 = ActionExtractor.extract('پنجم آذر یادم نره زنگ بزنم.', now: now);
      // 5 Azar 1405 is in the past (2026-11-26) → next occurrence (1406/9/5).
      expect(items2.length, 1);
      expect(items2.single.due != null, isTrue);
      expect(items2.single.due!.year, 2027);
    });

    test('sentences without cues are ignored and JSON round-trips', () {
      expect(ActionExtractor.extract('امروز هوا خیلی خوب بود و قهوه خوردیم.', now: now), isEmpty);
      final a = ExtractedAction(
        text: 'جلسه',
        kind: ActionKind.appointment,
        due: DateTime(2026, 12, 31, 15, 30),
        dueText: 'پنجشنبه ساعت سه و نیم',
        hasTime: true,
      );
      final back = ExtractedAction.fromJson(a.toJson());
      expect(back.text, 'جلسه');
      expect(back.kind, ActionKind.appointment);
      expect(back.due, a.due);
      expect(back.hasTime, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 8 — noise reduction
  // ---------------------------------------------------------------------------
  group('v1.6.0 noise reduction', () {
    test('stationary white noise RMS drops while a modulated speech-band tone survives', () {
      // Speech-like bursts: 0.5 s of 440 Hz followed by 0.5 s pause.
      final speech = Float32List(32000);
      for (var burst = 0; burst < 4; burst++) {
        final start = burst * 8000;
        for (var i = 0; i < 4000; i++) {
          speech[start + i] = 0.12 * math.sin(2 * math.pi * 440 * i / 16000);
        }
      }
      final speechOut = NoiseReducer.process(speech);
      // Speech bursts survive; the pauses stay silent (no pumping noise).
      final speechBurstRms = NoiseReducer.rms(Float32List.sublistView(speech, 0, 4000));
      final cleanBurstRms = NoiseReducer.rms(Float32List.sublistView(speechOut, 0, 4000));
      expect(cleanBurstRms, greaterThan(speechBurstRms * 0.6));

      // White noise mixed with the same speech tone: noise-only regions drop.
      final rng = math.Random(7);
      final noise = Float32List(32000);
      for (var i = 0; i < noise.length; i++) {
        noise[i] = (rng.nextDouble() * 2 - 1) * 0.05;
      }
      final noiseOut = NoiseReducer.process(noise);
      expect(NoiseReducer.rms(noiseOut), lessThan(NoiseReducer.rms(noise) * 0.8));
    });

    test('low-frequency rumble is attenuated and original stays untouched', () {
      final rumble = _tone(32000, 0.2, freq: 50);
      final copy = Float32List.fromList(rumble);
      final out = NoiseReducer.process(rumble);
      expect(NoiseReducer.rms(out), lessThan(NoiseReducer.rms(rumble) * 0.65));
      expect(rumble, equals(copy));
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 1 — speaker diarization
  // ---------------------------------------------------------------------------
  group('v1.6.0 speaker diarization (heuristic)', () {
    Float32List twoVoicesAudio() {
      final parts = <Float32List>[];
      for (var i = 0; i < 8; i++) {
        final freq = i.isEven ? 120.0 : 260.0;
        parts.add(_tone(8000, 0.18, freq: freq)); // 0.5 s each
        parts.add(Float32List(5600)); // 0.35 s gap
      }
      return _concat(parts);
    }

    List<StoredTimedSegment> segmentsFor(int n) {
      final out = <StoredTimedSegment>[];
      var t = 0;
      for (var i = 0; i < n; i++) {
        out.add(StoredTimedSegment(startMs: t, endMs: t + 500, text: 'بخش ${i + 1}'));
        t += 850;
      }
      return out;
    }

    test('pitch estimator distinguishes a low and a high voice', () {
      final low = SpeakerDiarizer.estimatePitch(_tone(4800, 0.2, freq: 120));
      final high = SpeakerDiarizer.estimatePitch(_tone(4800, 0.2, freq: 260));
      expect(low, inInclusiveRange(90, 150));
      expect(high, inInclusiveRange(220, 310));
    });

    test('two alternating voices become نفر ۱ / نفر ۲ turns', () {
      final audio = twoVoicesAudio();
      final segs = segmentsFor(8);
      final turns = SpeakerDiarizer.diarizeSegments(segs, audio);
      final labels = turns.map((t) => t.speaker).toList();
      expect(labels.toSet().length, 2);
      final formatted = SpeakerDiarizer.format(turns);
      expect(formatted, contains('نفر ۱:'));
      expect(formatted, contains('نفر ۲:'));
      expect(SpeakerDiarizer.hasMultipleSpeakers(formatted), isTrue);
    });

    test('a single voice stays نفر ۱ only; text-only fallback is honest', () {
      final audio = _concat([
        for (var i = 0; i < 6; i++) ...[
          _tone(8000, 0.18, freq: 150),
          Float32List(5600),
        ]
      ]);
      final turns = SpeakerDiarizer.diarizeSegments(segmentsFor(6), audio);
      expect(turns.map((t) => t.speaker).toSet(), {0});
      final textOnly = SpeakerDiarizer.diarizeText('سلام. چطوری؟');
      expect(textOnly, 'نفر ۱: سلام. چطوری؟');
    });
  });

  // ---------------------------------------------------------------------------
  // Feature 10 — Persian → English cloud translation gate
  // ---------------------------------------------------------------------------
  group('v1.6.0 Persian→English translation gate', () {
    test('without cloud keys shows the honest Persian notice', () {
      final gate = TranslationGate.evaluate(
          hasCloudSttKey: false, hasChatKey: false, sttSupportsAudioTranslation: false);
      expect(gate.available, isFalse);
      expect(gate.notice, contains('مدل آنلاین'));
      expect(gate.notice, TranslationGate.offlineNotice);
    });

    test('chat key or whisper audio translation enables the mode', () {
      final chatOnly = TranslationGate.evaluate(
          hasCloudSttKey: false, hasChatKey: true, sttSupportsAudioTranslation: true);
      expect(chatOnly.available, isTrue);
      expect(chatOnly.chatTranslation, isTrue);
      expect(chatOnly.audioTranslation, isFalse);

      final sttOnly = TranslationGate.evaluate(
          hasCloudSttKey: true, hasChatKey: false, sttSupportsAudioTranslation: true);
      expect(sttOnly.available, isTrue);
      expect(sttOnly.audioTranslation, isTrue);
      expect(sttOnly.chatTranslation, isFalse);
    });

    test('provider capability helpers', () {
      expect(TranslationGate.supportsAudioTranslation('openai'), isTrue);
      expect(TranslationGate.supportsAudioTranslation('groq'), isTrue);
      expect(TranslationGate.supportsAudioTranslation('deepgram'), isFalse);
      expect(TranslationGate.supportsAudioTranslation('gemini'), isFalse);
      expect(TranslationGate.isWhisperLikeModel('whisper-1'), isTrue);
      expect(TranslationGate.isWhisperLikeModel('whisper-large-v3'), isTrue);
      expect(TranslationGate.isWhisperLikeModel('gpt-4o-transcribe'), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // Fix 3 — onboarding model
  // ---------------------------------------------------------------------------
  group('v1.6.0 onboarding model pack', () {
    test('Lombalo is the recommended onboarding pack', () {
      final pack = curatedPacks.firstWhere((p) => p.id == 'lombalo-persian-tzf');
      expect(pack.fileName, 'en-fa.tzf');
      expect(pack.section, 'tinyasr');
      expect(pack.repoId, 'lombalo/persian-lombalo');
      expect(pack.titleFa, contains('لومبالو'));
    });
  });
}
