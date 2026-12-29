/// Data models persisted in the local SQLite database (and settings JSON).
library;

import 'dart:convert';

/// One appended recording segment on a history note (v1.4.0 «ادامهٔ ضبط»).
class StoredTranscriptSegment {
  final int createdAtMs;
  final String text;
  final String? audioPath;
  final int durationMs;

  const StoredTranscriptSegment({
    required this.createdAtMs,
    required this.text,
    this.audioPath,
    this.durationMs = 0,
  });

  Map<String, Object?> toJson() => {
        'createdAtMs': createdAtMs,
        'text': text,
        if (audioPath != null) 'audioPath': audioPath,
        'durationMs': durationMs,
      };

  factory StoredTranscriptSegment.fromJson(Map<String, Object?> json) => StoredTranscriptSegment(
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        text: (json['text'] as String?) ?? '',
        audioPath: json['audioPath'] as String?,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      );
}

/// One timed sentence/word segment on a history note (v1.5.0 schema v4),
/// used for real-time SRT subtitle export from history.
class StoredTimedSegment {
  final int startMs;
  final int endMs;
  final String text;

  const StoredTimedSegment({required this.startMs, required this.endMs, required this.text});

  Map<String, Object?> toJson() => {'startMs': startMs, 'endMs': endMs, 'text': text};

  factory StoredTimedSegment.fromJson(Map<String, Object?> json) => StoredTimedSegment(
        startMs: (json['startMs'] as num?)?.toInt() ?? 0,
        endMs: (json['endMs'] as num?)?.toInt() ?? 0,
        text: (json['text'] as String?) ?? '',
      );
}

/// One bookmark pin dropped during recording (v1.6.0 schema v5).
class StoredBookmark {
  final int atMs;
  final String? note;

  const StoredBookmark({required this.atMs, this.note});

  Map<String, Object?> toJson() => {
        'atMs': atMs,
        if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
      };

  factory StoredBookmark.fromJson(Map<String, Object?> json) => StoredBookmark(
        atMs: (json['atMs'] as num?)?.toInt() ?? 0,
        note: json['note'] as String?,
      );
}

/// A colored folder for History notes (v1.6.0 schema v5).
class Folder {
  final String id;
  final String name;
  final String colorHex;
  final int sortOrder;
  final int createdAtMs;

  const Folder({
    required this.id,
    required this.name,
    this.colorHex = '#3B82F6',
    this.sortOrder = 0,
    this.createdAtMs = 0,
  });

  Folder copyWith({String? id, String? name, String? colorHex, int? sortOrder, int? createdAtMs}) => Folder(
        id: id ?? this.id,
        name: name ?? this.name,
        colorHex: colorHex ?? this.colorHex,
        sortOrder: sortOrder ?? this.sortOrder,
        createdAtMs: createdAtMs ?? this.createdAtMs,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'color_hex': colorHex,
        'sort_order': sortOrder,
        'created_at': createdAtMs,
      };

  factory Folder.fromRow(Map<String, Object?> row) => Folder(
        id: (row['id'] as String?) ?? '',
        name: (row['name'] as String?) ?? '',
        colorHex: (row['color_hex'] as String?) ?? '#3B82F6',
        sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
        createdAtMs: (row['created_at'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => toRow();
  factory Folder.fromJson(Map<String, Object?> json) => Folder.fromRow(json);
}

class TranscriptionRecord {
  final int? id;
  final String text;
  final int createdAtMs;
  final int durationMs;
  final String? modelId;
  final String language;
  final String? audioPath;
  final String? source; // 'mic' | 'file' | 'ime' | 'overlay'
  final double? rtf;

  // v1.4.0 additions (schema v3)
  final bool starred;
  final String? richContent; // JSON of the Word-like editor document
  final String? summary; // meeting summary section
  final String? translation; // live translation output
  final List<StoredTranscriptSegment> segments; // appended recording segments

  // v1.5.0 additions (schema v4)
  final String? title; // editable title shown in the list / used for exports
  final bool pinned; // سنجاق: pinned records stay on top
  final List<StoredTimedSegment> timedSegments; // word/sentence timings for SRT

  // v1.6.0 additions (schema v5)
  final List<StoredBookmark> bookmarks; // timestamped flags dropped while recording
  final String? folderId; // folder (v1.6.0 colored folders); null = بدون پوشه

  const TranscriptionRecord({
    this.id,
    required this.text,
    required this.createdAtMs,
    this.durationMs = 0,
    this.modelId,
    this.language = 'fa',
    this.audioPath,
    this.source,
    this.rtf,
    this.starred = false,
    this.richContent,
    this.summary,
    this.translation,
    this.segments = const [],
    this.title,
    this.pinned = false,
    this.timedSegments = const [],
    this.bookmarks = const [],
    this.folderId,
  });

  /// Display title: explicit title, else the first line of the transcript.
  String get displayTitle {
    final t = title?.trim() ?? '';
    if (t.isNotEmpty) return t;
    final firstLine = text.trim().split(RegExp(r'\r?\n')).firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
    final line = firstLine.trim();
    if (line.length <= 60) return line;
    return '${line.substring(0, 60)}…';
  }

  TranscriptionRecord copyWith({
    int? id,
    String? text,
    int? createdAtMs,
    int? durationMs,
    String? modelId,
    String? language,
    String? audioPath,
    String? source,
    double? rtf,
    bool? starred,
    String? richContent,
    String? summary,
    String? translation,
    List<StoredTranscriptSegment>? segments,
    String? title,
    bool clearTitle = false,
    bool? pinned,
    List<StoredTimedSegment>? timedSegments,
    List<StoredBookmark>? bookmarks,
    String? folderId,
    bool clearFolder = false,
    bool clearAudio = false,
  }) {
    return TranscriptionRecord(
      id: id ?? this.id,
      text: text ?? this.text,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      durationMs: durationMs ?? this.durationMs,
      modelId: modelId ?? this.modelId,
      language: language ?? this.language,
      audioPath: clearAudio ? null : (audioPath ?? this.audioPath),
      source: source ?? this.source,
      rtf: rtf ?? this.rtf,
      starred: starred ?? this.starred,
      richContent: richContent ?? this.richContent,
      summary: summary ?? this.summary,
      translation: translation ?? this.translation,
      segments: segments ?? this.segments,
      title: clearTitle ? null : (title ?? this.title),
      pinned: pinned ?? this.pinned,
      timedSegments: timedSegments ?? this.timedSegments,
      bookmarks: bookmarks ?? this.bookmarks,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
    );
  }

  String get _segmentsJson => segments.isEmpty
      ? ''
      : jsonEncode([for (final s in segments) s.toJson()]);

  static List<StoredTranscriptSegment> _parseSegments(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map) StoredTranscriptSegment.fromJson(item.cast<String, Object?>()),
        ];
      }
    } catch (_) {}
    return const [];
  }

  static List<StoredTimedSegment> _parseTimedSegments(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map) StoredTimedSegment.fromJson(item.cast<String, Object?>()),
        ];
      }
    } catch (_) {}
    return const [];
  }

  static List<StoredBookmark> _parseBookmarks(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [
          for (final item in decoded)
            if (item is Map) StoredBookmark.fromJson(item.cast<String, Object?>()),
        ];
      }
    } catch (_) {}
    return const [];
  }

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'text': text,
        'created_at': createdAtMs,
        'duration_ms': durationMs,
        'model_id': modelId,
        'language': language,
        'audio_path': audioPath,
        'source': source,
        'rtf': rtf,
        'starred': starred ? 1 : 0,
        'rich_content': richContent,
        'summary': summary,
        'translation': translation,
        'segments_json': segments.isEmpty ? null : _segmentsJson,
        'title': (title?.trim().isEmpty ?? true) ? null : title!.trim(),
        'pinned': pinned ? 1 : 0,
        'timed_segments_json': timedSegments.isEmpty
            ? null
            : jsonEncode([for (final s in timedSegments) s.toJson()]),
        'bookmarks_json': bookmarks.isEmpty ? null : jsonEncode([for (final b in bookmarks) b.toJson()]),
        'folder_id': folderId,
      };

  factory TranscriptionRecord.fromRow(Map<String, Object?> row) {
    return TranscriptionRecord(
      id: row['id'] as int?,
      text: (row['text'] as String?) ?? '',
      createdAtMs: (row['created_at'] as int?) ?? 0,
      durationMs: (row['duration_ms'] as int?) ?? 0,
      modelId: row['model_id'] as String?,
      language: (row['language'] as String?) ?? 'fa',
      audioPath: row['audio_path'] as String?,
      source: row['source'] as String?,
      rtf: (row['rtf'] as num?)?.toDouble(),
      starred: (row['starred'] as num?)?.toInt() == 1,
      richContent: row['rich_content'] as String?,
      summary: row['summary'] as String?,
      translation: row['translation'] as String?,
      segments: _parseSegments(row['segments_json']),
      title: row['title'] as String?,
      pinned: (row['pinned'] as num?)?.toInt() == 1,
      timedSegments: _parseTimedSegments(row['timed_segments_json']),
      bookmarks: _parseBookmarks(row['bookmarks_json']),
      folderId: row['folder_id'] as String?,
    );
  }

  Map<String, Object?> toJson() => toRow();

  factory TranscriptionRecord.fromJson(Map<String, Object?> json) => TranscriptionRecord.fromRow(json);
}

