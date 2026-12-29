import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/inference/mixed_asr_pipeline.dart';
import 'package:voiceaccept/storage/models.dart';

/// Scripted runtime for the pipeline tests: [supports]/[isJudgePack] are sets,
/// [onDetect] / [onSpeech] / [onDecode] are closures each test swaps per case.
class FakeRuntime implements MixedAsrRuntime {
  final Set<String> langs;
  final Set<String> judgeLangs;

  Future<MixedLid?> Function(Float32List audio, List<String> candidates) onDetect;
  Future<int> Function(Float32List audio) onSpeech;
  Future<MixedDecodeResult> Function(Float32List audio, String lang) onDecode;

  final List<(String lang, int length)> decodeCalls = [];

  FakeRuntime({
    this.langs = const {'fa', 'en'},
    this.judgeLangs = const {'fa'},
    Future<MixedLid?> Function(Float32List, List<String>)? onDetect,
    Future<int> Function(Float32List)? onSpeech,
    Future<MixedDecodeResult> Function(Float32List, String)? onDecode,
  })  : onDetect = onDetect ?? ((a, c) async => null),
        onSpeech = onSpeech ?? ((a) async => a.length * 1000 ~/ 16000),
        onDecode = onDecode ?? ((a, l) async => MixedDecodeResult(text: '', words: const [], language: l));

  @override
  bool supports(String lang) => langs.contains(lang);

  @override
  bool isJudgePack(String lang) => judgeLangs.contains(lang);

  @override
  Future<MixedLid?> detect(Float32List audio, List<String> candidates) {
    final narrowed = candidates.where(langs.contains).toList();
    if (narrowed.isEmpty) return Future.value(null);
    return onDetect(audio, narrowed);
  }

  @override
  Future<int> speechMs(Float32List audio) => onSpeech(audio);

  @override
  Future<MixedDecodeResult> decode(Float32List audio, String lang) {
    decodeCalls.add((lang, audio.length));
    return onDecode(audio, lang);
  }
}

Float32List constant(int ms, double value) =>
    Float32List(16000 * ms ~/ 1000)..fillRange(0, 16000 * ms ~/ 1000, value);

Float32List concat(List<Float32List> parts) {
  final total = parts.fold<int>(0, (s, p) => s + p.length);
  final out = Float32List(total);
  var at = 0;
  for (final p in parts) {
    out.setRange(at, at + p.length, p);
    at += p.length;
  }
  return out;
}

double mean(Float32List a) {
  if (a.isEmpty) return 0;
  var s = 0.0;
  for (final v in a) {
    s += v;
  }
  return s / a.length;
}

/// Mean-sign detector: +audio → fa p 0.95, −audio → en p 0.95.
Future<MixedLid?> signDetect(Float32List audio, List<String> candidates) async {
  final m = mean(audio);
  if (m >= 0) return candidates.contains('fa') ? const MixedLid('fa', 0.95) : null;
  return candidates.contains('en') ? const MixedLid('en', 0.95) : null;
}

/// Purity-aware detector: p grows with how one-sided the slice is (used for
/// `turn()`, where the boundary has to win over the mere majority).
Future<MixedLid?> pureDetect(Float32List audio, List<String> candidates) async {
  if (audio.isEmpty) return null;
  final m = mean(audio);
  if (m == 0) return null;
  final lang = m > 0 ? 'fa' : 'en';
  if (!candidates.contains(lang)) return null;
  final purity = (m.abs() / 0.1).clamp(0.0, 1.0);
  return MixedLid(lang, 0.5 + 0.5 * purity);
}

MixedWord w(String text, double start, double end) => MixedWord(text, start: start, end: end);

InstalledModel model(String id, String path, {String runtime = 'tinyAsr', String format = 'tzf', String? repo}) =>
    InstalledModel(
      id: id,
      displayName: id,
      path: path,
      format: format,
      runtime: runtime,
      sizeBytes: 1,
      sourceRepo: repo,
      installedAtMs: 0,
    );

