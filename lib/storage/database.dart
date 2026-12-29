import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../system_integration/app_paths.dart';
import '../system_integration/desktop_support.dart';

/// Local SQLite database (sqflite) holding history, installed models registry,
/// custom dictionary, voice snippets and settings.
class AppDatabase {
  static const int _version = 6;
  static const String _fileName = 'voiceaccept.db';

  /// Current schema version (v2 adds the `(created_at DESC, id DESC)` index
  /// used by History's ordered, paged and searched queries).
  static int get schemaVersion => _version;

  /// Index statements added in schema v2. Exposed for schema unit tests.
  static const List<String> v2IndexStatements = [
    'CREATE INDEX IF NOT EXISTS idx_transcriptions_created_id ON transcriptions(created_at DESC, id DESC)',
  ];

  /// Schema v3 (v1.4.0): stars/favorites, rich editor JSON, meeting summary,
  /// translation and appended recording segments on history notes.
  static const List<String> v3AlterStatements = [
    'ALTER TABLE transcriptions ADD COLUMN starred INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE transcriptions ADD COLUMN rich_content TEXT',
    'ALTER TABLE transcriptions ADD COLUMN summary TEXT',
    'ALTER TABLE transcriptions ADD COLUMN translation TEXT',
    'ALTER TABLE transcriptions ADD COLUMN segments_json TEXT',
    'CREATE INDEX IF NOT EXISTS idx_transcriptions_starred_created ON transcriptions(starred DESC, created_at DESC, id DESC)',
  ];

  /// Schema v4 (v1.5.0): editable title, pin (سنجاق) and timed segments for
  /// SRT subtitle export from history.
  static const List<String> v4ColumnStatements = [
    'ALTER TABLE transcriptions ADD COLUMN title TEXT',
    'ALTER TABLE transcriptions ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0',
    'ALTER TABLE transcriptions ADD COLUMN timed_segments_json TEXT',
  ];

  static const List<String> v4IndexStatements = [
    'CREATE INDEX IF NOT EXISTS idx_transcriptions_pinned_created ON transcriptions(pinned DESC, created_at DESC, id DESC)',
  ];

  /// Every v4 statement in migration order (columns first, then the index).
  static const List<String> v4AlterStatements = [...v4ColumnStatements, ...v4IndexStatements];

  /// Schema v5 (v1.6.0): recording bookmarks, colored folders and folder_id.
  static const List<String> v5Statements = [
    'ALTER TABLE transcriptions ADD COLUMN bookmarks_json TEXT',
    'ALTER TABLE transcriptions ADD COLUMN folder_id TEXT',
    'CREATE TABLE IF NOT EXISTS folders ('
        'id TEXT PRIMARY KEY, name TEXT NOT NULL, color_hex TEXT NOT NULL DEFAULT \'#3B82F6\', '
        'sort_order INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL DEFAULT 0)',
    'CREATE INDEX IF NOT EXISTS idx_transcriptions_folder_created ON transcriptions(folder_id, created_at DESC, id DESC)',
  ];

  /// Schema v6 (v2.1.1): imported dictionary files (`dictionary_sources`) and
  /// `dictionary.source_id` linking each imported rule to its file. Existing
  /// hand-added rules keep `source_id = NULL` and are untouched.
  static const List<String> v6Statements = [
    'ALTER TABLE dictionary ADD COLUMN source_id INTEGER',
    'CREATE TABLE IF NOT EXISTS dictionary_sources ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, path TEXT, '
        'enabled INTEGER NOT NULL DEFAULT 1, entry_count INTEGER NOT NULL DEFAULT 0, '
        'byte_size INTEGER NOT NULL DEFAULT 0, imported_at INTEGER NOT NULL DEFAULT 0)',
    'CREATE INDEX IF NOT EXISTS idx_dictionary_source ON dictionary(source_id)',
  ];

  /// Default folders seeded on first creation and on the v5 migration.
  static const List<(String, String, String, int)> defaultFolders = [
    ('work', 'کاری', '#3B82F6', 0),
    ('meeting', 'جلسه', '#10B981', 1),
    ('idea', 'ایده', '#F59E0B', 2),
  ];

  /// Default folder rows inserted on first creation and on the v5 migration.
  static List<String> defaultFolderInsertStatements() => [
        for (final f in defaultFolders)
          "INSERT OR IGNORE INTO folders(id, name, color_hex, sort_order, created_at) VALUES('${f.$1}', '${f.$2}', '${f.$3}', ${f.$4}, 0)",
      ];

  Database? _db;
  final String? overridePath;

  AppDatabase({this.overridePath});

