import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/hf_hub/persian_support.dart';

void main() {
  group('PersianSupportDetector (A8 + v1.2.0)', () {
    test('Persian fine-tune repos get the «فارسی» badge', () {
      final c1 = PersianSupportDetector.forSummary(id: 'C1Tech/whisper_small_persian', tags: ['fa', 'whisper']);
      expect(c1.level, PersianSupport.fineTune);
      expect(c1.badgeFa, 'فارسی');
      expect(c1.supportsPersian, isTrue);

      final givia = PersianSupportDetector.forSummary(
          id: 'givia/whisper-large-v3-turbo-persian-gguf', tags: ['gguf', 'persian', 'farsi', 'fa']);
      expect(givia.supportsPersian, isTrue);
      expect(givia.badgeFa, 'فارسی');
    });

    test('multilingual whisper checkpoints support Persian', () {
      final small = PersianSupportDetector.forName('ggml-small-q5_1.bin', repoId: 'ggerganov/whisper.cpp');
      expect(small.level, PersianSupport.multilingual);
      expect(small.badgeFa, 'فارسی');
      expect(small.lineFa, contains('چندزبانه'));

      final base = PersianSupportDetector.forName('ggml-base-q5_1.bin');
      expect(base.supportsPersian, isTrue);
    });

    test('English-only checkpoints are marked «فقط انگلیسی»', () {
      final baseEn = PersianSupportDetector.forName('ggml-base.en-q5_1.bin', repoId: 'ggerganov/whisper.cpp');
      expect(baseEn.level, PersianSupport.englishOnly);
      expect(baseEn.badgeFa, 'فقط انگلیسی');
      expect(baseEn.supportsPersian, isFalse);

      final tagged = PersianSupportDetector.forSummary(
          id: 'openai/whisper-small.en', tags: ['whisper', 'en'], languages: ['en']);
      expect(tagged.level, PersianSupport.englishOnly);
      expect(tagged.supportsPersian, isFalse);
    });

    test('unknown models expose an explicit unknown state (no misleading badge)', () {
      final u = PersianSupportDetector.forSummary(id: 'someone/random-asr', tags: ['onnx'], languages: []);
      expect(u.level, PersianSupport.unknown);
      expect(u.badgeFa, isEmpty);
      expect(u.supportsPersian, isFalse);
    });

    test('armantee Persian GGML and Persian file names are detected', () {
      final a = PersianSupportDetector.forName('ggml-base-persian-q8_0.bin', repoId: 'armantee/whisper-base-persian-ggml');
      expect(a.supportsPersian, isTrue);
      expect(a.badgeFa, 'فارسی');

      final plain = PersianSupportDetector.forName('ggml-base-persian.bin');
      expect(plain.supportsPersian, isTrue);
      expect(plain.badgeFa, 'فارسی');
    });

    // ---- v1.2.0 TinyASR fix ------------------------------------------------
    test('TinyASR en-ru-uk GGUF is NOT tagged «فارسی» (wrong green tag bug)', () {
      final plain = PersianSupportDetector.forName('tinyasr-en-ru-uk-q8_0.gguf');
      expect(plain.supportsPersian, isFalse);
      expect(plain.badgeFa, isNot('فارسی'));
      expect(plain.level, PersianSupport.nonPersian);
      expect(plain.lineFa, contains('en'));

      // The bug: repoId "amx-community/TinyASR-GGUF" contains "gguf" before
      // "tiny", which used to trigger the Whisper multilingual heuristic.
      final withRepo =
          PersianSupportDetector.forName('tinyasr-en-ru-uk-q8_0.gguf', repoId: 'amx-community/TinyASR-GGUF');
      expect(withRepo.supportsPersian, isFalse);
      expect(withRepo.badgeFa, isNot('فارسی'));

      // A repo-level search hit for the multi-pack GGUF repo must not leak a
      // green badge onto the individual en-ru-uk file bundle either.
      final bundle = PersianSupportDetector.forName('tinyasr-en-ru-uk-q8_0.gguf', repoId: 'amx-community/TinyASR-GGUF');
      expect(bundle.level, PersianSupport.nonPersian);
    });

    test('TinyASR Persian packs and files are tagged «فارسی»', () {
      final enFaGguf = PersianSupportDetector.forName('tinyasr-en-fa-q4_0.gguf', repoId: 'amx-community/TinyASR-GGUF');
      expect(enFaGguf.supportsPersian, isTrue);
      expect(enFaGguf.badgeFa, 'فارسی');

      final enFaTzf = PersianSupportDetector.forName('en-fa.tzf.gz', repoId: 'TelegramMessenger/TinyASR');
      expect(enFaTzf.supportsPersian, isTrue);
      expect(enFaTzf.badgeFa, 'فارسی');

      final faTzf = PersianSupportDetector.forName('fa.tzf.gz', repoId: 'TelegramMessenger/TinyASR');
      expect(faTzf.supportsPersian, isTrue);
      expect(faTzf.badgeFa, 'فارسی');

      final faOnlyFile = PersianSupportDetector.forName('fa.tzf.gz');
      expect(faOnlyFile.supportsPersian, isTrue);
    });

    test('explicitLanguageTokens parses TinyASR pack names only', () {
      expect(PersianSupportDetector.explicitLanguageTokens('tinyasr-en-ru-uk-q8_0.gguf'), ['en', 'ru', 'uk']);
      expect(PersianSupportDetector.explicitLanguageTokens('tinyasr-en-fa-q4_0.gguf'), ['en', 'fa']);
      expect(PersianSupportDetector.explicitLanguageTokens('models/en-fa.tzf.gz'), ['en', 'fa']);
      expect(PersianSupportDetector.explicitLanguageTokens('fa.tzf.gz'), ['fa']);
      expect(PersianSupportDetector.explicitLanguageTokens('ggml-small-q5_1.bin'), isEmpty);
      expect(PersianSupportDetector.explicitLanguageTokens('ggml-base-persian.bin'), isEmpty);
    });
  });
}