class InstalledModel {
  final String id;
  final String displayName;
  final String path;
  final String format; // ModelFormat.name (gguf, ggml, onnx, vosk, ...)
  final String runtime; // ModelRuntime.name
  final int sizeBytes;
  final String? quantization;
  final String? language;
  final String? sourceRepo;
  final int installedAtMs;
  final bool selected;
  final double? lastRtf;
  final bool supported;

  const InstalledModel({
    required this.id,
    required this.displayName,
    required this.path,
    required this.format,
    required this.runtime,
    required this.sizeBytes,
    this.quantization,
    this.language,
    this.sourceRepo,
    required this.installedAtMs,
    this.selected = false,
    this.lastRtf,
    this.supported = true,
  });

  InstalledModel copyWith({
    String? id,
    String? displayName,
    String? path,
    String? format,
    String? runtime,
    int? sizeBytes,
    String? quantization,
    String? language,
    String? sourceRepo,
    int? installedAtMs,
    bool? selected,
    double? lastRtf,
    bool? supported,
  }) {
    return InstalledModel(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      path: path ?? this.path,
      format: format ?? this.format,
      runtime: runtime ?? this.runtime,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      quantization: quantization ?? this.quantization,
      language: language ?? this.language,
      sourceRepo: sourceRepo ?? this.sourceRepo,
      installedAtMs: installedAtMs ?? this.installedAtMs,
      selected: selected ?? this.selected,
      lastRtf: lastRtf ?? this.lastRtf,
      supported: supported ?? this.supported,
    );
  }

  Map<String, Object?> toRow() => {
        'id': id,
        'display_name': displayName,
        'path': path,
        'format': format,
        'runtime': runtime,
        'size_bytes': sizeBytes,
        'quantization': quantization,
        'language': language,
        'source_repo': sourceRepo,
        'installed_at': installedAtMs,
        'selected': selected ? 1 : 0,
        'last_rtf': lastRtf,
        'supported': supported ? 1 : 0,
      };

  factory InstalledModel.fromRow(Map<String, Object?> row) {
    return InstalledModel(
      id: (row['id'] as String?) ?? '',
      displayName: (row['display_name'] as String?) ?? '',
      path: (row['path'] as String?) ?? '',
      format: (row['format'] as String?) ?? 'unknown',
      runtime: (row['runtime'] as String?) ?? 'none',
      sizeBytes: (row['size_bytes'] as int?) ?? 0,
      quantization: row['quantization'] as String?,
      language: row['language'] as String?,
      sourceRepo: row['source_repo'] as String?,
      installedAtMs: (row['installed_at'] as int?) ?? 0,
      selected: (row['selected'] as int? ?? 0) == 1,
      lastRtf: (row['last_rtf'] as num?)?.toDouble(),
      supported: (row['supported'] as int? ?? 1) == 1,
    );
  }

  Map<String, Object?> toJson() => toRow();
  factory InstalledModel.fromJson(Map<String, Object?> json) => InstalledModel.fromRow(json);
}

class DictionaryEntry {
  final int? id;
  final String spoken;
  final String replacement;
  final String kind; // 'phrase' | 'phonetic'
  final bool enabled;
  final bool isCustom;
  final String? packId;

  /// v2.1.1: id of the imported dictionary file this rule belongs to
  /// (`null` for single rules added by hand / glossary / learned rules).
  final int? sourceId;

  const DictionaryEntry({
    this.id,
    required this.spoken,
    required this.replacement,
    this.kind = 'phonetic',
    this.enabled = true,
    this.isCustom = true,
    this.packId,
    this.sourceId,
  });

  DictionaryEntry copyWith({
    int? id,
    String? spoken,
    String? replacement,
    String? kind,
    bool? enabled,
    bool? isCustom,
    String? packId,
    int? sourceId,
  }) {
    return DictionaryEntry(
      id: id ?? this.id,
      spoken: spoken ?? this.spoken,
      replacement: replacement ?? this.replacement,
      kind: kind ?? this.kind,
      enabled: enabled ?? this.enabled,
      isCustom: isCustom ?? this.isCustom,
      packId: packId ?? this.packId,
      sourceId: sourceId ?? this.sourceId,
    );
  }

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'spoken': spoken,
        'replacement': replacement,
        'kind': kind,
        'enabled': enabled ? 1 : 0,
        'is_custom': isCustom ? 1 : 0,
        'pack_id': packId,
        'source_id': sourceId,
      };

  factory DictionaryEntry.fromRow(Map<String, Object?> row) {
    return DictionaryEntry(
      id: row['id'] as int?,
      spoken: (row['spoken'] as String?) ?? '',
      replacement: (row['replacement'] as String?) ?? '',
      kind: (row['kind'] as String?) ?? 'phonetic',
      enabled: (row['enabled'] as int? ?? 1) == 1,
      isCustom: (row['is_custom'] as int? ?? 1) == 1,
      packId: row['pack_id'] as String?,
      sourceId: row['source_id'] as int?,
    );
  }

  Map<String, Object?> toJson() => toRow();
  factory DictionaryEntry.fromJson(Map<String, Object?> json) => DictionaryEntry.fromRow(json);
}

