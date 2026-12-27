import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:voiceaccept/cloud/cloud_engine.dart';
import 'package:voiceaccept/cloud/cloud_fallback.dart';
import 'package:voiceaccept/cloud/cloud_models.dart';
import 'package:voiceaccept/cloud/smart_text_service.dart';
import 'package:voiceaccept/editor/document_exporter.dart';
import 'package:voiceaccept/editor/rich_document.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/live_streaming_decoder.dart';
import 'package:voiceaccept/inference/streaming_coordinator.dart';
import 'package:voiceaccept/post_processing/language_mode.dart';
import 'package:voiceaccept/post_processing/meeting_summarizer.dart';
import 'package:voiceaccept/post_processing/voice_commands.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/history_search.dart';
import 'package:voiceaccept/storage/models.dart';

Float32List _tone(int samples, {double amp = 0.3}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = amp * ((i % 64) - 32) / 32.0;
  }
  return out;
}

class _ThrowingCloud extends CloudService {
  @override
  Future<String> chat(CloudConfig cfg, String systemPrompt, String userPrompt) async {
    throw const CloudException('اتصال قطع شد');
  }
}

void main() {
  group('A — Word-like rich document model', () {
    test('serializes and restores blocks, headings, alignment and inline styles', () {
      final doc = RichDocument(blocks: [
        RichBlock(text: 'عنوان جلسه', type: RichBlockType.h1, align: RichBlockAlign.center),
        RichBlock(text: 'لطفاً API را روی Docker دیپلوی کن', spans: [
          RichTextSpan(start: 6, end: 9, bold: true, color: 0xFF0EA5E9),
          RichTextSpan(start: 16, end: 22, italic: true, underline: true, highlight: 0xFFFFF59D),
        ]),
        RichBlock(text: 'یک مورد', type: RichBlockType.bullet),
        RichBlock(text: 'مورد اول', type: RichBlockType.numbered, align: RichBlockAlign.justify),
      ]);
      final json = doc.toJsonString();
      final back = RichDocument.tryParse(json)!;
      expect(jsonEncode(back.toJson()), json);
      expect(back.blocks.length, 4);
      expect(back.blocks[0].type, RichBlockType.h1);
      expect(back.blocks[0].align, RichBlockAlign.center);
      expect(back.blocks[1].spans.length, 2);
      expect(back.blocks[1].spans.first.bold, isTrue);
      expect(back.blocks[1].spans.first.color, 0xFF0EA5E9);
      expect(back.blocks[1].spans.last.italic, isTrue);
      expect(back.blocks[1].spans.last.underline, isTrue);
      expect(doc.plainText, contains('# عنوان جلسه'));
      expect(doc.plainText, contains('• یک مورد'));
      expect(doc.plainText, contains('1. مورد اول'));
      expect(doc.flatText, isNot(contains('# ')));
      expect(doc.wordCount, greaterThan(5));
      expect(doc.charCount, greaterThan(20));
    });

    test('inline style toggle splits ranges and keeps untouched parts', () {
      final doc = RichDocument(blocks: [RichBlock(text: 'سلام دنیای بزرگ')]);
      doc.applyInlineStyle(0, 0, 4, bold: true);
      expect(doc.blocks.single.spans.single.bold, isTrue);
      expect(doc.blocks.single.spans.single.start, 0);
      expect(doc.blocks.single.spans.single.end, 4);
      doc.applyInlineStyle(0, 2, 8, italic: true);
      final spans = doc.blocks.single.spans;
      expect(spans.any((s) => s.start == 0 && s.end == 2 && s.bold && !s.italic), isTrue);
      expect(spans.any((s) => s.start == 2 && s.end == 4 && s.bold && s.italic), isTrue);
      expect(spans.any((s) => s.start == 4 && s.end == 8 && !s.bold && s.italic), isTrue);
      // Toggle bold off for the whole selection.
      doc.applyInlineStyle(0, 0, 4, bold: false, toggle: true);
      expect(doc.blocks.single.spans.any((s) => s.end <= 4 && s.bold), isFalse);
      doc.clearInlineStyle(0, 0, 30);
      expect(doc.blocks.single.spans, isEmpty);
    });

    test('adjustSpansForEdit follows text changes', () {
      final block = RichBlock(text: 'abcdef', spans: [RichTextSpan(start: 3, end: 6, bold: true)]);
      RichDocument.adjustSpansForEdit(block, 'abcdef', 'abXcdef');
      expect(block.spans.single.start, 4);
      expect(block.spans.single.end, 7);
    });
  });

  group('C — Cloud providers, model lists and custom config', () {
    test('OpenAI-compatible list keeps speech-to-text models and drops TTS/embeddings', () {
      final models = CloudModelParsers.parseOpenAiCompatible({
        'data': [
          {'id': 'whisper-1', 'owned_by': 'openai'},
          {'id': 'gpt-4o-transcribe', 'owned_by': 'openai'},
          {'id': 'gpt-4o-mini-tts', 'owned_by': 'openai'},
          {'id': 'gpt-4o-realtime-preview', 'owned_by': 'openai'},
          {'id': 'text-embedding-3-small', 'owned_by': 'openai'},
          {'id': 'gpt-4o', 'owned_by': 'openai'},
          {'id': 'whisper-large-v3-turbo', 'owned_by': 'groq'},
        ],
      }, providerId: 'openai');
      expect(models.map((m) => m.id).toList(),
          ['gpt-4o-transcribe', 'whisper-1', 'whisper-large-v3-turbo']);
    });

    test('Deepgram STT list and Gemini generateContent list parse cleanly', () {
      final dg = CloudModelParsers.parseDeepgram({
        'stt': [
          {'name': 'nova-3', 'canonical_name': 'nova-3'},
          {'name': 'nova-2'},
          {'canonical_name': 'nova-3'},
        ],
        'tts': [
          {'name': 'aura'}
        ],
      });
      expect(dg.map((m) => m.id).toList(), ['nova-2', 'nova-3']);

      final gemini = CloudModelParsers.parseGemini({
        'models': [
          {
            'name': 'models/gemini-2.5-flash',
            'displayName': 'Gemini 2.5 Flash',
            'supportedGenerationMethods': ['generateContent']
          },
          {
            'name': 'models/text-embedding-004',
            'supportedGenerationMethods': ['embedContent']
          },
          {
            'name': 'models/gemini-2.5-pro',
            'supportedGenerationMethods': ['generateContent']
          },
        ],
      });
      expect(gemini.map((m) => m.id).toList(), ['gemini-2.5-flash', 'gemini-2.5-pro']);
    });

    test('custom provider config normalises base URL and model row id round-trips', () {
      const cfg = CloudConfig(
        providerId: 'custom',
        apiKey: 'secret-key',
        baseUrl: 'https://my-asr.example.com/',
        model: 'whisper-xyz',
      );
      expect(cfg.resolvedBase, 'https://my-asr.example.com/v1');
      expect(cfg.modelRowId, 'cloud:custom:whisper-xyz');
      final parsed = CloudConfig.parseModelRowId(cfg.modelRowId)!;
      expect(parsed.providerId, 'custom');
      expect(parsed.model, 'whisper-xyz');
      expect(CloudConfig.parseModelRowId('not-cloud'), isNull);
      const openai = CloudConfig(providerId: 'openai', apiKey: 'k', model: 'whisper-1');
      expect(openai.resolvedBase, 'https://api.openai.com/v1');
    });

    test('CloudService fetches models and transcribes through custom OpenAI-compatible endpoint', () async {
      final seen = <String>[];
      final client = MockClient((req) async {
        seen.add('${req.method} ${req.url}');
        expect(req.headers['Authorization'], 'Bearer secret-key');
        if (req.method == 'GET' && req.url.path.endsWith('/models')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'data': [
                {'id': 'whisper-1'},
                {'id': 'my-stt-model'},
                {'id': 'gpt-4o'}
              ]
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/audio/transcriptions')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({'text': 'سلام API'})),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response('not found', 404);
      });
      final svc = CloudService(client: client);
      const cfg = CloudConfig(
        providerId: 'custom',
        apiKey: 'secret-key',
        baseUrl: 'https://my-asr.example.com',
        model: 'whisper-1',
      );
      final list = await svc.fetchModels(cfg);
      expect(list.map((m) => m.id).toSet(), {'my-stt-model', 'whisper-1'});
      final res = await svc.transcribe(cfg, _tone(16000), language: 'auto');
      expect(res.text, 'سلام API');
      expect(seen.any((s) => s.contains('https://my-asr.example.com/v1/models')), isTrue);
      expect(seen.any((s) => s.contains('https://my-asr.example.com/v1/audio/transcriptions')), isTrue);
    });

    test('CloudService maps 401 to a clear Persian error without leaking the key', () async {
      final client = MockClient((req) async => http.Response('unauthorized', 401));
      final svc = CloudService(client: client);
      try {
        await svc.fetchModels(const CloudConfig(providerId: 'openai', apiKey: 'sk-super-secret', model: 'whisper-1'));
        fail('expected CloudException');
      } on CloudException catch (e) {
        expect(e.message, contains('کلید API نامعتبر'));
        expect('${e.message} ${e.detail}'.contains('sk-super-secret'), isFalse);
      }
    });
  });

  group('D/J — Language mode + voice commands', () {
    test('default mixed mode asks Whisper to auto-detect and preserves English terms', () {
      expect(LanguageMode.codeSwitch.labelFa, contains('خودکار'));
      expect(LanguageMode.codeSwitch.whisperLanguage, 'auto');
      expect(LanguageMode.persian.whisperLanguage, 'fa');
      expect(LanguageMode.english.whisperLanguage, 'en');
      expect(const AppSettings().languageMode, 'codeSwitch');
      // v1.4.0: punctuation commands are optional and off by default.
      expect(const AppSettings().voiceCommands, isFalse);
    });

    test('Persian punctuation commands including سؤال/تعجب/پرانتز are applied', () {
      final out = VoiceCommandProcessor.apply(
          'سلام ویرگول حال شما خوبه سؤال تعجب خط جدید پرانتز باز تست پرانتز بسته');
      expect(out, contains('سلام،'));
      expect(out, contains('خوبه؟'));
      expect(out, contains('!'));
      expect(out, contains('\n(تست)'));
    });

    test('editable command rules override built-ins and add new phrases', () {
      final rules = [
        VoiceCommandProcessor.encodeRule('تست', 'TEST'),
        VoiceCommandProcessor.encodeRule('نقطه', ':'),
        VoiceCommandProcessor.encodeRule('خط', r'\n'),
      ];
      expect(VoiceCommandProcessor.parseRules(rules)['خط'], '\n');
      final out = VoiceCommandProcessor.apply('سلام نقطه تست', customRules: rules);
      expect(out, 'سلام: TEST');
    });
  });

  group('G — Star filter, DB v3 migration and record fields', () {
    test('starred filter builds SQL clause and has Persian label', () {
      const q = HistoryQuery(filter: HistoryFilter.starred);
      expect(q.whereClause, 'starred = 1');
      expect(HistoryFilter.starred.labelFa, 'ستاره‌دار');
    });

    test('schema v3 ships star/rich/summary/translation/segments migration', () {
      // v1.5.0 moved the schema to v4 (adds title/pinned/timed segments on top).
      expect(AppDatabase.schemaVersion, greaterThanOrEqualTo(3));
      final sql = AppDatabase.v3AlterStatements.join('\n');
      expect(sql, contains('ADD COLUMN starred INTEGER NOT NULL DEFAULT 0'));
      expect(sql, contains('ADD COLUMN rich_content TEXT'));
      expect(sql, contains('ADD COLUMN summary TEXT'));
      expect(sql, contains('ADD COLUMN translation TEXT'));
      expect(sql, contains('ADD COLUMN segments_json TEXT'));
      expect(sql, contains('idx_transcriptions_starred_created'));
    });

    test('TranscriptionRecord round-trips all v1.4.0 fields', () {
      const rec = TranscriptionRecord(
        id: 4,
        text: 'متن اول\nمتن دوم',
        createdAtMs: 1700000000000,
        starred: true,
        richContent: '{"version":1,"blocks":[]}',
        summary: 'خلاصه',
        translation: 'translation',
        segments: [
          StoredTranscriptSegment(
            createdAtMs: 1700000001000,
            text: 'متن دوم',
            audioPath: '/a/b.wav',
            durationMs: 1200,
          ),
        ],
      );
      final row = rec.toRow();
      final back = TranscriptionRecord.fromRow(row);
      expect(back.starred, isTrue);
      expect(back.richContent, rec.richContent);
      expect(back.summary, 'خلاصه');
      expect(back.translation, 'translation');
      expect(back.segments.length, 1);
      expect(back.segments.single.text, 'متن دوم');
      expect(back.segments.single.createdAtMs, 1700000001000);
      expect(back.segments.single.durationMs, 1200);
    });
  });

  group('H — DOCX and Persian PDF export', () {
    RichDocument sample() => RichDocument(blocks: [
          RichBlock(text: 'جلسهٔ هفتگی', type: RichBlockType.h1),
          RichBlock(text: 'لطفاً API را با Flutter تست کن', spans: [
            RichTextSpan(start: 0, end: 6, bold: true),
            RichTextSpan(start: 13, end: 20, italic: true, underline: true),
          ]),
          RichBlock(text: 'اقدام اول', type: RichBlockType.bullet, align: RichBlockAlign.center),
        ]);

    test('DOCX is a real OOXML zip with RTL, headings and inline runs', () {
      final bytes = DocxExporter.buildBytes(sample(), title: 'رونویسی');
      expect(bytes.length, greaterThan(1000));
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((f) => f.name).toSet();
      expect(names.contains('word/document.xml'), isTrue);
      expect(names.contains('word/styles.xml'), isTrue);
      expect(names.contains('[Content_Types].xml'), isTrue);
      final xml = utf8.decode(archive.findFile('word/document.xml')!.content);
      expect(xml, contains('<w:bidi/>'));
      expect(xml, contains('Heading1'));
      expect(xml, contains('w:val="center"'));
      expect(xml, contains('<w:b/>'));
      expect(xml, contains('<w:i/>'));
      expect(xml, contains('<w:u w:val="single"/>'));
      expect(xml, contains('جلسهٔ هفتگی'));
      expect(xml, contains('• '));
      final styles = utf8.decode(archive.findFile('word/styles.xml')!.content);
      expect(styles, contains('Vazirmatn'));
      expect(styles, contains('Heading1'));
    });

    test('PDF embeds Vazirmatn and produces a valid PDF document', () async {
      final regular = File('assets/fonts/Vazirmatn-Regular.ttf').readAsBytesSync();
      final bold = File('assets/fonts/Vazirmatn-Bold.ttf').readAsBytesSync();
      final bytes = await PdfExporter.buildBytes(
        sample(),
        fontBytes: regular,
        boldFontBytes: bold,
        title: 'رونویسی VoiceAccept',
      );
      expect(bytes.length, greaterThan(5000));
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
      final raw = latin1.decode(bytes, allowInvalid: true);
      expect(raw, contains('/FontFile2'));
      expect(raw, contains('%%EOF'));
      // The text itself is shaped/compressed; ensure it was not dropped as raw
      // disconnected bytes by checking the stream exists.
      expect(raw, contains('/Contents'));
    });
  });

  group('I — Meeting summary', () {
    test('Persian-aware splitter and offline extractive summary with actions', () {
      const text = 'در جلسه دربارهٔ انتشار نسخهٔ جدید صحبت کردیم. علی باید تا فردا مستندات API را آماده کند. '
          'کاربران از سرعت رونویسی راضی بودند؟ ما باید تست‌های نهایی را انجام دهیم.';
      expect(MeetingSummarizer.splitSentences(text).length, 4);
      final summary = MeetingSummarizer.summarize(text);
      expect(summary.keySentences, isNotEmpty);
      expect(summary.actionItems, isNotEmpty);
      expect(summary.actionItems.join(' '), contains('باید'));
      final formatted = summary.toEditableText();
      expect(formatted, contains('خلاصهٔ جلسه'));
      expect(formatted, contains('اقدامات'));
      expect(formatted, contains('☐'));
    });

    test('cloud summary failure falls back to local extractive summary with notice', () async {
      final svc = SmartTextService(cloud: _ThrowingCloud());
      const chat = CloudConfig(providerId: 'openai', apiKey: 'k', model: 'gpt-4o-mini');
      final res = await svc.summarize('ما باید این کار را انجام دهیم. نتیجه خوب بود.', chat);
      expect(res.usedCloud, isFalse);
      expect(res.notice, contains('خلاصهٔ آفلاین'));
      expect(res.text, contains('خلاصهٔ جلسه'));
    });

    test('translation without cloud config fails with an honest offline message', () async {
      final svc = SmartTextService(cloud: _ThrowingCloud());
      expect(
        () => svc.translate('سلام', target: 'en', chatConfig: null),
        throwsA(isA<CloudException>().having((e) => e.message, 'message', contains('مدل ابری'))),
      );
    });
  });

  group('K — Cloud → offline auto-fallback', () {
    const cloud = InstalledModel(
      id: 'cloud:openai:whisper-1',
      displayName: 'OpenAI · whisper-1',
      path: 'cloud://openai/whisper-1',
      format: 'cloud',
      runtime: 'cloud',
      sizeBytes: 0,
      installedAtMs: 1,
    );
    const localA = InstalledModel(
      id: 'local-a',
      displayName: 'Local A',
      path: '/a.bin',
      format: 'ggml',
      runtime: 'whisperCpp',
      sizeBytes: 100,
      installedAtMs: 2,
    );
    const localB = InstalledModel(
      id: 'local-b',
      displayName: 'Local B',
      path: '/b.bin',
      format: 'ggml',
      runtime: 'whisperCpp',
      sizeBytes: 100,
      installedAtMs: 3,
    );

    test('selects last offline model, else first supported offline model, never cloud', () {
      expect(CloudFallback.isCloudModel(cloud), isTrue);
      expect(CloudFallback.isCloudModel(localA), isFalse);
      expect(CloudFallback.selectOffline([cloud, localA, localB], lastOfflineModelId: 'local-b')?.id, 'local-b');
      expect(CloudFallback.selectOffline([cloud, localA, localB])?.id, 'local-a');
      expect(CloudFallback.selectOffline([cloud]), isNull);
    });

    test('fallback notice clearly says recording was preserved and names both models', () {
      final msg = CloudFallback.noticeFor(
        failedCloudName: 'OpenAI · whisper-1',
        reason: 'اتصال قطع شد',
        fallbackName: 'Local A',
      );
      expect(msg, contains('ضبط از دست نرفت'));
      expect(msg, contains('OpenAI · whisper-1'));
      expect(msg, contains('Local A'));
    });
  });

  group('B — Streaming partial results emitted during recording', () {
    test('first hypothesis emits provisional text before stop/finalize (even with no VAD speech)', () async {
      final coord = IncrementalStreamCoordinator(
        minNewSamples: 4000,
        overlapSamples: 3200,
        maxWindowSamples: 20000,
        agreementCount: 2,
        keepProvisionalTokens: 1,
      );
      final decoder = LiveStreamingDecoder(coord);
      var calls = 0;
      Future<InferenceResult> fakeTranscribe(Float32List samples) async {
        calls++;
        expect(samples, isNotEmpty);
        return InferenceResult(
          text: calls == 1 ? 'سلام دنیای من' : 'سلام دنیای من امروز',
          elapsedMs: 120,
          audioMs: 1000,
        );
      }

      // 1 second of audio arrives while the energy VAD has never Entered
      // speech (the root cause of the old empty-streaming bug).
      coord.appendSamples(_tone(16000));
      final first = await decoder.tick(
        transcribe: fakeTranscribe,
        vadEnabled: true,
        trimThreshold: 0.006,
      );
      expect(first, isNotNull, reason: 'live tick must decode even when VAD never detects speech');
      expect(first!.confirmed, isEmpty);
      expect(first.provisional, 'سلام دنیای من');
      expect(calls, 1);
      // No stop()/finalize has happened: text is already available live.
      expect(coord.segmentText, 'سلام دنیای من');

      coord.appendSamples(_tone(8000));
      final second = await decoder.tick(
        transcribe: fakeTranscribe,
        vadEnabled: true,
        trimThreshold: 0.006,
      );
      expect(second, isNotNull);
      expect(second!.confirmed, 'سلام دنیای من');
      expect(second.provisional, 'امروز');
      expect(calls, 2);
    });

    test('silence-only window is skipped without poisoning the next speech window', () async {
      final coord = IncrementalStreamCoordinator(
        minNewSamples: 4000,
        overlapSamples: 3200,
        maxWindowSamples: 20000,
      );
      final decoder = LiveStreamingDecoder(coord);
      var calls = 0;
      coord.appendSamples(Float32List(8000)); // 0.5 s silence
      final silent = await decoder.tick(
        transcribe: (_) async {
          calls++;
          return const InferenceResult(text: 'x');
        },
        vadEnabled: true,
      );
      expect(silent, isNull);
      expect(calls, 0);

      coord.appendSamples(_tone(8000)); // speech arrives
      final spoken = await decoder.tick(
        transcribe: (_) async {
          calls++;
          return const InferenceResult(text: 'سلام');
        },
        vadEnabled: true,
      );
      expect(spoken, isNotNull);
      expect(calls, 1);
      expect(spoken!.provisional, 'سلام');
    });
  });
}
