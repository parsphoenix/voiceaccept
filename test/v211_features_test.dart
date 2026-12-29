import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/windows_native_mic.dart';
import 'package:voiceaccept/hf_hub/download_manager.dart';
import 'package:voiceaccept/hf_hub/hf_api.dart';
import 'package:voiceaccept/hf_hub/model_grouping.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/lombalo_bilingual.dart';
import 'package:voiceaccept/inference/model_format_router.dart';
import 'package:voiceaccept/post_processing/custom_dictionary.dart';
import 'package:voiceaccept/post_processing/post_processing_pipeline.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/storage/repositories.dart';
import 'package:voiceaccept/update/app_version.dart';

ModelBundle _bundle(String path, int size, {String? sha256, String id = 'bundle1'}) {
  return ModelBundle(
    id: id,
    title: 'test-bundle',
    formatInfo: const ModelFormatInfo(
      format: ModelFormat.ggml,
      runtime: ModelRuntime.whisperCpp,
      supported: true,
      requiresConversion: false,
      titleFa: 't',
      noteFa: 't',
    ),
    files: [HfFileEntry(path: path, size: size, sha256: sha256)],
    totalSizeBytes: size,
    primaryFile: path,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // -------------------------------------------------------------------------
  // 1. Windows window sizing fix
  // -------------------------------------------------------------------------
  group('v2.1.1 Windows window clamped inside the monitor work area', () {
    test('main.cpp measures the real outer window and clamps it with rcWork + SetWindowPos', () {
      final mainCpp = File('windows/runner/main.cpp').readAsStringSync();
      expect(mainCpp, contains('GetWindowRect'));
      expect(mainCpp, contains('MonitorFromWindow'));
      expect(mainCpp, contains('GetMonitorInfoW'));
      expect(mainCpp, contains('rcWork'));
      expect(mainCpp, contains('SetWindowPos'));
      expect(mainCpp, contains('ClampWindowToWorkArea'));
      expect(mainCpp.indexOf('ClampWindowToWorkArea(window.GetHandle()'), greaterThan(mainCpp.indexOf('window.Create(')));
      expect(mainCpp, contains('SPI_GETWORKAREA'));
      expect(mainCpp, contains('ResolveInitialWindowSize'));
      expect(mainCpp, contains('wWinMain: window shown immediately'));
    });

    test('win32_window.cpp limits WM_GETMINMAXINFO to the work area and clamps DPI changes', () {
      final src = File('windows/runner/win32_window.cpp').readAsStringSync();
      expect(src, contains('WM_GETMINMAXINFO'));
      expect(src, contains('ptMaxTrackSize'));
      expect(src, contains('ptMaxPosition'));
      expect(src, contains('ptMinTrackSize'));
      expect(src, contains('rcWork'));
      expect(src, contains('ClampRectToWorkArea'));
      expect(src, contains('WM_DPICHANGED'));
    });
  });

  // -------------------------------------------------------------------------
  // 2. Dictionary files: .txt support, batch import, source toggle, fast matcher
  // -------------------------------------------------------------------------
  group('v2.1.1 dictionary file parser', () {
    test('parses .txt arrow lines, kinds, comments, no-ops and duplicates', () {
      const raw = '# comment\n'
          'گیت هاب => GitHub | phonetic\n'
          'فلاتر => Flutter\n'
          'pesos => pesos | phrase\n'
          'گیت هاب => GitHubDuplicate | phonetic\n'
          'داکر => Docker | phrase\n'
          'bad line without arrow\n';
      final parsed = DictionaryFileParser.parse(raw, fileName: 'words.txt');
      expect(parsed.rules.length, 3);
      expect(parsed.rules.map((r) => '${r.spoken}=>${r.replacement}').toList(),
          ['گیت هاب=>GitHub', 'فلاتر=>Flutter', 'داکر=>Docker']);
      expect(parsed.rules.last.kind, 'phrase');
      expect(parsed.noopSkipped, 1);
    });

    test('parses .csv (with header) and .json (list + map) and .tsv', () {
      final csv = DictionaryFileParser.parse(
          'spoken,replacement,kind\nگیت هاب,GitHub,phonetic\nداکر,Docker,phrase\n',
          fileName: 'd.csv');
      expect(csv.rules.length, 2);
      expect(csv.rules[1].kind, 'phrase');

      final json = DictionaryFileParser.parse(
          jsonEncode([
            {'spoken': 'فلاتر', 'replacement': 'Flutter', 'kind': 'phonetic'},
            {'spoken': 'x', 'replacement': 'x'},
          ]),
          fileName: 'd.json');
      expect(json.rules.single.replacement, 'Flutter');
      expect(json.noopSkipped, 1);

      final mapJson = DictionaryFileParser.parse(
          jsonEncode({'کوبرنتیز': 'Kubernetes'}), fileName: 'd.json');
      expect(mapJson.rules.single.spoken, 'کوبرنتیز');

      final tsv = DictionaryFileParser.parse('گیت لب\tGitLab\n', fileName: 'd.tsv');
      expect(tsv.rules.single.replacement, 'GitLab');
      expect(DictionaryFileParser.supportedExtensions, containsAll(['txt', 'csv', 'json', 'tsv']));
    });

    test('parses the 2 MiB 66,745-line file fast and skips 28,629 identity rules', () {
      final f = File('/workspace/downloads/voiceaccept-english-dictionary-2mb.txt');
      if (!f.existsSync()) return;
      final sw = Stopwatch()..start();
      final parsed = DictionaryFileParser.parse(f.readAsStringSync(), fileName: 'big.txt');
      sw.stop();
      expect(parsed.rules.length, 38116);
      expect(parsed.noopSkipped, 28629);
      expect(sw.elapsedMilliseconds, lessThan(4000));

      final matcher = CustomDictionaryMatcher.compile(parsed.rules);
      final text = 'امروز با فلاتر و داکر روی کوبرنتیز و لومبالو کار کردم';
      final s2 = Stopwatch()..start();
      final out = matcher.apply(text);
      s2.stop();
      expect(out, isNot(text));
      expect(out, contains('Flutter'));
      expect(out, contains('Docker'));
      expect(s2.elapsedMilliseconds, lessThan(1000));
    });
  });

  group('v2.1.1 dictionary sources in SQLite (schema v6)', () {
    late Directory tmp;
    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    });
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('va211_dict_');
    });
    tearDown(() async {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    test('schema v6 adds dictionary_sources and source_id without losing manual rules', () async {
      final path = p.join(tmp.path, 'voiceaccept.db');
      // Simulate an existing v5 database with one manual rule.
      final v5 = await databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
            version: 5,
            onCreate: (db, v) async {
              await db.execute('''CREATE TABLE transcriptions (id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created_at INTEGER NOT NULL, duration_ms INTEGER NOT NULL DEFAULT 0, model_id TEXT, language TEXT NOT NULL DEFAULT 'fa', audio_path TEXT, source TEXT, rtf REAL)''');
              await db.execute('CREATE TABLE dictionary (id INTEGER PRIMARY KEY AUTOINCREMENT, spoken TEXT NOT NULL, replacement TEXT NOT NULL, kind TEXT NOT NULL DEFAULT \'phonetic\', enabled INTEGER NOT NULL DEFAULT 1, is_custom INTEGER NOT NULL DEFAULT 1, pack_id TEXT)');
              await db.execute("INSERT INTO dictionary(spoken, replacement, kind, enabled, is_custom) VALUES('گیت هاب', 'GitHub', 'phonetic', 1, 1)");
              await db.execute('CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
              await db.execute('CREATE TABLE models (id TEXT PRIMARY KEY, display_name TEXT NOT NULL, path TEXT NOT NULL, format TEXT NOT NULL, runtime TEXT NOT NULL, size_bytes INTEGER NOT NULL DEFAULT 0, quantization TEXT, language TEXT, source_repo TEXT, installed_at INTEGER NOT NULL, selected INTEGER NOT NULL DEFAULT 0, last_rtf REAL, supported INTEGER NOT NULL DEFAULT 1)');
              await db.execute('CREATE TABLE snippets (id INTEGER PRIMARY KEY AUTOINCREMENT, trigger TEXT NOT NULL, expansion TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1)');
            },
          ));
      await v5.close();

      final appDb = AppDatabase(overridePath: path);
      final db = await appDb.database;
      expect(await db.getVersion(), 6);
      expect(await db.getVersion(), AppDatabase.schemaVersion);
      final manual = await DictionaryRepository(appDb).list();
      expect(manual.length, 1);
      expect(manual.single.spoken, 'گیت هاب');
      expect(manual.single.sourceId, isNull);
      expect(await db.query('dictionary_sources'), isEmpty);
      await appDb.close();
    });

    test('imports 5,000 rules in one transaction, toggles and deletes a source', () async {
      final appDb = AppDatabase(overridePath: p.join(tmp.path, 'va.db'));
      final repo = DictionaryRepository(appDb);
      final sources = DictionarySourceRepository(appDb);
      await repo.upsert(const DictionaryEntry(spoken: 'دستی', replacement: 'Manual'));

      final rules = [
        for (var i = 0; i < 5000; i++) DictionaryRule(spoken: 'واژه$i', replacement: 'word$i'),
      ];
      final sw = Stopwatch()..start();
      final source = await sources.importRules(
          name: 'big.txt', path: '/tmp/big.txt', byteSize: 123456, rules: rules);
      sw.stop();
      expect(source.id, isNotNull);
      expect(source.entryCount, 5000);
      expect(sw.elapsedMilliseconds, lessThan(15000));

      final all = await repo.list();
      expect(all.length, 5001);
      expect(all.where((e) => e.isCustom).length, 1);
      expect(all.where((e) => e.sourceId == source.id).length, 5000);

      await sources.setEnabled(source.id!, false);
      final disabled = await repo.list();
      expect(disabled.length, 1);
      expect(disabled.single.spoken, 'دستی');
      expect((await sources.list()).single.enabled, isFalse);

      await sources.setEnabled(source.id!, true);
      expect((await repo.list()).length, 5001);

      // Importing the same file name replaces the previous copy (no duplicates).
      await sources.importRules(
          name: 'big.txt', path: '/tmp/big.txt', byteSize: 10, rules: rules.take(3).toList());
      expect((await sources.list()).length, 1);
      expect((await repo.list()).length, 4);

      await sources.delete((await sources.list()).single.id!);
      expect((await sources.list()), isEmpty);
      expect((await repo.list()).length, 1);
      await appDb.close();
    });
  });

  group('v2.1.1 fast dictionary matcher', () {
    test('longest phrase wins, boundaries hold, flexible spaces/ZWNJ work', () {
      const rules = [
        DictionaryRule(spoken: 'گیت', replacement: 'Git'),
        DictionaryRule(spoken: 'گیت هاب', replacement: 'GitHub'),
        DictionaryRule(spoken: 'فلاتر', replacement: 'Flutter'),
      ];
      expect(CustomDictionary.apply('گیت هاب و فلاتر', rules), 'GitHub و Flutter');
      expect(CustomDictionary.apply('گیت   هاب', rules), 'GitHub');
      expect(CustomDictionary.apply('گیت‌هاب', rules), 'GitHub');
      expect(CustomDictionary.apply('فلاتریک', rules), 'فلاتریک');
      expect(CustomDictionary.apply('گیت', rules), 'Git');
    });

    test('pipeline applies 30k file rules quickly without blocking', () {
      final rules = [
        for (var i = 0; i < 30000; i++) DictionaryRule(spoken: 'عبارت$i', replacement: 'term$i'),
        const DictionaryRule(spoken: 'فلاتر', replacement: 'Flutter', kind: 'phonetic'),
      ];
      final pipeline = PostProcessingPipeline(PostProcessingConfig(
        customDictionaryEnabled: true,
        enabledPacks: const [],
        dictionaryRules: rules,
      ));
      final sw = Stopwatch()..start();
      final out = pipeline.process('امروز با فلاتر کار کردم');
      sw.stop();
      expect(out, contains('Flutter'));
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });
  });

  // -------------------------------------------------------------------------
  // 3. Download manager robustness (real local HTTP server)
  // -------------------------------------------------------------------------
  group('v2.1.1 DownloadManager robustness', () {
    late Directory tmp;
    setUp(() async {
      // TestWidgetsFlutterBinding replaces HttpClient with a fake that always
      // returns HTTP 400 — restore the real client for the local test server.
      HttpOverrides.global = null;
      tmp = await Directory.systemTemp.createTemp('va211_dl_');
    });
    tearDown(() async {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });

    Future<HttpServer> serve(Future<void> Function(HttpRequest) handler) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        handler(req).catchError((_) {
          try {
            req.response.close();
          } catch (_) {}
        });
      });
      return server;
    }

    DownloadManager mgr(int port, {Duration idle = const Duration(seconds: 5)}) =>
        DownloadManager(
          client: HfClient(endpoint: 'http://127.0.0.1:$port'),
          modelsRoot: tmp,
          connectTimeout: const Duration(seconds: 3),
          responseTimeout: const Duration(seconds: 3),
          idleTimeout: idle,
          maxAttempts: 3,
          retryBackoff: const [Duration(milliseconds: 20), Duration(milliseconds: 20)],
        );

    test('follows 302 redirect to a second host and completes', () async {
      final bytes = List<int>.generate(4096, (i) => i % 251);
      final cdn = await serve((req) async {
        req.response.statusCode = 200;
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
      });
      final origin = await serve((req) async {
        req.response.statusCode = 302;
        req.response.headers.set(HttpHeaders.locationHeader,
            'http://127.0.0.1:${cdn.port}/file.bin');
        await req.response.close();
      });
      final m = mgr(origin.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      final finalFile = File(p.join(task.targetDir, 'file.bin'));
      expect(await finalFile.readAsBytes(), bytes);
      await origin.close(force: true);
      await cdn.close(force: true);
    });

    test('resumes from .part with Range/206 and sends the right Range header', () async {
      final bytes = List<int>.generate(2000, (i) => (i * 7) % 256);
      final prefix = bytes.sublist(0, 700);
      String? seenRange;
      final server = await serve((req) async {
        seenRange = req.headers.value(HttpHeaders.rangeHeader);
        final start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(seenRange!)!.group(1)!);
        final rest = bytes.sublist(start);
        req.response.statusCode = 206;
        req.response.headers.set(HttpHeaders.contentRangeHeader,
            'bytes $start-${bytes.length - 1}/${bytes.length}');
        req.response.contentLength = rest.length;
        req.response.add(rest);
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final part = File(p.join(task.targetDir, 'file.bin.part'));
      await part.parent.create(recursive: true);
      await part.writeAsBytes(prefix);
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(seenRange, 'bytes=700-');
      expect(await File(p.join(task.targetDir, 'file.bin')).readAsBytes(), bytes);
      await server.close(force: true);
    });

    test('server ignoring Range (HTTP 200) restarts from zero instead of appending', () async {
      final bytes = List<int>.generate(1500, (i) => i % 256);
      final server = await serve((req) async {
        req.response.statusCode = 200;
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final part = File(p.join(task.targetDir, 'file.bin.part'));
      await part.parent.create(recursive: true);
      await part.writeAsBytes(List<int>.filled(500, 9));
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      final written = await File(p.join(task.targetDir, 'file.bin')).readAsBytes();
      expect(written.length, bytes.length);
      expect(written, bytes);
      await server.close(force: true);
    });

    test('retries HTTP 500 then succeeds; 401 is not retried', () async {
      final bytes = List<int>.generate(800, (i) => i % 13);
      var hits = 0;
      final server = await serve((req) async {
        hits++;
        if (hits == 1) {
          req.response.statusCode = 500;
          await req.response.close();
          return;
        }
        req.response.statusCode = 200;
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(hits, 2);
      await server.close(force: true);

      var denied = 0;
      final authServer = await serve((req) async {
        denied++;
        req.response.statusCode = 401;
        await req.response.close();
      });
      final m2 = mgr(authServer.port);
      final t2 = m2.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', 10));
      final d2 = await m2.whenDone(t2.id);
      expect(d2.state, DownloadState.failed);
      expect(denied, 1);
      await authServer.close(force: true);
    });

    test('checksum mismatch deletes .part and retries with a fresh download', () async {
      final good = List<int>.generate(600, (i) => i % 255);
      final bad = List<int>.filled(600, 1);
      final sha = crypto.sha256.convert(good).toString();
      var hits = 0;
      final server = await serve((req) async {
        hits++;
        final body = hits == 1 ? bad : good;
        req.response.statusCode = 200;
        req.response.contentLength = body.length;
        req.response.add(body);
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', good.length, sha256: sha));
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(hits, greaterThanOrEqualTo(2));
      expect(await File(p.join(task.targetDir, 'file.bin')).readAsBytes(), good);
      await server.close(force: true);
    });

    test('idle timeout aborts a stalled transfer and resumes on retry', () async {
      final bytes = List<int>.generate(1200, (i) => i % 200);
      var hits = 0;
      final server = await serve((req) async {
        hits++;
        if (hits == 1) {
          req.response.statusCode = 200;
          req.response.contentLength = bytes.length;
          req.response.add(bytes.sublist(0, 400));
          await req.response.flush();
          // Never finish: let the idle timeout abort and retry.
          await Future<void>.delayed(const Duration(seconds: 3));
          return;
        }
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null) {
          final start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          final rest = bytes.sublist(start);
          req.response.statusCode = 206;
          req.response.headers.set(HttpHeaders.contentRangeHeader,
              'bytes $start-${bytes.length - 1}/${bytes.length}');
          req.response.contentLength = rest.length;
          req.response.add(rest);
        } else {
          req.response.statusCode = 200;
          req.response.contentLength = bytes.length;
          req.response.add(bytes);
        }
        await req.response.close();
      });
      final m = mgr(server.port, idle: const Duration(milliseconds: 250));
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(hits, greaterThanOrEqualTo(2));
      expect(await File(p.join(task.targetDir, 'file.bin')).readAsBytes(), bytes);
      await server.close(force: true);
    });

    test('pause keeps .part, resume continues, cancel removes the directory', () async {
      final bytes = List<int>.generate(4000, (i) => i % 211);
      final server = await serve((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        var start = 0;
        if (range != null) {
          start = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        }
        final rest = bytes.sublist(start);
        req.response.statusCode = start > 0 ? 206 : 200;
        if (start > 0) {
          req.response.headers.set(HttpHeaders.contentRangeHeader,
              'bytes $start-${bytes.length - 1}/${bytes.length}');
        }
        req.response.contentLength = rest.length;
        for (var i = 0; i < rest.length; i += 200) {
          final end = i + 200 < rest.length ? i + 200 : rest.length;
          req.response.add(rest.sublist(i, end));
          await req.response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final part = File(p.join(task.targetDir, 'file.bin.part'));
      final paused = Completer<void>();
      final sub = m.updates.listen((t) {
        if (t.id == task.id && t.receivedBytes > 0 && !paused.isCompleted) {
          m.pause(task.id);
          paused.complete();
        }
      });
      await paused.future.timeout(const Duration(seconds: 5));
      await sub.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(task.state, DownloadState.paused);
      final lenAtPause = await part.length();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await part.length(), lenAtPause);
      m.resume(task.id);
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(await File(p.join(task.targetDir, 'file.bin')).readAsBytes(), bytes);
      await server.close(force: true);

      // Cancel deletes the whole target directory.
      final slowServer = await serve((req) async {
        req.response.statusCode = 200;
        req.response.contentLength = 4000;
        req.response.add(List<int>.filled(100, 1));
        await req.response.flush();
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      final m2 = mgr(slowServer.port);
      final t2 = m2.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', 4000));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await m2.cancel(t2.id);
      expect(t2.state, DownloadState.canceled);
      expect(await Directory(t2.targetDir).exists(), isFalse);
      await slowServer.close(force: true);
    });

    test('replaces an existing destination file before rename (Windows-safe)', () async {
      final bytes = List<int>.generate(500, (i) => i % 99);
      final server = await serve((req) async {
        req.response.statusCode = 200;
        req.response.contentLength = bytes.length;
        req.response.add(bytes);
        await req.response.close();
      });
      final m = mgr(server.port);
      final task = m.enqueue(repoId: 'owner/repo', bundle: _bundle('file.bin', bytes.length));
      final dest = File(p.join(task.targetDir, 'file.bin'));
      await dest.parent.create(recursive: true);
      await dest.writeAsBytes(List<int>.filled(3, 5)); // wrong size → must be replaced
      final done = await m.whenDone(task.id);
      expect(done.state, DownloadState.completed, reason: done.error);
      expect(await dest.readAsBytes(), bytes);
      await server.close(force: true);
    });
  });

  // -------------------------------------------------------------------------
  // 4. Auto-update defaults OFF
  // -------------------------------------------------------------------------
  group('v2.1.1 auto-update defaults', () {
    test('both startup check and auto-apply default to false; manual check stays available', () {
      const s = AppSettings();
      expect(s.updateCheckOnStartup, isFalse);
      expect(s.updateAutoApply, isFalse);
      final back = AppSettings.fromJson(s.copyWith(updateCheckOnStartup: true, updateAutoApply: true).toJson());
      expect(back.updateCheckOnStartup, isTrue);
      expect(back.updateAutoApply, isTrue);
      final shell = File('lib/ui/app_shell.dart').readAsStringSync();
      expect(shell, contains('if (!settings.updateCheckOnStartup) return;'));
      final updater = File('lib/ui/update_provider.dart').readAsStringSync();
      expect(updater, contains('ref.read(settingsProvider).updateAutoApply'));
    });
  });

  // -------------------------------------------------------------------------
  // 5. First screen: no bottom start button / timer
  // -------------------------------------------------------------------------
  group('v2.1.1 first screen cleanup', () {
    test('bottom action bar, start-recording button and bottom timer are removed', () {
      final src = File('lib/ui/dictation_studio_screen.dart').readAsStringSync();
      expect(src, isNot(contains('_buildActionBar')));
      expect(src, isNot(contains('bottomNavigationBar:')));
      expect(src, isNot(contains("'شروع ضبط'")));
      expect(src, isNot(contains("'شروع استریم'")));
      // The main studio mic button (and its stop action) remains.
      expect(src, contains('_RoundMicButton'));
      expect(src, contains('controller.startStreaming()'));
    });
  });

  // -------------------------------------------------------------------------
  // 6. Windows live microphone fixes
  // -------------------------------------------------------------------------
  group('v2.1.1 Windows native microphone fixes', () {
    test('C++ uses CALLBACK_EVENT + dedicated thread, never CALLBACK_FUNCTION callback work', () {
      final native = File('windows/runner/desktop_native.cpp').readAsStringSync();
      expect(native, contains('CALLBACK_EVENT'));
      expect(native, isNot(contains(', CALLBACK_FUNCTION')));
      expect(native, isNot(contains('WaveInProc')));
      expect(native, contains('MicCaptureLoop'));
      expect(native, contains('std::thread'));
      expect(native, contains('CreateEventW'));
      expect(native, contains('waveInGetNumDevs'));
      expect(native, contains('MMRESULT'));
      expect(native, contains('micDiagnostics'));
      expect(native, contains('fallback to WAVE_MAPPER'));
      expect(native, contains('*.json'));
    });

    test('Dart maps native diagnostics to a precise Persian error and never blames ffmpeg', () async {
      final mic = WindowsNativeMicRecorder(
        bytesStreamFactory: () => const Stream<List<int>>.empty(),
        startNative: ({required String deviceId, required int sampleRate}) async => false,
        stopNative: () async {},
        diagnosticsNative: () async => const {'deviceCount': 0, 'error': 'no_input_device', 'mmresult': 6},
      );
      await expectLater(
        mic.start(),
        throwsA(isA<AudioCaptureException>()
            .having((e) => e.message, 'message', contains('هیچ میکروفن'))
            .having((e) => e.message, 'message', isNot(contains('ffmpeg')))),
      );
      await mic.dispose();

      final busy = WindowsNativeMicRecorder(
        bytesStreamFactory: () => const Stream<List<int>>.empty(),
        startNative: ({required String deviceId, required int sampleRate}) async => false,
        stopNative: () async {},
        diagnosticsNative: () async =>
            const {'deviceCount': 2, 'error': 'wavein_open_failed', 'mmresult': 4, 'mmresultName': 'MMSYSERR_ALLOCATED(4)'},
      );
      await expectLater(
        busy.start(),
        throwsA(isA<AudioCaptureException>()
            .having((e) => e.message, 'message', contains('MMSYSERR_ALLOCATED'))),
      );
      await busy.dispose();

      final recorderSrc = File('lib/audio/desktop_mic_recorder.dart').readAsStringSync();
      expect(recorderSrc, isNot(contains('fallback اختیاری ffmpeg')));
      expect(recorderSrc, contains('WindowsNativeMicRecorder'));
      expect(recorderSrc, contains('await native.start()'));
      final nativeMicSrc = File('lib/audio/windows_native_mic.dart').readAsStringSync();
      expect(nativeMicSrc, contains('micDiagnostics'));
      expect(nativeMicSrc, contains('WindowsMicErrorText.describe'));
    });
  });

  // -------------------------------------------------------------------------
  // 7. Lombalo bilingual one-tap mode
  // -------------------------------------------------------------------------
  group('v2.1.1 Lombalo bilingual mode', () {
    test('tested constants and score ceiling', () {
      expect(LombaloBilingual.repoId, 'lombalo/persian-lombalo');
      expect(LombaloBilingual.fileName, 'en-fa.tzf');
      expect(LombaloBilingual.language, 'fa');
      expect(LombaloBilingual.testedBeam, 4);
      expect(LombaloBilingual.testedContextScore, 5.0);
      expect(LombaloBilingual.maxContextScore, 7.0);
      expect(LombaloBilingual.clampContextScore(5.0), 5.0);
      expect(LombaloBilingual.clampContextScore(7.0), 7.0);
      expect(LombaloBilingual.clampContextScore(9.5), 7.0);
      expect(LombaloBilingual.clampContextScore(0.0), 0.0);
      expect(LombaloBilingual.clampContextScore(-2.0), 0.0);
      expect(EngineConfig.clampContextScore(99), 7.0);
    });

    test('enable snapshots previous settings and applies the tested config; disable restores exactly', () {
      const prev = AppSettings(
        selectedModelId: 'whisper::ggml-small',
        languageMode: 'codeSwitch',
        beamSize: 2,
        tinyAsrTinylidEnabled: true,
        tinyAsrContextScore: 2.25,
        tinyAsrContextBiasEnabled: false,
      );
      final on = LombaloBilingual.enable(prev, modelId: 'lombalo_persian-lombalo::en-fa.tzf');
      expect(on.lombaloBilingualEnabled, isTrue);
      expect(on.selectedModelId, 'lombalo_persian-lombalo::en-fa.tzf');
      expect(on.languageMode, 'persian');
      expect(on.beamSize, 4);
      expect(on.tinyAsrTinylidEnabled, isFalse);
      expect(on.tinyAsrContextScore, 5.0);
      expect(on.tinyAsrContextBiasEnabled, isTrue);
      expect(on.lombaloPrevModelId, 'whisper::ggml-small');
      expect(on.lombaloPrevLanguageMode, 'codeSwitch');
      expect(on.lombaloPrevBeamSize, 2);
      expect(on.lombaloPrevTinylidEnabled, isTrue);
      expect(on.lombaloPrevContextScore, 2.25);
      expect(on.lombaloPrevContextBiasEnabled, isFalse);
      // Idempotent while enabled.
      expect(LombaloBilingual.enable(on, modelId: 'other').selectedModelId, on.selectedModelId);

      // Snapshot survives a JSON round-trip (app restart).
      final restarted = AppSettings.fromJson(on.toJson());
      expect(restarted.lombaloBilingualEnabled, isTrue);
      expect(restarted.lombaloPrevModelId, 'whisper::ggml-small');
      final off = LombaloBilingual.disable(restarted);
      expect(off.lombaloBilingualEnabled, isFalse);
      expect(off.selectedModelId, 'whisper::ggml-small');
      expect(off.languageMode, 'codeSwitch');
      expect(off.beamSize, 2);
      expect(off.tinyAsrTinylidEnabled, isTrue);
      expect(off.tinyAsrContextScore, 2.25);
      expect(off.tinyAsrContextBiasEnabled, isFalse);
      // disable is idempotent too.
      expect(LombaloBilingual.disable(off).selectedModelId, 'whisper::ggml-small');
    });

    test('disable restores an empty previous model selection', () {
      const prev = AppSettings(selectedModelId: null, languageMode: 'auto', beamSize: 1);
      final on = LombaloBilingual.enable(prev, modelId: 'lombalo-model');
      expect(on.selectedModelId, 'lombalo-model');
      final off = LombaloBilingual.disable(on);
      expect(off.selectedModelId, isNull);
      expect(off.languageMode, 'auto');
      expect(off.beamSize, 1);
      expect(off.tinyAsrTinylidEnabled, isTrue);
      expect(off.tinyAsrContextBiasEnabled, isFalse);
    });

    test('detects the installed Lombalo model', () {
      final models = [
        const InstalledModel(
          id: 'TelegramMessenger_TinyASR::en-fa.tzf.gz',
          displayName: 'TinyASR fa+en',
          path: 'C:/m/en-fa.tzf.gz',
          format: 'tzf',
          runtime: 'tinyAsr',
          sizeBytes: 100,
          sourceRepo: 'TelegramMessenger/TinyASR',
          installedAtMs: 0,
        ),
        const InstalledModel(
          id: 'lombalo_persian-lombalo::en-fa.tzf',
          displayName: 'لومبالو — فارسی دقیق',
          path: 'C:/models/lombalo_persian-lombalo/en-fa.tzf',
          format: 'tzf',
          runtime: 'tinyAsr',
          sizeBytes: 100,
          sourceRepo: 'lombalo/persian-lombalo',
          installedAtMs: 0,
        ),
      ];
      final found = LombaloBilingual.findInstalledModel(models);
      expect(found?.id, 'lombalo_persian-lombalo::en-fa.tzf');
      expect(LombaloBilingual.findInstalledModel(models.take(1)), isNull);
    });

    test('context phrases use enabled dictionary terms, respect switches, fall back to built-in, and cap', () {
      final entries = [
        const DictionaryEntry(spoken: 'گیت هاب', replacement: 'GitHub', isCustom: true),
        const DictionaryEntry(spoken: 'فلاتر', replacement: 'Flutter', isCustom: true, enabled: false),
        const DictionaryEntry(spoken: 'که', replacement: 'که', isCustom: false, sourceId: 1), // non-Latin file rule
        const DictionaryEntry(spoken: 'داکر', replacement: 'Docker', isCustom: false, sourceId: 1),
      ];
      final ctx = LombaloBilingual.buildContextPhrases(
        dictionaryEntries: entries,
        enabledPackTerms: const ['API'],
      );
      expect(ctx, contains('API'));
      expect(ctx, contains('GitHub'));
      expect(ctx, contains('Docker'));
      expect(ctx, isNot(contains('Flutter'))); // disabled rule
      expect(ctx, isNot(contains('که')));

      // No enabled source/manual/pack → built-in common terms are used.
      final fallback = LombaloBilingual.buildContextPhrases(
        dictionaryEntries: const [],
        enabledPackTerms: const [],
      );
      expect(fallback, contains('GitHub'));
      expect(fallback, contains('Flutter'));

      // Cap at 180 phrases / 4000 chars.
      final many = [
        for (var i = 0; i < 400; i++)
          DictionaryEntry(spoken: 'w$i', replacement: 'Term$i', isCustom: true),
      ];
      final capped = LombaloBilingual.buildContextPhrases(dictionaryEntries: many);
      expect(capped.split(', ').length, lessThanOrEqualTo(180));
      expect(capped.length, lessThanOrEqualTo(4000));
    });

    test('native wrappers and Dart engines wire set_context with lang=fa, beam=4, score clamped <= 7.0', () {
      final jni = File('android/app/src/main/cpp/tinyasr_jni.cpp').readAsStringSync();
      expect(jni, contains('tinyasr_file_set_context'));
      expect(jni, contains('tinyasr_session_set_context'));
      expect(jni, contains('nativeTranscribeJsonCtx'));
      expect(jni, contains('nativeTranscribeLiveJsonCtx'));
      expect(jni, contains('7.0f'));
      expect(jni, contains('context_score'));

      final kotlin = File('android/app/src/main/kotlin/com/parsgrand/voiceaccept/TinyAsrBridge.kt').readAsStringSync();
      expect(kotlin, contains('contextScore'));
      expect(kotlin, contains('nativeTranscribeJsonCtx'));
      expect(kotlin, contains('nativeTranscribeLiveJsonCtx'));

      final capi = File('desktop/native/tinyasr/voicetinyasr_capi.cpp').readAsStringSync();
      expect(capi, contains('va_tinyasr_transcribe_ctx_json'));
      expect(capi, contains('tinyasr_file_set_context'));
      expect(capi, contains('7.0f'));

      final ffi = File('lib/inference/desktop_native_engines.dart').readAsStringSync();
      expect(ffi, contains('va_tinyasr_transcribe_ctx_json'));
      expect(ffi, contains('EngineConfig.clampContextScore'));

      final engine = File('lib/inference/tiny_asr_engine.dart').readAsStringSync();
      expect(engine, contains("args['contextScore'] = score"));
      expect(engine, contains('config.tinylidEnabled'));
      expect(engine, contains('EngineConfig.clampContextScore'));

      final providers = File('lib/ui/providers.dart').readAsStringSync();
      expect(providers, contains('LombaloBilingual.buildContextPhrases'));
      expect(providers, contains('LombaloBilingual.language'));
      expect(providers, contains('beamSize: lombalo ? LombaloBilingual.testedBeam'));

      final screen = File('lib/ui/dictation_studio_screen.dart').readAsStringSync();
      // v2.2.1: the one-tap Lombalo chip and its active banner were removed
      // from the home screen; Lombalo stays available as a regular model.
      expect(screen, isNot(contains('lombalo-bilingual-chip')));
      expect(screen, isNot(contains('لومبالو دوزبانه')));
      expect(screen, isNot(contains('_toggleLombaloBilingual')));
      expect(providers, contains('LombaloBilingual.isLombaloModel(model)'));
    });
  });

  // -------------------------------------------------------------------------
  // 8. Version + clean docs
  // -------------------------------------------------------------------------
  group('v2.1.1 version', () {
    test('AppVersion is 2.2.1+21 and matches pubspec, About text, Runner.rc, build script', () {
      expect(AppVersion.version, '2.2.1');
      expect(AppVersion.build, 21);
      expect(AppVersion.full, '2.2.1+21');
      expect(File('pubspec.yaml').readAsStringSync(), contains('version: 2.2.1+21'));
      final settings = File('lib/ui/settings_screen.dart').readAsStringSync();
      expect(settings, contains('VoiceAccept 2.2.1'));
      expect(settings, contains('نسخهٔ 2.2.1 (build 21)'));
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,2,1,21'));
      expect(rc, contains('#define VERSION_AS_STRING "2.2.1"'));
      final iss = File('windows/installer/voiceaccept.iss').readAsStringSync();
      expect(iss, contains('#define AppVersion "2.2.1"'));
      expect(File('build-apk.sh').readAsStringSync(), contains('VERSION=2.2.1'));
    });
  });
}
