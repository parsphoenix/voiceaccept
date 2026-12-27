import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/core/bidi.dart';
import 'package:voiceaccept/post_processing/persian_normalizer.dart';

void main() {
  group('PersianNormalizer.normalizeChars', () {
    test('converts Arabic yeh/kaf to Persian', () {
      expect(PersianNormalizer.normalizeChars('كتاب ي'), 'کتاب ی');
    });

    test('normalizes heh forms, removes tatweel and harakat', () {
      expect(PersianNormalizer.normalizeChars('مدرسهٔ'), 'مدرسهٔ');
      expect(PersianNormalizer.normalizeChars('سلام\u0640'), 'سلام');
      expect(PersianNormalizer.normalizeChars('مُحَمَّد'), 'محمد');
      expect(PersianNormalizer.normalizeChars('أحمد إسلام'), 'احمد اسلام');
    });

    test('does not touch Latin text', () {
      expect(PersianNormalizer.normalizeChars('API and Docker'), 'API and Docker');
    });
  });

  group('PersianNormalizer.fixZwnj', () {
    test('joins می/نمی prefixes', () {
      expect(PersianNormalizer.fixZwnj('او می رود'), 'او می\u200Cرود');
      expect(PersianNormalizer.fixZwnj('نمی شود'), 'نمی\u200Cشود');
      expect(PersianNormalizer.fixZwnj('می‌رود'), 'می‌رود');
    });

    test('joins plural ها suffixes', () {
      expect(PersianNormalizer.fixZwnj('کتاب ها'), 'کتاب\u200Cها');
      expect(PersianNormalizer.fixZwnj('کتاب های من'), 'کتاب\u200Cهای من');
      expect(PersianNormalizer.fixZwnj('خانه ها'), 'خانه\u200Cها');
      expect(PersianNormalizer.fixZwnj('دانش آموز های خوب'), 'دانش آموز\u200Cهای خوب');
      expect(PersianNormalizer.fixZwnj('کتاب هایمان'), 'کتاب\u200Cهایمان');
    });

    test('joins comparative تر/ترین', () {
      expect(PersianNormalizer.fixZwnj('بزرگ تر'), 'بزرگ\u200Cتر');
      expect(PersianNormalizer.fixZwnj('بهترین'), 'بهترین');
      expect(PersianNormalizer.fixZwnj('زیبا ترین'), 'زیبا\u200Cترین');
    });

    test('does not join unrelated words ending in similar letters', () {
      expect(PersianNormalizer.fixZwnj('تنها هستم'), 'تنها هستم');
      expect(PersianNormalizer.fixZwnj('میهمان آمد'), 'میهمان آمد');
      expect(PersianNormalizer.fixZwnj('می رفتیم'), 'می\u200Cرفتیم'); // deliberate: می + verb
    });

    test('leaves Latin-adjacent spaces intact (Latin is not a Persian letter)', () {
      expect(PersianNormalizer.fixZwnj('API ها'), 'API ها');
      expect(PersianNormalizer.fixZwnj('APIها'), 'APIها');
    });
  });

  group('PersianNormalizer.fixSpacing', () {
    test('inserts spaces between Persian and Latin tokens', () {
      expect(PersianNormalizer.fixSpacing('APIرو باز کن'), 'API رو باز کن');
      expect(PersianNormalizer.fixSpacing('اینDocker است'), 'این Docker است');
      expect(PersianNormalizer.fixSpacing('می\u200CرودAPI'), 'می\u200Cرود API');
    });

    test('removes space before punctuation and collapses spaces', () {
      expect(PersianNormalizer.fixSpacing('سلام  دنیا  .'), 'سلام دنیا.');
      expect(PersianNormalizer.fixSpacing('( سلام )'), '(سلام)');
    });

    test('collapses extra newlines and trims lines', () {
      expect(PersianNormalizer.fixSpacing('خط اول  \n\n\n\nخط دوم'), 'خط اول\n\nخط دوم');
    });
  });

  group('fullNormalize', () {
    test('runs chars → zwnj → spacing in order', () {
      final out = PersianNormalizer.fullNormalize('او كتاب ها را مي خواند');
      expect(out, 'او کتاب\u200Cها را می\u200Cخواند');
    });
  });

  group('BidiText', () {
    test('detects script runs in mixed text', () {
      final runs = BidiText.segment('لطفاً API رو روی Docker دیپلوی کن');
      expect(runs.any((r) => r.kind == ScriptKind.ltr && r.text.contains('API')), isTrue);
      expect(runs.where((r) => r.kind == ScriptKind.ltr).map((r) => r.text.trim()).toList(),
          containsAll(['API', 'Docker']));
      expect(runs.any((r) => r.kind == ScriptKind.rtl), isTrue);
    });

    test('dominant script', () {
      expect(BidiText.dominantScript('سلام دنیا'), ScriptKind.rtl);
      expect(BidiText.dominantScript('hello world'), ScriptKind.ltr);
      expect(BidiText.dominantScript('سلام API دنیا'), ScriptKind.rtl);
      expect(BidiText.containsPersian('API'), isFalse);
      expect(BidiText.containsLatin('سلام'), isFalse);
    });

    test('isolates embedded Latin runs for RTL display', () {
      final isolated = BidiText.isolateLatinRuns('این API خوب است');
      expect(isolated.contains('${BidiText.lri}API${BidiText.pdi}'), isTrue);
      expect(BidiText.stripIsolates(isolated), 'این API خوب است');
    });

    test('isolateLtr wraps a single token', () {
      expect(BidiText.isolateLtr('Q5_1'), '\u2066Q5_1\u2069');
    });
  });
}