/// v2.1.1: one imported dictionary file (e.g. a 2 MiB `.txt` word list).
///
/// The rules themselves live in the `dictionary` table with `source_id` set, and
/// the UI shows one card per source (name, count, size, on/off switch, delete)
/// instead of listing tens of thousands of words.
class DictionarySource {
  final int? id;
  final String name;
  final String? path;
  final bool enabled;
  final int entryCount;
  final int byteSize;
  final int importedAtMs;

  const DictionarySource({
    this.id,
    required this.name,
    this.path,
    this.enabled = true,
    this.entryCount = 0,
    this.byteSize = 0,
    this.importedAtMs = 0,
  });

  DictionarySource copyWith({
    int? id,
    String? name,
    String? path,
    bool? enabled,
    int? entryCount,
    int? byteSize,
    int? importedAtMs,
  }) {
    return DictionarySource(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      enabled: enabled ?? this.enabled,
      entryCount: entryCount ?? this.entryCount,
      byteSize: byteSize ?? this.byteSize,
      importedAtMs: importedAtMs ?? this.importedAtMs,
    );
  }

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'name': name,
        'path': path,
        'enabled': enabled ? 1 : 0,
        'entry_count': entryCount,
        'byte_size': byteSize,
        'imported_at': importedAtMs,
      };

  factory DictionarySource.fromRow(Map<String, Object?> row) {
    return DictionarySource(
      id: row['id'] as int?,
      name: (row['name'] as String?) ?? '',
      path: row['path'] as String?,
      enabled: (row['enabled'] as int? ?? 1) == 1,
      entryCount: (row['entry_count'] as int? ?? 0),
      byteSize: (row['byte_size'] as int? ?? 0),
      importedAtMs: (row['imported_at'] as int? ?? 0),
    );
  }
}

class Snippet {
  final int? id;
  final String trigger;
  final String expansion;
  final bool enabled;

  const Snippet({
    this.id,
    required this.trigger,
    required this.expansion,
    this.enabled = true,
  });

  Snippet copyWith({int? id, String? trigger, String? expansion, bool? enabled}) {
    return Snippet(
      id: id ?? this.id,
      trigger: trigger ?? this.trigger,
      expansion: expansion ?? this.expansion,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'trigger': trigger,
        'expansion': expansion,
        'enabled': enabled ? 1 : 0,
      };

  factory Snippet.fromRow(Map<String, Object?> row) {
    return Snippet(
      id: row['id'] as int?,
      trigger: (row['trigger'] as String?) ?? '',
      expansion: (row['expansion'] as String?) ?? '',
      enabled: (row['enabled'] as int? ?? 1) == 1,
    );
  }

  Map<String, Object?> toJson() => toRow();
  factory Snippet.fromJson(Map<String, Object?> json) => Snippet.fromRow(json);
}

/// All user settings, persisted as one JSON document in the `settings` table.
class AppSettings {
  // Appearance
  final String themeMode; // system | dark | light

  // Language & post-processing
  final String languageMode; // auto | codeSwitch | persian | english
  final List<String> enabledPacks;
  final bool zwnjFixer;
  final bool voiceCommands;
  final bool fillerRemoval;
  final bool snippetExpansion;
  final bool bidiSpacing;
  final bool normalizeArabicChars;
  final bool customDictionaryEnabled;
  final bool initialPromptEnabled;
  final String initialPromptExtra;

  // Engine
  final String? selectedModelId;
  final int threads;
  final int beamSize;
  final double temperature;
  final int maxContext;

  // v2.1.1: Lombalo bilingual one-tap mode (Persian + English context terms).
  // While enabled, the snapshot fields hold the user's previous settings so
  // switching it off restores them exactly (survives app restarts).
  final bool lombaloBilingualEnabled;
  final String? lombaloPrevModelId;
  final String? lombaloPrevLanguageMode;
  final int? lombaloPrevBeamSize;
  final bool? lombaloPrevTinylidEnabled;
  final double? lombaloPrevContextScore;
  final bool? lombaloPrevContextBiasEnabled;

  /// v2.1.1: TinyASR tinylid code-switching in auto/mixed modes (default on,
  /// matching the previous behaviour) and optional context biasing outside the
  /// Lombalo mode (default off, score in `0..7.0`).
  final bool tinyAsrTinylidEnabled;
  final bool tinyAsrContextBiasEnabled;
  final double tinyAsrContextScore;

  /// v2.2.0: Smart Mixed Persian + English (Dictagram-style) for the official
  /// `fa.tzf` judge pack: script-aware language choice, English companion
  /// second ear and gap filling. Default on — only used when `fa.tzf` is the
  /// selected TinyASR model (and the Lombalo mode is off).
  final bool smartMixedEnabled;

  // Audio / VAD / streaming
  final bool vadEnabled;
  final double vadThreshold;
  final int vadSilenceMs;
  final int streamingStepMs;
  final int streamingWindowMs;
  final bool autoFinalizeOnSilence;
  final bool keepAudio;

  /// v1.5.0 «تقویت صدای ضعیف» — legacy flag kept for JSON/backup compatibility.
  /// v1.6.0: superseded by [micSensitivity]; default is OFF and it no longer
  /// drives the VAD or the gain (the sensitivity slider does).
  final bool quietBoost;

  /// v1.6.0 microphone sensitivity slider: 0.2 … 2.0, default 1.0 =
  /// «استاندارد» (gentle ≤6 dB pre-ASR gain, normal VAD threshold).
  final double micSensitivity;

  /// v1.6.0 smart Persian number / time / currency formatting post-pass.
  final bool smartFormatting;

  /// v1.6.0 automatic paragraph breaks for long transcripts.
  final bool autoParagraphing;

  /// v1.6.0 light noise reduction for noisy environments (cafe / street / car).
  final bool noiseReduction;

  /// v1.6.0 «فارسی بگو، انگلیسی تحویل بگیر» — cloud translate mode.
  final bool translateToEnglish;

  /// v1.7.0: offline post-pass that restores unambiguous English tech/brand
  /// loanwords written in Persian script back to Latin (فلاتر → Flutter).
  /// Default ON and only applied in auto / فارسی+انگلیسی modes.
  final bool restoreEnglishTerms;

  /// v1.7.0: optional cloud chat second pass that restores *any* spoken
  /// English word written in Persian script (needs a cloud chat provider).
  final bool bilingualCloudPolish;

  // Floating bubble (FloatingBubbleService overlay; always on screen)
  // Kept for backup/JSON compatibility: anything other than 'always' falls
  // back to 'always' (the old 'auto' accessibility mode was removed in 1.1.3).
  final String bubbleMode;
  final bool volumeButtonToggle;

  // Onboarding
  final bool tutorialDone;

  // Hugging Face & network
  final String hfToken;
  final String hfEndpoint;
  final String proxyUrl;

  // Optional local LLM refiner
  final bool llmEnabled;
  final String llmEndpoint;
  final String llmModel;
  final String llmTone; // neutral | formal | casual | code
  final String llmPromptExtra;

  // Privacy
  final bool saveHistory;

