import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:voiceaccept/core/draft_store.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/database_bootstrap.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/storage/repositories.dart';
import 'package:voiceaccept/system_integration/app_paths.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';

class _ThrowingResolver extends DesktopPathsResolver {
  _ThrowingResolver() : super(env: const {}, os: 'linux');

  @override
  String get dataHome => throw StateError('no home');
}

/// Real desktop database tests: a genuine SQLite file opened through
/// sqflite_common_ffi (no mocking). Runs on the Linux test VM exactly like a
/// Linux desktop build does.
void main() {
  late Directory tmp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('voiceaccept_desktop_db_');
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  group('Desktop SQLite via sqflite_common_ffi (real DB)', () {
    test('configureDatabaseForPlatform switches to FFI on desktop only', () {
      final before = databaseFactory;
      configureDatabaseForPlatform(support: DesktopPlatformSupport.android);
      expect(identical(databaseFactory, before), isTrue,
          reason: 'Android keeps its native sqflite factory');

      configureDatabaseForPlatform(support: DesktopPlatformSupport.linux);
      expect(identical(databaseFactory, databaseFactoryFfi), isTrue);

      configureDatabaseForPlatform(support: DesktopPlatformSupport.windows);
      expect(identical(databaseFactory, databaseFactoryFfi), isTrue);

      // Leave the FFI factory active for the following tests.
      databaseFactory = databaseFactoryFfi;
    });

    test('creates schema v5 and supports history, folders, bookmarks, dictionary, snippets, settings and drafts',
        () async {
      final path = await AppPaths.databasePath(directory: tmp);
      expect(path, p.join(tmp.path, 'voiceaccept.db'));

      final db = AppDatabase(overridePath: path);
      expect(await db.resolvedPath(), path);
      final raw = await db.database;
      expect(await raw.getVersion(), AppDatabase.schemaVersion);
      expect(AppDatabase.schemaVersion, 6);

      // Tables & v2/v4/v5 indexes exist.
      final objects = await raw.rawQuery("SELECT name, type FROM sqlite_master WHERE type IN ('table','index')");
      final names = objects.map((r) => r['name'].toString()).toSet();
      expect(names, containsAll(['transcriptions', 'models', 'dictionary', 'snippets', 'settings', 'folders']));
      expect(names, contains('idx_transcriptions_created_id'));
      expect(names, contains('idx_transcriptions_pinned_created'));
      expect(names, contains('idx_transcriptions_folder_created'));

      // Default colored folders seeded.
      final folderRepo = FolderRepository(db);
      final seeded = await folderRepo.list();
      expect(seeded.map((f) => f.name).toList(), ['کاری', 'جلسه', 'ایده']);

      // History + bookmarks + timed segments + folder assignment.
      final history = TranscriptionRepository(db);
      final id = await history.insert(TranscriptionRecord(
        text: 'سلام دنیا',
        createdAtMs: 1700000000000,
        durationMs: 2500,
        modelId: 'demo-model',
        language: 'fa',
        source: 'file',
        rtf: 0.4,
        starred: true,
        pinned: true,
        title: 'تست دسکتاپ',
        folderId: 'work',
        timedSegments: const [StoredTimedSegment(startMs: 0, endMs: 1000, text: 'سلام')],
        bookmarks: const [StoredBookmark(atMs: 500, note: 'مهم')],
      ));
      expect(id, greaterThan(0));

      var loaded = await history.getById(id);
      expect(loaded, isNotNull);
      expect(loaded!.text, 'سلام دنیا');
      expect(loaded.starred, isTrue);
      expect(loaded.pinned, isTrue);
      expect(loaded.title, 'تست دسکتاپ');
      expect(loaded.folderId, 'work');
      expect(loaded.bookmarks.single.atMs, 500);
      expect(loaded.bookmarks.single.note, 'مهم');
      expect(loaded.timedSegments.single.text, 'سلام');

      expect((await history.list()).length, 1);
      expect(await history.count(), 1);

      await history.setFolder(id, 'meeting');
      await history.setBookmarks(id, const [StoredBookmark(atMs: 900), StoredBookmark(atMs: 300, note: 'دوم')]);
      await history.setStarred(id, false);
      await history.setPinned(id, false);
      await history.setTitle(id, 'عنوان تازه');
      loaded = await history.getById(id);
      expect(loaded!.folderId, 'meeting');
      expect(loaded.bookmarks.length, 2);
      expect(loaded.starred, isFalse);
      expect(loaded.pinned, isFalse);
      expect(loaded.title, 'عنوان تازه');

      // Custom folder CRUD (v5).
      await folderRepo.upsert(const Folder(id: 'projects', name: 'پروژه‌ها', colorHex: '#EF4444', sortOrder: 9, createdAtMs: 7));
      var folders = await folderRepo.list();
      expect(folders.any((f) => f.id == 'projects' && f.name == 'پروژه‌ها'), isTrue);
      await folderRepo.delete('projects');
      folders = await folderRepo.list();
      expect(folders.any((f) => f.id == 'projects'), isFalse);

      // Dictionary.
      final dictionary = DictionaryRepository(db);
      final dictId = await dictionary.upsert(const DictionaryEntry(spoken: 'خدمات دهی', replacement: 'خدمات‌دهی', kind: 'phrase'));
      expect(dictId, greaterThan(0));
      expect((await dictionary.list(customOnly: true)).any((e) => e.spoken == 'خدمات دهی'), isTrue);
      await dictionary.setEnabled(dictId, false);
      await dictionary.delete(dictId);
      expect(await dictionary.list(customOnly: true), isEmpty);

      // Snippets.
      final snippets = SnippetRepository(db);
      await snippets.upsert(const Snippet(trigger: 'آدرس من', expansion: 'تهران، خیابان آزادی'));
      final snips = await snippets.list();
      expect(snips.single.trigger, 'آدرس من');
      expect(snips.single.expansion, 'تهران، خیابان آزادی');

      // Settings.
      final settingsRepo = SettingsRepository(db);
      expect(await settingsRepo.hasSaved(), isFalse);
      final saved = const AppSettings().copyWith(
        languageMode: 'english',
        themeMode: 'dark',
        threads: 6,
        tutorialDone: true,
      );
      await settingsRepo.save(saved);
      expect(await settingsRepo.hasSaved(), isTrue);
      final restored = await settingsRepo.load();
      expect(restored.languageMode, 'english');
      expect(restored.themeMode, 'dark');
      expect(restored.threads, 6);
      expect(restored.tutorialDone, isTrue);

      // Drafts (file-based store inside the desktop data dir).
      final draftDir = Directory(p.join(tmp.path, 'drafts'));
      final draft = DraftStore(directory: draftDir, debounce: const Duration(milliseconds: 5));
      draft.save('متن پیش‌نویس ذخیره‌شده');
      await draft.flush();
      expect(await draft.load(), 'متن پیش‌نویس ذخیره‌شده');
      await draft.clear();
      expect(await draft.load(), '');
      draft.dispose();

      await db.close();
    });

    test('migrates a real v1 database to v5 without losing legacy rows', () async {
      final path = p.join(tmp.path, 'legacy_v1.db');
      // Build a genuine v1 database with the original schema.
      final v1 = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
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
                rtf REAL
              )
            ''');
            await db.execute('CREATE INDEX idx_transcriptions_created ON transcriptions(created_at DESC)');
            await db.execute('''
              CREATE TABLE models (
                id TEXT PRIMARY KEY, display_name TEXT NOT NULL, path TEXT NOT NULL, format TEXT NOT NULL,
                runtime TEXT NOT NULL, size_bytes INTEGER NOT NULL DEFAULT 0, quantization TEXT, language TEXT,
                source_repo TEXT, installed_at INTEGER NOT NULL, selected INTEGER NOT NULL DEFAULT 0,
                last_rtf REAL, supported INTEGER NOT NULL DEFAULT 1
              )
            ''');
            await db.execute('''
              CREATE TABLE dictionary (
                id INTEGER PRIMARY KEY AUTOINCREMENT, spoken TEXT NOT NULL, replacement TEXT NOT NULL,
                kind TEXT NOT NULL DEFAULT 'phonetic', enabled INTEGER NOT NULL DEFAULT 1,
                is_custom INTEGER NOT NULL DEFAULT 1, pack_id TEXT
              )
            ''');
            await db.execute('CREATE TABLE snippets (id INTEGER PRIMARY KEY AUTOINCREMENT, trigger TEXT NOT NULL, expansion TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1)');
            await db.execute('CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
          },
        ),
      );
      await v1.insert('transcriptions', {
        'text': 'متن قدیمی نسخهٔ یک',
        'created_at': 100,
        'duration_ms': 1200,
        'language': 'fa',
        'source': 'mic',
      });
      await v1.close();

      // AppDatabase opens the legacy file and runs v1→v2→v3→v4→v5→v6.
      final db = AppDatabase(overridePath: path);
      final upgraded = await db.database;
      expect(await upgraded.getVersion(), 6);

      final columns = (await upgraded.rawQuery('PRAGMA table_info(transcriptions)'))
          .map((r) => r['name'].toString())
          .toSet();
      expect(
        columns,
        containsAll([
          'starred',
          'rich_content',
          'summary',
          'translation',
          'segments_json',
          'title',
          'pinned',
          'timed_segments_json',
          'bookmarks_json',
          'folder_id',
        ]),
      );

      final legacy = await upgraded.query('transcriptions');
      expect(legacy.length, 1);
      expect(legacy.single['text'], 'متن قدیمی نسخهٔ یک');
      expect(legacy.single['starred'], 0);
      expect(legacy.single['pinned'], 0);

      // v5 default folders seeded during migration.
      final folderNames = (await FolderRepository(db).list()).map((f) => f.name).toSet();
      expect(folderNames, containsAll(['کاری', 'جلسه', 'ایده']));

      // New rows with v5 columns work after migration.
      final history = TranscriptionRepository(db);
      final id = await history.insert(TranscriptionRecord(
        text: 'رونویسی بعد از مهاجرت',
        createdAtMs: 200,
        durationMs: 500,
        folderId: 'idea',
        bookmarks: const [StoredBookmark(atMs: 250)],
      ));
      expect((await history.getById(id))!.folderId, 'idea');
      expect((await history.list()).length, 2);
      await db.close();
    });
  });

  group('AppPaths desktop storage folders', () {
    test('DesktopPathsResolver follows XDG on Linux and Known Folders on Windows/macOS', () {
      final linux = DesktopPathsResolver(
        os: 'linux',
        env: {'HOME': '/home/u', 'XDG_DATA_HOME': '/xdg/data'},
        dirExists: (_) => false,
        readText: (_) => null,
      );
      expect(linux.dataHome, '/xdg/data');

      final linuxDefault = DesktopPathsResolver(
        os: 'linux',
        env: {'HOME': '/home/u'},
        dirExists: (path) => path == '/home/u/Downloads' || path == '/home/u/Documents',
        readText: (_) => null,
      );
      expect(linuxDefault.dataHome, p.join('/home/u', '.local', 'share'));
      expect(linuxDefault.downloadsHome, '/home/u/Downloads');
      expect(linuxDefault.documentsHome, '/home/u/Documents');

      // XDG user-dirs.dirs overrides the default folder names.
      final xdgDirs = DesktopPathsResolver(
        os: 'linux',
        env: {'HOME': '/home/u', 'XDG_CONFIG_HOME': '/cfg'},
        dirExists: (path) => path == '/home/u/dl' || path == '/data/docs',
        readText: (path) => path == p.join('/cfg', 'user-dirs.dirs')
            ? 'XDG_DOWNLOAD_DIR="\$HOME/dl"\nXDG_DOCUMENTS_DIR="/data/docs"\n'
            : null,
      );
      expect(xdgDirs.downloadsHome, '/home/u/dl');
      expect(xdgDirs.documentsHome, '/data/docs');
      expect(DesktopPathsResolver.parseXdgUserDir('XDG_DOWNLOAD_DIR="\$HOME/Dl"', 'XDG_DOWNLOAD_DIR', '/home/u'),
          '/home/u/Dl');
      expect(DesktopPathsResolver.parseXdgUserDir('XDG_DOWNLOAD_DIR="\$HOME/Dl"', 'XDG_DOCUMENTS_DIR', '/home/u'),
          isNull);

      final noFolders = DesktopPathsResolver(
        os: 'linux',
        env: {'HOME': '/home/u'},
        dirExists: (_) => false,
        readText: (_) => null,
      );
      expect(noFolders.downloadsHome, isNull);
      expect(noFolders.documentsHome, isNull);

      final win = DesktopPathsResolver(
        os: 'windows',
        env: {'USERPROFILE': 'C:/Users/u', 'APPDATA': 'C:/Users/u/AppData/Roaming'},
        dirExists: (path) => path == p.join('C:/Users/u', 'Downloads'),
        readText: (_) => null,
      );
      expect(win.dataHome, 'C:/Users/u/AppData/Roaming');
      expect(win.downloadsHome, p.join('C:/Users/u', 'Downloads'));
      expect(win.documentsHome, isNull);

      final mac = DesktopPathsResolver(
        os: 'macos',
        env: {'HOME': '/Users/u'},
        dirExists: (_) => false,
        readText: (_) => null,
      );
      expect(mac.dataHome, p.join('/Users/u', 'Library', 'Application Support'));
    });

    test('appDataDir creates <dataHome>/VoiceAccept and falls back cleanly', () async {
      final base = p.join(tmp.path, 'support_root');
      final resolver = DesktopPathsResolver(
        os: 'linux',
        env: {'HOME': base},
        dirExists: (_) => false,
        readText: (_) => null,
      );
      final data = await AppPaths.appDataDir(resolver: resolver);
      expect(data.path, p.join(base, '.local', 'share', 'VoiceAccept'));
      expect(await data.exists(), isTrue);

      final fallbackBase = p.join(tmp.path, 'fallback');
      final fellBack = await AppPaths.appDataDir(
        resolver: _ThrowingResolver(),
        fallbackRoot: fallbackBase,
      );
      expect(fellBack.path, p.join(fallbackBase, 'VoiceAccept'));
      expect(await fellBack.exists(), isTrue);
    });

    test('exportDir prefers Downloads, then Documents, then app-support, then env fallback', () async {
      final dl = Directory(p.join(tmp.path, 'Downloads'))..createSync();
      final docs = Directory(p.join(tmp.path, 'Documents'))..createSync();
      final support = Directory(p.join(tmp.path, 'Support'))..createSync();

      final fromDl = await AppPaths.exportDir(
        downloads: () async => dl,
        documents: () async => docs,
        support: () async => support,
      );
      expect(fromDl.path, p.join(dl.path, 'VoiceAccept'));

      final fromDocs = await AppPaths.exportDir(
        downloads: () async => null,
        documents: () async => docs,
        support: () async => support,
      );
      expect(fromDocs.path, p.join(docs.path, 'VoiceAccept'));

      final fromSupport = await AppPaths.exportDir(
        downloads: () async => throw StateError('no downloads'),
        documents: () async => throw StateError('no documents'),
        support: () async => support,
      );
      expect(fromSupport.path, p.join(support.path, 'VoiceAccept'));

      final fb = p.join(tmp.path, 'fb');
      final fromFallback = await AppPaths.exportDir(
        downloads: () async => null,
        documents: () async => throw StateError('no documents'),
        support: () async => throw StateError('no support'),
        fallbackRoot: fb,
      );
      expect(fromFallback.path, p.join(fb, 'VoiceAccept'));
      expect(await fromFallback.exists(), isTrue);
    });
  });
}
