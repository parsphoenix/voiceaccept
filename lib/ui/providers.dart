import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../audio/adaptive_gain.dart';
import '../audio/audio_capture.dart';
import '../audio/mic_sensitivity.dart';
import '../audio/noise_reduction.dart';
import '../audio/pause_gate.dart';
import '../audio/vad.dart';
import '../audio/waveform_mapping.dart';
import 'dictation_mode_policy.dart';
import '../cloud/cloud_engine.dart';
import '../cloud/cloud_fallback.dart';
import '../cloud/cloud_key_store.dart';
import '../cloud/cloud_models.dart';
import '../cloud/bilingual_polish.dart';
import '../cloud/smart_text_service.dart';
import '../cloud/translation_gate.dart';
import '../core/app_exception.dart';
import '../hf_hub/download_manager.dart';
import '../hf_hub/download_queue.dart';
import '../hf_hub/hf_api.dart';
import '../hf_hub/model_grouping.dart';
import '../inference/device_benchmark.dart';
import '../inference/desktop_model_policy.dart';
import '../inference/desktop_native_engines.dart';
import '../inference/inference_router.dart';
import '../inference/file_transcriber.dart';
import '../inference/inference_engine.dart';
import '../inference/live_streaming_decoder.dart';
import '../inference/lombalo_bilingual.dart';
import '../inference/mixed_asr_pipeline.dart';
import '../inference/memory_guard.dart';
import '../inference/model_format_router.dart';
import '../inference/streaming_coordinator.dart';
import '../post_processing/auto_paragraph.dart';
import '../post_processing/custom_dictionary.dart' show DictionaryRule;
import '../post_processing/exporters.dart';
import '../post_processing/glossary_packs.dart' show activePackTerms;
import '../post_processing/initial_prompt_builder.dart';
import '../post_processing/language_mode.dart';
import '../post_processing/llm_refiner.dart';
import '../post_processing/post_processing_pipeline.dart';
import '../post_processing/transcript_dedupe.dart';
import '../storage/database.dart';
import '../storage/history_audio_store.dart';
import '../storage/history_pager.dart';
import '../storage/history_retention.dart';
import '../storage/history_search.dart';
import '../storage/models.dart';
import '../storage/repositories.dart';
import '../storage/session_journal.dart';
import '../system_integration/desktop_support.dart';
import '../system_integration/platform_bridge.dart';

// ---------------------------------------------------------------------------
// Core service providers
// ---------------------------------------------------------------------------

final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase());

final settingsRepositoryProvider = Provider<SettingsRepository>(
    (ref) => SettingsRepository(ref.watch(databaseProvider)));
final transcriptionRepositoryProvider = Provider<TranscriptionRepository>(
    (ref) => TranscriptionRepository(ref.watch(databaseProvider)));
final modelRepositoryProvider =
    Provider<ModelRepository>((ref) => ModelRepository(ref.watch(databaseProvider)));
final dictionaryRepositoryProvider = Provider<DictionaryRepository>(
    (ref) => DictionaryRepository(ref.watch(databaseProvider)));
final dictionarySourceRepositoryProvider = Provider<DictionarySourceRepository>(
    (ref) => DictionarySourceRepository(ref.watch(databaseProvider)));
final snippetRepositoryProvider =
    Provider<SnippetRepository>((ref) => SnippetRepository(ref.watch(databaseProvider)));
final backupRepositoryProvider = Provider<BackupRepository>(
    (ref) => BackupRepository(ref.watch(databaseProvider)));
final folderRepositoryProvider = Provider<FolderRepository>(
    (ref) => FolderRepository(ref.watch(databaseProvider)));

/// Overridden in `main()` with the settings loaded from SQLite before runApp.
final initialSettingsProvider = Provider<AppSettings>((ref) => const AppSettings());

final audioCaptureProvider = Provider<AudioCaptureService>(
    (ref) => AudioCaptureService(supportOverride: ref.watch(platformSupportProvider)));

/// v2.0.0: encrypted/plain history audio store (AES-256-GCM `VAAU1`).
final historyAudioStoreProvider = Provider<HistoryAudioStore>((ref) => HistoryAudioStore());

/// v2.0.0: time-based retention cleanup service.
final historyRetentionProvider = Provider<HistoryRetentionService>(
    (ref) => HistoryRetentionService(
          repo: ref.watch(transcriptionRepositoryProvider),
          audioStore: ref.watch(historyAudioStoreProvider),
        ));
final cloudKeyStoreProvider = Provider<CloudKeyStore>((ref) => PlatformCloudKeyStore());
final cloudServiceProvider = Provider<CloudService>((ref) => CloudService());
final smartTextServiceProvider = Provider<SmartTextService>(
    (ref) => SmartTextService(cloud: ref.watch(cloudServiceProvider)));
/// Platform capability flags (IME, bubble, tile, JNI, calendar intent…).
/// Desktop hosts get clean fallbacks instead of missing-plugin errors.
final platformSupportProvider =
    Provider<DesktopPlatformSupport>((ref) => DesktopPlatformSupport.current());
/// Routes each model to its real bundled engine (whisper.cpp / TinyASR native /
/// audio.cpp TinyASR GGUF); on desktop Whisper models go to the optional
/// `whisper-cli` hook instead of the Android JNI engines.
final whisperEngineProvider = Provider<RoutedInferenceEngine>(
    (ref) => RoutedInferenceEngine(support: ref.watch(platformSupportProvider)));
final platformBridgeProvider = Provider<PlatformBridge>(
    (ref) => PlatformBridge(supportOverride: ref.watch(platformSupportProvider)));
final llmRefinerProvider = Provider<LlmRefiner>((ref) {
  final s = ref.watch(settingsProvider);
  return LlmRefiner(
    endpoint: s.llmEndpoint,
    model: s.llmModel,
    tone: s.llmTone,
    promptExtra: s.llmPromptExtra,
    proxyUrl: s.proxyUrl,
  );
});

final hfClientProvider = Provider<HfClient>((ref) {
  final s = ref.watch(settingsProvider);
  return HfClient(endpoint: s.hfEndpoint, token: s.hfToken, proxyUrl: s.proxyUrl);
});

final modelsRootDirProvider = FutureProvider<Directory>((ref) async {
  final base = await ref.read(platformBridgeProvider).getAppDocumentsDir();
  final root = base ?? Directory.systemTemp.path;
  final dir = Directory(p.join(root, 'models'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
});

/// Three studio modes shown in the segmented control.
enum StudioMode { live, file, streaming }

extension StudioModeX on StudioMode {
  String get labelFa => switch (this) {
        StudioMode.live => 'زنده',
        StudioMode.file => 'فایل',
        StudioMode.streaming => 'استریمینگ',
      };

  String get subtitleFa => switch (this) {
        StudioMode.live => 'ضبط کنید و در پایان متن نهایی شود',
        StudioMode.file => 'فایل صوتی را انتخاب کنید و پیشرفت رونویسی را ببینید',
        StudioMode.streaming => 'پیوسته صحبت کنید؛ کلمه‌ها همان لحظه ظاهر و تثبیت می‌شوند',
      };
}

class StudioModeNotifier extends Notifier<StudioMode> {
  @override
  StudioMode build() => StudioMode.live;

  void set(StudioMode mode) => state = mode;
}

final studioModeProvider = NotifierProvider<StudioModeNotifier, StudioMode>(StudioModeNotifier.new);

/// v2.1.0: selected bottom dock tab (0 دیکته، 1 مدل‌ها، 2 تاریخچه، 3 واژه‌نامه،
/// 4 تنظیمات). The tray menu «تنظیمات» switches to tab 4 through this.
class ShellTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void set(int index) {
    state = index.clamp(0, 4);
  }
}

final shellTabProvider = NotifierProvider<ShellTabNotifier, int>(ShellTabNotifier.new);

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);

  Future<void> update(AppSettings Function(AppSettings current) transform) async {
    final next = transform(state);
    state = next;
    try {
      await ref.read(settingsRepositoryProvider).save(next);
    } catch (_) {
      // keep in-memory settings even when persistence fails
    }
    await _syncNative();
  }

  /// Resets one settings section; models, history and custom dictionary rows
  /// are untouched (they live in other tables).
  Future<void> resetSection(SettingsSection section) async {
    await update((s) => s.resetSection(section));
  }

  /// Resets all settings, keeping the selected model and all user data.
  Future<void> resetAll() async {
    await update((s) => s.resetAllKeepingData());
  }

  Future<void> _syncNative() async {
    try {
      final models = ref.read(modelsProvider);
      InstalledModel? selected;
      for (final m in models) {
        if (m.id == state.selectedModelId) selected = m;
      }
      // Native IME/bubble/Quick Settings paths are local-only. When a cloud
      // model is active in the studio, keep the last offline model configured.
      if (selected != null && CloudFallback.isCloudModel(selected)) {
        selected = CloudFallback.selectOffline(models, lastOfflineModelId: state.lastOfflineModelId);
      }
      await ref.read(platformBridgeProvider).syncDictationConfig({
        'modelPath': selected?.path ?? '',
        'modelRuntime': selected?.runtime ?? '',
        'modelFormat': selected?.format ?? '',
        'language': LanguageModeX.fromKey(state.languageMode).whisperLanguage,
        'prompt': ref.read(postPipelineProvider).config.buildInitialPrompt(),
        'zwnjFixer': state.zwnjFixer,
        'voiceCommands': state.voiceCommands,
        'fillerRemoval': state.fillerRemoval,
        'normalizeArabic': state.normalizeArabicChars,
        'threads': state.threads,
        'beamSize': state.beamSize,
        'temperature': state.temperature,
        'vadEnabled': state.vadEnabled,
        'vadThreshold': state.vadThreshold,
        'vadSilenceMs': state.vadSilenceMs,
        'micSensitivity': state.micSensitivity,
        'quietBoost': false,
        'bubbleMode': state.bubbleMode,
        'themeMode': state.themeMode,
        'volumeButtonToggle': state.volumeButtonToggle,
      });
    } catch (_) {}
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

// ---------------------------------------------------------------------------
// Models registry
// ---------------------------------------------------------------------------

class ModelsNotifier extends Notifier<List<InstalledModel>> {
  @override
  List<InstalledModel> build() {
    Future.microtask(load);
    return const [];
  }

  Future<void> load() async {
    try {
      state = await ref.read(modelRepositoryProvider).list();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> upsert(InstalledModel model) async {
    await ref.read(modelRepositoryProvider).upsert(model);
    await load();
  }

  Future<void> remove(InstalledModel model) async {
    final repo = ref.read(modelRepositoryProvider);
    await repo.delete(model.id);
    if (ref.read(settingsProvider).selectedModelId == model.id) {
      await repo.setSelected(null);
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(clearSelectedModel: true));
      final engine = ref.read(whisperEngineProvider);
      if (engine.loadedModelId == model.id) await engine.unload();
    }
    // Never delete files outside our models directory.
    try {
      final root = await ref.read(modelsRootDirProvider.future);
      final path = model.path;
      if (p.isWithin(root.path, path) || path.startsWith(root.path)) {
        final target = File(path);
        if (await target.exists()) {
          await target.delete();
        } else {
          final dir = Directory(path);
          if (await dir.exists()) await dir.delete(recursive: true);
        }
      }
    } catch (_) {}
    await load();
  }

  Future<void> select(InstalledModel model) async {
    try {
      await ref.read(modelRepositoryProvider).setSelected(model.id);
    } catch (_) {
      // persistence failure must never block selecting a model
    }
    if (ref.read(settingsProvider).lombaloBilingualEnabled && !LombaloBilingual.isLombaloModel(model)) {
      // v2.2.1: selecting any other model turns the one-tap Lombalo mode off
      // (restores the previous language/beam/context) and selects [model], so a
      // stale flag can never disable the Smart Mixed fa.tzf pipeline.
      await ref.read(settingsProvider.notifier).update(
          (s) => LombaloBilingual.disable(s).copyWith(selectedModelId: model.id));
    } else {
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(selectedModelId: model.id));
    }
    await load();
    if (model.runtime != 'cloud') {
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(lastOfflineModelId: model.id));
    }
    // First model select → run a quick RTF benchmark automatically (local only).
    if (model.lastRtf == null && model.supported && model.runtime != 'cloud') {
      Future.microtask(() async {
        try {
          await ref.read(dictationProvider.notifier).benchmarkModel(model);
        } catch (_) {}
      });
    }
  }

  Future<void> updateRtf(String id, double rtf) async {
    await ref.read(modelRepositoryProvider).updateRtf(id, rtf);
    await load();
  }
}