  // v2.0.0: audio retention, separate audio deletion and encryption at rest.
  /// When false, recordings still transcribe but **no audio file is persisted**
  /// in history (`audio_path = null`). Default true.
  final bool saveHistoryAudio;

  /// AES-256-GCM encryption of history audio files (`VAAU1` / `.vaenc`).
  /// Default true; legacy `.wav` files keep working transparently.
  final bool encryptHistoryAudio;

  /// Time-based history retention cleanup (default OFF).
  final bool retentionEnabled;

  /// Retention age in days (presets 7/14/30/60/90 or any integer ≥ 1).
  final int retentionDays;

  /// Retention target: `audio` (only audio files, text kept — safe default) or
  /// `all` (audio + full transcript text deleted).
  final String retentionTarget;

  /// Pinned notes are skipped by retention cleanup (default true).
  final bool retentionSkipPinned;

  // v2.0.0: desktop integration settings (ignored on Android).
  /// Selected desktop microphone device id (null = system default).
  final String? desktopMicDeviceId;

  /// Master switch for desktop microphone capture.
  final bool desktopMicEnabled;

  /// Text injection policy on desktop:
  /// `auto` | `direct` | `clipboardPaste` | `clipboardOnly`.
  final String textInjectionMode;

  /// Global dictation hotkey on desktop (default `Ctrl+Shift+Space`).
  final String desktopHotkey;

  /// Registers the OS-wide hotkey on desktop (default true).
  final bool desktopHotkeyEnabled;

  /// Shows the native always-on-top floating pill while dictating (desktop).
  final bool desktopPillEnabled;

  // v2.1.0: desktop dictation refinements.
  /// Global hotkey behaviour: `toggle` (press to start, press again to stop) or
  /// `pushToTalk` (hold to talk, release to stop). Default `toggle`.
  final String desktopHotkeyMode;

  /// When the transcript is typed into the active field on desktop:
  /// `end` (insert the full text after recording stops) or `live` (type the
  /// appended text pieces while speaking). Default `end`.
  final String desktopTypingMode;

  /// Seconds the floating capsule stays visible after recording stops
  /// (`done` state); default 10 seconds (clamped 1..300).
  final int desktopPillAutoHideSeconds;

  /// Launch VoiceAccept automatically with Windows/Linux desktop session
  /// (HKCU Run key on Windows, XDG autostart file on Linux). Default OFF.
  final bool desktopStartWithWindows;

  /// v2.1.0: optional continuous listening wake-word mode (desktop).
  /// Default OFF; when enabled and a local model is ready, hearing the wake
  /// phrase starts recording + dictation automatically.
  final bool wakeWordEnabled;

  /// Wake phrase (default `voice accept`). Persian «ویس اکسپت» is accepted as
  /// an equivalent alias for the default phrase.
  final String wakeWordPhrase;

  // v2.0.1: in-app auto-update (Android / Windows / Linux).
  /// Checks GitHub Releases on startup (non-blocking, silent when offline).
  final bool updateCheckOnStartup;

  /// When true a found update is downloaded, verified and applied
  /// automatically; when false the update is only reported in Settings.
  final bool updateAutoApply;

  // v1.4.0: editor typography, optional cloud STT/chat selection, editable
  // punctuation voice commands, and last offline model for auto-fallback.
  final String editorFontSize; // small | medium | large
  final String cloudProviderId; // openai | groq | deepgram | gemini | custom
  final String cloudModel;
  final String cloudBaseUrl;
  final String cloudChatProviderId;
  final String cloudChatModel;
  final List<String> voiceCommandRules; // "گفتار=>جایگزین"
  final String? lastOfflineModelId;

  const AppSettings({
    this.themeMode = 'dark',
    this.languageMode = 'codeSwitch',
    this.enabledPacks = const ['software_devops'],
    this.zwnjFixer = true,
    // Lightweight punctuation commands are optional and opt-in (v1.4.0).
    this.voiceCommands = false,
    this.fillerRemoval = true,
    this.snippetExpansion = true,
    this.bidiSpacing = true,
    this.normalizeArabicChars = true,
    this.customDictionaryEnabled = true,
    this.initialPromptEnabled = true,
    this.initialPromptExtra = '',
    this.selectedModelId,
    this.threads = 4,
    this.beamSize = 1,
    this.temperature = 0.0,
    this.maxContext = 0,
    this.lombaloBilingualEnabled = false,
    this.lombaloPrevModelId,
    this.lombaloPrevLanguageMode,
    this.lombaloPrevBeamSize,
    this.lombaloPrevTinylidEnabled,
    this.lombaloPrevContextScore,
    this.lombaloPrevContextBiasEnabled,
    this.tinyAsrTinylidEnabled = true,
    this.tinyAsrContextBiasEnabled = false,
    this.tinyAsrContextScore = 1.5,
    this.smartMixedEnabled = true,
    this.vadEnabled = true,
    this.vadThreshold = 0.018,
    this.vadSilenceMs = 700,
    this.streamingStepMs = 900,
    this.streamingWindowMs = 8000,
    this.autoFinalizeOnSilence = false,
    this.keepAudio = true,
    this.quietBoost = false,
    this.micSensitivity = 1.0,
    this.smartFormatting = true,
    this.autoParagraphing = true,
    this.noiseReduction = false,
    this.translateToEnglish = false,
    this.restoreEnglishTerms = true,
    this.bilingualCloudPolish = false,
    this.bubbleMode = 'always',
    this.volumeButtonToggle = false,
    this.tutorialDone = true,
    this.hfToken = '',
    this.hfEndpoint = 'https://huggingface.co',
    this.proxyUrl = '',
    this.llmEnabled = false,
    this.llmEndpoint = 'http://127.0.0.1:11434',
    this.llmModel = '',
    this.llmTone = 'neutral',
    this.llmPromptExtra = '',
    this.saveHistory = true,
    this.saveHistoryAudio = true,
    this.encryptHistoryAudio = true,
    this.retentionEnabled = false,
    this.retentionDays = 30,
    this.retentionTarget = 'audio',
    this.retentionSkipPinned = true,
    this.desktopMicDeviceId,
    this.desktopMicEnabled = true,
    this.textInjectionMode = 'auto',
    this.desktopHotkey = 'Ctrl+Shift+Space',
    this.desktopHotkeyEnabled = true,
    this.desktopPillEnabled = true,
    this.desktopHotkeyMode = 'toggle',
    this.desktopTypingMode = 'end',
    this.desktopPillAutoHideSeconds = 10,
    this.desktopStartWithWindows = false,
    this.wakeWordEnabled = false,
    this.wakeWordPhrase = 'voice accept',
    this.updateCheckOnStartup = false,
    this.updateAutoApply = false,
    this.editorFontSize = 'medium',
    this.cloudProviderId = '',
    this.cloudModel = '',
    this.cloudBaseUrl = '',
    this.cloudChatProviderId = '',
    this.cloudChatModel = '',
    this.voiceCommandRules = const [],
    this.lastOfflineModelId,
  });

