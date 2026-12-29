import 'dart:convert';

import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import 'backup.dart';
import 'database.dart';
import 'history_search.dart';
import 'models.dart';
import '../post_processing/custom_dictionary.dart' show DictionaryRule;

class SettingsRepository {
  final AppDatabase _appDb;
  static const String _key = 'app_settings';

  SettingsRepository(this._appDb);

  /// True when the app has saved settings before (i.e. not the first run).
  Future<bool> hasSaved() async {
    final db = await _appDb.database;
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [_key], limit: 1);
    return rows.isNotEmpty;
  }

  Future<AppSettings> load() async {
    final db = await _appDb.database;
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [_key], limit: 1);
    if (rows.isEmpty) return const AppSettings();
    try {
      final decoded = jsonDecode(rows.first['value'] as String);
      if (decoded is Map<String, dynamic>) {
        return AppSettings.fromJson(decoded);
      }
    } catch (_) {
      // corrupted settings fall back to defaults instead of crashing the app
    }
    return const AppSettings();
  }

  Future<void> save(AppSettings settings) async {
    final db = await _appDb.database;
    await db.rawInsert(
      'INSERT OR REPLACE INTO settings(key, value) VALUES(?, ?)',
      [_key, jsonEncode(settings.toJson())],
    );
  }
}

class TranscriptionRepository {
  final AppDatabase _appDb;

  TranscriptionRepository(this._appDb);

  Future<int> insert(TranscriptionRecord record) async {
    final db = await _appDb.database;
    return db.insert('transcriptions', record.toRow());
  }

  Future<List<TranscriptionRecord>> list({
    String query = '',
    HistoryFilter filter = HistoryFilter.all,
    HistorySort sort = HistorySort.newest,
    String? folderId,
    int limit = 300,
    int offset = 0,
  }) async {
    final db = await _appDb.database;
    final q = HistoryQuery(text: query, filter: filter, sort: sort, folderId: folderId);
    final rows = await db.query(
      'transcriptions',
      where: q.whereClause,
      whereArgs: q.whereClause == null ? null : q.whereArgs,
      orderBy: q.effectiveOrderByClause,
      limit: limit,
      offset: offset,
    );
    return rows.map(TranscriptionRecord.fromRow).toList();
  }

