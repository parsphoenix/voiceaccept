import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/storage/models.dart';

void main() {
  group('AppSettings serialization', () {
    test('defaults round-trip through JSON', () {
      const s = AppSettings();
      final decoded = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(decoded, equals(s));
    });

    test('custom values round-trip', () {
      final s = const AppSettings().copyWith(
        themeMode: 'light',
        languageMode: 'persian',
        enabledPacks: ['software_devops', 'ai_data_science'],
        zwnjFixer: false,
        voiceCommands: false,
        fillerRemoval: false,
        snippetExpansion: false,
        bidiSpacing: false,
        normalizeArabicChars: false,
        customDictionaryEnabled: false,
        initialPromptEnabled: false,
        initialPromptExtra: 'نام‌ها: VoiceAccept',
        selectedModelId: 'ggerganov/whisper.cpp::ggml-base-q5_1.bin',
        threads: 6,
        beamSize: 3,
        temperature: 0.2,
        maxContext: 64,
        vadEnabled: false,
        vadThreshold: 0.03,
        vadSilenceMs: 900,
        streamingStepMs: 700,
        streamingWindowMs: 9000,
        autoFinalizeOnSilence: true,
        keepAudio: true,
        hfToken: 'hf_test',
        hfEndpoint: 'https://mirror.example',
        proxyUrl: 'socks5://127.0.0.1:1080',
        llmEnabled: true,
        llmEndpoint: 'http://127.0.0.1:11434',
        llmModel: 'qwen2.5:1.5b',
        llmTone: 'formal',
        llmPromptExtra: 'کوتاه بنویس',
        saveHistory: false,
      );
      final round = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(round, equals(s));
      expect(round.threads, 6);
      expect(round.enabledPacks, ['software_devops', 'ai_data_science']);
      expect(round.selectedModelId, contains('ggml-base'));
      expect(round.llmTone, 'formal');
    });

    test('invalid values fall back to defaults and are clamped', () {
      final s = AppSettings.fromJson({
        'themeMode': 'neon',
        'languageMode': 42,
        'threads': 99,
        'beamSize': 0,
        'vadSilenceMs': 10,
        'streamingStepMs': 5,
        'streamingWindowMs': 999999,
        'enabledPacks': 'not-a-list',
        'hfEndpoint': '   ',
      });
      expect(s.themeMode, 'dark');
      expect(s.languageMode, 'codeSwitch');
      expect(s.threads, 16);
      expect(s.beamSize, 1);
      expect(s.vadSilenceMs, 150);
      expect(s.streamingStepMs, 300);
      expect(s.streamingWindowMs, 20000);
      expect(s.enabledPacks, ['software_devops']);
      expect(s.hfEndpoint, 'https://huggingface.co');
    });

    test('clearSelectedModel works', () {
      final s = const AppSettings(selectedModelId: 'a').copyWith(clearSelectedModel: true);
      expect(s.selectedModelId, isNull);
    });
  });

  group('Row serialization', () {
    test('TranscriptionRecord round-trip', () {
      const r = TranscriptionRecord(
        id: 7,
        text: 'سلام API',
        createdAtMs: 1700000000000,
        durationMs: 4200,
        modelId: 'm1',
        language: 'fa-en',
        audioPath: '/tmp/a.wav',
        source: 'mic',
        rtf: 0.42,
      );
      final row = r.toRow();
      expect(row['id'], 7);
      expect(row['audio_path'], '/tmp/a.wav');
      final back = TranscriptionRecord.fromRow(row);
      expect(back.text, r.text);
      expect(back.createdAtMs, r.createdAtMs);
      expect(back.durationMs, r.durationMs);
      expect(back.modelId, r.modelId);
      expect(back.rtf, r.rtf);
      expect(TranscriptionRecord.fromJson(r.toJson()).text, r.text);
    });

    test('InstalledModel round-trip and booleans as 1/0', () {
      const m = InstalledModel(
        id: 'repo::file',
        displayName: 'ggml-base-q5_1.bin',
        path: '/data/models/ggml-base-q5_1.bin',
        format: 'ggml',
        runtime: 'whisperCpp',
        sizeBytes: 59700000,
        quantization: 'Q5_1',
        sourceRepo: 'ggerganov/whisper.cpp',
        installedAtMs: 123,
        selected: true,
        lastRtf: 0.31,
        supported: true,
      );
      final row = m.toRow();
      expect(row['selected'], 1);
      expect(row['supported'], 1);
      final back = InstalledModel.fromRow(row);
      expect(back.id, m.id);
      expect(back.selected, isTrue);
      expect(back.quantization, 'Q5_1');
      expect(back.lastRtf, 0.31);
    });

    test('DictionaryEntry round-trip', () {
      const d = DictionaryEntry(
        id: 3,
        spoken: 'گیت هاب',
        replacement: 'GitHub',
        kind: 'phonetic',
        enabled: false,
        isCustom: true,
        packId: null,
      );
      final row = d.toRow();
      expect(row['enabled'], 0);
      final back = DictionaryEntry.fromRow(row);
      expect(back.spoken, 'گیت هاب');
      expect(back.enabled, isFalse);
      expect(back.kind, 'phonetic');
    });

    test('Snippet round-trip', () {
      const s = Snippet(id: 5, trigger: 'ایمیل من', expansion: 'a@b.com', enabled: true);
      final back = Snippet.fromRow(s.toRow());
      expect(back.trigger, 'ایمیل من');
      expect(back.expansion, 'a@b.com');
      expect(back.enabled, isTrue);
      expect(Snippet.fromJson(s.toJson()).id, 5);
    });
  });
}