  Future<Database> get database async {
    final existing = _db;
    if (existing != null && existing.isOpen) return existing;
    final opened = await _open();
    _db = opened;
    return opened;
  }

  /// Resolves the database file path for the current platform:
  /// - desktop (Linux/Windows/macOS): OS app-data directory
  ///   (`AppPaths.appDataDir()/voiceaccept.db`, created on demand)
  /// - Android/iOS: the classic sqflite databases directory.
  Future<String> resolvedPath() async {
    if (overridePath != null) return overridePath!;
    if (DesktopPlatformSupport.current().isDesktop) {
      return AppPaths.databasePath();
    }
    return p.join(await getDatabasesPath(), _fileName);
  }

  Future<Database> _open() async {
    final path = await resolvedPath();
    return openDatabase(
      path,
      version: _version,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE transcriptions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            text TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            model_id TEXT,
            language TEXT NOT NULL DEFAULT 'fa',
            audio_path TEXT,
            source TEXT,
            rtf REAL,
            starred INTEGER NOT NULL DEFAULT 0,
            rich_content TEXT,
            summary TEXT,
            translation TEXT,
            segments_json TEXT,
            title TEXT,
            pinned INTEGER NOT NULL DEFAULT 0,
            timed_segments_json TEXT,
            bookmarks_json TEXT,
            folder_id TEXT
          )
        ''');
        await db.execute('CREATE INDEX idx_transcriptions_created ON transcriptions(created_at DESC)');
        for (final stmt in v2IndexStatements) {
          await db.execute(stmt);
        }
        for (final stmt in v4IndexStatements) {
          await db.execute(stmt);
        }
        for (final stmt in v5Statements.skip(2)) {
          await db.execute(stmt);
        }
        for (final stmt in defaultFolderInsertStatements()) {
          await db.execute(stmt);
        }
        await db.execute('''
          CREATE TABLE dictionary_sources (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            path TEXT,
            enabled INTEGER NOT NULL DEFAULT 1,
            entry_count INTEGER NOT NULL DEFAULT 0,
            byte_size INTEGER NOT NULL DEFAULT 0,
            imported_at INTEGER NOT NULL DEFAULT 0
          )
        ''');

        await db.execute('''
          CREATE TABLE dictionary (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            spoken TEXT NOT NULL,
            replacement TEXT NOT NULL,
            kind TEXT NOT NULL DEFAULT 'phonetic',
            enabled INTEGER NOT NULL DEFAULT 1,
            is_custom INTEGER NOT NULL DEFAULT 1,
            pack_id TEXT,
            source_id INTEGER
          )
        ''');
        await db.execute('CREATE INDEX idx_dictionary_source ON dictionary(source_id)');

        await db.execute('''
          CREATE TABLE models (
            id TEXT PRIMARY KEY,
            display_name TEXT NOT NULL,
            path TEXT NOT NULL,
            format TEXT NOT NULL,
            runtime TEXT NOT NULL,
            size_bytes INTEGER NOT NULL DEFAULT 0,
            quantization TEXT,
            language TEXT,
            source_repo TEXT,
            installed_at INTEGER NOT NULL,
            selected INTEGER NOT NULL DEFAULT 0,
            last_rtf REAL,
            supported INTEGER NOT NULL DEFAULT 1
          )
        ''');

        await db.execute('''
          CREATE TABLE snippets (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            trigger TEXT NOT NULL,
            expansion TEXT NOT NULL,
            enabled INTEGER NOT NULL DEFAULT 1
          )
        ''');

        await db.execute('''
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // v1 → v2: ordered pagination index for the History feed.
        if (oldVersion < 2) {
          for (final stmt in v2IndexStatements) {
            await db.execute(stmt);
          }
        }
        // v2 → v3: stars/favorites + rich editor/summary/translation/segments.
        if (oldVersion < 3) {
          for (final stmt in v3AlterStatements) {
            await db.execute(stmt);
          }
        }
        // v3 → v4: editable title, pinned flag and timed segments (SRT).
        if (oldVersion < 4) {
          for (final stmt in v4AlterStatements) {
            await db.execute(stmt);
          }
        }
        // v4 → v5: bookmarks, colored folders and folder_id (v1.6.0).
        if (oldVersion < 5) {
          for (final stmt in v5Statements) {
            await db.execute(stmt);
          }
          for (final stmt in defaultFolderInsertStatements()) {
            await db.execute(stmt);
          }
        }
        // v5 → v6: imported dictionary files + source_id on rules (v2.1.1).
        if (oldVersion < 6) {
          for (final stmt in v6Statements) {
            await db.execute(stmt);
          }
        }
      },
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null && db.isOpen) await db.close();
  }
}
