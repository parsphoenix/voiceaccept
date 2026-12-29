import '../storage/models.dart';

/// v2.1.1 — Lombalo bilingual one-tap mode (Persian + English terms).
///
/// Tested configuration on the native TinyASR runtime:
///   model   `lombalo/persian-lombalo` (`en-fa.tzf`) on `tinyasr`
///   lang    `"fa"` (Persian only — no `"en"`, no tinylid auto-switching)
///   beam    `4`
///   context `tinyasr_file_set_context(file, phrases, NULL, NULL, 5.0f)`
///           capped at the safe ceiling `<= 7.0f` to avoid repetition loops.
class LombaloBilingual {
  LombaloBilingual._();

  static const String repoId = 'lombalo/persian-lombalo';
  static const String fileName = 'en-fa.tzf';
  static const String curatedPackId = 'lombalo-persian-tzf';
  static const String language = 'fa';
  static const int testedBeam = 4;
  static const double testedContextScore = 5.0;

  /// Safe ceiling for the context/hotword score — values above this make the
  /// model repeat or hallucinate the biased phrases.
  static const double maxContextScore = 7.0;

  /// TinyASR's own default context score when biasing is enabled outside the
  /// Lombalo mode.
  static const double defaultContextScore = 1.5;

  static const int maxPhrases = 180;
  static const int maxContextChars = 4000;

  /// Clamps a context score into the safe range `0 .. 7.0`.
  static double clampContextScore(double score) {
    if (score.isNaN || score <= 0) return 0;
    return score > maxContextScore ? maxContextScore : score;
  }

  /// Whether [model] is the installed Lombalo Persian fine-tune
  /// (`lombalo/persian-lombalo`, `en-fa.tzf`).
  static bool isLombaloModel(InstalledModel model) {
    final repo = (model.sourceRepo ?? '').trim().toLowerCase();
    final id = model.id.toLowerCase();
    final display = model.displayName.toLowerCase();
    final path = model.path.replaceAll('\\', '/').toLowerCase();
    if (repo == repoId) return true;
    if (id.contains('lombalo') && (id.contains('persian') || id.contains('en-fa'))) return true;
    if (display.contains('لومبالو') || display.contains('lombalo')) return true;
    if ((path.endsWith('/en-fa.tzf') || path == 'en-fa.tzf') &&
        (path.contains('lombalo') || path.contains('persian-lombalo'))) {
      return true;
    }
    return false;
  }

  static InstalledModel? findInstalledModel(Iterable<InstalledModel> models) {
    for (final m in models) {
      if (isLombaloModel(m)) return m;
    }
    return null;
  }

  /// Enables the mode: snapshots the user's previous model / language / beam /
  /// tinylid / context-score settings into `lombaloPrev*` fields, then applies
  /// the tested Lombalo configuration. Idempotent when already enabled.
  static AppSettings enable(AppSettings s, {required String modelId}) {
    if (s.lombaloBilingualEnabled) return s;
    return s.copyWith(
      lombaloBilingualEnabled: true,
      lombaloPrevModelId: s.selectedModelId,
      lombaloPrevLanguageMode: s.languageMode,
      lombaloPrevBeamSize: s.beamSize,
      lombaloPrevTinylidEnabled: s.tinyAsrTinylidEnabled,
      lombaloPrevContextScore: s.tinyAsrContextScore,
      lombaloPrevContextBiasEnabled: s.tinyAsrContextBiasEnabled,
      selectedModelId: modelId,
      languageMode: 'persian',
      beamSize: testedBeam,
      tinyAsrTinylidEnabled: false,
      tinyAsrContextScore: testedContextScore,
      tinyAsrContextBiasEnabled: true,
    );
  }

  /// Disables the mode and restores exactly the settings captured by [enable]
  /// (including a previously empty model selection). Idempotent when already
  /// disabled.
  static AppSettings disable(AppSettings s) {
    if (!s.lombaloBilingualEnabled) return s;
    final prevModel = s.lombaloPrevModelId;
    return s.copyWith(
      lombaloBilingualEnabled: false,
      clearSelectedModel: prevModel == null,
      selectedModelId: prevModel,
      languageMode: s.lombaloPrevLanguageMode ?? s.languageMode,
      beamSize: s.lombaloPrevBeamSize ?? s.beamSize,
      tinyAsrTinylidEnabled: s.lombaloPrevTinylidEnabled ?? true,
      tinyAsrContextScore: s.lombaloPrevContextScore ?? defaultContextScore,
      tinyAsrContextBiasEnabled: s.lombaloPrevContextBiasEnabled ?? false,
    );
  }