  AppSettings copyWith({
    String? themeMode,
    String? languageMode,
    List<String>? enabledPacks,
    bool? zwnjFixer,
    bool? voiceCommands,
    bool? fillerRemoval,
    bool? snippetExpansion,
    bool? bidiSpacing,
    bool? normalizeArabicChars,
    bool? customDictionaryEnabled,
    bool? initialPromptEnabled,
    String? initialPromptExtra,
    String? selectedModelId,
    bool clearSelectedModel = false,
    int? threads,
    int? beamSize,
    double? temperature,
    int? maxContext,
    bool? lombaloBilingualEnabled,
    String? lombaloPrevModelId,
    bool clearLombaloPrevModel = false,
    String? lombaloPrevLanguageMode,
    int? lombaloPrevBeamSize,
    bool? lombaloPrevTinylidEnabled,
    double? lombaloPrevContextScore,
    bool? lombaloPrevContextBiasEnabled,
    bool? tinyAsrTinylidEnabled,
    bool? tinyAsrContextBiasEnabled,
    double? tinyAsrContextScore,
    bool? smartMixedEnabled,
    bool? vadEnabled,
    double? vadThreshold,
    int? vadSilenceMs,
    int? streamingStepMs,
    int? streamingWindowMs,
    bool? autoFinalizeOnSilence,
    bool? keepAudio,
    bool? quietBoost,
    double? micSensitivity,
    bool? smartFormatting,
    bool? autoParagraphing,
    bool? noiseReduction,
    bool? translateToEnglish,
    bool? restoreEnglishTerms,
    bool? bilingualCloudPolish,
    String? bubbleMode,
    bool? volumeButtonToggle,
    bool? tutorialDone,
    String? hfToken,
    String? hfEndpoint,
    String? proxyUrl,
    bool? llmEnabled,
    String? llmEndpoint,
    String? llmModel,
    String? llmTone,
    String? llmPromptExtra,
    bool? saveHistory,
    bool? saveHistoryAudio,
    bool? encryptHistoryAudio,
    bool? retentionEnabled,
    int? retentionDays,
    String? retentionTarget,
    bool? retentionSkipPinned,
    String? desktopMicDeviceId,
    bool clearDesktopMicDevice = false,
    bool? desktopMicEnabled,
    String? textInjectionMode,
    String? desktopHotkey,
    bool? desktopHotkeyEnabled,
    bool? desktopPillEnabled,
    String? desktopHotkeyMode,
    String? desktopTypingMode,
    int? desktopPillAutoHideSeconds,
    bool? desktopStartWithWindows,
    bool? wakeWordEnabled,
    String? wakeWordPhrase,
    bool? updateCheckOnStartup,
    bool? updateAutoApply,
    String? editorFontSize,
    String? cloudProviderId,
    String? cloudModel,
    String? cloudBaseUrl,
    String? cloudChatProviderId,
    String? cloudChatModel,
    List<String>? voiceCommandRules,
    String? lastOfflineModelId,
    bool clearLastOfflineModel = false,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      languageMode: languageMode ?? this.languageMode,
      enabledPacks: enabledPacks ?? this.enabledPacks,
      zwnjFixer: zwnjFixer ?? this.zwnjFixer,
      voiceCommands: voiceCommands ?? this.voiceCommands,
      fillerRemoval: fillerRemoval ?? this.fillerRemoval,
      snippetExpansion: snippetExpansion ?? this.snippetExpansion,
      bidiSpacing: bidiSpacing ?? this.bidiSpacing,
      normalizeArabicChars: normalizeArabicChars ?? this.normalizeArabicChars,
      customDictionaryEnabled: customDictionaryEnabled ?? this.customDictionaryEnabled,
      initialPromptEnabled: initialPromptEnabled ?? this.initialPromptEnabled,
      initialPromptExtra: initialPromptExtra ?? this.initialPromptExtra,
      selectedModelId: clearSelectedModel ? null : (selectedModelId ?? this.selectedModelId),
      threads: threads ?? this.threads,
      beamSize: beamSize ?? this.beamSize,
      temperature: temperature ?? this.temperature,
      maxContext: maxContext ?? this.maxContext,
      lombaloBilingualEnabled: lombaloBilingualEnabled ?? this.lombaloBilingualEnabled,
      lombaloPrevModelId:
          clearLombaloPrevModel ? null : (lombaloPrevModelId ?? this.lombaloPrevModelId),
      lombaloPrevLanguageMode: lombaloPrevLanguageMode ?? this.lombaloPrevLanguageMode,
      lombaloPrevBeamSize: lombaloPrevBeamSize ?? this.lombaloPrevBeamSize,
      lombaloPrevTinylidEnabled: lombaloPrevTinylidEnabled ?? this.lombaloPrevTinylidEnabled,
      lombaloPrevContextScore: lombaloPrevContextScore ?? this.lombaloPrevContextScore,
      lombaloPrevContextBiasEnabled:
          lombaloPrevContextBiasEnabled ?? this.lombaloPrevContextBiasEnabled,
      tinyAsrTinylidEnabled: tinyAsrTinylidEnabled ?? this.tinyAsrTinylidEnabled,
      tinyAsrContextBiasEnabled: tinyAsrContextBiasEnabled ?? this.tinyAsrContextBiasEnabled,
      tinyAsrContextScore: tinyAsrContextScore ?? this.tinyAsrContextScore,
      smartMixedEnabled: smartMixedEnabled ?? this.smartMixedEnabled,
      vadEnabled: vadEnabled ?? this.vadEnabled,
      vadThreshold: vadThreshold ?? this.vadThreshold,
      vadSilenceMs: vadSilenceMs ?? this.vadSilenceMs,
      streamingStepMs: streamingStepMs ?? this.streamingStepMs,
      streamingWindowMs: streamingWindowMs ?? this.streamingWindowMs,
      autoFinalizeOnSilence: autoFinalizeOnSilence ?? this.autoFinalizeOnSilence,
      keepAudio: keepAudio ?? this.keepAudio,
      quietBoost: quietBoost ?? this.quietBoost,
      micSensitivity: micSensitivity ?? this.micSensitivity,
      smartFormatting: smartFormatting ?? this.smartFormatting,
      autoParagraphing: autoParagraphing ?? this.autoParagraphing,
      noiseReduction: noiseReduction ?? this.noiseReduction,
      translateToEnglish: translateToEnglish ?? this.translateToEnglish,
      restoreEnglishTerms: restoreEnglishTerms ?? this.restoreEnglishTerms,
      bilingualCloudPolish: bilingualCloudPolish ?? this.bilingualCloudPolish,
      bubbleMode: bubbleMode ?? this.bubbleMode,
      volumeButtonToggle: volumeButtonToggle ?? this.volumeButtonToggle,
      tutorialDone: tutorialDone ?? this.tutorialDone,
      hfToken: hfToken ?? this.hfToken,
      hfEndpoint: hfEndpoint ?? this.hfEndpoint,
      proxyUrl: proxyUrl ?? this.proxyUrl,
      llmEnabled: llmEnabled ?? this.llmEnabled,
      llmEndpoint: llmEndpoint ?? this.llmEndpoint,
      llmModel: llmModel ?? this.llmModel,
      llmTone: llmTone ?? this.llmTone,
      llmPromptExtra: llmPromptExtra ?? this.llmPromptExtra,
      saveHistory: saveHistory ?? this.saveHistory,
      saveHistoryAudio: saveHistoryAudio ?? this.saveHistoryAudio,
      encryptHistoryAudio: encryptHistoryAudio ?? this.encryptHistoryAudio,
      retentionEnabled: retentionEnabled ?? this.retentionEnabled,
      retentionDays: (retentionDays ?? this.retentionDays).clamp(1, 3650),
      retentionTarget: retentionTarget ?? this.retentionTarget,
      retentionSkipPinned: retentionSkipPinned ?? this.retentionSkipPinned,
      desktopMicDeviceId: clearDesktopMicDevice
          ? null
          : (desktopMicDeviceId ?? this.desktopMicDeviceId),
      desktopMicEnabled: desktopMicEnabled ?? this.desktopMicEnabled,
      textInjectionMode: textInjectionMode ?? this.textInjectionMode,
      desktopHotkey: desktopHotkey ?? this.desktopHotkey,
      desktopHotkeyEnabled: desktopHotkeyEnabled ?? this.desktopHotkeyEnabled,
      desktopPillEnabled: desktopPillEnabled ?? this.desktopPillEnabled,
      desktopHotkeyMode: desktopHotkeyMode ?? this.desktopHotkeyMode,
      desktopTypingMode: desktopTypingMode ?? this.desktopTypingMode,
      desktopPillAutoHideSeconds:
          (desktopPillAutoHideSeconds ?? this.desktopPillAutoHideSeconds).clamp(1, 300),
      desktopStartWithWindows: desktopStartWithWindows ?? this.desktopStartWithWindows,
      wakeWordEnabled: wakeWordEnabled ?? this.wakeWordEnabled,
      wakeWordPhrase: (wakeWordPhrase ?? this.wakeWordPhrase).trim().isEmpty
          ? this.wakeWordPhrase
          : (wakeWordPhrase ?? this.wakeWordPhrase).trim(),
      updateCheckOnStartup: updateCheckOnStartup ?? this.updateCheckOnStartup,
      updateAutoApply: updateAutoApply ?? this.updateAutoApply,
      editorFontSize: editorFontSize ?? this.editorFontSize,
      cloudProviderId: cloudProviderId ?? this.cloudProviderId,
      cloudModel: cloudModel ?? this.cloudModel,
      cloudBaseUrl: cloudBaseUrl ?? this.cloudBaseUrl,
      cloudChatProviderId: cloudChatProviderId ?? this.cloudChatProviderId,
      cloudChatModel: cloudChatModel ?? this.cloudChatModel,
      voiceCommandRules: voiceCommandRules ?? this.voiceCommandRules,
      lastOfflineModelId: clearLastOfflineModel
          ? null
          : (lastOfflineModelId ?? this.lastOfflineModelId),
    );
  }