void main() {
  group('MixedAsr script helpers', () {
    test('latinShare counts plain Latin letters over all letters', () {
      expect(MixedAsr.latinShare(['I want to open'])!.share, 1.0);
      expect(MixedAsr.latinShare(['امروز می‌خوام'])!.share, 0.0);
      expect(MixedAsr.latinShare(['123 !']), isNull);
      final mixed = MixedAsr.latinShare(['سلام', 'GitHub'])!;
      // «سلام» = 4 Persian letters, GitHub = 6 Latin letters → 6/10
      expect(mixed.letters, 10);
      expect(mixed.share, closeTo(0.6, 1e-9));
    });

    test('latinScript truth table', () {
      expect(MixedAsr.latinScript('en'), isTrue);
      expect(MixedAsr.latinScript('az'), isTrue);
      expect(MixedAsr.latinScript('fa'), isFalse);
      expect(MixedAsr.latinScript('ru'), isFalse);
      expect(MixedAsr.latinScript('FA'), isFalse);
    });

    test('minConfidence steps down with more speech', () {
      expect(MixedAsr.minConfidence(500), 2.0);
      expect(MixedAsr.minConfidence(1500), 0.85);
      expect(MixedAsr.minConfidence(3000), 0.75);
      expect(MixedAsr.minConfidence(7000), 0.6);
      expect(MixedAsr.minConfidence(20000), 0.5);
    });

    test('joinWords respects join flags and trims', () {
      expect(MixedAsr.joinWords([w('سلام', 0, 1), w('.', 1, 1)..join = true, w('GitHub', 2, 3)]), 'سلام. GitHub');
      expect(MixedAsr.joinWords([w('Hello', 0, 1), w('world', 1, 2)]), 'Hello world');
      expect(MixedAsr.joinWords(const []), '');
    });

    test('letters counts letters and digits of every script', () {
      expect(MixedAsr.letters([w('سلام', 0, 1), w('GitHub', 1, 2), w('123', 2, 3)]), 4 + 6 + 3);
      expect(MixedAsr.letters([w('!؟.', 0, 1)]), 0);
    });
  });

  group('MixedAsrPipeline.judge', () {
    test('prefers the fa.tzf judge pack and rejects en-fa-only installs', () {
      final withJudge = MixedAsrPipeline(FakeRuntime(langs: {'fa', 'en'}, judgeLangs: {'fa'}));
      expect(withJudge.judge(), 'fa');

      final enFaOnly = MixedAsrPipeline(FakeRuntime(langs: {'fa', 'en'}, judgeLangs: {}));
      expect(enFaOnly.judge(), isNull);

      final noFa = MixedAsrPipeline(FakeRuntime(langs: {'en'}, judgeLangs: {}));
      expect(noFa.judge(), isNull);
    });
  });

  group('MixedAsrPipeline.choose', () {
    test('a sure tinylid answer (>= 0.90) wins and decodes in that language', () async {
      final rt = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('en', 0.93),
        onDecode: (a, l) async => MixedDecodeResult(
          text: l == 'en' ? 'open the project' : 'باز کن',
          words: l == 'en' ? [w('open', 0, 1), w('the', 1, 2), w('project', 2, 3)] : [w('باز', 0, 1), w('کن', 1, 2)],
          language: l,
        ),
      );
      final p = MixedAsrPipeline(rt);
      final c = await p.choose(constant(1000, 0.1), hint: 'fa', ms: 2000);
      expect(c.lang, 'en');
      expect(c.words.map((e) => e.text), ['open', 'the', 'project']);
      expect(rt.decodeCalls.single.$1, 'en');
    });

    test('judge decode decides by latinShare < 0.5', () async {
      final rt = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('fa', 0.55), // not sure, same as judge
        onDecode: (a, l) async => MixedDecodeResult(
          text: l == 'fa' ? 'سلام دنیا' : 'hello world',
          words: l == 'fa' ? [w('سلام', 0, 1), w('دنیا', 1, 2)] : [w('hello', 0, 1), w('world', 1, 2)],
          language: l,
        ),
      );
      final p = MixedAsrPipeline(rt);
      final c = await p.choose(constant(2000, 0.1), hint: 'fa', ms: 3000);
      expect(c.lang, 'fa');
      expect(c.words.map((e) => e.text), ['سلام', 'دنیا']);
    });

    test('judge write in Latin letters → falls over to the English companion', () async {
      final rt = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('fa', 0.55),
        onDecode: (a, l) async => l == 'fa'
            ? MixedDecodeResult(text: 'open github', words: [w('open', 0, 1), w('github', 1, 2)], language: 'fa')
            : MixedDecodeResult(text: 'open GitHub', words: [w('open', 0, 1), w('GitHub', 1, 2)], language: 'en'),
      );
      final p = MixedAsrPipeline(rt);
      final c = await p.choose(constant(2000, 0.1), hint: 'fa', ms: 3000);
      expect(c.lang, 'en');
      expect(c.words.last.text, 'GitHub');
      expect(rt.decodeCalls.map((e) => e.$1), ['fa', 'en']);
    });

    test('without a judge pack the hint language is used as-is', () async {
      final rt = FakeRuntime(
        langs: {'en'},
        judgeLangs: {},
        onDetect: (a, c) async => const MixedLid('en', 0.5),
        onDecode: (a, l) async => MixedDecodeResult(text: 'hello', words: [w('hello', 0, 1)], language: l),
      );
      final p = MixedAsrPipeline(rt);
      final c = await p.choose(constant(1000, 0.1), hint: 'en', ms: 2000);
      expect(c.lang, 'en');
    });

    test('a third language with a moderate but clear tinylid score is accepted', () async {
      final rt = FakeRuntime(
        langs: {'fa', 'en', 'ru'},
        judgeLangs: {'fa'},
        onDetect: (a, c) async => const MixedLid('ru', 0.62), // min(0.75, 0.6) = 0.6
        onDecode: (a, l) async => MixedDecodeResult(text: l == 'ru' ? 'привет' : '', words: [w('привет', 0, 1)], language: l),
      );
      final p = MixedAsrPipeline(rt);
      final c = await p.choose(constant(3000, 0.1), hint: 'fa', ms: 4000);
      expect(c.lang, 'ru');
    });
  });

  group('MixedAsrPipeline.englishAfterAll', () {
    MixedDecodeResult wordsOf(String text, int n, {double? confidence}) {
      final parts = List.generate(n, (i) => w('$text$i', i.toDouble(), i + 1.0));
      return MixedDecodeResult(text: text, words: parts, confidence: confidence);
    }

    test('truthful when tinylid leans English and both readings are comparable', () async {
      final rt = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('en', 0.72),
        onDecode: (a, l) async =>
            l == 'en' ? wordsOf('please call', 2, confidence: -0.5) : wordsOf('پلیز کال', 2, confidence: -0.7),
      );
      final p = MixedAsrPipeline(rt);
      expect(await p.englishAfterAll(constant(1500, 0.1), 'fa'), isTrue);
    });

    test('false when the English reading is too short or far less confident', () async {
      final short = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('en', 0.72),
        onDecode: (a, l) async => l == 'en' ? wordsOf('ok', 1, confidence: -0.5) : wordsOf('باشه', 2, confidence: -0.5),
      );
      expect(await MixedAsrPipeline(short).englishAfterAll(constant(1500, 0.1), 'fa'), isFalse);

      final unsure = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('en', 0.72),
        onDecode: (a, l) async =>
            l == 'en' ? wordsOf('please call', 2, confidence: -1.5) : wordsOf('پلیز کال', 2, confidence: -0.6),
      );
      expect(await MixedAsrPipeline(unsure).englishAfterAll(constant(1500, 0.1), 'fa'), isFalse);
    });

    test('false when tinylid says Persian or confidence is not exposed (still passes length gate)', () async {
      final fa = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('fa', 0.8),
        onDecode: (a, l) async => wordsOf('سلام', 2),
      );
      expect(await MixedAsrPipeline(fa).englishAfterAll(constant(1500, 0.1), 'fa'), isFalse);

      final noConfidence = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('en', 0.7),
        onDecode: (a, l) async => wordsOf('please call', 2, confidence: null),
      );
      expect(await MixedAsrPipeline(noConfidence).englishAfterAll(constant(1500, 0.1), 'fa'), isTrue);
    });
  });

  group('MixedAsrPipeline.readAgain', () {
    test('re-reads a > 2.5 s hole from +0.4 s and inserts the shifted words', () async {
      // 5.2 s: first word 0.2..0.6, last word 3.6..4.0 → hole 0.8..3.6 (2.8 s)
      final audio = constant(5200, 0.1);
      final rt = FakeRuntime(
        onDecode: (a, l) async => MixedDecodeResult(
          text: 'امروز صبح زود آمدیم',
          words: [
            w('امروز', 0.0, 0.5),
            w('صبح', 0.5, 1.0),
            w('زود', 1.0, 1.5),
            w('آمدیم', 1.5, 2.0),
          ],
        ),
      );
      final p = MixedAsrPipeline(rt);
      final words = <MixedWord>[w('اول', 0.2, 0.6), w('آخر', 3.6, 4.0)];
      await p.readAgain(audio, 'fa', words);
      // hole between 0.8 (0.6 + 0.2) and 3.6 → decoded from 0.8 + 0.4 = 1.2 s
      expect(rt.decodeCalls, isNotEmpty);
      expect(words.length, 6);
      expect(words[1].text, 'امروز');
      expect(words[1].start, closeTo(1.2, 1e-6));
      expect(words[2].start, closeTo(1.7, 1e-6));
      expect(words.last.text, 'آخر');
    });

    test('does nothing when the hole holds less than 1200 ms of speech', () async {
      final audio = constant(5200, 0.1);
      final rt = FakeRuntime(
        onSpeech: (a) async => 400,
        onDecode: (a, l) async => MixedDecodeResult(text: 'x', words: [w('x', 0, 1)]),
      );
      final p = MixedAsrPipeline(rt);
      final words = <MixedWord>[w('اول', 0.2, 0.6), w('آخر', 3.6, 4.0)];
      await p.readAgain(audio, 'fa', words);
      expect(rt.decodeCalls, isEmpty);
      expect(words.length, 2);
    });
  });

  group('MixedAsrPipeline second ear', () {
    test('fills a > 0.7 s gap with the English companion and keeps only Latin words', () async {
      final audio = constant(4000, 0.1);
      final rt = FakeRuntime(
        onDecode: (a, l) async => l == 'en'
            ? MixedDecodeResult(text: 'GitHub سلام', words: [w('GitHub', 0.1, 0.4), w('سلام', 0.4, 0.7)], language: 'en')
            : const MixedDecodeResult(text: '', words: []),
      );
      final p = MixedAsrPipeline(rt);
      final words = <MixedWord>[w('امروز', 0.1, 0.5), w('خوب', 2.6, 3.9)];
      await p.secondEar(audio, 'fa', words);
      expect(words.map((e) => e.text).toList(), ['امروز', 'GitHub', 'خوب']);
      expect(words[1].start, closeTo(0.7 + 0.1, 1e-6));
    });

    test('skips gaps with under 350 ms of speech and ignores non-Latin companion guesses', () async {
      final audio = constant(4000, 0.1);
      final rt = FakeRuntime(
        onSpeech: (a) async => 200,
        onDecode: (a, l) async => MixedDecodeResult(text: 'x', words: [w('x', 0, 1)]),
      );
      final words = <MixedWord>[w('امروز', 0.1, 0.5), w('خوب', 2.6, 3.0)];
      await MixedAsrPipeline(rt).secondEar(audio, 'fa', words);
      expect(rt.decodeCalls, isEmpty);
      expect(words.length, 2);
    });

    test('a Persian sentence with a Latin-language sentence uses the judge as second ear', () async {
      final audio = constant(4000, -0.1);
      final rt = FakeRuntime(
        onDecode: (a, l) async => l == 'fa'
            ? MixedDecodeResult(text: 'سلام', words: [w('سلام', 0.1, 0.4)], language: 'fa')
            : MixedDecodeResult(text: 'hello', words: [w('hello', 0.1, 0.4)], language: 'en'),
      );
      final words = <MixedWord>[w('hello', 0.1, 0.5), w('world', 2.6, 3.9)];
      await MixedAsrPipeline(rt).secondEar(audio, 'en', words);
      expect(words.map((e) => e.text).toList(), ['hello', 'سلام', 'world']);
    });
  });

  group('MixedAsrPipeline.turn + movedOn', () {
    test('turn() picks the quietest dip where the old language ends and the new one begins', () async {
      // 5 s: 2.9 s Persian (+), 0.3 s silence dip, 1.8 s English (−)
      final audio = concat([constant(2900, 0.1), constant(300, 0.0), constant(1800, -0.1)]);
      final rt = FakeRuntime(onDetect: pureDetect);
      final cut = await MixedAsrPipeline(rt).turn(audio, 'fa', 'en');
      expect(cut, greaterThanOrEqualTo(16000 * 29 ~/ 10));
      expect(cut, lessThanOrEqualTo(16000 * 33 ~/ 10));
    });

    test('movedOn() needs the other language twice, then splits at the turn', () async {
      final rt = FakeRuntime(onDetect: pureDetect);
      final p = MixedAsrPipeline(rt);
      final state = MixedStreamState('fa');
      final first = concat([constant(600, 0.1), constant(2600, -0.1), constant(500, -0.1)]);
      // starved: only the early Persian words were written
      final heard = <MixedWord>[w('سلام', 0.1, 0.3), w('دنیا', 0.32, 0.55)];
      expect(await p.movedOn(Float32List.sublistView(first, 0, 16000 * 32 ~/ 10), heard, state), isNull);
      expect(state.other, 'en');
      final move = await p.movedOn(first, heard, state);
      expect(move, isNotNull);
      expect(move!.restartAll, isFalse);
      expect(move.lang, 'en');
      expect(move.cutSample, closeTo(16000 * 6 ~/ 10, 16000 * 4 ~/ 10));
    });

    test('movedOn() restarts a short young sentence that is plainly English', () async {
      final rt = FakeRuntime(onDetect: signDetect);
      final p = MixedAsrPipeline(rt);
      final state = MixedStreamState('fa');
      final a1 = constant(2200, -0.1);
      final a2 = constant(2800, -0.1);
      expect(await p.movedOn(a1, const [], state), isNull);
      expect(state.other, 'en');
      final move = await p.movedOn(a2, const [], state);
      expect(move, isNotNull);
      expect(move!.restartAll, isTrue);
      expect(move.lang, 'en');
      expect(state.switches, 1);
    });

    test('movedOn() stays quiet when the recent tail still sounds like the current language', () async {
      final rt = FakeRuntime(onDetect: signDetect);
      final p = MixedAsrPipeline(rt);
      final state = MixedStreamState('fa');
      final audio = constant(3200, 0.1);
      expect(await p.movedOn(audio, const [], state), isNull);
      expect(state.other, isEmpty);
    });
  });

  group('MixedAsrPipeline.sentence', () {
    test('mixed sentence: Persian judge words + English hole filled by the companion', () async {
      final audio = concat([constant(1400, 0.1), constant(1400, -0.1), constant(1200, 0.1)]);
      final rt = FakeRuntime(
        onDetect: (a, c) async => const MixedLid('fa', 0.93),
        onDecode: (a, l) async {
          if (l == 'fa') {
            // only Persian words; the 1.4 s English middle is a hole
            return MixedDecodeResult(
              text: 'امروز خوب',
              words: [w('امروز', 0.1, 0.5), w('خوب', 2.9, 3.4)],
              language: 'fa',
            );
          }
          return MixedDecodeResult(text: 'GitHub', words: [w('GitHub', 0.1, 0.5), w('تست', 0.5, 0.9)], language: 'en');
        },
      );
      final p = MixedAsrPipeline(rt);
      final s = await p.sentence(audio);
      expect(s.lang, 'fa');
      expect(s.words.map((e) => e.text).toList(), ['امروز', 'GitHub', 'خوب']);
      expect(s.text, 'امروز GitHub خوب');
    });

    test('empty speech returns an empty sentence in the hint language', () async {
      final rt = FakeRuntime(onSpeech: (a) async => 0);
      final s = await MixedAsrPipeline(rt).sentence(constant(500, 0.0), hint: 'fa');
      expect(s.lang, 'fa');
      expect(s.words, isEmpty);
      expect(s.text, '');
    });

    test('a forced language is decoded as asked without LID', () async {
      final rt = FakeRuntime(
        onDecode: (a, l) async => MixedDecodeResult(text: 'hello', words: [w('hello', 0.1, 0.5)], language: l),
      );
      final s = await MixedAsrPipeline(rt).sentence(constant(1000, -0.1), hint: 'en', forced: true);
      expect(s.lang, 'en');
      expect(s.text, 'hello');
    });
  });

  group('MixedVad fallback', () {
    test('silence counts no speech and a constant tone counts as full speech', () {
      expect(MixedVad.speechMs(constant(1000, 0.0)), 0);
      final tone = MixedVad.speechMs(constant(1000, 0.1));
      expect(tone, 1000);
      // half silent, half tone
      final mixed = MixedVad.speechMs(concat([constant(500, 0.0), constant(500, 0.1)]));
      expect(mixed, closeTo(500, 20));
    });
  });

  group('MixedAsrCompanion selection', () {
    test('detects the fa.tzf judge pack (with or without .gz)', () {
      expect(MixedAsrCompanion.isJudgePackPath('/data/models/fa.tzf'), isTrue);
      expect(MixedAsrCompanion.isJudgePackPath(r'C:\m\fa.tzf.gz'), isTrue);
      expect(MixedAsrCompanion.isJudgePackPath('/m/en-fa.tzf'), isFalse);
      expect(MixedAsrCompanion.isJudgePackPath('/m/lombalo/en-fa.tzf'), isFalse);
      expect(MixedAsrCompanion.packFileName('/m/fa.tzf.gz'), 'fa.tzf');
    });

    test('prefers en-ru-uk.tzf, then en-fa.tzf, then any other English pack', () {
      final fa = model('1', '/m/fa.tzf.gz');
      final enFa = model('2', '/m/en-fa.tzf.gz');
      final enRuUk = model('3', '/m/en-ru-uk.tzf.gz');
      expect(MixedAsrCompanion.findCompanion([fa, enFa, enRuUk])?.id, '3');
      expect(MixedAsrCompanion.findCompanion([fa, enFa])?.id, '2');
      expect(MixedAsrCompanion.findCompanion([fa, model('4', '/m/en-km.tzf')])?.id, '4');
      expect(MixedAsrCompanion.findCompanion([fa]), isNull);
      // never the judge itself
      expect(MixedAsrCompanion.findCompanion([fa, enRuUk], judgeModelId: '3')?.id, isNull);
    });

    test('ignores non-TinyASR models (whisper etc.)', () {
      final fa = model('1', '/m/fa.tzf');
      final whisper = model('w', '/m/en-fa.bin', runtime: 'whisper', format: 'ggml');
      expect(MixedAsrCompanion.findCompanion([fa, whisper]), isNull);
      expect(MixedAsrCompanion.companionPath([fa, model('e', '/m/en-ru-uk.tzf')]), '/m/en-ru-uk.tzf');
    });

    test('appliesTo only the fa.tzf judge model', () {
      expect(MixedAsrCompanion.appliesTo(model('1', '/m/fa.tzf.gz')), isTrue);
      expect(MixedAsrCompanion.appliesTo(model('2', '/m/en-fa.tzf')), isFalse);
      expect(MixedAsrCompanion.appliesTo(null), isFalse);
    });
  });
}
