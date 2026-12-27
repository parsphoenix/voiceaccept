import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/inference/model_advisor.dart';
import 'package:voiceaccept/inference/streaming_coordinator.dart';

Float32List _speech(int samples, {double amp = 0.3}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = amp * ((i % 64) - 32) / 32.0;
  }
  return out;
}

void main() {
  group('IncrementalStreamCoordinator (A2/A3)', () {
    test('first hypothesis is provisional, agreement locks words and keeps tail provisional', () {
      final c = IncrementalStreamCoordinator(agreementCount: 2, keepProvisionalTokens: 1);
      c.appendSamples(_speech(4000)); // 0.25 s < 0.35 s min-new
      expect(c.shouldInfer, isFalse);
      c.appendSamples(_speech(5600)); // +0.35 s → enough new audio
      expect(c.shouldInfer, isTrue);
      final w = c.nextWindow()!;
      expect(w.samples.length, 9600);

      c.addHypothesis('سلام خوبی');
      expect(c.confirmed, isEmpty);
      expect(c.provisional, 'سلام خوبی');

      c.addHypothesis('سلام خوبی امروز'); // window overlaps: repeats previous words
      expect(c.confirmed, 'سلام خوبی');
      expect(c.provisional, 'امروز');

      // Confirmed text can only grow (never shrinks, never goes backwards).
      final before = c.confirmed;
      c.addHypothesis('خوبی امروز هوا خوبه');
      expect(c.confirmed.startsWith(before), isTrue);
      expect(c.segmentText, contains('امروز'));
    });

    test('overlap words are trimmed by word agreement across windows', () {
      expect(
        IncrementalStreamCoordinator.overlapWords(
          ['این', 'یک', 'تست', 'است'],
          ['تست', 'است', 'خوب'],
        ),
        2,
      );
      expect(IncrementalStreamCoordinator.overlapWords(['سلام'], ['خداحافظ']), 0);
    });

    test('stream stays aligned and confirms all but the trailing word', () {
      final c = IncrementalStreamCoordinator(agreementCount: 2, keepProvisionalTokens: 1);
      c.addHypothesis('یک دو سه');
      c.addHypothesis('دو سه چهار'); // overlap words: دو سه
      expect(c.confirmed, 'یک دو سه');
      expect(c.provisional, 'چهار');
      c.addHypothesis('سه چهار پنج'); // overlap: سه چهار
      expect(c.confirmed, 'یک دو سه چهار');
      expect(c.provisional, 'پنج');
    });

    test('tail window uses overlap, caps at maxWindowSamples and advances cursor', () {
      final c = IncrementalStreamCoordinator(
        minNewSamples: 1600,
        overlapSamples: 3200,
        maxWindowSamples: 16000,
      );
      expect(c.nextWindow(), isNull);
      c.appendSamples(_speech(16000));
      final w1 = c.nextWindow()!;
      expect(w1.startSample, 0);
      expect(w1.endSample, 16000);
      expect(w1.samples.length, 16000);

      c.appendSamples(_speech(4000));
      final w2 = c.nextWindow()!;
      expect(w2.startSample, 16000 - 3200); // 0.2 s overlap of a 0.45 s? uses overlapSamples
      expect(w2.endSample, 20000);
      expect(w2.samples.length, 7200);

      // Inference lagged: 3 s arrive at once → window capped at maxWindowSamples.
      c.appendSamples(_speech(48000));
      final w3 = c.nextWindow()!;
      expect(w3.samples.length, 16000);
      expect(w3.endSample, 68000);
      expect(w3.startSample, 52000);
    });

    test('endSegment returns final text, resets buffer and clears state', () {
      final c = IncrementalStreamCoordinator();
      c.appendSamples(_speech(16000));
      c.addHypothesis('سلام دنیا');
      final out = c.endSegment('سلام دنیا امروز');
      expect(out, 'سلام دنیا امروز');
      expect(c.segmentSamples, 0);
      expect(c.confirmed, isEmpty);
      expect(c.provisional, isEmpty);
      expect(c.segmentText, isEmpty);
    });

    test('local agreement requires agreementCount matching hypotheses', () {
      final c = IncrementalStreamCoordinator(agreementCount: 3, keepProvisionalTokens: 1);
      c.addHypothesis('الف ب پ');
      c.addHypothesis('الف ب پ ت');
      expect(c.confirmed, isEmpty); // only 2 hypotheses so far
      expect(c.provisional, 'الف ب پ ت');
      c.addHypothesis('الف ب پ ت ث');
      // Common prefix of all three is «الف ب پ» (3 words).
      expect(c.confirmed, 'الف ب پ');
      expect(c.provisional, 'ت ث');
      c.addHypothesis('الف ب پ ت ث ج');
      expect(c.confirmed, 'الف ب پ ت');
      expect(c.provisional, 'ث ج');
    });
  });

  group('SilenceTrimmer (A2 VAD trim)', () {
    test('trims leading and trailing silence and keeps speech range', () {
      final samples = Float32List(16000);
      // 0.5 s silence + 0.5 s tone + 0.5 s silence
      samples.setRange(8000, 16000, _speech(8000));
      final (s, e) = SilenceTrimmer.speechRange(samples, threshold: 0.02);
      expect(s, lessThanOrEqualTo(8000));
      expect(s, greaterThan(6500)); // 80 ms pad before the speech start
      expect(e, greaterThanOrEqualTo(16000 - 1600));
      expect(e, lessThanOrEqualTo(16000));
    });

    test('all-silence returns empty range', () {
      final silence = Float32List(16000);
      expect(SilenceTrimmer.speechRange(silence), (0, 0));
      expect(SilenceTrimmer.trim(silence).isEmpty, isTrue);
    });
  });

  group('ModelAdvisor (A2/A9)', () {
    test('recommends lighter models on low-RAM phones', () {
      final low = ModelAdvisor.recommend(totalRamMb: 3000, cores: 4);
      final mid = ModelAdvisor.recommend(totalRamMb: 5000, cores: 8);
      final high = ModelAdvisor.recommend(totalRamMb: 8000, cores: 8);
      expect(low.suggestedMaxSizeMb, lessThan(mid.suggestedMaxSizeMb));
      expect(mid.suggestedMaxSizeMb, lessThan(high.suggestedMaxSizeMb));
      expect(low.modelHintFa, contains('armantee'));
      expect(high.modelHintFa, contains('givia'));
    });

    test('RTF labels and too-large heuristic', () {
      expect(ModelAdvisor.rtfLabel(0.25), contains('4.0×'));
      expect(ModelAdvisor.speedBadge(0.5), contains('2.0×'));
      expect(ModelAdvisor.speedVerdictFa(1.5), contains('کند'));
      expect(ModelAdvisor.tooLargeForDevice(1500, 4000), isTrue);
      expect(ModelAdvisor.tooLargeForDevice(80, 4000), isFalse);
    });
  });
}