  Map<String, Object?> toJson() => {
        'themeMode': themeMode,
        'languageMode': languageMode,
        'enabledPacks': enabledPacks,
        'zwnjFixer': zwnjFixer,
        'voiceCommands': voiceCommands,
        'fillerRemoval': fillerRemoval,
        'snippetExpansion': snippetExpansion,
        'bidiSpacing': bidiSpacing,
        'normalizeArabicChars': normalizeArabicChars,
        'customDictionaryEnabled': customDictionaryEnabled,
        'initialPromptEnabled': initialPromptEnabled,
        'initialPromptExtra': initialPromptExtra,
        'selectedModelId': selectedModelId,
        'threads': threads,
        'beamSize': beamSize,
        'temperature': temperature,
        'maxContext': maxContext,
        'lombaloBilingualEnabled': lombaloBilingualEnabled,
        'lombaloPrevModelId': lombaloPrevModelId,
        'lombaloPrevLanguageMode': lombaloPrevLanguageMode,
        'lombaloPrevBeamSize': lombaloPrevBeamSize,
        'lombaloPrevTinylidEnabled': lombaloPrevTinylidEnabled,
        'lombaloPrevContextScore': lombaloPrevContextScore,
        'lombaloPrevContextBiasEnabled': lombaloPrevContextBiasEnabled,
        'tinyAsrTinylidEnabled': tinyAsrTinylidEnabled,
        'tinyAsrContextBiasEnabled': tinyAsrContextBiasEnabled,
        'tinyAsrContextScore': tinyAsrContextScore,
        'smartMixedEnabled': smartMixedEnabled,
        'vadEnabled': vadEnabled,
        'vadThreshold': vadThreshold,
        'vadSilenceMs': vadSilenceMs,
        'streamingStepMs': streamingStepMs,
        'streamingWindowMs': streamingWindowMs,
        'autoFinalizeOnSilence': autoFinalizeOnSilence,
        'keepAudio': keepAudio,
        'quietBoost': quietBoost,
        'micSensitivity': micSensitivity,
        'smartFormatting': smartFormatting,
        'autoParagraphing': autoParagraphing,
        'noiseReduction': noiseReduction,
        'translateToEnglish': translateToEnglish,
        'restoreEnglishTerms': restoreEnglishTerms,
        'bilingualCloudPolish': bilingualCloudPolish,
        'bubbleMode': bubbleMode,
        'volumeButtonToggle': volumeButtonToggle,
        'tutorialDone': tutorialDone,
        'hfToken': hfToken,
        'hfEndpoint': hfEndpoint,
        'proxyUrl': proxyUrl,
        'llmEnabled': llmEnabled,
        'llmEndpoint': llmEndpoint,
        'llmModel': llmModel,
        'llmTone': llmTone,
        'llmPromptExtra': llmPromptExtra,
        'saveHistory': saveHistory,
        'saveHistoryAudio': saveHistoryAudio,
        'encryptHistoryAudio': encryptHistoryAudio,
        'retentionEnabled': retentionEnabled,
        'retentionDays': retentionDays,
        'retentionTarget': retentionTarget,
        'retentionSkipPinned': retentionSkipPinned,
        'desktopMicDeviceId': desktopMicDeviceId,
        'desktopMicEnabled': desktopMicEnabled,
        'textInjectionMode': textInjectionMode,
        'desktopHotkey': desktopHotkey,
        'desktopHotkeyEnabled': desktopHotkeyEnabled,
        'desktopPillEnabled': desktopPillEnabled,
        'desktopHotkeyMode': desktopHotkeyMode,
        'desktopTypingMode': desktopTypingMode,
        'desktopPillAutoHideSeconds': desktopPillAutoHideSeconds,
        'desktopStartWithWindows': desktopStartWithWindows,
        'wakeWordEnabled': wakeWordEnabled,
        'wakeWordPhrase': wakeWordPhrase,
        'updateCheckOnStartup': updateCheckOnStartup,
        'updateAutoApply': updateAutoApply,
        'editorFontSize': editorFontSize,
        'cloudProviderId': cloudProviderId,
        'cloudModel': cloudModel,
        'cloudBaseUrl': cloudBaseUrl,
        'cloudChatProviderId': cloudChatProviderId,
        'cloudChatModel': cloudChatModel,
        'voiceCommandRules': voiceCommandRules,
        'lastOfflineModelId': lastOfflineModelId,
      };

  static T _enumValue<T>(Object? value, List<T> values, T fallback) {
    for (final v in values) {
      if (v.toString() == value?.toString()) return v;
    }
    return fallback;
  }

