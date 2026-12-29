import '../storage/models.dart';
import 'custom_dictionary.dart';
import 'english_term_restorer.dart';
import 'filler_removal.dart';
import 'glossary_packs.dart';
import 'initial_prompt_builder.dart';
import 'language_mode.dart';
import 'persian_normalizer.dart';
import 'smart_formatting.dart';
import 'snippets.dart';
import 'voice_commands.dart';

/// Immutable configuration for the deterministic post-processing pipeline.
class PostProcessingConfig {
  final LanguageMode languageMode;
  final List<String> enabledPacks;
  final List<DictionaryRule> dictionaryRules;
  final List<SnippetRule> snippets;
  final bool normalizeArabicChars;
  final bool zwnjFixer;
  final bool voiceCommands;
  final bool fillerRemoval;
  final bool snippetExpansion;
  final bool bidiSpacing;
  final bool customDictionaryEnabled;
  final bool initialPromptEnabled;
  final String initialPromptExtra;
  final List<String> voiceCommandRules;

  /// v1.6.0 smart Persian numbers / time / currency formatting.
  final bool smartFormatting;

  /// v1.7.0: offline restoration of unambiguous English tech terms written in
  /// Persian script (فلاتر → Flutter) — only applied in auto / codeSwitch.
  final bool restoreEnglishTerms;

  const PostProcessingConfig({
    this.languageMode = LanguageMode.codeSwitch,
    this.enabledPacks = const [],
    this.dictionaryRules = const [],
    this.snippets = const [],
    this.normalizeArabicChars = true,
    this.zwnjFixer = true,
    this.voiceCommands = true,
    this.fillerRemoval = true,
    this.snippetExpansion = true,
    this.bidiSpacing = true,
    this.customDictionaryEnabled = true,
    this.initialPromptEnabled = true,
    this.initialPromptExtra = '',
    this.voiceCommandRules = const [],
    this.smartFormatting = true,
    this.restoreEnglishTerms = true,
  });

  factory PostProcessingConfig.fromSettings(
    AppSettings settings, {
    List<DictionaryEntry> dictionary = const [],
    List<Snippet> snippets = const [],
  }) {
    return PostProcessingConfig(
      languageMode: LanguageModeX.fromKey(settings.languageMode),
      enabledPacks: settings.enabledPacks,
      dictionaryRules: dictionary
          .where((d) => d.enabled && d.spoken.trim().isNotEmpty && (d.isCustom || d.sourceId != null))
          .map((d) => DictionaryRule(
                spoken: d.spoken,
                replacement: d.replacement,
                kind: d.kind,
                enabled: d.enabled,
              ))
          .toList(),
      snippets: snippets
          .where((s) => s.enabled)
          .map((s) => SnippetRule(trigger: s.trigger, expansion: s.expansion, enabled: s.enabled))
          .toList(),
      normalizeArabicChars: settings.normalizeArabicChars,
      zwnjFixer: settings.zwnjFixer,
      voiceCommands: settings.voiceCommands,
      fillerRemoval: settings.fillerRemoval,
      snippetExpansion: settings.snippetExpansion,
      bidiSpacing: settings.bidiSpacing,
      customDictionaryEnabled: settings.customDictionaryEnabled,
      initialPromptEnabled: settings.initialPromptEnabled,
      initialPromptExtra: settings.initialPromptExtra,
      voiceCommandRules: settings.voiceCommandRules,
      smartFormatting: settings.smartFormatting,
      restoreEnglishTerms: settings.restoreEnglishTerms,
    );
  }

