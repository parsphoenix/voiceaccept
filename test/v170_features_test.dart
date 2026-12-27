import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:voiceaccept/cloud/bilingual_polish.dart';
import 'package:voiceaccept/cloud/smart_text_service.dart';
import 'package:voiceaccept/core/theme.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/tinylid_code_switch.dart';
import 'package:voiceaccept/post_processing/english_term_restorer.dart';
import 'package:voiceaccept/post_processing/language_mode.dart';
import 'package:voiceaccept/post_processing/post_processing_pipeline.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/system_integration/ime_bridge_router.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/focus_dictation_screen.dart';
import 'package:voiceaccept/ui/karaoke_segments.dart';
import 'package:voiceaccept/ui/providers.dart';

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

class _FakeDictationStateController extends DictationController {
  final DictationState initial;
  _FakeDictationStateController(this.initial);

  @override
  DictationState build() => initial;
}

void main() {
  // ---------------------------------------------------------------------------
  // 5) EnglishTermRestorer — offline English term restoration
  // ---------------------------------------------------------------------------
  group('v1.7.0 EnglishTermRestorer', () {
    test('restores unambiguous tech/brand terms inside Persian sentences', () {
      expect(
        EnglishTermRestorer.apply('امروز با فلاتر و کوتلین یه اپ ساختم.'),
        'امروز با Flutter و Kotlin یه اپ ساختم.',
      );
      expect(
        EnglishTermRestorer.apply('کد رو روی گیت‌هاب با داکر دیپلوی کردم، بعد وای‌فای قطع شد.'),
        'کد رو روی GitHub با Docker دیپلوی کردم، بعد Wi-Fi قطع شد.',
      );
      expect(
        EnglishTermRestorer.apply('فایل پی‌دی‌اف رو با فیگما و جیسون و اس‌کیوال چک کن'),
        'فایل PDF رو با Figma و JSON و SQL چک کن',
      );
    });

    test('handles ZWNJ / space / hyphen / no-separator variants identically', () {
      for (final variant in ['گیت‌هاب', 'گیت هاب', 'گیتهاب', 'گیت-هاب']) {
        expect(EnglishTermRestorer.apply('برو $variant رو ببین'), 'برو GitHub رو ببین', reason: variant);
      }
      for (final variant in ['وای‌فای', 'وای فای', 'وایفای']) {
        expect(EnglishTermRestorer.apply('$variant قطع شد'), 'Wi-Fi قطع شد', reason: variant);
      }
      for (final variant in ['ای‌پی‌آی', 'ای پی آی', 'ای‌پی‌آی']) {
        expect(EnglishTermRestorer.apply('$variant رو صدا بزن'), 'API رو صدا بزن', reason: variant);
      }
    });

    test('longer acronyms win over their prefixes (HTTPS before HTTP, OpenAI before API)', () {
      expect(EnglishTermRestorer.apply('اچ تی تی پی اس لازمه'), 'HTTPS لازمه');
      expect(EnglishTermRestorer.apply('اچ تی تی پی جواب می‌ده'), 'HTTP جواب می‌ده');
      expect(EnglishTermRestorer.apply('اوپن ای آی معرفی کرد'), 'OpenAI معرفی کرد');
      expect(EnglishTermRestorer.apply('ای پی آی جدید'), 'API جدید');
      expect(EnglishTermRestorer.apply('نود جی اس و جاوا اسکریپت'), 'Node.js و JavaScript');
      expect(EnglishTermRestorer.apply('مای اس کیو ال و اس کیو ال'), 'MySQL و SQL');
    });

    test('tolerates Arabic ي/ك forms', () {
      expect(EnglishTermRestorer.apply('كوتلين و پايتون'), 'Kotlin و Python');
    });

    test('never mangles natural Persian prose or suffixed words', () {
      const normal = 'این پروژه روی سرور لپ‌تاپ اندروید با گوگل و تلگرام و واتساپ و اپلیکیشن بلوتوث کار می‌کند.';
      expect(EnglishTermRestorer.apply(normal), normal);
      // Persian suffix glued to the word (no boundary) must stay untouched.
      expect(EnglishTermRestorer.apply('فلاترها و فلاترکاری'), 'فلاترها و فلاترکاری');
      expect(EnglishTermRestorer.apply('کوتلینی نوشتم'), 'کوتلینی نوشتم');
      // Already-Latin text is left alone.
      expect(EnglishTermRestorer.apply('Flutter و GitHub عالیه'), 'Flutter و GitHub عالیه');
    });

    test('is idempotent and keeps punctuation/spacing', () {
      final once = EnglishTermRestorer.apply('با فلاتر، گیت هاب و وای فای! خوب بود؟');
      expect(once, 'با Flutter، GitHub و Wi-Fi! خوب بود؟');
      expect(EnglishTermRestorer.apply(once), once);
      expect(EnglishTermRestorer.apply(''), '');
    });

    test('pipeline gate: ON only in auto / codeSwitch and only when toggled on', () {
      const raw = 'پروژهٔ فلاتر با ای پی آی و وای فای';
      // codeSwitch + toggle ON (default) → restored.
      final cs = PostProcessingPipeline(const PostProcessingConfig(languageMode: LanguageMode.codeSwitch));
      expect(cs.process(raw), contains('Flutter'));
      expect(cs.process(raw), contains('API'));
      expect(cs.process(raw), contains('Wi-Fi'));
      // auto + ON → restored.
      final auto = PostProcessingPipeline(const PostProcessingConfig(languageMode: LanguageMode.auto));
      expect(auto.process(raw), contains('Flutter'));
      // persian-only → untouched even when toggle is ON.
      final fa = PostProcessingPipeline(const PostProcessingConfig(languageMode: LanguageMode.persian));
      expect(fa.process(raw), raw);
      // english-only → untouched.
      final en = PostProcessingPipeline(const PostProcessingConfig(languageMode: LanguageMode.english));
      expect(en.process(raw), raw);
      // toggle OFF → untouched in codeSwitch.
      final off = PostProcessingPipeline(
          const PostProcessingConfig(languageMode: LanguageMode.codeSwitch, restoreEnglishTerms: false));
      expect(off.process(raw), raw);
    });

    test('AppSettings defaults: restoreEnglishTerms ON, bilingualCloudPolish OFF, round-trips JSON', () {
      const s = AppSettings();
      expect(s.restoreEnglishTerms, isTrue);
      expect(s.bilingualCloudPolish, isFalse);
      final restored = AppSettings.fromJson(s.copyWith(restoreEnglishTerms: false, bilingualCloudPolish: true).toJson());
      expect(restored.restoreEnglishTerms, isFalse);
      expect(restored.bilingualCloudPolish, isTrue);
      // Section reset restores both toggles to defaults.
      final reset = restored.resetSection(SettingsSection.postProcessing);
      expect(reset.restoreEnglishTerms, isTrue);
      expect(reset.bilingualCloudPolish, isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 5) Bilingual cloud second pass — gate / prompt / guard
  // ---------------------------------------------------------------------------
  group('v1.7.0 BilingualPolish + SmartTextService gate', () {
    test('shouldRun requires toggle, cloud chat, and a mixed-language mode', () {
      expect(BilingualPolish.shouldRun(enabled: true, hasCloudChat: true, mode: LanguageMode.auto), isTrue);
      expect(BilingualPolish.shouldRun(enabled: true, hasCloudChat: true, mode: LanguageMode.codeSwitch), isTrue);
      expect(BilingualPolish.shouldRun(enabled: false, hasCloudChat: true, mode: LanguageMode.codeSwitch), isFalse);
      expect(BilingualPolish.shouldRun(enabled: true, hasCloudChat: false, mode: LanguageMode.codeSwitch), isFalse);
      expect(BilingualPolish.shouldRun(enabled: true, hasCloudChat: true, mode: LanguageMode.persian), isFalse);
      expect(BilingualPolish.shouldRun(enabled: true, hasCloudChat: true, mode: LanguageMode.english), isFalse);
    });

    test('system prompt forbids translation/paraphrase and only restores Latin spelling', () {
      final p = BilingualPolish.systemPrompt;
      expect(p, contains('Do NOT translate'));
      expect(p, contains('ONLY replace'));
      expect(p, contains('Persian'));
      expect(p, contains('Flutter'));
      expect(BilingualPolish.buildUserMessage(' سلام دنیا '), 'Transcript:\nسلام دنیا');
    });

    test('result guard accepts verbatim-Persian restoration and rejects translations', () {
      const orig = 'امروز با فلاتر و کوتلین یه اپ برای اندروید ساختم و روی گیت‌هاب گذاشتم.';
      // Good: only the English words became Latin, Persian kept verbatim.
      const good = 'امروز با Flutter و Kotlin یه اپ برای اندروید ساختم و روی GitHub گذاشتم.';
      expect(BilingualPolish.acceptResult(orig, good), good);

      // Bad: translated to English → Persian retention is 0 → rejected.
      expect(
        BilingualPolish.acceptResult(orig, 'Today I built an app with Flutter and Kotlin for Android and put it on GitHub.'),
        orig,
      );
      // Bad: paraphrased Persian + added commentary → rejected.
      expect(
        BilingualPolish.acceptResult(orig, 'من دیروز یک برنامه با Flutter و Kotlin برای گوشی ساختم و آن را روی GitHub قرار دادم.'),
        orig,
      );
      // Bad: model adds a long Persian explanation → rejected.
      expect(
        BilingualPolish.acceptResult(orig, '$good (ترجمهٔ واژهٔ فلاتر به صورت لاتین نوشته شد و بقیه بدون تغییر ماند)'),
        orig,
      );
      // Bad: empty output → original kept.
      expect(BilingualPolish.acceptResult(orig, '   '), orig);
      // Identical output → original (unchanged).
      expect(BilingualPolish.acceptResult(orig, orig), orig);
      // Empty original → empty.
      expect(BilingualPolish.acceptResult('', 'anything'), '');
    });

    test('SmartTextService.polishBilingual without a cloud chat config returns the original + honest notice', () async {
      final service = SmartTextService();
      const text = 'امروز با فلاتر کار کردم';
      final res = await service.polishBilingual(text, null);
      expect(res.text, text);
      expect(res.usedCloud, isFalse);
      expect(res.notice, BilingualPolish.noCloudNotice);
    });
  });

  // ---------------------------------------------------------------------------
  // 2) ImeBridge routing policy (Dart mirror)
  // ---------------------------------------------------------------------------
  group('v1.7.0 ImeInsertRouter', () {
    test('IME active → direct commit, «درج شد», no clipboard, no hint', () {
      final d = ImeInsertRouter.forFinalText(imeActive: true, text: 'سلام دنیا');
      expect(d.route, ImeInsertRoute.directCommit);
      expect(d.badge, 'درج شد');
      expect(d.hint, isNull);
      expect(d.showCard, isTrue);
      expect(d.commitViaIme, isTrue);
      expect(d.copyToClipboard, isFalse);
      expect(d.offerImePicker, isFalse);
    });

    test('IME active but commit failed → clipboard fallback with hint + picker', () {
      final d = ImeInsertRouter.forFinalText(imeActive: true, text: 'سلام', commitSucceeded: false);
      expect(d.route, ImeInsertRoute.clipboard);
      expect(d.copyToClipboard, isTrue);
      expect(d.badge, 'کپی شد');
      expect(d.hint, ImeInsertRouter.clipboardHint);
      expect(d.offerImePicker, isTrue);
    });

    test('another keyboard active → clipboard fallback + hint + IME picker', () {
      final d = ImeInsertRouter.forFinalText(imeActive: false, text: 'سلام دنیا');
      expect(d.route, ImeInsertRoute.clipboard);
      expect(d.copyToClipboard, isTrue);
      expect(d.commitViaIme, isFalse);
      expect(d.badge, 'کپی شد');
      expect(d.hint, 'برای درج خودکار، کیبورد VoiceAccept را انتخاب کنید');
      expect(d.showCard, isTrue);
      expect(d.offerImePicker, isTrue);
    });

    test('empty text shows no card and copies nothing', () {
      final d = ImeInsertRouter.forFinalText(imeActive: true, text: '   ');
      expect(d.showCard, isFalse);
      expect(d.copyToClipboard, isFalse);
      expect(d.commitViaIme, isFalse);
      final p = ImeInsertRouter.forPartial(imeActive: false, text: '');
      expect(p.showCard, isFalse);
    });

    test('partial text streams as composing only when the VoiceAccept IME is active', () {
      final active = ImeInsertRouter.forPartial(imeActive: true, text: 'سلام');
      expect(active.streamComposing, isTrue);
      expect(active.route, ImeInsertRoute.directCommit);
      final other = ImeInsertRouter.forPartial(imeActive: false, text: 'سلام');
      expect(other.streamComposing, isFalse);
      expect(other.route, ImeInsertRoute.clipboard);
      expect(other.showCard, isTrue);
    });

    test('formatTimer produces compact m:ss (e.g. 0:04)', () {
      expect(ImeInsertRouter.formatTimer(0), '0:00');
      expect(ImeInsertRouter.formatTimer(4200), '0:04');
      expect(ImeInsertRouter.formatTimer(65000), '1:05');
      expect(ImeInsertRouter.formatTimer(-20), '0:00');
    });
  });

  // ---------------------------------------------------------------------------
  // 3) Karaoke active-segment lookup
  // ---------------------------------------------------------------------------
  group('v1.7.0 KaraokeIndex', () {
    const segs = [
      KaraokeSegment(startMs: 0, endMs: 1000, text: 'اول'),
      KaraokeSegment(startMs: 1000, endMs: 2500, text: 'دوم'),
      KaraokeSegment(startMs: 4000, endMs: 6000, text: 'سوم'),
    ];
    const idx = KaraokeIndex(segs);

    test('activeIndexAt covers boundaries, gaps and edges', () {
      expect(idx.activeIndexAt(-1), -1);
      expect(idx.activeIndexAt(0), 0); // exact start of first
      expect(idx.activeIndexAt(999), 0);
      expect(idx.activeIndexAt(1000), 1); // contiguous boundary belongs to next
      expect(idx.activeIndexAt(2499), 1);
      expect(idx.activeIndexAt(2500), -1); // gap after segment 1
      expect(idx.activeIndexAt(3999), -1);
      expect(idx.activeIndexAt(4000), 2);
      expect(idx.activeIndexAt(6000), 2); // end of the last segment is inclusive
      expect(idx.activeIndexAt(6001), -1);
    });

    test('highlightIndexAt stays on the previous segment during pauses', () {
      expect(idx.highlightIndexAt(-1), -1);
      expect(idx.highlightIndexAt(0), 0);
      expect(idx.highlightIndexAt(999), 0);
      expect(idx.highlightIndexAt(1000), 1);
      expect(idx.highlightIndexAt(2500), 1); // gap → keep last started
      expect(idx.highlightIndexAt(3999), 1);
      expect(idx.highlightIndexAt(4000), 2);
      expect(idx.highlightIndexAt(9000), 2);
    });

    test('empty index returns -1 for every position', () {
      const empty = KaraokeIndex([]);
      expect(empty.isEmpty, isTrue);
      expect(empty.activeIndexAt(0), -1);
      expect(empty.activeIndexAt(5000), -1);
      expect(empty.highlightIndexAt(5000), -1);
    });

    test('fromRecord uses real timed segments when present', () {
      final rec = TranscriptionRecord(
        text: 'اول دوم سوم',
        createdAtMs: 1,
        durationMs: 7000,
        timedSegments: const [
          StoredTimedSegment(startMs: 0, endMs: 1200, text: 'اول'),
          StoredTimedSegment(startMs: 1200, endMs: 3000, text: 'دوم'),
          // zero-length timestamp is repaired, not dropped
          StoredTimedSegment(startMs: 5000, endMs: 5000, text: 'سوم'),
        ],
      );
      final k = KaraokeIndex.fromRecord(rec);
      expect(k.approximate, isFalse);
      expect(k.length, 3);
      expect(k.segments[2].endMs, greaterThan(k.segments[2].startMs));
      expect(k.activeIndexAt(1200), 1);
      expect(k.activeIndexAt(5000), 2);
      expect(k.activeIndexAt(3000), -1);
    });

    test('fromRecord falls back to honest proportional segments when timings are missing', () {
      final rec = TranscriptionRecord(
        text: 'جملهٔ اول کوتاه است. جملهٔ دوم کمی بلندتر است و ادامه دارد! سومی؟',
        createdAtMs: 1,
        durationMs: 9000,
      );
      final k = KaraokeIndex.fromRecord(rec);
      expect(k.approximate, isTrue);
      expect(k.length, 3);
      expect(k.segments.first.startMs, 0);
      expect(k.segments.last.endMs, 9000);
      // Strictly increasing, non-overlapping, proportional to length.
      for (var i = 0; i < k.length; i++) {
        expect(k.segments[i].endMs, greaterThan(k.segments[i].startMs));
        if (i > 0) expect(k.segments[i].startMs, k.segments[i - 1].endMs);
        expect(k.segments[i].approximate, isTrue);
      }
      expect(k.segments[1].durationMs, greaterThan(k.segments[0].durationMs));
      expect(k.activeIndexAt(0), 0);
      expect(k.activeIndexAt(8999), 2);
    });

    test('proportional yields nothing without duration or text; splitSentences keeps endings', () {
      expect(KaraokeIndex.proportional('سلام', 0), isEmpty);
      expect(KaraokeIndex.proportional('', 5000), isEmpty);
      expect(KaraokeIndex.proportional('   ', 5000), isEmpty);
      expect(KaraokeIndex.splitSentences('سلام. خوبی؟\nبله!'), ['سلام.', 'خوبی؟', 'بله!']);
    });
  });

  // ---------------------------------------------------------------------------
  // 5) TinyASR / tinylid — 0.40–0.80 s isolated English chunks & adjacent Latin
  // ---------------------------------------------------------------------------
  group('v1.7.0 code-switch chunk refinement', () {
    test('a 0.42 s isolated English word after a 0.5 s pause stays its own chunk', () {
      final audio = _concat([
        Float32List(8000), // 0.5 s silence
        _tone(24000, 0.15, freq: 200), // 1.5 s Persian speech
        Float32List(8000), // 0.5 s pause
        _tone(6720, 0.16, freq: 320), // 0.42 s English word
        Float32List(8000), // 0.5 s pause
        _tone(24000, 0.15, freq: 200), // 1.5 s Persian speech
        Float32List(8000),
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 3);
      final mid = chunks[1];
      // 0.42 s of speech + 50 ms padding on each side.
      expect(mid.durationMs, inInclusiveRange(480, 650));
      // It is its own chunk (not merged into the neighbouring Persian spans).
      expect(mid.startSample, greaterThanOrEqualTo(8000 + 24000));
      expect(mid.endSample, lessThanOrEqualTo(8000 + 24000 + 8000 + 6720 + 800));
    });

    test('run(): 0.42 s English chunk is switched to Latin and spliced between Persian spans', () async {
      final audio = _concat([
        Float32List(8000),
        _tone(24000, 0.15, freq: 200),
        Float32List(8000),
        _tone(6720, 0.16, freq: 320),
        Float32List(8000),
        _tone(24000, 0.15, freq: 200),
        Float32List(8000),
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 3);
      final calls = <String>[];
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async => chunk.length == chunks[1].length
            ? {'fa': 0.08, 'en': 0.72}
            : {'fa': 0.94, 'en': 0.03},
        decode: (chunk, language) async {
          calls.add(language);
          return InferenceResult(
            text: language == 'en' ? 'post' : 'سلام دنیا',
            segments: [TranscriptionSegment(t0Ms: 0, t1Ms: 400, text: language == 'en' ? 'post' : 'سلام دنیا')],
          );
        },
      );
      expect(result.usedSecondary, isTrue);
      // fa (merged first) → en → fa (merged last) = 3 decodes, no drops.
      expect(calls, ['fa', 'en', 'fa']);
      expect(result.text, 'سلام دنیا post سلام دنیا');
      expect('post'.allMatches(result.text).length, 1);
      expect(result.segments.length, 3);
      expect(result.segments[1].text, 'post');
    });

    test('adjacent Latin spans (two English chunks) are decoded once and never duplicated', () async {
      final audio = _concat([
        Float32List(8000), // 0.5 s silence
        _tone(8000, 0.16, freq: 320), // 0.5 s English chunk 1
        Float32List(6400), // 0.4 s pause (≥ 350 ms → split)
        _tone(8000, 0.16, freq: 340), // 0.5 s English chunk 2
        Float32List(8000),
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 2);
      final calls = <String>[];
      final result = await CodeSwitchPass.run(
        samples: audio,
        lidPredict: (chunk) async => {'fa': 0.02, 'en': 0.9},
        decode: (chunk, language) async {
          calls.add(language);
          return InferenceResult(text: 'hello world', segments: []);
        },
      );
      expect(calls, ['en']); // adjacent same-language chunks merge into one decode
      expect(result.usedSecondary, isTrue);
      expect(result.text, 'hello world');
      expect('hello world'.allMatches(result.text).length, 1);
    });

    test('a 0.20 s blip is still absorbed into its neighbour (no useless chunk)', () {
      final audio = _concat([
        Float32List(8000),
        _tone(3200, 0.2), // 200 ms blip (0.3 s with padding < 0.40 s floor)
        Float32List(8000),
        _tone(24000, 0.2), // 1.5 s speech
        Float32List(8000),
      ]);
      final chunks = CodeSwitchPass.buildChunks(audio);
      expect(chunks.length, 1);
      expect(chunks.single.durationMs, greaterThanOrEqualTo(1500));
    });
  });

  // ---------------------------------------------------------------------------
  // 4) Focus View — renders cleanly at 360dp in Light & Dark (no overflow)
  // ---------------------------------------------------------------------------
  group('v1.7.0 Focus View (حالت تمرکز)', () {
    Future<void> pumpFocus(
      WidgetTester tester, {
      required Brightness brightness,
      required DictationState state,
    }) async {
      tester.view.physicalSize = const Size(1080, 2220);
      tester.view.devicePixelRatio = 3.0; // 360 x 740 logical dp
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(const AppSettings(themeMode: 'system')),
            dictationProvider.overrideWith(() => _FakeDictationStateController(state)),
          ],
          child: MaterialApp(
            theme: brightness == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
            home: const FocusDictationScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('idle light theme at 360dp: minimal controls, no overflow', (tester) async {
      await pumpFocus(tester, brightness: Brightness.light, state: const DictationState());
      expect(find.text('حالت تمرکز'), findsOneWidget);
      expect(find.text('آماده'), findsOneWidget);
      expect(find.textContaining('دکمهٔ میکروفن پایین'), findsOneWidget);
      // Declined extras must NOT be present.
      expect(find.text('کپی و خروج'), findsNothing);
      expect(find.textContaining('واژه'), findsNothing); // no word-count bar
      expect(find.byTooltip('واگرد'), findsNothing);
      expect(find.byTooltip('ازنو'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('listening dark theme with live text at 360dp: streams text + capsule controls, no overflow',
        (tester) async {
      await pumpFocus(
        tester,
        brightness: Brightness.dark,
        state: const DictationState(
          status: DictationStatus.listening,
          confirmedText: 'امروز با Flutter یک اپلیکیشن دیکتهٔ فارسی ساختم',
          provisionalText: 'و دارم روی حالت تمرکز کار می‌کنم',
          elapsedMs: 4200,
          level: 0.4,
          recentLevels: [0.1, 0.3, 0.5, 0.2, 0.4],
        ),
      );
      expect(find.text('در حال شنیدن'), findsOneWidget);
      expect(find.textContaining('امروز با Flutter'), findsOneWidget);
      expect(find.text('00:04'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('paused state shows resume button and «مکث» status', (tester) async {
      await pumpFocus(
        tester,
        brightness: Brightness.light,
        state: const DictationState(
          status: DictationStatus.listening,
          paused: true,
          confirmedText: 'سلام',
          elapsedMs: 65000,
        ),
      );
      expect(find.text('مکث'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.text('01:05'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Studio screen exposes the «حالت تمرکز» button', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.25;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [initialSettingsProvider.overrideWithValue(const AppSettings())],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('حالت تمرکز'), findsOneWidget);
      // Tapping it opens the Focus View screen.
      await tester.tap(find.byTooltip('حالت تمرکز'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      // v1.8.0: the Studio (now behind the route) also has a «حالت تمرکز»
      // button label, so assert on the Focus screen's own title + box instead.
      expect(find.byKey(const ValueKey('focus-transcription-box')), findsOneWidget);
      expect(find.text('حالت تمرکز'), findsWidgets);
      expect(find.text('آماده'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