  static bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;
  static int _int(Object? v, int fallback) => v is num ? v.toInt() : fallback;
  static double _double(Object? v, double fallback) => v is num ? v.toDouble() : fallback;
  static String _str(Object? v, String fallback) => v is String ? v : fallback;

  factory AppSettings.fromJson(Map<String, Object?> json) {
    const d = AppSettings();
    return AppSettings(
      themeMode: _enumValue(json['themeMode'], const ['system', 'dark', 'light'], d.themeMode),
      languageMode: _enumValue(
          json['languageMode'], const ['auto', 'codeSwitch', 'persian', 'english'], d.languageMode),
      enabledPacks: (json['enabledPacks'] is List)
          ? (json['enabledPacks'] as List).whereType<String>().toList()
          : d.enabledPacks,
      zwnjFixer: _bool(json['zwnjFixer'], d.zwnjFixer),
      voiceCommands: _bool(json['voiceCommands'], d.voiceCommands),
      fillerRemoval: _bool(json['fillerRemoval'], d.fillerRemoval),
      snippetExpansion: _bool(json['snippetExpansion'], d.snippetExpansion),
      bidiSpacing: _bool(json['bidiSpacing'], d.bidiSpacing),
      normalizeArabicChars: _bool(json['normalizeArabicChars'], d.normalizeArabicChars),
      customDictionaryEnabled: _bool(json['customDictionaryEnabled'], d.customDictionaryEnabled),
      initialPromptEnabled: _bool(json['initialPromptEnabled'], d.initialPromptEnabled),
      initialPromptExtra: _str(json['initialPromptExtra'], d.initialPromptExtra),
      selectedModelId: json['selectedModelId'] as String?,
      threads: _int(json['threads'], d.threads).clamp(1, 16),
      beamSize: _int(json['beamSize'], d.beamSize).clamp(1, 8),
      temperature: _double(json['temperature'], d.temperature),
      maxContext: _int(json['maxContext'], d.maxContext),
      lombaloBilingualEnabled: _bool(json['lombaloBilingualEnabled'], d.lombaloBilingualEnabled),
      lombaloPrevModelId: json['lombaloPrevModelId'] as String?,
      lombaloPrevLanguageMode: json['lombaloPrevLanguageMode'] as String?,
      lombaloPrevBeamSize: (json['lombaloPrevBeamSize'] as num?)?.toInt(),
      lombaloPrevTinylidEnabled: json['lombaloPrevTinylidEnabled'] is bool
          ? json['lombaloPrevTinylidEnabled'] as bool
          : null,
      lombaloPrevContextScore: (json['lombaloPrevContextScore'] as num?)?.toDouble(),
      lombaloPrevContextBiasEnabled: json['lombaloPrevContextBiasEnabled'] is bool
          ? json['lombaloPrevContextBiasEnabled'] as bool
          : null,
      tinyAsrTinylidEnabled: _bool(json['tinyAsrTinylidEnabled'], d.tinyAsrTinylidEnabled),
      tinyAsrContextBiasEnabled: _bool(json['tinyAsrContextBiasEnabled'], d.tinyAsrContextBiasEnabled),
      tinyAsrContextScore: _double(json['tinyAsrContextScore'], d.tinyAsrContextScore),
      smartMixedEnabled: _bool(json['smartMixedEnabled'], d.smartMixedEnabled),
      vadEnabled: _bool(json['vadEnabled'], d.vadEnabled),
      vadThreshold: _double(json['vadThreshold'], d.vadThreshold),
      vadSilenceMs: _int(json['vadSilenceMs'], d.vadSilenceMs).clamp(150, 5000),
      streamingStepMs: _int(json['streamingStepMs'], d.streamingStepMs).clamp(300, 3000),
      streamingWindowMs: _int(json['streamingWindowMs'], d.streamingWindowMs).clamp(2000, 20000),
      autoFinalizeOnSilence: _bool(json['autoFinalizeOnSilence'], d.autoFinalizeOnSilence),
      quietBoost: _bool(json['quietBoost'], d.quietBoost),
      // v1.6.0: old saved settings had no micSensitivity (quietBoost was ON by
      // default and made the mic too sensitive) → migrate them to «استاندارد».
      micSensitivity: json['micSensitivity'] is num
          ? _double(json['micSensitivity'], d.micSensitivity).clamp(0.2, 2.0).toDouble()
          : d.micSensitivity,
      smartFormatting: _bool(json['smartFormatting'], d.smartFormatting),
      autoParagraphing: _bool(json['autoParagraphing'], d.autoParagraphing),
      noiseReduction: _bool(json['noiseReduction'], d.noiseReduction),
      translateToEnglish: _bool(json['translateToEnglish'], d.translateToEnglish),
      restoreEnglishTerms: _bool(json['restoreEnglishTerms'], d.restoreEnglishTerms),
      bilingualCloudPolish: _bool(json['bilingualCloudPolish'], d.bilingualCloudPolish),
      // v1.1.3: auto-on-keyboard (accessibility) is gone — legacy 'auto' falls back to 'always'.
      bubbleMode: _enumValue(json['bubbleMode'], const ['always'], d.bubbleMode),
      volumeButtonToggle: _bool(json['volumeButtonToggle'], d.volumeButtonToggle),
      tutorialDone: _bool(json['tutorialDone'], d.tutorialDone),
      hfToken: _str(json['hfToken'], d.hfToken),
      hfEndpoint: _str(json['hfEndpoint'], d.hfEndpoint).trim().isEmpty
          ? d.hfEndpoint
          : _str(json['hfEndpoint'], d.hfEndpoint).trim(),
      proxyUrl: _str(json['proxyUrl'], d.proxyUrl),
      llmEnabled: _bool(json['llmEnabled'], d.llmEnabled),
      llmEndpoint: _str(json['llmEndpoint'], d.llmEndpoint),
      llmModel: _str(json['llmModel'], d.llmModel),
      llmTone: _enumValue(json['llmTone'], const ['neutral', 'formal', 'casual', 'code'], d.llmTone),
      llmPromptExtra: _str(json['llmPromptExtra'], d.llmPromptExtra),
      saveHistory: _bool(json['saveHistory'], d.saveHistory),
      // v2.0.0: migrate the old `keepAudio` flag when `saveHistoryAudio` is absent.
      saveHistoryAudio: json['saveHistoryAudio'] is bool
          ? json['saveHistoryAudio'] as bool
          : _bool(json['keepAudio'], d.saveHistoryAudio),
      keepAudio: _bool(json['keepAudio'],
          json['saveHistoryAudio'] is bool ? json['saveHistoryAudio'] as bool : d.keepAudio),
      encryptHistoryAudio: _bool(json['encryptHistoryAudio'], d.encryptHistoryAudio),
      retentionEnabled: _bool(json['retentionEnabled'], d.retentionEnabled),
      retentionDays: _int(json['retentionDays'], d.retentionDays).clamp(1, 3650),
      retentionTarget: _enumValue(json['retentionTarget'], const ['audio', 'all'], d.retentionTarget),
      retentionSkipPinned: _bool(json['retentionSkipPinned'], d.retentionSkipPinned),
      desktopMicDeviceId: (json['desktopMicDeviceId'] is String &&
              (json['desktopMicDeviceId'] as String).trim().isNotEmpty)
          ? json['desktopMicDeviceId'] as String
          : null,
      desktopMicEnabled: _bool(json['desktopMicEnabled'], d.desktopMicEnabled),
      textInjectionMode: _enumValue(json['textInjectionMode'],
          const ['auto', 'direct', 'clipboardPaste', 'clipboardOnly'], d.textInjectionMode),
      desktopHotkey: _str(json['desktopHotkey'], d.desktopHotkey).trim().isEmpty
          ? d.desktopHotkey
          : _str(json['desktopHotkey'], d.desktopHotkey),
      desktopHotkeyEnabled: _bool(json['desktopHotkeyEnabled'], d.desktopHotkeyEnabled),
      desktopPillEnabled: _bool(json['desktopPillEnabled'], d.desktopPillEnabled),
      desktopHotkeyMode: _enumValue(
          json['desktopHotkeyMode'], const ['toggle', 'pushToTalk'], d.desktopHotkeyMode),
      desktopTypingMode: _enumValue(
          json['desktopTypingMode'], const ['end', 'live'], d.desktopTypingMode),
      desktopPillAutoHideSeconds:
          _int(json['desktopPillAutoHideSeconds'], d.desktopPillAutoHideSeconds).clamp(1, 300),
      desktopStartWithWindows:
          _bool(json['desktopStartWithWindows'], d.desktopStartWithWindows),
      wakeWordEnabled: _bool(json['wakeWordEnabled'], d.wakeWordEnabled),
      wakeWordPhrase: _str(json['wakeWordPhrase'], d.wakeWordPhrase).trim().isEmpty
          ? d.wakeWordPhrase
          : _str(json['wakeWordPhrase'], d.wakeWordPhrase).trim(),
      updateCheckOnStartup: _bool(json['updateCheckOnStartup'], d.updateCheckOnStartup),
      updateAutoApply: _bool(json['updateAutoApply'], d.updateAutoApply),
      editorFontSize: _enumValue(
          json['editorFontSize'], const ['small', 'medium', 'large'], d.editorFontSize),
      cloudProviderId: _str(json['cloudProviderId'], d.cloudProviderId),
      cloudModel: _str(json['cloudModel'], d.cloudModel),
      cloudBaseUrl: _str(json['cloudBaseUrl'], d.cloudBaseUrl),
      cloudChatProviderId: _str(json['cloudChatProviderId'], d.cloudChatProviderId),
      cloudChatModel: _str(json['cloudChatModel'], d.cloudChatModel),
      voiceCommandRules: (json['voiceCommandRules'] is List)
          ? (json['voiceCommandRules'] as List).whereType<String>().toList()
          : d.voiceCommandRules,
      lastOfflineModelId: json['lastOfflineModelId'] as String?,
    );
  }