final modelsProvider = NotifierProvider<ModelsNotifier, List<InstalledModel>>(ModelsNotifier.new);

InstalledModel? selectedModelOf(AppSettings settings, List<InstalledModel> models) {
  for (final m in models) {
    if (m.id == settings.selectedModelId) return m;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Dictionary & snippets
// ---------------------------------------------------------------------------

class DictionaryNotifier extends Notifier<List<DictionaryEntry>> {
  @override
  List<DictionaryEntry> build() {
    Future.microtask(load);
    return const [];
  }

  Future<void> load() async {
    try {
      state = await ref.read(dictionaryRepositoryProvider).list();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> upsert(DictionaryEntry entry) async {
    await ref.read(dictionaryRepositoryProvider).upsert(entry);
    await load();
  }

  /// Adds a learned correction (from the user's edit of a transcript).
  Future<DictionaryEntry> addLearned(String spoken, String replacement, {String kind = 'phonetic'}) async {
    final entry = DictionaryEntry(
      spoken: spoken.trim(),
      replacement: replacement.trim(),
      kind: kind,
      enabled: true,
      isCustom: true,
      packId: 'learned',
    );
    await upsert(entry);
    // Return the row as stored (with its id) for undo support.
    final rows = state.where((e) => e.spoken == entry.spoken && e.replacement == entry.replacement);
    return rows.isNotEmpty ? rows.first : entry;
  }

  Future<void> remove(int id) async {
    await ref.read(dictionaryRepositoryProvider).delete(id);
    await load();
  }

  Future<void> toggle(int id, bool enabled) async {
    await ref.read(dictionaryRepositoryProvider).setEnabled(id, enabled);
    await load();
  }
}

final dictionaryProvider =
    NotifierProvider<DictionaryNotifier, List<DictionaryEntry>>(DictionaryNotifier.new);

/// v2.1.1: imported dictionary files (`dictionary_sources`). Each one is shown
/// as a compact card with an on/off switch; rules of an enabled source are
/// merged into [dictionaryProvider] for transcription, rules of a disabled
/// source are not loaded at all.
class DictionarySourcesNotifier extends Notifier<List<DictionarySource>> {
  @override
  List<DictionarySource> build() {
    Future.microtask(load);
    return const [];
  }

  Future<void> load() async {
    try {
      state = await ref.read(dictionarySourceRepositoryProvider).list();
    } catch (_) {
      state = const [];
    }
  }

  Future<DictionarySource> importRules({
    required String name,
    String? path,
    required int byteSize,
    required List<DictionaryRule> rules,
  }) async {
    final source = await ref.read(dictionarySourceRepositoryProvider).importRules(
          name: name,
          path: path,
          byteSize: byteSize,
          rules: rules,
        );
    await load();
    await ref.read(dictionaryProvider.notifier).load();
    return source;
  }

  Future<void> toggle(int id, bool enabled) async {
    await ref.read(dictionarySourceRepositoryProvider).setEnabled(id, enabled);
    await load();
    await ref.read(dictionaryProvider.notifier).load();
  }

  Future<void> remove(int id) async {
    await ref.read(dictionarySourceRepositoryProvider).delete(id);
    await load();
    await ref.read(dictionaryProvider.notifier).load();
  }
}

final dictionarySourcesProvider =
    NotifierProvider<DictionarySourcesNotifier, List<DictionarySource>>(DictionarySourcesNotifier.new);

class SnippetsNotifier extends Notifier<List<Snippet>> {
  @override
  List<Snippet> build() {
    Future.microtask(load);
    return const [];
  }

  Future<void> load() async {
    try {
      state = await ref.read(snippetRepositoryProvider).list();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> upsert(Snippet snippet) async {
    await ref.read(snippetRepositoryProvider).upsert(snippet);
    await load();
  }

  Future<void> remove(int id) async {
    await ref.read(snippetRepositoryProvider).delete(id);
    await load();
  }

  Future<void> toggle(int id, bool enabled) async {
    await ref.read(snippetRepositoryProvider).setEnabled(id, enabled);
    await load();
  }
}

final snippetsProvider = NotifierProvider<SnippetsNotifier, List<Snippet>>(SnippetsNotifier.new);

/// v1.6.0: colored folders for History (schema v5).
class FoldersNotifier extends Notifier<List<Folder>> {
  @override
  List<Folder> build() {
    Future.microtask(load);
    return const [];
  }

  Future<void> load() async {
    try {
      state = await ref.read(folderRepositoryProvider).list();
    } catch (_) {
      state = const [];
    }
  }

  Future<void> upsert(Folder folder) async {
    await ref.read(folderRepositoryProvider).upsert(folder);
    await load();
  }

  Future<void> remove(String id) async {
    await ref.read(folderRepositoryProvider).delete(id);
    final history = ref.read(historyProvider);
    if (history.folderId == id) {
      await ref.read(historyProvider.notifier).load(clearFolder: true);
    } else {
      await load();
    }
  }

  Folder? byId(String? id) {
    if (id == null) return null;
    for (final f in state) {
      if (f.id == id) return f;
    }
    return null;
  }
}

final foldersProvider = NotifierProvider<FoldersNotifier, List<Folder>>(FoldersNotifier.new);

// ---------------------------------------------------------------------------
// Post-processing pipeline
// ---------------------------------------------------------------------------

final postPipelineProvider = Provider<PostProcessingPipeline>((ref) {
  final settings = ref.watch(settingsProvider);
  final dictionary = ref.watch(dictionaryProvider);
  final snippets = ref.watch(snippetsProvider);
  return PostProcessingPipeline(
    PostProcessingConfig.fromSettings(settings, dictionary: dictionary, snippets: snippets),
  );
});

// ---------------------------------------------------------------------------
// History (bounded pagination, no duplicates, no rebuild loop)
// ---------------------------------------------------------------------------

class HistoryState {
  final List<TranscriptionRecord> items;
  final bool hasMore;
  final bool loading;
  final bool loadingMore;
  final String query;
  final HistoryFilter filter;
  final HistorySort sort;
  final String error;

  /// v1.6.0: active colored-folder filter (null = همه).
  final String? folderId;

  const HistoryState({
    this.items = const [],
    this.hasMore = true,
    this.loading = false,
    this.loadingMore = false,
    this.query = '',
    this.filter = HistoryFilter.all,
    this.sort = HistorySort.newest,
    this.error = '',
    this.folderId,
  });

  HistoryState copyWith({
    List<TranscriptionRecord>? items,
    bool? hasMore,
    bool? loading,
    bool? loadingMore,
    String? query,
    HistoryFilter? filter,
    HistorySort? sort,
    String? error,
    String? folderId,
    bool clearFolder = false,
  }) {
    return HistoryState(
      items: items ?? this.items,
      hasMore: hasMore ?? this.hasMore,
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      query: query ?? this.query,
      filter: filter ?? this.filter,
      sort: sort ?? this.sort,
      error: error ?? this.error,
      folderId: clearFolder ? null : (folderId ?? this.folderId),
    );
  }
}

class HistoryNotifier extends Notifier<HistoryState> {
  static const int pageSize = 40;
  late HistoryPager<TranscriptionRecord> _pager = HistoryPager<TranscriptionRecord>(
    pageSize: pageSize,
    keyOf: (r) => r.id?.toString() ?? '${r.createdAtMs}:${r.text.hashCode}',
  );
  int _generation = 0;

  @override
  HistoryState build() {
    _pager = HistoryPager<TranscriptionRecord>(
      pageSize: pageSize,
      keyOf: (r) => r.id?.toString() ?? '${r.createdAtMs}:${r.text.hashCode}',
    );
    Future.microtask(() => load());
    return const HistoryState(loading: true);
  }

  Future<void> load({
    String? query,
    HistoryFilter? filter,
    HistorySort? sort,
    String? folderId,
    bool clearFolder = false,
  }) async {
    final q = query ?? state.query;
    final f = filter ?? state.filter;
    final s = sort ?? state.sort;
    // A folder switch (or clearFolder) keeps the current folder unless a new
    // one is passed; changing filter chip remembers the folder.
    final folder = clearFolder ? null : (folderId ?? state.folderId);
    final gen = ++_generation;
    _pager.reset();
    state = state.copyWith(
        items: const [],
        hasMore: true,
        loading: true,
        loadingMore: false,
        query: q,
        filter: f,
        sort: s,
        folderId: folder,
        clearFolder: clearFolder,
        error: '');
    try {
      final page = await ref
          .read(transcriptionRepositoryProvider)
          .list(query: q, filter: f, sort: s, folderId: folder, limit: pageSize, offset: 0);
      if (gen != _generation) return;
      _pager.addPage(page);
      state = state.copyWith(
        items: _pager.items,
        hasMore: _pager.hasMore,
        loading: false,
      );
    } catch (e) {
      if (gen != _generation) return;
      state = state.copyWith(items: const [], hasMore: false, loading: false, error: e.toString());
    }
  }

  Future<void> loadMore() async {
    if (!state.hasMore || state.loading || state.loadingMore) return;
    final gen = _generation;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await ref.read(transcriptionRepositoryProvider).list(
            query: state.query,
            filter: state.filter,
            sort: state.sort,
            folderId: state.folderId,
            limit: pageSize,
            offset: _pager.nextOffset,
          );
      if (gen != _generation) return;
      _pager.addPage(page);
      state = state.copyWith(items: _pager.items, hasMore: _pager.hasMore, loadingMore: false);
    } catch (e) {
      if (gen != _generation) return;
      state = state.copyWith(loadingMore: false, hasMore: false, error: e.toString());
    }
  }

  Future<int?> add(TranscriptionRecord record) async {
    try {
      final id = await ref.read(transcriptionRepositoryProvider).insert(record);
      await load();
      return id;
    } catch (_) {
      return null;
    }
  }

  Future<void> remove(int id) async {
    await ref.read(transcriptionRepositoryProvider).delete(id);
    _pager.removeWhere((r) => r.id == id);
    state = state.copyWith(items: _pager.items);
  }

  /// v2.0.0: deletes only the audio file(s) of a note and keeps its text,
  /// title, summary, folder, bookmarks and rich content intact.
  Future<AudioDeletionResult> deleteAudio(TranscriptionRecord record) async {
    final repo = ref.read(transcriptionRepositoryProvider);
    final store = ref.read(historyAudioStoreProvider);
    final result = await store.deleteAudioForRecord(repo, record);
    _replaceItem(result.updated);
    return result;
  }

  void _replaceItem(TranscriptionRecord updated) {
    if (updated.id == null) return;
    final next = [
      for (final r in state.items) r.id == updated.id ? updated : r,
    ];
    // If the «ستاره‌دار» / «سنجاق‌شده» filter is active and the item no longer
    // matches it, drop it from the list.
    final filtered = next.where((r) {
      if (state.filter == HistoryFilter.starred && !r.starred) return false;
      if (state.filter == HistoryFilter.pinned && !r.pinned) return false;
      if (state.folderId != null && r.folderId != state.folderId) return false;
      return true;
    }).toList();
    state = state.copyWith(items: filtered);
  }

  /// v1.6.0: move a note into a colored folder (null = بدون پوشه).
  Future<void> setFolder(TranscriptionRecord record, String? folderId) async {
    final id = record.id;
    if (id == null) return;
    await ref.read(transcriptionRepositoryProvider).setFolder(id, folderId);
    _replaceItem(record.copyWith(folderId: folderId, clearFolder: folderId == null));
  }

  /// v1.6.0: persist bookmarks of a note (recording pins).
  Future<void> setBookmarks(TranscriptionRecord record, List<StoredBookmark> bookmarks) async {
    final id = record.id;
    if (id == null) return;
    await ref.read(transcriptionRepositoryProvider).setBookmarks(id, bookmarks);
    _replaceItem(record.copyWith(bookmarks: bookmarks));
  }

  Future<void> toggleStarred(TranscriptionRecord record) async {
    final id = record.id;
    if (id == null) return;
    final next = !record.starred;
    await ref.read(transcriptionRepositoryProvider).setStarred(id, next);
    _replaceItem(record.copyWith(starred: next));
  }

  /// v1.5.0: pin / unpin a record (سنجاق) — pinned records stay on top.
  Future<void> togglePinned(TranscriptionRecord record) async {
    final id = record.id;
    if (id == null) return;
    final next = !record.pinned;
    await ref.read(transcriptionRepositoryProvider).setPinned(id, next);
    _replaceItem(record.copyWith(pinned: next));
    await load();
  }

  /// v1.5.0: rename a record; an empty title falls back to the first line.
  Future<void> setTitle(TranscriptionRecord record, String? title) async {
    final id = record.id;
    if (id == null) return;
    final clean = title?.trim() ?? '';
    await ref.read(transcriptionRepositoryProvider).setTitle(id, clean.isEmpty ? null : clean);
    _replaceItem(record.copyWith(title: clean.isEmpty ? null : clean, clearTitle: clean.isEmpty));
  }

  Future<void> updateRecord(TranscriptionRecord updated) async {
    await ref.read(transcriptionRepositoryProvider).update(updated);
    _replaceItem(updated);
  }

  /// Appends a new recorded segment to an existing history note (v1.4.0).
  Future<void> appendSegment(int id, StoredTranscriptSegment segment) async {
    final repo = ref.read(transcriptionRepositoryProvider);
    final existing = await repo.getById(id);
    if (existing == null) return;
    final old = existing.text.trim();
    final nextText = old.isEmpty ? segment.text.trim() : '$old\n${segment.text.trim()}';
    final updated = existing.copyWith(
      text: nextText,
      durationMs: existing.durationMs + segment.durationMs,
      segments: [...existing.segments, segment],
    );
    await repo.update(updated);
    _replaceItem(updated);
  }

  Future<void> clear() async {
    await ref.read(transcriptionRepositoryProvider).clear();
    await load();
  }

  Future<void> refresh() => load();

  /// Clears the search text and reloads the first page without filters/sort
  /// changes.
  Future<void> clearSearch() => load(query: '');
}

final historyProvider = NotifierProvider<HistoryNotifier, HistoryState>(HistoryNotifier.new);

// ---------------------------------------------------------------------------
// Device status
// ---------------------------------------------------------------------------

class DeviceStatusNotifier extends Notifier<DeviceStatus> {
  @override
  DeviceStatus build() {
    Future.microtask(refresh);
    return DeviceStatus.unknown;
  }

  Future<void> refresh() async {
    final status = await ref.read(platformBridgeProvider).getStatus();
    state = status;
  }
}

final deviceStatusProvider =
    NotifierProvider<DeviceStatusNotifier, DeviceStatus>(DeviceStatusNotifier.new);

// ---------------------------------------------------------------------------
// Downloads
// ---------------------------------------------------------------------------

class DownloadsNotifier extends Notifier<List<DownloadTask>> {
  DownloadManager? _manager;
  StreamSubscription<DownloadTask>? _sub;
  final Set<String> _registered = {};

  @override
  List<DownloadTask> build() {
    ref.onDispose(() {
      _sub?.cancel();
      _manager?.dispose();
    });
    return const [];
  }

  Future<DownloadManager> _ensureManager() async {
    if (_manager != null) return _manager!;
    final root = await ref.read(modelsRootDirProvider.future);
    final client = ref.read(hfClientProvider);
    final manager = DownloadManager(client: client, modelsRoot: root);
    _manager = manager;
    _sub = manager.updates.listen(_onUpdate);
    return manager;
  }

  /// Replaces the task with the same id **in place** — exactly ONE card per
  /// download, however many progress events arrive.
  void _onUpdate(DownloadTask task) {
    state = upsertDownloadTask(state, task);
    if (task.state == DownloadState.completed && _registered.add(task.id)) {
      unawaited(_registerInstalled(task));
    }
    if (task.state == DownloadState.failed || task.state == DownloadState.canceled) {
      _registered.remove(task.id);
    }
  }

  Future<void> _registerInstalled(DownloadTask task) async {
    try {
      final root = await ref.read(modelsRootDirProvider.future);
      final dir = p.join(root.path, task.repoId.replaceAll('/', '_'), task.bundle.id);
      // Primary file local path
      final primaryRel = task.bundle.relativePathOf(
          task.bundle.files.firstWhere((f) => f.path == task.bundle.primaryFile,
              orElse: () => task.bundle.files.first));
      final path = task.bundle.files.length == 1
          ? p.join(dir, primaryRel)
          : p.join(root.path, task.repoId.replaceAll('/', '_'), task.bundle.id);
      final model = InstalledModel(
        id: '${task.repoId}::${task.bundle.id}',
        displayName: task.bundle.title,
        path: path,
        format: task.bundle.formatInfo.formatKey,
        runtime: task.bundle.formatInfo.runtimeKey,
        sizeBytes: task.totalBytes,
        quantization: task.bundle.quantization,
        language: null,
        sourceRepo: task.repoId,
        installedAtMs: DateTime.now().millisecondsSinceEpoch,
        selected: false,
        supported: task.bundle.supported,
      );
      await ref.read(modelsProvider.notifier).upsert(model);
      if (model.supported) {
        // Auto quick RTF benchmark after a download finishes.
        Future.microtask(() async {
          try {
            await ref.read(dictationProvider.notifier).benchmarkModel(model);
          } catch (_) {}
        });
      }
    } catch (_) {
      // registration failure should not break the download UI
    }
  }

  Future<DownloadTask?> enqueue({
    required String repoId,
    required ModelBundle bundle,
    String? revision,
  }) async {
    // Refresh client settings (token / endpoint / proxy) before downloading.
    final settings = ref.read(settingsProvider);
    final client = ref.read(hfClientProvider);
    client
      ..endpoint = settings.hfEndpoint
      ..token = settings.hfToken
      ..proxyUrl = settings.proxyUrl;
    final manager = await _ensureManager();
    final task = manager.enqueue(repoId: repoId, bundle: bundle, revision: revision);
    return task;
  }

  void pause(String id) => _manager?.pause(id);
  void resume(String id) => _manager?.resume(id);
  Future<void> cancel(String id) async => _manager?.cancel(id);

  /// Clear terminal tasks from the list.
  void dismiss(String id) {
    state = state.where((t) => t.id != id).toList();
  }
}

final downloadsProvider =
    NotifierProvider<DownloadsNotifier, List<DownloadTask>>(DownloadsNotifier.new);

// ---------------------------------------------------------------------------
// Dictation controller
// ---------------------------------------------------------------------------

enum DictationStatus { idle, loadingModel, listening, transcribing }

class DictationState {
  final DictationStatus status;
  final String confirmedText;
  final String provisionalText;
  final String error;
  final String warning;
  final double level;
  final double rms;
  final int elapsedMs;
  final List<double> recentLevels;
  final bool vadInSpeech;
  final double? lastRtf;
  final String? lastModelName;
  final int lastElapsedMs;
  final List<TranscriptSegment> lastSegments;

  // File transcription progress (A1)
  final bool batchRunning;
  final double fileProgress; // 0..1 monotonic
  final int filePositionMs;
  final int fileTotalMs;
  final int? fileEtaMs;

  // Streaming session flag (A3)
  final bool streaming;

  /// v1.5.0: capture is paused (pause/resume). While paused, incoming audio is
  /// discarded and nothing is transcribed; the segment continues on resume.
  final bool paused;

  /// Id of the history row created/updated by the last finalized dictation,
  /// so the studio's «ویرایش کامل» page can save edits back to it.
  final int? lastRecordId;

  /// v1.6.0: bookmark pins dropped during the current recording.
  final List<StoredBookmark> bookmarks;

  const DictationState({
    this.status = DictationStatus.idle,
    this.confirmedText = '',
    this.provisionalText = '',
    this.error = '',
    this.warning = '',
    this.level = 0,
    this.rms = 0,
    this.elapsedMs = 0,
    this.recentLevels = const [],
    this.vadInSpeech = false,
    this.lastRtf,
    this.lastModelName,
    this.lastElapsedMs = 0,
    this.lastSegments = const [],
    this.batchRunning = false,
    this.fileProgress = 0,
    this.filePositionMs = 0,
    this.fileTotalMs = 0,
    this.fileEtaMs,
    this.streaming = false,
    this.paused = false,
    this.lastRecordId,
    this.bookmarks = const [],
  });

  bool get isListening => status == DictationStatus.listening;
  bool get isBusy => status == DictationStatus.loadingModel || status == DictationStatus.transcribing;
  String get displayText => provisionalText.isEmpty
      ? confirmedText
      : (confirmedText.isEmpty ? provisionalText : '$confirmedText $provisionalText');
  bool get hasText => confirmedText.trim().isNotEmpty || provisionalText.trim().isNotEmpty;

  DictationState copyWith({
    DictationStatus? status,
    String? confirmedText,
    String? provisionalText,
    String? error,
    String? warning,
    double? level,
    double? rms,
    int? elapsedMs,
    List<double>? recentLevels,
    bool? vadInSpeech,
    double? lastRtf,
    String? lastModelName,
    int? lastElapsedMs,
    List<TranscriptSegment>? lastSegments,
    bool? batchRunning,
    double? fileProgress,
    int? filePositionMs,
    int? fileTotalMs,
    int? fileEtaMs,
    bool clearFileEta = false,
    bool? streaming,
    bool? paused,
    int? lastRecordId,
    bool clearLastRecord = false,
    List<StoredBookmark>? bookmarks,
  }) {
    return DictationState(
      status: status ?? this.status,
      confirmedText: confirmedText ?? this.confirmedText,
      provisionalText: provisionalText ?? this.provisionalText,
      error: error ?? this.error,
      warning: warning ?? this.warning,
      level: level ?? this.level,
      rms: rms ?? this.rms,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      recentLevels: recentLevels ?? this.recentLevels,
      vadInSpeech: vadInSpeech ?? this.vadInSpeech,
      lastRtf: lastRtf ?? this.lastRtf,
      lastModelName: lastModelName ?? this.lastModelName,
      lastElapsedMs: lastElapsedMs ?? this.lastElapsedMs,
      lastSegments: lastSegments ?? this.lastSegments,
      batchRunning: batchRunning ?? this.batchRunning,
      fileProgress: fileProgress ?? this.fileProgress,
      filePositionMs: filePositionMs ?? this.filePositionMs,
      fileTotalMs: fileTotalMs ?? this.fileTotalMs,
      fileEtaMs: clearFileEta ? null : (fileEtaMs ?? this.fileEtaMs),
      streaming: streaming ?? this.streaming,
      paused: paused ?? this.paused,
      lastRecordId: clearLastRecord ? null : (lastRecordId ?? this.lastRecordId),
      bookmarks: bookmarks ?? this.bookmarks,
    );
  }
}

class BatchTranscription {
  final String text;
  final List<TranscriptSegment> segments;
  final double rtf;
  final int elapsedMs;
  final int audioMs;
  final String language;
  final bool canceled;

  const BatchTranscription({
    required this.text,
    required this.segments,
    required this.rtf,
    required this.elapsedMs,
    required this.audioMs,
    required this.language,
    this.canceled = false,
  });
}

class DictationController extends Notifier<DictationState> {
  final IncrementalStreamCoordinator _coord = IncrementalStreamCoordinator();
  late final LiveStreamingDecoder _live = LiveStreamingDecoder(_coord);
  final PauseGate _pauseGate = PauseGate();
  EnergyVad _vad = EnergyVad();
  StreamSubscription<AudioCapturePacket>? _sub;
  Timer? _timer;
  bool _inferBusy = false;
  bool _finalizing = false;
  bool _segmentCommitting = false;
  bool _cancelFile = false;
  int _totalSamples = 0;
  String _committedTranscript = ''; // text of finalized segments in this session
  bool _streaming = false;
  InstalledModel? _sessionModel;
  InstalledModel? _sessionFallbackModel;
  TranscriptionRecord? _appendTarget;
  List<StoredBookmark> _bookmarks = [];
  SessionJournal? _journal;
  bool _journalFlushBusy = false;
  int _lastJournalTextAt = 0;

  AudioCaptureService get _audio => ref.read(audioCaptureProvider);
  RoutedInferenceEngine get _engine => ref.read(whisperEngineProvider);

  /// Sets a history note that the next finalized dictation is appended to
  /// instead of creating a new row (v1.4.0 «ادامهٔ ضبط»).
  void setAppendTarget(TranscriptionRecord? record) {
    _appendTarget = record;
  }

  bool isCloudModel(InstalledModel? m) => CloudFallback.isCloudModel(m);

  Future<CloudConfig?> cloudConfigForModel(InstalledModel model, AppSettings settings) async {
    if (!isCloudModel(model)) return null;
    final parsed = CloudConfig.parseModelRowId(model.id) ??
        (() {
          final p = model.path.replaceFirst('cloud://', '');
          final i = p.indexOf('/');
          if (i <= 0) return null;
          return (providerId: p.substring(0, i), model: p.substring(i + 1));
        })();
    if (parsed == null) return null;
    final info = CloudProviderInfo.byId(parsed.providerId);
    final key = await ref.read(cloudKeyStoreProvider).read(cloudKeyName(parsed.providerId)) ?? '';
    return CloudConfig(
      providerId: parsed.providerId,
      apiKey: key,
      baseUrl: info.id == 'custom' ? settings.cloudBaseUrl : info.defaultBaseUrl,
      model: parsed.model,
    );
  }

  /// Chat config used by meeting summaries and translation (may be null).
  Future<CloudConfig?> chatConfig(AppSettings settings) async {
    var providerId = settings.cloudChatProviderId.trim();
    if (providerId.isEmpty) {
      providerId = CloudProviderInfo.chatProviderFor(settings.cloudProviderId)?.id ?? '';
    }
    final info = CloudProviderInfo.chatProviderFor(providerId);
    if (info == null) return null;
    final model = settings.cloudChatModel.trim().isNotEmpty
        ? settings.cloudChatModel.trim()
        : info.defaultChatModel;
    final key = await ref.read(cloudKeyStoreProvider).read(cloudKeyName(info.id)) ?? '';
    return CloudConfig(
      providerId: info.id,
      apiKey: key,
      baseUrl: info.id == 'custom' ? settings.cloudBaseUrl : info.defaultBaseUrl,
      model: model,
    );
  }

  InstalledModel? _findFallbackOffline(AppSettings settings) => CloudFallback.selectOffline(
        ref.read(modelsProvider),
        lastOfflineModelId: settings.lastOfflineModelId,
      );

  Future<void> _fallbackToOffline(InstalledModel failed, Object error) async {
    if (_sessionFallbackModel != null) return;
    final settings = ref.read(settingsProvider);
    final fallback = _findFallbackOffline(settings);
    if (fallback == null) {
      throw AppException(
        'سرویس ابری در دسترس نیست و مدل آفلاین جایگزینی نصب نیست',
        detail: error is CloudException ? error.message : error.toString(),
      );
    }
    try {
      if (!_engine.isLoaded || _engine.loadedModelId != fallback.id) {
        await _engine.load(fallback, config: _engineConfig(settings));
      }
    } catch (e) {
      throw AppException('بارگذاری مدل آفلاین جایگزین ناموفق بود', detail: e.toString());
    }
    _sessionFallbackModel = fallback;
    final reason = error is CloudException ? error.message : 'خطای سرویس ابری';
    state = state.copyWith(
      warning: CloudFallback.noticeFor(
        failedCloudName: failed.displayName,
        reason: reason,
        fallbackName: fallback.displayName,
      ),
    );
    try {
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(lastOfflineModelId: fallback.id));
    } catch (_) {}
  }

  /// Transcribes with the session's active engine. For cloud models a failure
  /// transparently falls back to the last/available offline model and retries
  /// the same audio, so a mid-session cloud error never loses the recording.
  Future<InferenceResult> _transcribeActive(
    Float32List samples, {
    required String language,
    required String prompt,
    required EngineConfig config,
    bool live = false,
  }) async {
    final settings = ref.read(settingsProvider);
    // v2.1.1: Lombalo bilingual mode always decodes with Persian (`fa`) —
    // never `en` and never the tinylid auto-switch path.
    // v2.2.1: only while its own Lombalo model is the selected one.
    final effectiveLanguage = _lombaloActiveFor(settings) ? LombaloBilingual.language : language;
    final model = _sessionFallbackModel ?? _sessionModel ?? _selectedModel(settings);
    if (model == null) throw AppException('هیچ مدلی انتخاب نشده است');
    // v1.6.0: optional light denoiser for noisy environments before ASR.
    final prepared = settings.noiseReduction ? NoiseReducer.process(samples) : samples;
    if (isCloudModel(model)) {
      if (live) {
        // Cloud transcription is file-based; live windows stay local/fallback.
        final fb = _sessionFallbackModel;
        if (fb == null) return const InferenceResult(text: '');
      } else {
        final cfg = await cloudConfigForModel(model, settings);
        if (cfg == null || cfg.apiKey.trim().isEmpty) {
          await _fallbackToOffline(
              model,
              const CloudException('کلید API این ارائه‌دهنده ذخیره نشده است', retryable: false));
        } else {
          try {
            // v1.6.0 mic sensitivity slider: gentle ≤6 dB gain at standard,
            // up to 15 dB at «بسیار حساس».
            final uploadSamples = AdaptiveGain.process(
              prepared,
              maxGainDb: MicSensitivity.maxGainDb(settings.micSensitivity),
            );
            return await ref.read(cloudServiceProvider).transcribe(
                  cfg,
                  uploadSamples,
                  language: language,
                  fileName: 'voiceaccept.wav',
                  prompt: InitialPromptBuilder.cloudMixedScriptPrompt,
                );
          } catch (e) {
            try {
              await _fallbackToOffline(model, e);
            } on AppException catch (fe) {
              // No offline model is installed: at least persist the audio so
              // the recording the user just made is never lost.
              final saved = await _saveAudioFile(samples, prefix: 'cloud_failed');
              throw AppException(
                fe.message,
                detail: [
                  if (fe.detail != null && fe.detail!.isNotEmpty) fe.detail!,
                  if (saved != null) 'صدا در فایل $saved ذخیره شد.',
                ].join(' '),
              );
            }
          }
        }
      }
    }
    final target = _sessionFallbackModel ?? model;
    if (!_engine.isLoaded || _engine.loadedModelId != target.id) {
      await _engine.load(target, config: _engineConfig(settings));
    }
    return _engine.transcribe(
      prepared,
      language: effectiveLanguage,
      initialPrompt: prompt,
      config: config,
    );
  }

  @override
  DictationState build() {
    final audio = ref.read(audioCaptureProvider);
    ref.onDispose(() {
      _timer?.cancel();
      _sub?.cancel();
      audio.stop();
    });
    return const DictationState();
  }

  int _threadsFor(AppSettings s) {
    final cores = ref.read(deviceStatusProvider).cores;
    final limit = cores > 0 ? math.min(4, cores) : 4;
    return s.threads.clamp(1, limit > 0 ? limit : 1);
  }

  /// v2.2.1: Lombalo mode is only active while its own model is selected; a
  /// stale `lombaloBilingualEnabled` flag must never disable the Smart Mixed
  /// `fa.tzf` pipeline.
  bool _lombaloActiveFor(AppSettings s) {
    if (!s.lombaloBilingualEnabled) return false;
    final selected = _selectedModel(s);
    if (selected == null) return true;
    return !MixedAsrCompanion.appliesTo(selected);
  }

  EngineConfig _engineConfig(AppSettings s, {bool live = false}) {
    final lombalo = _lombaloActiveFor(s);
    // v2.2.0: Smart Mixed Persian + English applies when the official fa.tzf
    // judge pack is the selected TinyASR model (and the Lombalo mode is off).
    final selected = _selectedModel(s);
    final smartMixed = s.smartMixedEnabled && !lombalo && MixedAsrCompanion.appliesTo(selected);
    final companionPath = smartMixed
        ? MixedAsrCompanion.companionPath(ref.read(modelsProvider), judgeModelId: selected?.id)
        : null;
    final useContext = lombalo || s.tinyAsrContextBiasEnabled;
    String? context;
    var contextScore = 0.0;
    if (useContext) {
      context = LombaloBilingual.buildContextPhrases(
        dictionaryEntries: ref.read(dictionaryProvider),
        enabledPackTerms: activePackTerms(s.enabledPacks),
      );
      contextScore = EngineConfig.clampContextScore(
          lombalo ? LombaloBilingual.testedContextScore : s.tinyAsrContextScore);
    }
    return EngineConfig(
      threads: _threadsFor(s),
      beamSize: lombalo ? LombaloBilingual.testedBeam : (live ? 1 : s.beamSize),
      temperature: live ? 0.0 : s.temperature,
      maxContext: s.maxContext,
      live: live,
      quietBoost: false,
      gainDb: MicSensitivity.maxGainDb(s.micSensitivity),
      tinylidEnabled: s.tinyAsrTinylidEnabled,
      contextPhrases: context,
      contextScore: contextScore,
      smartMixedEnabled: smartMixed,
      companionModelPath: companionPath,
    );
  }

  InstalledModel? _selectedModel(AppSettings settings) =>
      selectedModelOf(settings, ref.read(modelsProvider));

  Future<void> _ensureLoaded(InstalledModel model, AppSettings settings) async {
    final engine = _engine;
    if (!engine.isLoaded || engine.loadedModelId != model.id) {
      await engine.load(model, config: _engineConfig(settings));
    }
  }

  void _fail(String message) {
    state = state.copyWith(
      status: DictationStatus.idle,
      error: message,
      provisionalText: '',
      streaming: false,
    );
  }

  Future<bool> _prepareStart({required bool streaming}) async {
    if (state.status == DictationStatus.listening || state.isBusy || state.batchRunning) return false;
    final settings = ref.read(settingsProvider);
    // v2.0.0: apply selected desktop microphone + enable switch naturally.
    ref.read(audioCaptureProvider).configureDesktopMic(
          deviceId: settings.desktopMicDeviceId,
          enabled: settings.desktopMicEnabled,
        );
    final model = _selectedModel(settings);
    if (model == null) {
      _fail('هیچ مدلی انتخاب نشده است. از «مرکز مدل» یک مدل GGML/GGUF/TinyASR دانلود و انتخاب کنید.');
      return false;
    }
    if (!model.supported) {
      final info = ModelFormatRouter.infoForKeys(model.format, model.runtime);
      _fail('این مدل به رانتایم ${info.runtime.name} نیاز دارد که در این نسخه بسته‌بندی نشده است. '
          '${info.noteFa}');
      return false;
    }
    // Desktop: Whisper runs through whisper-cli or the bundled desktop FFI
    // library; TinyASR / audio.cpp only when their desktop FFI library is
    // bundled beside the executable.
    final desktopSupport = ref.read(platformSupportProvider);
    if (desktopSupport.isDesktop) {
      // v2.0.1: TinyASR (.tzf/.tzf.gz) and audio.cpp (TinyASR GGUF) run on
      // desktop when their bundled FFI library is actually present & loadable.
      final libs = DesktopEngineLibraries.detect();
      final desktopRejection = DesktopModelPolicy.rejectionFa(model, desktopSupport, libraries: libs);
      if (desktopRejection != null) {
        _fail(desktopRejection);
        return false;
      }
    }

    // Memory guard
    var warning = '';
    final status = ref.read(deviceStatusProvider);
    if (status.availableRamMb > 0) {
      final verdict = MemoryGuard.evaluate(
          modelSizeBytes: model.sizeBytes, availableRamMb: status.availableRamMb);
      if (verdict.level == MemoryWarningLevel.danger) {
        _fail(verdict.messageFa);
        return false;
      }
      if (verdict.shouldWarn) warning = verdict.messageFa;
    }

    final cloud = isCloudModel(model);
    if (cloud && streaming) {
      warning = [
        if (warning.isNotEmpty) warning,
        'استریم زنده برای مدل‌های ابری در دسترس نیست؛ ضبط ادامه دارد و متن در پایان ضبط ارسال و رونویسی می‌شود.',
      ].join(' ');
    }
    _sessionModel = model;
    _sessionFallbackModel = null;
    state = state.copyWith(
      status: DictationStatus.loadingModel,
      error: '',
      warning: warning,
      confirmedText: '',
      provisionalText: '',
      recentLevels: const [],
      lastRtf: null,
      lastModelName: model.displayName,
      streaming: streaming,
    );

    try {
      if (!cloud) await _ensureLoaded(model, settings);
      final bridge = ref.read(platformBridgeProvider);
      if (!status.microphoneGranted) {
        final granted = await bridge.requestPermission('microphone');
        if (!granted) {
          _fail('دسترسی میکروفن داده نشد. از بخش «راه‌اندازی» در تنظیمات، اجازهٔ ضبط صدا را فعال کنید.');
          return false;
        }
      }
      _coord.beginSession();
      _pauseGate.reset();
      _vad = EnergyVad(
        threshold: settings.vadThreshold,
        silenceMs: settings.vadSilenceMs,
        sensitivity: settings.micSensitivity,
      );
      _totalSamples = 0;
      _committedTranscript = '';
      _streaming = streaming;
      _bookmarks = [];
      state = state.copyWith(bookmarks: const []);
      await _startJournal();
      await _audio.start(sampleRate: 16000);
      _sub?.cancel();
      _sub = _audio.packets.listen(_onPacket, onError: (Object e) {
        // Desktop CLI recorder exited unexpectedly (device busy / no audio
        // server): stop cleanly and show the honest reason instead of crashing.
        if (state.status == DictationStatus.listening) {
          _fail(e is AudioCaptureException ? e.message : 'ضبط صدا متوقف شد: $e');
          unawaited(_audio.stop().then((_) {}, onError: (_) {}));
        }
      });
      // v1.8.0: only «استریمینگ» starts the live partial-decoding timer; in
      // «زنده» the audio is recorded silently and transcribed after stop.
      if (DictationModePolicy.liveTickWhileListening(streaming: _streaming)) {
        _timer = Timer.periodic(
            Duration(milliseconds: settings.streamingStepMs.clamp(300, 3000)), (_) => _tick());
      }
      state = state.copyWith(
        status: DictationStatus.listening,
        elapsedMs: 0,
        vadInSpeech: false,
        provisionalText: '',
        paused: false,
      );
      return true;
    } catch (e) {
      _fail(e is AppException
          ? (e.detail == null || e.detail!.isEmpty ? e.message : '${e.message} — ${e.detail}')
          : 'شروع ضبط ناموفق بود: $e');
      try {
        await _audio.stop();
      } catch (_) {}
      return false;
    }
  }

  /// Classic dictation: record an utterance, finalize on stop (or on silence
  /// when auto-finalize is enabled).
  Future<void> start() => _prepareStart(streaming: false);

  /// Streaming mode: continuous processing; each VAD segment is committed and
  /// listening continues, provisional words appear live in gray.
  Future<void> startStreaming() => _prepareStart(streaming: true);

  /// v1.5.0 pause/resume: while paused the mic keeps draining but every packet
  /// is discarded (not appended to the segment, not transcribed). On resume the
  /// VAD restarts cleanly and the same segment continues, so the final text
  /// concatenates seamlessly without any gap marker or duplicated audio.
  void pause() {
    if (state.status != DictationStatus.listening || state.paused) return;
    if (!_pauseGate.pause()) return;
    _timer?.cancel();
    _timer = null;
    _vad.reset();
    state = state.copyWith(paused: true, provisionalText: '', level: 0, vadInSpeech: false);
  }

  void resume() {
    if (state.status != DictationStatus.listening || !state.paused) return;
    _pauseGate.resume();
    final settings = ref.read(settingsProvider);
    _vad = EnergyVad(
      threshold: settings.vadThreshold,
      silenceMs: settings.vadSilenceMs,
      sensitivity: settings.micSensitivity,
    );
    state = state.copyWith(paused: false, vadInSpeech: false);
    if (DictationModePolicy.liveTickWhileListening(streaming: _streaming)) {
      _timer = Timer.periodic(
          Duration(milliseconds: settings.streamingStepMs.clamp(300, 3000)), (_) => _tick());
    }
  }

  void _onPacket(AudioCapturePacket packet) {
    if (state.status != DictationStatus.listening || state.paused) return;
    final settings = ref.read(settingsProvider);
    var decision = VadDecision.silence;
    if (packet.samples.isNotEmpty && _pauseGate.shouldAppend(packet.samples.length)) {
      _coord.appendSamples(packet.samples);
      _totalSamples += packet.samples.length;
      // v1.6.0 crash-safe journal: flush audio chunks every ~20 s.
      final journal = _journal;
      if (journal != null && journal.appendAudio(packet.samples) && !_journalFlushBusy) {
        _journalFlushBusy = true;
        unawaited(journal.flushAudio().whenComplete(() => _journalFlushBusy = false));
      }
      // v1.6.0 mic sensitivity: standard mode uses raw frames (room hum does
      // not trigger); only above standard the frame is gently normalized.
      final vadFrame = MicSensitivity.normalizesVadFrames(settings.micSensitivity)
          ? AdaptiveGain.normalizeFrame(
              packet.samples,
              maxGainDb: MicSensitivity.maxGainDb(settings.micSensitivity),
            )
          : packet.samples;
      decision = _vad.analyzeFrame(vadFrame);
    }
    // v1.8.0: real RMS → dBFS display level (silence ≈ 0, speech ≈ high).
    final level = WaveformMapping.levelFromRms(packet.rms);
    final levels = [...state.recentLevels, level];
    if (levels.length > 96) levels.removeRange(0, levels.length - 96);
    state = state.copyWith(
      level: level,
      rms: packet.rms,
      recentLevels: levels,
      elapsedMs: _totalSamples * 1000 ~/ 16000,
      vadInSpeech: _vad.inSpeech,
    );
    if (decision == VadDecision.speechEnd) {
      if (_streaming) {
        // Auto-endpoint: commit this segment and keep listening.
        unawaited(_finalizeSegment(auto: true));
      } else if (settings.autoFinalizeOnSilence) {
        unawaited(stop());
      }
    }
    if (_streaming && _coord.segmentDurationMs > 24000 && !_segmentCommitting) {
      // Keep segments within whisper's window.
      unawaited(_finalizeSegment(auto: true));
    }
  }

  Future<void> _tick() async {
    // v1.8.0: «زنده» must never emit live text while speaking — only
    // «استریمینگ» runs the incremental live decoder.
    if (!DictationModePolicy.liveTickWhileListening(streaming: _streaming)) return;
    if (state.status != DictationStatus.listening || state.paused || _inferBusy || _finalizing || _segmentCommitting) {
      return;
    }
    final settings = ref.read(settingsProvider);
    final active = _sessionFallbackModel ?? _sessionModel ?? _selectedModel(settings);
    // Cloud STT is file-based: streaming windows cannot call it; recording
    // still continues and the final pass (with offline fallback) transcribes it.
    if (active != null && isCloudModel(active)) return;
    _inferBusy = true;
    try {
      final pipeline = ref.read(postPipelineProvider);
      final lang = LanguageModeX.fromKey(settings.languageMode).whisperLanguage;
      final prompt = pipeline.config.buildCompactInitialPrompt();
      // Quiet-voice friendly silence trim threshold (v1.6.0 sensitivity).
      final trimThreshold = settings.micSensitivity >= 1.5
          ? math.max(0.0012, settings.vadThreshold * 0.12)
          : math.max(0.004, settings.vadThreshold * 0.35);
      final outcome = await _live.tick(
        vadEnabled: settings.vadEnabled,
        trimThreshold: trimThreshold,
        transcribe: (samples) => _transcribeActive(
          samples,
          language: lang,
          prompt: prompt,
          config: _engineConfig(settings, live: true),
          live: true,
        ),
      );
      if (state.status != DictationStatus.listening) return;
      if (outcome == null) return;
      final res = outcome.result;
      final confSeg = pipeline.processPartial(outcome.confirmed);
      final prov = pipeline.processPartial(outcome.provisional);
      state = state.copyWith(
        confirmedText: _joinTranscript(_committedTranscript, confSeg),
        provisionalText: prov,
        lastRtf: res.rtf,
        lastElapsedMs: res.elapsedMs,
      );
      _journalTextThrottled();
    } catch (_) {
      // transient inference failure while streaming: keep listening, try next tick
    } finally {
      _inferBusy = false;
    }
  }

  String _joinTranscript(String prefix, String segment) {
    // v1.6.0: word-level overlap dedup at the seam (never repeat the tail of
    // the committed text when a new segment starts mid-sentence).
    return TranscriptDedupe.join(prefix, segment);
  }

  /// Finalizes the current speech segment: full transcription of the segment
  /// audio with the full dynamic prompt, appended to the committed transcript.
  /// In streaming mode the session keeps listening for the next segment.
  Future<void> _finalizeSegment({required bool auto}) async {
    if (_segmentCommitting) return;
    _segmentCommitting = true;
    try {
      var guard = 0;
      while (_inferBusy && guard < 400) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        guard++;
      }
      final settings = ref.read(settingsProvider);
      final pipeline = ref.read(postPipelineProvider);
      final samples = _coord.segmentAudio;
      var finalText = '';
      var elapsedMs = 0;
      double? rtf;
      if (samples.isNotEmpty) {
        var audio = samples;
        if (settings.vadEnabled && audio.length > 16000 ~/ 4) {
          final trimmed = SilenceTrimmer.trim(audio,
              threshold: settings.micSensitivity >= 1.5 ? settings.vadThreshold * 0.15 : settings.vadThreshold * 0.5);
          if (trimmed.isNotEmpty) audio = trimmed;
        }
        final lang = LanguageModeX.fromKey(settings.languageMode).whisperLanguage;
        final res = await _transcribeActive(
          audio,
          language: lang,
          prompt: pipeline.config.initialPromptEnabled ? pipeline.config.buildInitialPrompt() : '',
          config: _engineConfig(settings),
        );
        elapsedMs = res.elapsedMs;
        rtf = res.rtf;
        finalText = pipeline.process(res.text);
        finalText = await _maybeTranslate(finalText, audio, settings);
      }
      if (state.status != DictationStatus.listening && !_finalizing) {
        // stopped meanwhile; still commit what we have
      }
      final segDurationMs = _coord.segmentDurationMs;
      _coord.resetSegment();
      _coord.markFinalized();
      if (finalText.trim().isNotEmpty) {
        _committedTranscript = _joinTranscript(_committedTranscript, finalText);
        final audioPath = settings.keepAudio ? await _saveAudioFile(samples, prefix: 'mic') : null;
        if (settings.saveHistory && _streaming) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final activeModel = _sessionFallbackModel ?? _sessionModel;
          if (_appendTarget?.id != null) {
            await ref.read(historyProvider.notifier).appendSegment(
                  _appendTarget!.id!,
                  StoredTranscriptSegment(
                    createdAtMs: now,
                    text: finalText.trim(),
                    audioPath: audioPath,
                    durationMs: segDurationMs,
                  ),
                );
            state = state.copyWith(lastRecordId: _appendTarget!.id);
          } else {
            final savedId = await ref.read(historyProvider.notifier).add(TranscriptionRecord(
                  text: finalText.trim(),
                  createdAtMs: now,
                  durationMs: segDurationMs,
                  modelId: activeModel?.id ?? _engine.loadedModelId,
                  language: LanguageModeX.fromKey(settings.languageMode).historyLanguage,
                  source: 'mic',
                  rtf: rtf,
                  audioPath: audioPath,
                ));
            if (savedId != null) state = state.copyWith(lastRecordId: savedId);
          }
        }
      }
      if (state.status == DictationStatus.listening) {
        state = state.copyWith(
          confirmedText: _committedTranscript,
          provisionalText: '',
          vadInSpeech: false,
          lastRtf: rtf ?? state.lastRtf,
          lastElapsedMs: elapsedMs,
        );
        _journalTextThrottled(force: true);
      }
    } catch (_) {
      // keep listening; the next segment/tick will retry
    } finally {
      _segmentCommitting = false;
    }
  }

  Future<String?> _saveAudioFile(Float32List samples, {required String prefix}) async {
    try {
      if (samples.isEmpty) return null;
      final settings = ref.read(settingsProvider);
      if (!settings.saveHistoryAudio) return null;
      return await ref.read(historyAudioStoreProvider).saveSamplesWav(
            samples,
            prefix: prefix,
            encrypt: settings.encryptHistoryAudio,
          );
    } catch (_) {
      return null;
    }
  }

  Future<void> stop() async {
    if (state.status != DictationStatus.listening) return;
    _timer?.cancel();
    _timer = null;
    await _sub?.cancel();
    _sub = null;
    try {
      await _audio.stop();
    } catch (_) {}
    if (state.paused) state = state.copyWith(paused: false);
    await _finalizeUtterance();
  }

  Future<void> _finalizeUtterance() async {
    if (_finalizing) return;
    _finalizing = true;
    final wasStreaming = _streaming;
    state = state.copyWith(status: DictationStatus.transcribing, provisionalText: '');
    try {
      // Wait for any in-flight live tick / segment commit.
      var guard = 0;
      while ((_inferBusy || _segmentCommitting) && guard < 400) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        guard++;
      }
      final settings = ref.read(settingsProvider);
      final pipeline = ref.read(postPipelineProvider);
      final samples = _coord.segmentAudio;
      var finalText = _committedTranscript;
      var remainderText = '';
      var elapsedMs = state.lastElapsedMs;
      double? rtf = state.lastRtf;
      final segDurationMs = _coord.segmentDurationMs;
      List<StoredTimedSegment> timedSegments = const [];
      if (samples.isNotEmpty) {
        var audio = samples;
        if (settings.vadEnabled && audio.length > 16000 ~/ 4) {
          final trimmed = SilenceTrimmer.trim(audio,
              threshold: settings.micSensitivity >= 1.5 ? settings.vadThreshold * 0.15 : settings.vadThreshold * 0.5);
          if (trimmed.isNotEmpty) audio = trimmed;
        }
        final lang = LanguageModeX.fromKey(settings.languageMode).whisperLanguage;
        final res = await _transcribeActive(
          audio,
          language: lang,
          prompt: pipeline.config.initialPromptEnabled ? pipeline.config.buildInitialPrompt() : '',
          config: _engineConfig(settings),
        );
        elapsedMs = res.elapsedMs;
        rtf = res.rtf;
        if (res.segments.isNotEmpty) {
          timedSegments = [
            for (final s in res.segments)
              if (s.text.trim().isNotEmpty)
                StoredTimedSegment(startMs: s.t0Ms, endMs: s.t1Ms, text: s.text.trim()),
          ];
        }
        var processed = pipeline.process(res.text);
        if (settings.llmEnabled && processed.trim().isNotEmpty) {
          try {
            final refined = await ref.read(llmRefinerProvider).refine(processed);
            if (refined.trim().isNotEmpty) processed = refined.trim();
          } catch (e) {
            state = state.copyWith(
                error: e is AppException ? 'بازنویسی LLM ناموفق بود: ${e.message}' : 'بازنویسی LLM ناموفق بود');
          }
        }
        // v1.7.0 optional cloud bilingual second pass (strict: Persian verbatim,
        // only spoken English words written in Persian script → Latin).
        processed = await _maybeBilingualPolish(processed, settings);
        // v1.6.0 «فارسی بگو، انگلیسی تحویل بگیر» (cloud only; honest notice).
        processed = await _maybeTranslate(processed, audio, settings);
        var remainder = processed.trim();
        if (settings.autoParagraphing && remainder.isNotEmpty) {
          remainder = AutoParagraph.apply(remainder);
        }
        remainderText = remainder;
        finalText = _joinTranscript(_committedTranscript, remainderText);
        if (settings.autoParagraphing && _committedTranscript.trim().isNotEmpty) {
          finalText = AutoParagraph.apply(finalText);
        }
      }
      final sessionMs = _totalSamples * 1000 ~/ 16000;
      _coord.endSegment();
      _coord.resetSegment();
      _streaming = false;
      if (finalText.trim().isEmpty) {
        state = state.copyWith(
            status: DictationStatus.idle, provisionalText: '', streaming: false, confirmedText: finalText);
        await _finishJournal(completed: false);
        return;
      }
      // Save the audio of the finalized remainder for playback in History.
      String? audioPath;
      if (settings.saveHistoryAudio && samples.isNotEmpty && segDurationMs >= 200) {
        audioPath = await _saveAudioFile(samples, prefix: 'mic');
      }
      state = state.copyWith(
        status: DictationStatus.idle,
        confirmedText: finalText,
        provisionalText: '',
        streaming: false,
        lastRtf: rtf,
        lastElapsedMs: elapsedMs,
      );
      if (settings.saveHistory) {
        final recordText = wasStreaming ? remainderText : finalText.trim();
        if (recordText.isNotEmpty) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final dur = wasStreaming ? segDurationMs : (sessionMs > 0 ? sessionMs : segDurationMs);
          if (_appendTarget?.id != null) {
            await ref.read(historyProvider.notifier).appendSegment(
                  _appendTarget!.id!,
                  StoredTranscriptSegment(
                    createdAtMs: now,
                    text: recordText,
                    audioPath: audioPath,
                    durationMs: dur,
                  ),
                );
            state = state.copyWith(lastRecordId: _appendTarget!.id);
          } else {
            final activeModel = _sessionFallbackModel ?? _sessionModel;
            final savedId = await ref.read(historyProvider.notifier).add(TranscriptionRecord(
                  text: recordText,
                  createdAtMs: now,
                  durationMs: dur,
                  modelId: activeModel?.id ?? _engine.loadedModelId,
                  language: LanguageModeX.fromKey(settings.languageMode).historyLanguage,
                  source: 'mic',
                  rtf: rtf,
                  audioPath: audioPath,
                  timedSegments: timedSegments,
                  bookmarks: _bookmarks,
                ));
            if (savedId != null) state = state.copyWith(lastRecordId: savedId);
          }
        }
      }
      _appendTarget = null;
      await _finishJournal(completed: true);
    } catch (e) {
      _fail(e is AppException ? e.message : 'رونویسی ناموفق بود: $e');
    } finally {
      _finalizing = false;
    }
  }

  void clearText() {
    _coord.resetSegment();
    _committedTranscript = '';
    _bookmarks = [];
    state = state.copyWith(
      confirmedText: '',
      provisionalText: '',
      error: '',
      warning: '',
      elapsedMs: 0,
      lastRtf: null,
      recentLevels: const [],
      lastSegments: const [],
      bookmarks: const [],
      clearLastRecord: true,
    );
  }

  /// Sets transcript text manually (user edit in Dictation Studio).
  void setText(String text) {
    _committedTranscript = text;
    state = state.copyWith(confirmedText: text, provisionalText: '');
  }

  // ---------------------------------------------------------------------------
  // v1.6.0 — bookmarks, crash-safe journal, Persian→English translation
  // ---------------------------------------------------------------------------

  /// Drops a bookmark pin at the current elapsed second of the live recording
  /// (optional quick note). Persisted when the dictation is saved.
  void addBookmark({String? note}) {
    if (state.status != DictationStatus.listening) return;
    final clean = note?.trim() ?? '';
    final next = [
      ..._bookmarks,
      StoredBookmark(atMs: state.elapsedMs, note: clean.isEmpty ? null : clean),
    ]..sort((a, b) => a.atMs.compareTo(b.atMs));
    _bookmarks = next;
    state = state.copyWith(bookmarks: List.unmodifiable(next));
  }

  void removeBookmarkAt(int atMs) {
    _bookmarks = [..._bookmarks]..removeWhere((b) => b.atMs == atMs);
    state = state.copyWith(bookmarks: List.unmodifiable(_bookmarks));
  }

  Future<void> _startJournal() async {
    await _finishJournal(completed: false);
    try {
      final base = await ref.read(platformBridgeProvider).getAppDocumentsDir();
      if (base == null) return;
      final root = Directory(base);
      if (!await root.exists()) await root.create(recursive: true);
      _journal = await SessionJournal.start(root);
      _lastJournalTextAt = 0;
    } catch (_) {
      _journal = null;
    }
  }

  Future<void> _finishJournal({required bool completed}) async {
    final j = _journal;
    _journal = null;
    if (j == null) return;
    try {
      if (completed) {
        await j.complete();
      } else {
        await j.discard();
      }
    } catch (_) {}
  }

  void _journalTextThrottled({bool force = false}) {
    final j = _journal;
    if (j == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastJournalTextAt < 4000) return;
    _lastJournalTextAt = now;
    unawaited(j.appendTranscript(state.confirmedText, provisional: state.provisionalText));
  }

  /// v1.7.0 optional bilingual second pass: only when the user enabled it,
  /// the mode is auto / فارسی+انگلیسی, and a cloud chat provider is configured.
  /// Never blocks or loses text: on any failure the original text is kept.
  Future<String> _maybeBilingualPolish(String text, AppSettings settings) async {
    if (!settings.bilingualCloudPolish) return text;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    final mode = LanguageModeX.fromKey(settings.languageMode);
    CloudConfig? chat;
    try {
      chat = await chatConfig(settings);
    } catch (_) {
      chat = null;
    }
    final hasChat = chat != null && chat.apiKey.trim().isNotEmpty && chat.model.trim().isNotEmpty;
    if (!BilingualPolish.shouldRun(
      enabled: settings.bilingualCloudPolish,
      hasCloudChat: hasChat,
      mode: mode,
    )) {
      state = state.copyWith(warning: BilingualPolish.noCloudNotice);
      return text;
    }
    try {
      final res = await ref.read(smartTextServiceProvider).polishBilingual(trimmed, chat);
      if (res.usedCloud && res.text.trim().isNotEmpty) return res.text.trim();
      if (res.notice.isNotEmpty) state = state.copyWith(warning: res.notice);
    } catch (_) {
      state = state.copyWith(warning: 'اصلاح نهایی آنلاین انجام نشد؛ متن اصلی حفظ شد.');
    }
    return text;
  }

  /// v1.6.0 «فارسی بگو، انگلیسی تحویل بگیر»: cloud-only translation with an
  /// explicit, honest Persian notice when no cloud provider is configured.
  Future<String> _maybeTranslate(String text, Float32List samples, AppSettings settings) async {
    if (!settings.translateToEnglish) return text;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    CloudConfig? chat;
    try {
      chat = await chatConfig(settings);
    } catch (_) {
      chat = null;
    }
    final chatOk = chat != null && chat.apiKey.trim().isNotEmpty && chat.model.trim().isNotEmpty;
    CloudConfig? stt;
    final model = _sessionFallbackModel ?? _sessionModel ?? _selectedModel(settings);
    if (model != null && isCloudModel(model)) {
      try {
        stt = await cloudConfigForModel(model, settings);
      } catch (_) {
        stt = null;
      }
    }
    final sttOk = stt != null &&
        stt.apiKey.trim().isNotEmpty &&
        TranslationGate.supportsAudioTranslation(stt.providerId) &&
        TranslationGate.isWhisperLikeModel(stt.model);
    final support = TranslationGate.evaluate(
      hasCloudSttKey: sttOk,
      hasChatKey: chatOk,
      sttSupportsAudioTranslation: true,
    );
    if (!support.available) {
      state = state.copyWith(warning: support.notice);
      return text;
    }
    final cloud = ref.read(cloudServiceProvider);
    try {
      if (support.chatTranslation) {
        final out = await cloud.translateTextToEnglish(chat!, trimmed);
        if (out.trim().isNotEmpty) return out.trim();
      }
      if (support.audioTranslation && samples.isNotEmpty) {
        final res = await cloud.translateAudio(stt!, samples, language: 'fa');
        if (res.text.trim().isNotEmpty) return res.text.trim();
      }
    } catch (e) {
      final reason = e is CloudException ? e.message : '$e';
      state = state.copyWith(
        warning: 'ترجمهٔ آنلاین انجام نشد ($reason)؛ متن اصلی حفظ شد.',
      );
    }
    return text;
  }

  // -------------------------------------------------------------------------
  // File transcription (chunked, monotonic progress, cancellable)
  // -------------------------------------------------------------------------

  void cancelFileTranscription() => _cancelFile = true;

  Future<BatchTranscription?> transcribeFile(PickedFile file) async {
    if (state.batchRunning) return null;
    final settings = ref.read(settingsProvider);
    final model = _selectedModel(settings);
    if (model == null) {
      throw AppException('هیچ مدلی انتخاب نشده است. ابتدا از «مرکز مدل» یک مدل انتخاب کنید.');
    }
    if (!model.supported) {
      throw AppException('این مدل روی موتور بسته‌بندی‌شدهٔ این نسخه اجرا نمی‌شود.');
    }
    final desktopRejection = DesktopModelPolicy.rejectionFa(model, ref.read(platformSupportProvider));
    if (desktopRejection != null) {
      throw AppException(desktopRejection);
    }
    final pipeline = ref.read(postPipelineProvider);
    _cancelFile = false;
    state = state.copyWith(
      status: DictationStatus.loadingModel,
      error: '',
      batchRunning: true,
      fileProgress: 0,
      filePositionMs: 0,
      fileTotalMs: 0,
      clearFileEta: true,
      confirmedText: '',
      provisionalText: '',
      lastSegments: const [],
    );
    try {
      if (!isCloudModel(model)) await _ensureLoaded(model, settings);
      final bridge = ref.read(platformBridgeProvider);
      final decoded = await bridge.decodeAudioFile(file);
      if (decoded == null || decoded.samples.isEmpty) {
        throw AppException('فایل صوتی قابل خواندن نبود', detail: file.name);
      }
      final totalMs = (decoded.samples.length * 1000 / 16000).round();
      state = state.copyWith(
        status: DictationStatus.transcribing,
        fileTotalMs: totalMs,
        filePositionMs: 0,
        fileProgress: 0,
      );
      final lang = LanguageModeX.fromKey(settings.languageMode).whisperLanguage;
      final basePrompt = pipeline.config.initialPromptEnabled ? pipeline.config.buildInitialPrompt() : '';
      _sessionModel = model;
      _sessionFallbackModel = null;
      final transcriber = FileTranscriber(
        silenceThreshold: settings.micSensitivity >= 1.5 ? 0.002 : 0.008,
      );
      final result = await transcriber.run(
        samples: decoded.samples,
        language: lang,
        basePrompt: basePrompt,
        isCanceled: () => _cancelFile,
        transcribe: (chunk, {required prompt}) async {
          final res = await _transcribeActive(
            chunk,
            language: lang,
            prompt: prompt,
            config: _engineConfig(settings),
          );
          final processed = pipeline.process(res.text);
          final segs = res.segments.isNotEmpty
              ? [
                  for (final s in res.segments)
                    if (pipeline.process(s.text).trim().isNotEmpty)
                      TranscriptionSegment(
                        t0Ms: s.t0Ms,
                        t1Ms: s.t1Ms,
                        text: pipeline.process(s.text),
                      ),
                ]
              : const <TranscriptionSegment>[];
          return InferenceResult(
            text: processed,
            segments: segs,
            language: res.language,
            elapsedMs: res.elapsedMs,
            audioMs: res.audioMs,
          );
        },
        onProgress: (progress) {
          state = state.copyWith(
            fileProgress: progress.progress,
            filePositionMs: progress.processedMs,
            fileTotalMs: progress.totalMs,
            fileEtaMs: progress.etaMs,
            confirmedText: progress.textSoFar,
            provisionalText: progress.chunkText,
            lastRtf: progress.rtf,
            lastElapsedMs: progress.elapsedMs,
          );
        },
      );
      var fullText = result.text.trim();
      // v1.7.0 optional cloud bilingual second pass for file transcripts too.
      fullText = await _maybeBilingualPolish(fullText, settings);
      // v1.6.0: optional Persian→English cloud translation + auto paragraphing.
      final translatedText = await _maybeTranslate(fullText, decoded.samples, settings);
      final wasTranslated = translatedText.trim() != fullText;
      if (wasTranslated) fullText = translatedText.trim();
      if (settings.autoParagraphing && fullText.isNotEmpty) {
        fullText = AutoParagraph.apply(fullText);
      }
      final audioMs = result.audioMs;
      final rtf = result.rtf;
      String? audioPath;
      if (settings.saveHistoryAudio && !result.canceled) {
        audioPath = await _copyFileToAudioDir(file);
      }
      if (!result.canceled && fullText.isNotEmpty && settings.saveHistory) {
        final savedId = await ref.read(historyProvider.notifier).add(TranscriptionRecord(
              text: fullText,
              createdAtMs: DateTime.now().millisecondsSinceEpoch,
              durationMs: audioMs,
              modelId: (_sessionFallbackModel ?? model).id,
              language: LanguageModeX.fromKey(settings.languageMode).historyLanguage,
              source: 'file',
              rtf: rtf,
              audioPath: audioPath,
              timedSegments: wasTranslated
                  ? const []
                  : [
                      for (final s in result.segments)
                        if (s.text.trim().isNotEmpty)
                          StoredTimedSegment(startMs: s.startMs, endMs: s.endMs, text: s.text.trim()),
                    ],
            ));
        state = state.copyWith(lastRecordId: savedId);
      }
      state = state.copyWith(
        status: DictationStatus.idle,
        batchRunning: false,
        confirmedText: fullText,
        provisionalText: '',
        elapsedMs: audioMs,
        fileProgress: result.canceled ? state.fileProgress : 1.0,
        filePositionMs: result.canceled ? state.filePositionMs : audioMs,
        fileTotalMs: audioMs,
        clearFileEta: true,
        lastRtf: rtf,
        lastElapsedMs: result.elapsedMs,
        lastSegments: result.segments,
      );
      return BatchTranscription(
        text: fullText,
        segments: result.segments,
        rtf: rtf,
        elapsedMs: result.elapsedMs,
        audioMs: audioMs,
        language: result.language,
        canceled: result.canceled,
      );
    } catch (e) {
      state = state.copyWith(status: DictationStatus.idle, batchRunning: false, clearFileEta: true);
      rethrow;
    }
  }

  Future<String?> _copyFileToAudioDir(PickedFile file) async {
    try {
      final settings = ref.read(settingsProvider);
      if (!settings.saveHistoryAudio) return null;
      return await ref.read(historyAudioStoreProvider).saveFileCopy(
            file.path,
            prefix: 'file',
            encrypt: settings.encryptHistoryAudio,
            originalName: file.name,
          );
    } catch (_) {
      return null;
    }
  }

  Future<BenchmarkResult> benchmarkModel(InstalledModel model) async {
    final settings = ref.read(settingsProvider);
    final engine = _engine;
    final lang = LanguageModeX.fromKey(settings.languageMode) == LanguageMode.english ? 'en' : 'fa';
    final result = await DeviceBenchmark.run(
      engine: engine,
      model: model,
      config: _engineConfig(settings),
      language: lang,
    );
    await ref.read(modelsProvider.notifier).updateRtf(model.id, result.rtf);
    return result;
  }
}

final dictationProvider =
    NotifierProvider<DictationController, DictationState>(DictationController.new);
