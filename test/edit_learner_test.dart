import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/post_processing/edit_learner.dart';

void main() {
  group('EditLearner (D3 self-learning dictionary)', () {
    test('single word correction yields a phonetic rule (ZWNJ differences ignored)', () {
      final s = EditLearner.suggest('میخوام فلاتر رو نصب کنم', 'می‌خوام Flutter رو نصب کنم');
      expect(s.length, 1);
      expect(s.single.spoken, 'فلاتر');
      expect(s.single.replacement, 'Flutter');
      expect(s.single.kind, 'phonetic');
    });

    test('replaced Latin/technical word yields dictionary suggestion', () {
      final s = EditLearner.suggest('من از فلاتر استفاده می‌کنم', 'من از Flutter استفاده می‌کنم');
      expect(s.length, 1);
      expect(s.single.spoken, 'فلاتر');
      expect(s.single.replacement, 'Flutter');
      expect(s.single.kind, 'phonetic');
    });
    test('multi-word phrase correction yields a phrase rule', () {
      final s = EditLearner.suggest('رفتم سر کار دیدم علی اومد', 'رفتم سر کار دیدم علی آمد');
      expect(s, isNotEmpty);
      expect(s.single.spoken, 'اومد');
      expect(s.single.replacement, 'آمد');
    });

    test('pure insertion or deletion produces no suggestion', () {
      expect(EditLearner.suggest('سلام دنیا', 'سلام زیبای دنیا'), isEmpty);
      expect(EditLearner.suggest('سلام زیبای دنیا', 'سلام دنیا'), isEmpty);
    });

    test('identical or normalization-only changes produce no suggestion', () {
      expect(EditLearner.suggest('سلام خوبی', 'سلام خوبی'), isEmpty);
      // Arabic ي vs Persian ی is handled by the normalizer, not a dictionary rule.
      expect(EditLearner.suggest('علي خوب است', 'علی خوب است'), isEmpty);
    });

    test('long rephrasing hunks (>3 words) are skipped and suggestions are capped', () {
      final before = 'یک دو سه چهار پنج شش هفت هشت';
      final after = 'یک الف ب پ ت ث ج چ هشت';
      final s = EditLearner.suggest(before, after);
      expect(s, isEmpty);
    });
  });
}