  /// Resets one settings section to its defaults without touching installed
  /// models, history, dictionary entries or the selected model.
  AppSettings resetSection(SettingsSection section) {
    const d = AppSettings();
    switch (section) {
      case SettingsSection.engineAudio:
        return copyWith(
          threads: d.threads,
          beamSize: d.beamSize,
          temperature: d.temperature,
          maxContext: d.maxContext,
          vadEnabled: d.vadEnabled,
          vadThreshold: d.vadThreshold,
          vadSilenceMs: d.vadSilenceMs,
          streamingStepMs: d.streamingStepMs,
          streamingWindowMs: d.streamingWindowMs,
          autoFinalizeOnSilence: d.autoFinalizeOnSilence,
          keepAudio: d.keepAudio,
          quietBoost: d.quietBoost,
          micSensitivity: d.micSensitivity,
          noiseReduction: d.noiseReduction,
          smartMixedEnabled: d.smartMixedEnabled,
        );
      case SettingsSection.languageAppearance:
        return copyWith(
          languageMode: d.languageMode,
          themeMode: d.themeMode,
        );
      case SettingsSection.network:
        return copyWith(
          hfToken: d.hfToken,
          hfEndpoint: d.hfEndpoint,
          proxyUrl: d.proxyUrl,
          cloudProviderId: d.cloudProviderId,
          cloudModel: d.cloudModel,
          cloudBaseUrl: d.cloudBaseUrl,
          cloudChatProviderId: d.cloudChatProviderId,
          cloudChatModel: d.cloudChatModel,
        );
      case SettingsSection.postProcessing:
        return copyWith(
          enabledPacks: d.enabledPacks,
          zwnjFixer: d.zwnjFixer,
          voiceCommands: d.voiceCommands,
          fillerRemoval: d.fillerRemoval,
          snippetExpansion: d.snippetExpansion,
          bidiSpacing: d.bidiSpacing,
          normalizeArabicChars: d.normalizeArabicChars,
          customDictionaryEnabled: d.customDictionaryEnabled,
          initialPromptEnabled: d.initialPromptEnabled,
          initialPromptExtra: d.initialPromptExtra,
          voiceCommandRules: d.voiceCommandRules,
          smartFormatting: d.smartFormatting,
          autoParagraphing: d.autoParagraphing,
          restoreEnglishTerms: d.restoreEnglishTerms,
          bilingualCloudPolish: d.bilingualCloudPolish,
        );
      case SettingsSection.bubble:
        return copyWith(
          bubbleMode: d.bubbleMode,
          volumeButtonToggle: d.volumeButtonToggle,
        );
      case SettingsSection.historyPrivacy:
        return copyWith(
          saveHistoryAudio: d.saveHistoryAudio,
          encryptHistoryAudio: d.encryptHistoryAudio,
          retentionEnabled: d.retentionEnabled,
          retentionDays: d.retentionDays,
          retentionTarget: d.retentionTarget,
          retentionSkipPinned: d.retentionSkipPinned,
        );
      case SettingsSection.desktop:
        return copyWith(
          desktopMicDeviceId: d.desktopMicDeviceId,
          clearDesktopMicDevice: true,
          desktopMicEnabled: d.desktopMicEnabled,
          textInjectionMode: d.textInjectionMode,
          desktopHotkey: d.desktopHotkey,
          desktopHotkeyEnabled: d.desktopHotkeyEnabled,
          desktopPillEnabled: d.desktopPillEnabled,
          desktopHotkeyMode: d.desktopHotkeyMode,
          desktopTypingMode: d.desktopTypingMode,
          desktopPillAutoHideSeconds: d.desktopPillAutoHideSeconds,
          desktopStartWithWindows: d.desktopStartWithWindows,
          wakeWordEnabled: d.wakeWordEnabled,
          wakeWordPhrase: d.wakeWordPhrase,
        );
    }
  }

  /// Resets every setting to defaults while keeping the selected model and all
  /// user data (models, history, dictionary).
  AppSettings resetAllKeepingData() => const AppSettings().copyWith(
        selectedModelId: selectedModelId,
        lastOfflineModelId: lastOfflineModelId,
        tutorialDone: true,
      );

  @override
  bool operator ==(Object other) {
    return other is AppSettings && other.toJson().toString() == toJson().toString();
  }

  @override
  int get hashCode => toJson().toString().hashCode;
}

/// Settings sections that can be reset independently.
enum SettingsSection { engineAudio, languageAppearance, network, postProcessing, bubble, historyPrivacy, desktop }