  Future<int> count({
    String query = '',
    HistoryFilter filter = HistoryFilter.all,
    HistorySort sort = HistorySort.newest,
    String? folderId,
  }) async {
    final db = await _appDb.database;
    final q = HistoryQuery(text: query, filter: filter, sort: sort, folderId: folderId);
    final where = q.whereClause;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM transcriptions${where == null ? '' : ' WHERE $where'}',
      where == null ? null : q.whereArgs,
    );
    return ((rows.isEmpty ? null : rows.first['c']) as num?)?.toInt() ?? 0;
  }

  Future<List<TranscriptionRecord>> all() async {
    final db = await _appDb.database;
    final rows = await db.query('transcriptions', orderBy: 'created_at DESC, id DESC');
    return rows.map(TranscriptionRecord.fromRow).toList();
  }

  Future<TranscriptionRecord?> getById(int id) async {
    final db = await _appDb.database;
    final rows = await db.query('transcriptions', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : TranscriptionRecord.fromRow(rows.first);
  }

  Future<void> update(TranscriptionRecord record) async {
    final id = record.id;
    if (id == null) return;
    final db = await _appDb.database;
    final row = record.toRow()..remove('id');
    await db.update('transcriptions', row, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setStarred(int id, bool starred) async {
    final db = await _appDb.database;
    await db.update('transcriptions', {'starred': starred ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }

  /// v1.5.0: pin / unpin a history record (always sorted first).
  Future<void> setPinned(int id, bool pinned) async {
    final db = await _appDb.database;
    await db.update('transcriptions', {'pinned': pinned ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }

  /// v1.5.0: set or clear the editable title.
  Future<void> setTitle(int id, String? title) async {
    final db = await _appDb.database;
    final t = title?.trim();
    await db.update(
      'transcriptions',
      {'title': (t == null || t.isEmpty) ? null : t},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// v1.6.0: move a note into a folder (null = بدون پوشه).
  Future<void> setFolder(int id, String? folderId) async {
    final db = await _appDb.database;
    final f = folderId?.trim();
    await db.update(
      'transcriptions',
      {'folder_id': (f == null || f.isEmpty) ? null : f},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// v1.6.0: persist recording bookmarks (timestamped pins).
  Future<void> setBookmarks(int id, List<StoredBookmark> bookmarks) async {
    final db = await _appDb.database;
    await db.update(
      'transcriptions',
      {'bookmarks_json': jsonEncode([for (final b in bookmarks) b.toJson()])},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(int id) async {
    final db = await _appDb.database;
    await db.delete('transcriptions', where: 'id = ?', whereArgs: [id]);
  }

  /// v2.0.0: clears only the audio path of a note (keeps text and metadata).
  Future<void> clearAudioPath(int id, {List<StoredTranscriptSegment>? segments}) async {
    final db = await _appDb.database;
    final values = <String, Object?>{'audio_path': null};
    if (segments != null) {
      values['segments_json'] = segments.isEmpty
          ? null
          : jsonEncode([for (final s in segments) s.toJson()]);
    }
    await db.update('transcriptions', values, where: 'id = ?', whereArgs: [id]);
  }

  /// v2.0.0: notes older than [cutoffMs] for time-based retention cleanup.
  Future<List<TranscriptionRecord>> olderThan(
    int cutoffMs, {
    bool skipPinned = false,
  }) async {
    final db = await _appDb.database;
    final rows = await db.query(
      'transcriptions',
      where: skipPinned ? 'created_at < ? AND pinned = 0' : 'created_at < ?',
      whereArgs: [cutoffMs],
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(TranscriptionRecord.fromRow).toList();
  }

  /// v2.0.0: removes several notes in one transaction.
  Future<int> deleteMany(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final db = await _appDb.database;
    var deleted = 0;
    await db.transaction((txn) async {
      for (final id in ids) {
        deleted += await txn.delete('transcriptions', where: 'id = ?', whereArgs: [id]);
      }
    });
    return deleted;
  }

  Future<void> clear() async {
    final db = await _appDb.database;
    await db.delete('transcriptions');
  }
}

/// Colored folders for History (v1.6.0 schema v5).
class FolderRepository {
  final AppDatabase _appDb;

  FolderRepository(this._appDb);

  Future<List<Folder>> list() async {
    final db = await _appDb.database;
    final rows = await db.query('folders', orderBy: 'sort_order ASC, created_at ASC, id ASC');
    return rows.map(Folder.fromRow).toList();
  }

  Future<void> upsert(Folder folder) async {
    final db = await _appDb.database;
    await db.insert('folders', folder.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Deleting a folder keeps its notes (folder_id becomes NULL).
  Future<void> delete(String id) async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      await txn.update('transcriptions', {'folder_id': null}, where: 'folder_id = ?', whereArgs: [id]);
      await txn.delete('folders', where: 'id = ?', whereArgs: [id]);
    });
  }
}

class ModelRepository {
  final AppDatabase _appDb;

  ModelRepository(this._appDb);

  Future<List<InstalledModel>> list() async {
    final db = await _appDb.database;
    final rows = await db.query('models', orderBy: 'selected DESC, installed_at DESC');
    return rows.map(InstalledModel.fromRow).toList();
  }

  Future<void> upsert(InstalledModel model) async {
    final db = await _appDb.database;
    await db.insert('models', model.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> delete(String id) async {
    final db = await _appDb.database;
    await db.delete('models', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setSelected(String? id) async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      await txn.update('models', {'selected': 0});
      if (id != null) {
        await txn.update('models', {'selected': 1}, where: 'id = ?', whereArgs: [id]);
      }
    });
  }

  Future<void> updateRtf(String id, double rtf) async {
    final db = await _appDb.database;
    await db.update('models', {'last_rtf': rtf}, where: 'id = ?', whereArgs: [id]);
  }
}

class DictionaryRepository {
  final AppDatabase _appDb;

  DictionaryRepository(this._appDb);

  /// Returns hand-added / learned / glossary rules (`is_custom = 1`) plus the
  /// rules of every **enabled** imported dictionary file (v2.1.1). Rules of a
  /// file that is switched off are not loaded into memory at all.
  Future<List<DictionaryEntry>> list({bool customOnly = false}) async {
    final db = await _appDb.database;
    if (customOnly) {
      final rows = await db.query('dictionary', where: 'is_custom = 1', orderBy: 'id DESC');
      return rows.map(DictionaryEntry.fromRow).toList();
    }
    final rows = await db.rawQuery(
      'SELECT d.* FROM dictionary d '
      'LEFT JOIN dictionary_sources s ON d.source_id = s.id '
      'WHERE d.is_custom = 1 OR (d.source_id IS NOT NULL AND s.enabled = 1) '
      'ORDER BY d.is_custom DESC, d.id DESC',
    );
    return rows.map(DictionaryEntry.fromRow).toList();
  }

  /// Number of single (hand-added) rules, used by the compact «دستی» card.
  Future<int> customCount() async {
    final db = await _appDb.database;
    final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM dictionary WHERE is_custom = 1');
    return ((rows.isEmpty ? null : rows.first['c']) as num?)?.toInt() ?? 0;
  }

  Future<int> upsert(DictionaryEntry entry) async {
    final db = await _appDb.database;
    if (entry.id == null) {
      return db.insert('dictionary', entry.toRow());
    }
    await db.update('dictionary', entry.toRow(), where: 'id = ?', whereArgs: [entry.id]);
    return entry.id!;
  }

  Future<void> delete(int id) async {
    final db = await _appDb.database;
    await db.delete('dictionary', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setEnabled(int id, bool enabled) async {
    final db = await _appDb.database;
    await db.update('dictionary', {'enabled': enabled ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }
}

/// v2.1.1: imported dictionary files (`dictionary_sources`).
///
/// Importing a file stores one source row and inserts every rule in a single
/// SQLite batch transaction, so a 60k-rule `.txt` file lands in seconds
/// without freezing the UI. Importing a file with the same name again replaces
/// the previous copy instead of duplicating every rule.
class DictionarySourceRepository {
  final AppDatabase _appDb;

  DictionarySourceRepository(this._appDb);

  Future<List<DictionarySource>> list() async {
    final db = await _appDb.database;
    final rows = await db.query('dictionary_sources', orderBy: 'imported_at DESC, id DESC');
    return rows.map(DictionarySource.fromRow).toList();
  }

  Future<DictionarySource> importRules({
    required String name,
    String? path,
    required int byteSize,
    required List<DictionaryRule> rules,
  }) async {
    final db = await _appDb.database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var sourceId = -1;
    await db.transaction((txn) async {
      final existing = await txn.query('dictionary_sources',
          columns: ['id'], where: 'name = ?', whereArgs: [name]);
      for (final row in existing) {
        final oldId = row['id'] as int;
        await txn.delete('dictionary', where: 'source_id = ?', whereArgs: [oldId]);
        await txn.delete('dictionary_sources', where: 'id = ?', whereArgs: [oldId]);
      }
      sourceId = await txn.insert('dictionary_sources', {
        'name': name,
        'path': path,
        'enabled': 1,
        'entry_count': rules.length,
        'byte_size': byteSize,
        'imported_at': nowMs,
      });
      final batch = txn.batch();
      for (final r in rules) {
        batch.insert('dictionary', {
          'spoken': r.spoken,
          'replacement': r.replacement,
          'kind': r.kind,
          'enabled': 1,
          'is_custom': 0,
          'pack_id': null,
          'source_id': sourceId,
        });
      }
      await batch.commit(noResult: true);
    });
    return DictionarySource(
      id: sourceId,
      name: name,
      path: path,
      enabled: true,
      entryCount: rules.length,
      byteSize: byteSize,
      importedAtMs: nowMs,
    );
  }

  Future<void> setEnabled(int id, bool enabled) async {
    final db = await _appDb.database;
    await db.update('dictionary_sources', {'enabled': enabled ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> delete(int id) async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      await txn.delete('dictionary', where: 'source_id = ?', whereArgs: [id]);
      await txn.delete('dictionary_sources', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> deleteAll() async {
    final db = await _appDb.database;
    await db.transaction((txn) async {
      await txn.delete('dictionary', where: 'source_id IS NOT NULL');
      await txn.delete('dictionary_sources');
    });
  }
}

class SnippetRepository {
  final AppDatabase _appDb;

  SnippetRepository(this._appDb);

  Future<List<Snippet>> list() async {
    final db = await _appDb.database;
    final rows = await db.query('snippets', orderBy: 'id DESC');
    return rows.map(Snippet.fromRow).toList();
  }

  Future<int> upsert(Snippet snippet) async {
    final db = await _appDb.database;
    if (snippet.id == null) {
      return db.insert('snippets', snippet.toRow());
    }
    await db.update('snippets', snippet.toRow(), where: 'id = ?', whereArgs: [snippet.id]);
    return snippet.id!;
  }

  Future<void> delete(int id) async {
    final db = await _appDb.database;
    await db.delete('snippets', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setEnabled(int id, bool enabled) async {
    final db = await _appDb.database;
    await db.update('snippets', {'enabled': enabled ? 1 : 0}, where: 'id = ?', whereArgs: [id]);
  }
}

/// Result of restoring an encrypted backup.
class RestoreSummary {
  final int historyAdded;
  final int dictionaryAdded;
  final int snippetsAdded;

  const RestoreSummary({this.historyAdded = 0, this.dictionaryAdded = 0, this.snippetsAdded = 0});

  String get summaryFa =>
      'بازیابی کامل شد: ${historyAdded} تاریخچه، ${dictionaryAdded} واژهٔ دیکشنری، ${snippetsAdded} میان‌بر اضافه شد.';
}

/// Reads everything into a [BackupData]-shaped set of rows and restores it,
/// merging by natural keys so restoring twice never duplicates data.
class BackupRepository {
  final AppDatabase _appDb;
  final SettingsRepository settingsRepo;
  final TranscriptionRepository transcriptionRepo;
  final DictionaryRepository dictionaryRepo;
  final SnippetRepository snippetRepo;

  BackupRepository(this._appDb)
      : settingsRepo = SettingsRepository(_appDb),
        transcriptionRepo = TranscriptionRepository(_appDb),
        dictionaryRepo = DictionaryRepository(_appDb),
        snippetRepo = SnippetRepository(_appDb);

  AppDatabase get db => _appDb;

  /// Collects all user data into a [BackupData] payload.
  Future<BackupData> buildBackup() async {
    final settings = await settingsRepo.load();
    final history = await transcriptionRepo.all();
    final dictionary = (await dictionaryRepo.list()).where((e) => e.isCustom).toList();
    final snippets = await snippetRepo.list();
    return BackupData(
      exportedAtMs: DateTime.now().millisecondsSinceEpoch,
      settings: settings,
      history: history,
      dictionary: dictionary,
      snippets: snippets,
    );
  }

  Future<RestoreSummary> restoreBackup(BackupData data) =>
      restore(data.settings, data.history, data.dictionary, data.snippets);

  Future<RestoreSummary> restore(AppSettings settings, List<TranscriptionRecord> history,
      List<DictionaryEntry> dictionary, List<Snippet> snippets) async {
    final db = await _appDb.database;
    await settingsRepo.save(settings);
    var historyAdded = 0;
    for (final h in history) {
      final existing = await db.query('transcriptions',
          columns: ['id'],
          where: 'created_at = ? AND text = ?',
          whereArgs: [h.createdAtMs, h.text],
          limit: 1);
      if (existing.isNotEmpty) continue;
      await db.insert('transcriptions', h.copyWith(id: null).toRow());
      historyAdded++;
    }
    var dictionaryAdded = 0;
    for (final d in dictionary.where((e) => e.isCustom)) {
      final existing = await db.query('dictionary',
          columns: ['id'],
          where: 'is_custom = 1 AND spoken = ? AND replacement = ?',
          whereArgs: [d.spoken, d.replacement],
          limit: 1);
      if (existing.isNotEmpty) continue;
      await db.insert('dictionary', d.copyWith(id: null).toRow());
      dictionaryAdded++;
    }
    var snippetsAdded = 0;
    for (final s in snippets) {
      final existing = await db.query('snippets',
          columns: ['id'], where: 'trigger = ?', whereArgs: [s.trigger], limit: 1);
      if (existing.isNotEmpty) continue;
      await db.insert('snippets', s.copyWith(id: null).toRow());
      snippetsAdded++;
    }
    return RestoreSummary(
      historyAdded: historyAdded,
      dictionaryAdded: dictionaryAdded,
      snippetsAdded: snippetsAdded,
    );
  }
}
