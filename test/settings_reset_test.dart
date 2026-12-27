import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/storage/models.dart';

AppSettings _customized() => const AppSettings().copyWith(
      themeMode: 'light',
      languageMode: 'english',
      enabledPacks: ['ai_data_science'],
      zwnjFixer: false,
      voiceCommands: false,
      fillerRemoval: false,
      snippetExpansion: false,
      bidiSpacing: false,
      normalizeArabicChars: false,
      customDictionaryEnabled: false,
      initialPromptEnabled: false,
      initialPromptExtra: 'واژه‌های خاص',
      selectedModelId: 'repo::model',
      threads: 7,
      beamSize: 4,
      temperature: 0.5,
      maxContext: 128,
      vadEnabled: false,
      vadThreshold: 0.05,
      vadSilenceMs: 1500,
      streamingStepMs: 1200,
      streamingWindowMs: 12000,
      autoFinalizeOnSilence: true,
      keepAudio: false,
      bubbleMode: 'always',
      volumeButtonToggle: true,
      tutorialDone: true,
      hfToken: 'hf_secret',
      hfEndpoint: 'https://mirror.example',
      proxyUrl: 'socks5://127.0.0.1:1080',
      saveHistory: false,
    );

void main() {
  const d = AppSettings();

  group('Per-section settings reset (A7)', () {
    test('engine/audio reset restores only engine, VAD and audio fields', () {
      final s = _customized();
      final r = s.resetSection(SettingsSection.engineAudio);
      expect(r.threads, d.threads);
      expect(r.beamSize, d.beamSize);
      expect(r.temperature, d.temperature);
      expect(r.maxContext, d.maxContext);
      expect(r.vadEnabled, d.vadEnabled);
      expect(r.vadThreshold, d.vadThreshold);
      expect(r.vadSilenceMs, d.vadSilenceMs);
      expect(r.streamingStepMs, d.streamingStepMs);
      expect(r.streamingWindowMs, d.streamingWindowMs);
      expect(r.autoFinalizeOnSilence, d.autoFinalizeOnSilence);
      expect(r.keepAudio, d.keepAudio);
      // untouched
      expect(r.themeMode, 'light');
      expect(r.languageMode, 'english');
      expect(r.enabledPacks, ['ai_data_science']);
      expect(r.selectedModelId, 'repo::model');
      expect(r.hfToken, 'hf_secret');
      expect(r.bubbleMode, 'always');
      expect(r.volumeButtonToggle, isTrue);
    });

    test('language/theme reset restores language mode and theme only', () {
      final r = _customized().resetSection(SettingsSection.languageAppearance);
      expect(r.themeMode, d.themeMode);
      expect(r.languageMode, d.languageMode);
      expect(r.threads, 7);
      expect(r.enabledPacks, ['ai_data_science']);
      expect(r.selectedModelId, 'repo::model');
    });

    test('network reset restores HF token/endpoint/proxy only', () {
      final r = _customized().resetSection(SettingsSection.network);
      expect(r.hfToken, d.hfToken);
      expect(r.hfEndpoint, d.hfEndpoint);
      expect(r.proxyUrl, d.proxyUrl);
      expect(r.themeMode, 'light');
      expect(r.threads, 7);
      expect(r.selectedModelId, 'repo::model');
    });

    test('post-processing reset restores text rules only (dictionary rows live in DB)', () {
      final r = _customized().resetSection(SettingsSection.postProcessing);
      expect(r.enabledPacks, d.enabledPacks);
      expect(r.zwnjFixer, d.zwnjFixer);
      expect(r.voiceCommands, d.voiceCommands);
      expect(r.fillerRemoval, d.fillerRemoval);
      expect(r.snippetExpansion, d.snippetExpansion);
      expect(r.bidiSpacing, d.bidiSpacing);
      expect(r.normalizeArabicChars, d.normalizeArabicChars);
      expect(r.customDictionaryEnabled, d.customDictionaryEnabled);
      expect(r.initialPromptEnabled, d.initialPromptEnabled);
      expect(r.initialPromptExtra, d.initialPromptExtra);
      expect(r.threads, 7);
      expect(r.selectedModelId, 'repo::model');
    });

    test('bubble reset restores bubble mode and volume toggle', () {
      final r = _customized().resetSection(SettingsSection.bubble);
      expect(r.bubbleMode, d.bubbleMode);
      expect(r.volumeButtonToggle, d.volumeButtonToggle);
      expect(r.threads, 7);
    });

    test('reset all keeps the selected model (models/history/dictionary survive)', () {
      final r = _customized().resetAllKeepingData();
      expect(r.selectedModelId, 'repo::model');
      expect(r.threads, d.threads);
      expect(r.themeMode, d.themeMode);
      expect(r.hfToken, d.hfToken);
      expect(r.bubbleMode, 'always');
      expect(r.tutorialDone, isTrue);
      expect(r, equals(const AppSettings().copyWith(selectedModelId: 'repo::model')));
    });
  });

  group('New settings fields serialization', () {
    test('bubbleMode, volumeButtonToggle and tutorialDone round-trip', () {
      final s = _customized();
      final json = jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;
      final back = AppSettings.fromJson(json);
      expect(back, equals(s));
      expect(back.bubbleMode, 'always');
      expect(back.volumeButtonToggle, isTrue);
      expect(back.tutorialDone, isTrue);
      expect(back.keepAudio, isFalse);
    });

    test('legacy auto / invalid bubbleMode falls back to always and missing fields use defaults', () {
      final back = AppSettings.fromJson({'bubbleMode': 'sometimes', 'volumeButtonToggle': 'yes'});
      expect(back.bubbleMode, 'always');
      expect(back.volumeButtonToggle, isFalse);
      expect(back.tutorialDone, isTrue);
      expect(back.keepAudio, isTrue);
      // v1.1.2 saved settings used 'auto' (accessibility auto-show) — must fall back cleanly.
      final legacy = AppSettings.fromJson({'bubbleMode': 'auto'});
      expect(legacy.bubbleMode, 'always');
      expect(const AppSettings().bubbleMode, 'always');
    });
  });
}
