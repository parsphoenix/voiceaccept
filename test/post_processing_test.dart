import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/post_processing/custom_dictionary.dart';
import 'package:voiceaccept/post_processing/exporters.dart';
import 'package:voiceaccept/post_processing/filler_removal.dart';
import 'package:voiceaccept/post_processing/glossary_packs.dart';
import 'package:voiceaccept/post_processing/initial_prompt_builder.dart';
import 'package:voiceaccept/post_processing/language_mode.dart';
import 'package:voiceaccept/post_processing/post_processing_pipeline.dart';
import 'package:voiceaccept/post_processing/snippets.dart';
import 'package:voiceaccept/post_processing/voice_commands.dart';
import 'package:voiceaccept/storage/models.dart';

void main() {
  group('CustomDictionary', () {
    test('applies phonetic rule with word boundaries', () {
      const rules = [
        DictionaryRule(spoken: 'گیت هاب', replacement: 'GitHub'),
        DictionaryRule(spoken: 'فلاتر', replacement: 'Flutter'),
        DictionaryRule(spoken: 'ای پی آی', replacement: 'API'),
      ];
      expect(
        CustomDictionary.apply('برو توی گیت هاب و فلاتر رو باز کن', rules),
        'برو توی GitHub و Flutter رو باز کن',
      );
      expect(CustomDictionary.apply('ای پی آی جدید', rules), 'API جدید');
    });

    test('does not replace inside larger words', () {
      const rules = [DictionaryRule(spoken: 'فلاتر', replacement: 'Flutter')];
      expect(CustomDictionary.apply('فلاتریک', rules), 'فلاتریک');
      expect(CustomDictionary.apply('فلاتر', rules), 'Flutter');
    });

    test('respects disabled rules and longest phrase first', () {
      const rules = [
        DictionaryRule(spoken: 'گیت', replacement: 'Git', enabled: false),
        DictionaryRule(spoken: 'گیت هاب', replacement: 'GitHub', enabled: true),
      ];
      expect(CustomDictionary.apply('گیت هاب', rules), 'GitHub');
      expect(CustomDictionary.apply('گیت', rules), 'گیت');
    });

    test('flexible whitespace in spoken phrase', () {
      const rules = [DictionaryRule(spoken: 'گیت هاب', replacement: 'GitHub')];
      expect(CustomDictionary.apply('گیت   هاب', rules), 'GitHub');
    });

    test('glossary pack phonetics include common dev terms', () {
      final map = activePackPhonetics(['software_devops']);
      expect(map['گیت هاب'], 'GitHub');
      expect(map['داکر'], 'Docker');
      expect(map['ای پی آی'], 'API');
      expect(activePackTerms(['software_devops']), contains('Flutter'));
      expect(activePackTerms(['software_devops']), contains('Docker'));
    });
  });

  group('VoiceCommandProcessor', () {
    test('Persian punctuation commands', () {
      expect(
        VoiceCommandProcessor.apply('سلام نقطه حال شما چطوره علامت سوال'),
        'سلام. حال شما چطوره؟',
      );
      expect(VoiceCommandProcessor.apply('اول ویرگول دوم علامت تعجب'), 'اول، دوم!');
    });

    test('English punctuation commands', () {
      expect(
        VoiceCommandProcessor.apply('hello comma how are you question mark'),
        'hello, how are you?',
      );
    });

    test('new line / paragraph commands', () {
      expect(VoiceCommandProcessor.apply('خط اول خط جدید خط دوم'), 'خط اول\nخط دوم');
      expect(VoiceCommandProcessor.apply('title new line body'), 'title\nbody');
    });

    test('delete that removes trailing word', () {
      expect(VoiceCommandProcessor.apply('این جمله غلط است delete that'), 'این جمله غلط');
      expect(VoiceCommandProcessor.apply('اینو اشتباه گفتم پاک کن'), 'اینو اشتباه');
    });

    test('does not replace command words inside other words', () {
      expect(VoiceCommandProcessor.apply('نقطه‌نظر من مهم است'), 'نقطه‌نظر من مهم است');
    });
  });

  group('FillerRemoval', () {
    test('removes Persian and English fillers', () {
      expect(FillerRemoval.apply('اممم سلام آآآ خوبی um how are you uh'), 'سلام خوبی how are you');
      expect(FillerRemoval.apply('hmm okay erm sure'), 'okay sure');
    });

    test('drops punctuation attached to a filler', () {
      expect(FillerRemoval.apply('اممم، سلام'), 'سلام');
    });

    test('preserves normal words and newlines', () {
      expect(FillerRemoval.apply('سلام\nاممم دنیا'), 'سلام\nدنیا');
      expect(FillerRemoval.apply('امام زمان'), 'امام زمان');
    });
  });

  group('SnippetExpander', () {
    test('expands trigger phrases', () {
      const snippets = [
        SnippetRule(trigger: 'ایمیل من', expansion: 'parsgrand@example.com'),
        SnippetRule(trigger: 'my email', expansion: 'a@b.com'),
      ];
      expect(
        SnippetExpander.expand('ایمیل من رو بفرست', snippets),
        'parsgrand@example.com رو بفرست',
      );
      expect(SnippetExpander.expand('send my email now', snippets), 'send a@b.com now');
    });

    test('ignores disabled snippets', () {
      const snippets = [SnippetRule(trigger: 'ایمیل من', expansion: 'x@y.z', enabled: false)];
      expect(SnippetExpander.expand('ایمیل من', snippets), 'ایمیل من');
    });
  });

  group('InitialPromptBuilder', () {
    test('code-switch prompt contains Latin examples and terms', () {
      final prompt = InitialPromptBuilder.build(
        mode: LanguageMode.codeSwitch,
        glossaryTerms: ['API', 'Docker', 'Flutter'],
        customTerms: ['VoiceAccept'],
      );
      expect(prompt, contains('API'));
      expect(prompt, contains('Docker'));
      expect(prompt, contains('VoiceAccept'));
      expect(prompt, contains('واژه‌ها'));
    });

    test('Persian-only and English modes', () {
      final fa = InitialPromptBuilder.build(mode: LanguageMode.persian);
      expect(fa, contains('فارسی'));
      expect(fa, isNot(contains('Docker')));
      final en = InitialPromptBuilder.build(mode: LanguageMode.english, glossaryTerms: ['API']);
      expect(en, startsWith('Transcribe'));
      expect(en, contains('Terminology'));
    });

    test('truncates to maxChars at a word boundary', () {
      final manyTerms = List.generate(300, (i) => 'Term$i');
      final prompt = InitialPromptBuilder.build(
        mode: LanguageMode.codeSwitch,
        glossaryTerms: manyTerms,
        maxChars: 200,
      );
      expect(prompt.length, lessThanOrEqualTo(200));
      expect(prompt.endsWith(' '), isFalse);
    });

    test('deduplicates terms case-insensitively', () {
      final prompt = InitialPromptBuilder.build(
        mode: LanguageMode.codeSwitch,
        glossaryTerms: ['VoiceAccept', 'voiceaccept', 'VoiceAccept'],
      );
      expect('VoiceAccept'.allMatches(prompt).length, 1);
    });
  });

  group('PostProcessingPipeline', () {
    PostProcessingConfig config() => const PostProcessingConfig(
          languageMode: LanguageMode.codeSwitch,
          enabledPacks: ['software_devops'],
          dictionaryRules: [DictionaryRule(spoken: 'گیت لب', replacement: 'GitLab')],
          snippets: [SnippetRule(trigger: 'ایمیل من', expansion: 'a@b.com')],
        );

    test('combines fillers, snippets, commands, dictionary, zwnj and spacing', () {
      final pipeline = PostProcessingPipeline(config());
      final out = pipeline.process(
        'اممم لطفاً گیت هاب رو باز کن و فلاتر رو آپدیت کن ایمیل من نقطه',
      );
      expect(out, contains('GitHub'));
      expect(out, contains('Flutter'));
      expect(out, contains('a@b.com.'));
      expect(out, isNot(contains('اممم')));
    });

    test('fixes ZWNJ in full text', () {
      final pipeline = PostProcessingPipeline(config());
      expect(
        pipeline.process('او می رود و کتاب ها را می خواند'),
        'او می\u200Cرود و کتاب\u200Cها را می\u200Cخواند',
      );
    });

    test('pack phonetic rules apply and custom overrides do not break', () {
      final pipeline = PostProcessingPipeline(config());
      expect(pipeline.process('گیت لب رو باز کن'), 'GitLab رو باز کن');
      expect(pipeline.process('داکر رو اجرا کن'), 'Docker رو اجرا کن');
    });

    test('initial prompt from config includes enabled terms only', () {
      final c = config();
      final prompt = c.buildInitialPrompt();
      expect(prompt, contains('واژه‌ها:'));
      expect(prompt, contains('Docker'));
      expect(prompt, contains('GitLab'));
      const disabled = PostProcessingConfig(enabledPacks: [], dictionaryRules: []);
      expect(disabled.buildInitialPrompt(), isNot(contains('واژه‌ها:')));
      const off = PostProcessingConfig(initialPromptEnabled: false);
      expect(off.buildInitialPrompt(), isEmpty);
    });

    test('fromSettings maps storage models correctly', () {
      const settings = AppSettings(
        languageMode: 'english',
        enabledPacks: ['ai_data_science'],
        zwnjFixer: false,
      );
      const dict = [
        DictionaryEntry(id: 1, spoken: 'ال ال ام', replacement: 'LLM', enabled: true),
        DictionaryEntry(id: 2, spoken: 'x', replacement: 'y', enabled: false),
      ];
      const snips = [Snippet(id: 1, trigger: 'آدرس', expansion: 'Tehran', enabled: true)];
      final cfg = PostProcessingConfig.fromSettings(settings, dictionary: dict, snippets: snips);
      expect(cfg.languageMode, LanguageMode.english);
      expect(cfg.enabledPacks, ['ai_data_science']);
      expect(cfg.zwnjFixer, isFalse);
      expect(cfg.dictionaryRules.length, 1);
      expect(cfg.snippets.length, 1);
    });
  });

  group('Exporters', () {
    test('srtTimestamp formats correctly', () {
      expect(Exporters.srtTimestamp(0), '00:00:00,000');
      expect(Exporters.srtTimestamp(1230), '00:00:01,230');
      expect(Exporters.srtTimestamp(3723004), '01:02:03,004');
      expect(Exporters.srtTimestamp(-5), '00:00:00,000');
    });

    test('toSrt writes numbered cues', () {
      final srt = Exporters.toSrt(const [
        TranscriptSegment(startMs: 0, endMs: 1230, text: 'سلام'),
        TranscriptSegment(startMs: 1230, endMs: 2600, text: 'دنیا'),
      ]);
      expect(srt, contains('1\n00:00:00,000 --> 00:00:01,230\nسلام'));
      expect(srt, contains('2\n00:00:01,230 --> 00:00:02,600\nدنیا'));
    });

    test('toSrt skips empty segments and fixes inverted end time', () {
      final srt = Exporters.toSrt(const [
        TranscriptSegment(startMs: 0, endMs: 100, text: '  '),
        TranscriptSegment(startMs: 1000, endMs: 500, text: 'فقط'),
      ]);
      expect(srt, isNot(contains('\n\n1\n')));
      expect(srt, startsWith('1\n00:00:01,000 --> 00:00:01,500\nفقط'));
    });

    test('toMarkdown includes meta', () {
      final md = Exporters.toMarkdown('متن', modelName: 'ggml-small', language: 'fa');
      expect(md, startsWith('# رونویسی VoiceAccept'));
      expect(md, contains('`ggml-small`'));
      expect(md, contains('متن'));
    });

    test('approximateSegments splits sentences with durations', () {
      final segs = Exporters.approximateSegments('جمله اول. جمله دوم؟ جمله سوم', 3000);
      expect(segs.length, 3);
      expect(segs.first.startMs, 0);
      expect(segs.last.endMs, greaterThanOrEqualTo(3000 - 300));
    });
  });
}