  /// Whether a string is a usable English/Latin phrase for context biasing.
  static bool isEnglishTerm(String raw) {
    final t = raw.trim();
    if (t.length < 2 || t.length > 40) return false;
    var hasLatin = false;
    for (final r in t.runes) {
      if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
        hasLatin = true;
        continue;
      }
      // digits and punctuation common in tech terms (API, C++, Node.js, CI/CD)
      if ((r >= 0x30 && r <= 0x39) ||
          r == 0x20 ||
          r == 0x2E || // .
          r == 0x2D || // -
          r == 0x2B || // +
          r == 0x23 || // #
          r == 0x2F || // /
          r == 0x26 || // &
          r == 0x28 ||
          r == 0x29 ||
          r == 0x5F) {
        continue;
      }
      if (r >= 0x0600 && r <= 0x06FF) return false; // Persian/Arabic letters
      return false;
    }
    return hasLatin;
  }

  /// Built-in fallback list of common English tech terms spoken inside
  /// Persian sentences — used when no enabled dictionary file / pack provides
  /// any English target.
  static const List<String> builtinEnglishTerms = [
    'API', 'GitHub', 'GitLab', 'Flutter', 'Dart', 'Docker', 'Kubernetes',
    'Python', 'JavaScript', 'TypeScript', 'Node.js', 'React', 'Next.js',
    'HTML', 'CSS', 'SQL', 'MySQL', 'PostgreSQL', 'MongoDB', 'Redis',
    'Linux', 'Windows', 'Android', 'iOS', 'macOS', 'Ubuntu', 'Terminal',
    'VS Code', 'Git', 'Pull Request', 'Merge', 'Commit', 'Branch',
    'Deploy', 'Server', 'Client', 'Backend', 'Frontend', 'Database',
    'Cache', 'Queue', 'Webhook', 'Endpoint', 'Token', 'Login', 'Logout',
    'Dashboard', 'Bug', 'Debug', 'Release', 'Update', 'Backup', 'Restore',
    'Download', 'Upload', 'Install', 'Setup', 'Config', 'Build', 'Test',
    'AI', 'LLM', 'Machine Learning', 'Prompt', 'Model', 'ChatGPT', 'OpenAI',
    'Claude', 'Gemini', 'Whisper', 'TinyASR', 'VoiceAccept', 'Rust', 'C++',
    'CMake', 'Gradle', 'JSON', 'YAML', 'HTTP', 'HTTPS', 'WebSocket',
    'Cloudflare', 'AWS', 'Google Cloud', 'Azure', 'Supabase', 'Firebase',
    'Netlify', 'Vercel', 'Notion', 'Slack', 'Telegram', 'Markdown', 'PDF',
  ];

  /// Builds the context-biasing phrase string passed to
  /// `tinyasr_file_set_context` / `tinyasr_session_set_context`.
  ///
  /// Sources (respecting each dictionary file's on/off switch — a disabled
  /// source's rules are not in [dictionaryEntries] at all):
  ///  1. English terms of enabled glossary packs;
  ///  2. English replacement targets of enabled dictionary rules
  ///     (manual rules first, then enabled file sources);
  ///  3. the built-in common term list when the above produced nothing.
  ///
  /// Capped to [maxPhrases] entries and [maxContextChars] characters so the
  /// biasing never slows the decoder or triggers repetition.
  static String buildContextPhrases({
    required Iterable<DictionaryEntry> dictionaryEntries,
    List<String> enabledPackTerms = const [],
    bool includeBuiltinFallback = true,
    int limit = maxPhrases,
  }) {
    final out = <String>[];
    final seen = <String>{};
    final maxCount = limit < 1 ? maxPhrases : limit;
    void add(String raw) {
      if (out.length >= maxCount) return;
      final t = raw.trim();
      if (!isEnglishTerm(t)) return;
      final key = t.toLowerCase();
      if (seen.add(key)) out.add(t);
    }

    for (final t in enabledPackTerms) {
      add(t);
      if (out.length >= maxCount) break;
    }
    for (final e in dictionaryEntries) {
      if (out.length >= maxCount) break;
      if (!e.enabled) continue;
      if (!e.isCustom && e.sourceId == null) continue; // glossary DB row
      add(e.replacement);
    }
    if (out.isEmpty && includeBuiltinFallback) {
      for (final t in builtinEnglishTerms) {
        add(t);
        if (out.length >= maxCount) break;
      }
    }

    final sb = StringBuffer();
    for (final t in out) {
      final extra = (sb.isEmpty ? 0 : 2) + t.length;
      if (sb.length + extra > maxContextChars) break;
      if (sb.isNotEmpty) sb.write(', ');
      sb.write(t);
    }
    return sb.toString();
  }
}