  /// English terms for the Whisper initial prompt: enabled pack terms plus
  /// replacement targets from custom dictionary rules (capped at 60 terms so a
  /// 66k-rule dictionary file never slows the prompt down).
  List<String> get promptTerms {
    final terms = <String>[];
    final seen = <String>{};
    for (final t in activePackTerms(enabledPacks)) {
      if (terms.length >= 60) break;
      final clean = t.trim();
      if (clean.isEmpty) continue;
      if (seen.add(clean.toLowerCase())) terms.add(clean);
    }
    if (terms.length >= 60) return terms;
    for (final r in dictionaryRules) {
      if (terms.length >= 60) break;
      final rep = r.replacement.trim();
      if (rep.isEmpty) continue;
      // Only Latin-script replacements are useful as prompt vocabulary.
      if (RegExp(r'[A-Za-z]').hasMatch(rep) && !RegExp(r'[\u0600-\u06FF]').hasMatch(rep)) {
        if (seen.add(rep.toLowerCase())) terms.add(rep);
      }
    }
    return terms;
  }

  String buildInitialPrompt() {
    if (!initialPromptEnabled) return '';
    return InitialPromptBuilder.build(
      mode: languageMode,
      glossaryTerms: activePackTerms(enabledPacks),
      customTerms: promptTerms,
      extra: initialPromptExtra,
    );
  }

  /// Whether the v1.7.0 English-term restoration pass should run: toggle ON
  /// AND a mixed-language mode (auto / فارسی+انگلیسی). Pure Persian or pure
  /// English dictation never touches it.
  bool get englishTermRestorerActive =>
      restoreEnglishTerms &&
      (languageMode == LanguageMode.auto || languageMode == LanguageMode.codeSwitch);

  /// Compact prompt for live streaming slices (~2 s audio): keeps only a few
  /// glossary hints so prompt encoding does not slow down every tick.
  String buildCompactInitialPrompt({int maxChars = 220}) {
    if (!initialPromptEnabled) return '';
    final terms = promptTerms.take(10).toList();
    final extra = initialPromptExtra.trim();
    final shortExtra = extra.length > 60 ? extra.substring(0, 60) : extra;
    return InitialPromptBuilder.build(
      mode: languageMode,
      glossaryTerms: terms,
      customTerms: const [],
      extra: shortExtra,
      maxChars: maxChars,
    );
  }
}

/// Deterministic Layer 3 pipeline: fillers → snippets → voice commands →
/// dictionary/phonetic → char normalization → ZWNJ → BiDi spacing.
class PostProcessingPipeline {
  final PostProcessingConfig config;

  /// v2.1.1: compiled once per pipeline (settings/dictionary change) — applies
  /// every dictionary rule + enabled glossary phonetic in a single fast pass.
  late final CustomDictionaryMatcher _dictionaryMatcher = CustomDictionaryMatcher.compile([
    ...config.dictionaryRules,
    ...CustomDictionary.fromMap(activePackPhonetics(config.enabledPacks)),
  ]);

  PostProcessingPipeline(this.config);

  String process(String raw) {
    var out = raw.trim();
    if (out.isEmpty) return out;

    if (config.fillerRemoval) {
      out = FillerRemoval.apply(out);
    }
    if (config.snippetExpansion && config.snippets.isNotEmpty) {
      out = SnippetExpander.expand(out, config.snippets);
    }
    if (config.voiceCommands) {
      out = VoiceCommandProcessor.apply(out, customRules: config.voiceCommandRules);
    }
    if (config.customDictionaryEnabled) {
      out = _dictionaryMatcher.apply(out);
    }
    if (config.normalizeArabicChars) {
      out = PersianNormalizer.normalizeChars(out);
    }
    if (config.zwnjFixer) {
      out = PersianNormalizer.fixZwnj(out);
    }
    if (config.bidiSpacing) {
      out = PersianNormalizer.fixSpacing(out);
    }
    if (config.smartFormatting) {
      out = SmartFormatter.apply(out);
    }
    if (config.englishTermRestorerActive) {
      out = EnglishTermRestorer.apply(out);
    }
    return out.trim();
  }

  /// Apply only the cheap parts (used for provisional partial text where
  /// aggressive edits would flicker the UI).
  String processPartial(String raw) {
    var out = raw.trim();
    if (out.isEmpty) return out;
    if (config.fillerRemoval) out = FillerRemoval.apply(out);
    if (config.normalizeArabicChars) out = PersianNormalizer.normalizeChars(out);
    return out;
  }
}
