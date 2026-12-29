import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:voiceaccept/audio/audio_capture.dart';
import 'package:voiceaccept/audio/audio_input_devices.dart';
import 'package:voiceaccept/audio/desktop_mic_recorder.dart';
import 'package:voiceaccept/audio/wav_codec.dart';
import 'package:voiceaccept/cloud/cloud_key_store.dart';
import 'package:voiceaccept/core/app_exception.dart';
import 'package:voiceaccept/inference/desktop_native_engines.dart';
import 'package:voiceaccept/inference/inference_engine.dart';
import 'package:voiceaccept/inference/inference_router.dart';
import 'package:voiceaccept/inference/whisper_cli_engine.dart';
import 'package:voiceaccept/security/audio_file_crypto.dart';
import 'package:voiceaccept/storage/database.dart';
import 'package:voiceaccept/storage/history_audio_store.dart';
import 'package:voiceaccept/storage/history_retention.dart';
import 'package:voiceaccept/storage/models.dart';
import 'package:voiceaccept/storage/repositories.dart';
import 'package:voiceaccept/system_integration/desktop_integration.dart';
import 'package:voiceaccept/system_integration/desktop_shortcut_manager.dart';
import 'package:voiceaccept/system_integration/desktop_support.dart';
import 'package:voiceaccept/system_integration/desktop_text_injector.dart';
import 'package:voiceaccept/system_integration/desktop_tools.dart';
import 'package:voiceaccept/ui/app_shell.dart';
import 'package:voiceaccept/ui/providers.dart';
import 'package:voiceaccept/ui/settings_screen.dart';

Float32List _tone({int samples = 800}) {
  final out = Float32List(samples);
  for (var i = 0; i < samples; i++) {
    out[i] = 0.4 * (i.isEven ? 1 : -1);
  }
  return out;
}

/// Minimal in-memory fake inference engine for desktop FFI routing tests.
class _FakeEngine implements InferenceEngine {
  int loadCalls = 0;
  bool failLoad = false;
  String? _modelId;
  final String tag;

  _FakeEngine(this.tag, {this.failLoad = false});

  @override
  String get name => tag;

  @override
  bool get isAvailable => true;

  @override
  bool get isLoaded => _modelId != null;

  @override
  String? get loadedModelId => _modelId;

  @override
  Future<void> load(InstalledModel model, {EngineConfig config = const EngineConfig()}) async {
    loadCalls++;
    if (failLoad) throw AppException('ffi load failed');
    _modelId = model.id;
  }

  @override
  Future<InferenceResult> transcribe(Float32List samples,
          {String language = 'auto',
          String initialPrompt = '',
          EngineConfig config = const EngineConfig()}) async =>
      InferenceResult(text: tag, audioMs: 1000);

  @override
  Future<void> unload() async => _modelId = null;
}

InstalledModel _model({String id = 'm', String runtime = 'whisperCpp', String format = 'ggml', String path = '/tmp/m.bin'}) =>
    InstalledModel(
      id: id,
      displayName: id,
      path: path,
      format: format,
      runtime: runtime,
      sizeBytes: 100,
      installedAtMs: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('voiceaccept_v200_');
  });

  tearDown(() async {
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  // -------------------------------------------------------------------------
  // 1. AES-256-GCM audio file crypto
  // -------------------------------------------------------------------------
  group('AudioFileCrypto (AES-256-GCM, VAAU1)', () {
    test('round-trips arbitrary bytes with the VAAU1 header layout', () async {
      final key = AudioFileCrypto.generateKey();
      expect(key.length, 32);
      final plain = Uint8List.fromList(List<int>.generate(500, (i) => i % 251));
      final packed = await AudioFileCrypto.encrypt(plain, key, nonce: Uint8List(12));
      expect(packed.length, 5 + 12 + 500 + 16);
      expect(packed.sublist(0, 5), AudioFileCrypto.magic);
      expect(AudioFileCrypto.isEncryptedBytes(packed), isTrue);
      expect(AudioFileCrypto.isEncryptedBytes(plain), isFalse);
      expect(await AudioFileCrypto.decrypt(packed, key), plain);
    });

    test('rejects wrong key and tampered bytes', () async {
      final key = AudioFileCrypto.generateKey();
      final plain = Uint8List.fromList(utf8.encode('سلام دنیا' * 20));
      final packed = await AudioFileCrypto.encrypt(plain, key, nonce: Uint8List(12));

      final wrongKey = AudioFileCrypto.generateKey();
      await expectLater(
        () => AudioFileCrypto.decrypt(packed, wrongKey),
        throwsA(isA<AudioCryptoException>()),
      );

      final tampered = Uint8List.fromList(packed);
      tampered[20] ^= 0xFF;
      await expectLater(
        () => AudioFileCrypto.decrypt(tampered, key),
        throwsA(isA<AudioCryptoException>()),
      );

      // Tampered tag (last byte).
      final badTag = Uint8List.fromList(packed);
      badTag[badTag.length - 1] ^= 0x01;
      await expectLater(
        () => AudioFileCrypto.decrypt(badTag, key),
        throwsA(isA<AudioCryptoException>()),
      );
    });

    test('legacy unencrypted bytes pass through untouched; invalid key length is rejected', () async {
      final legacy = Uint8List.fromList(utf8.encode('RIFF....WAVEfmt '));
      expect(await AudioFileCrypto.decryptOrPassthrough(legacy, null), legacy);
      expect(await AudioFileCrypto.decryptOrPassthrough(legacy, AudioFileCrypto.generateKey()), legacy);

      final encrypted = await AudioFileCrypto.encrypt(legacy, AudioFileCrypto.generateKey());
      await expectLater(
        () => AudioFileCrypto.decryptOrPassthrough(encrypted, null),
        throwsA(isA<AudioCryptoException>()),
      );
      await expectLater(
        () => AudioFileCrypto.encrypt(legacy, Uint8List(16)),
        throwsA(isA<AudioCryptoException>()),
      );
    });

    test('AudioMasterKeyStore creates, persists and rotates the 256-bit key', () async {
      final memory = MemoryCloudKeyStore();
      final store1 = AudioMasterKeyStore(store: memory);
      expect(await store1.read(), isNull);
      final key1 = await store1.getOrCreate();
      expect(key1.length, 32);
      // A second instance reads the same persisted key.
      final store2 = AudioMasterKeyStore(store: memory);
      expect(await store2.getOrCreate(), key1);
      await store2.rotate();
      final rotated = await store1.read();
      expect(rotated, isNotNull);
      expect(rotated, isNot(key1));
    });
  });

  // -------------------------------------------------------------------------
  // 2. History audio store (encrypted + legacy, secure delete)
  // -------------------------------------------------------------------------
  group('HistoryAudioStore', () {
    HistoryAudioStore makeStore() => HistoryAudioStore(
          directoryOverride: Directory(p.join(tmp.path, 'audio')),
          keyStoreOverride: AudioMasterKeyStore(store: MemoryCloudKeyStore()),
        );

    test('saveSamplesWav encrypts to .vaenc and decrypts back to a valid WAV', () async {
      final store = makeStore();
      final samples = _tone(samples: 1600);
      final path = await store.saveSamplesWav(samples, prefix: 'mic', encrypt: true);
      expect(path, isNotNull);
      expect(path!.endsWith('.vaenc'), isTrue);
      final raw = await File(path).readAsBytes();
      expect(AudioFileCrypto.isEncryptedBytes(raw), isTrue);

      final plain = await store.readDecryptedBytes(path);
      expect(plain, isNotNull);
      expect(String.fromCharCodes(plain!.take(4)), 'RIFF');
      final decoded = WavCodec.decodeTo16kMono(plain);
      expect(decoded, isNotNull);
      expect(decoded!.samples.length, 1600);
    });

    test('saveSamplesWav with encrypt=false writes a plain .wav (legacy-compatible)', () async {
      final store = makeStore();
      final path = await store.saveSamplesWav(_tone(), prefix: 'mic', encrypt: false);
      expect(path, isNotNull);
      expect(path!.endsWith('.wav'), isTrue);
      final raw = await File(path).readAsBytes();
      expect(AudioFileCrypto.isEncryptedBytes(raw), isFalse);
      expect(String.fromCharCodes(raw.take(4)), 'RIFF');
      // Legacy file read path returns bytes unchanged.
      expect(await store.readDecryptedBytes(path), raw);
      // resolveReadablePath returns legacy path itself.
      expect(await store.resolveReadablePath(path), path);
    });

    test('resolveReadablePath decrypts .vaenc to a temp file and cleanupTemp deletes only the temp copy', () async {
      final store = makeStore();
      final path = (await store.saveSamplesWav(_tone(), prefix: 'mic', encrypt: true))!;
      final readable = await store.resolveReadablePath(path);
      expect(readable, isNotNull);
      expect(readable, isNot(path));
      final temp = File(readable!);
      expect(await temp.exists(), isTrue);
      expect(String.fromCharCodes((await temp.readAsBytes()).take(4)), 'RIFF');
      await store.cleanupTemp(readable, path);
      expect(await temp.exists(), isFalse);
      expect(await File(path).exists(), isTrue);
    });

    test('secure delete removes the physical file and reports freed bytes', () async {
      final store = makeStore();
      final path = (await store.saveSamplesWav(_tone(samples: 3200), prefix: 'mic', encrypt: true))!;
      final size = await File(path).length();
      final freed = await store.deleteAudioFileSecure(path);
      expect(freed, size);
      expect(await File(path).exists(), isFalse);
      expect(await store.deleteAudioFileSecure(path), 0);
      expect(await store.deleteAudioFileSecure(null), 0);
    });

    test('saveFileCopy encrypts imported audio under .vaenc and decrypts to original bytes', () async {
      final store = makeStore();
      final src = File(p.join(tmp.path, 'clip.ogg'))..writeAsBytesSync([1, 2, 3, 4, 5, 6, 7, 8]);
      final dest = await store.saveFileCopy(src.path, prefix: 'file', encrypt: true, originalName: 'clip.ogg');
      expect(dest, isNotNull);
      expect(dest!.endsWith('.vaenc'), isTrue);
      expect(await store.readDecryptedBytes(dest), [1, 2, 3, 4, 5, 6, 7, 8]);
      final plainDest = await store.saveFileCopy(src.path, prefix: 'file', encrypt: false, originalName: 'clip.ogg');
      expect(plainDest!.endsWith('.ogg'), isTrue);
      expect(await File(plainDest).readAsBytes(), [1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('deleteAudioForRecord clears only audio (main + segments) and keeps text, title, summary, folder, bookmarks, rich content and flags in SQLite', () async {
      final db = AppDatabase(overridePath: p.join(tmp.path, 'voiceaccept.db'));
      final repo = TranscriptionRepository(db);
      final store = makeStore();
      final mainAudio = (await store.saveSamplesWav(_tone(samples: 800), prefix: 'mic', encrypt: true))!;
      final segAudio = (await store.saveSamplesWav(_tone(samples: 400), prefix: 'mic', encrypt: true))!;
      final id = await repo.insert(TranscriptionRecord(
        text: 'متن اصلی',
        createdAtMs: 1000,
        durationMs: 2000,
        audioPath: mainAudio,
        title: 'عنوان',
        summary: 'خلاصه',
        richContent: '{"blocks":[]}',
        folderId: 'work',
        starred: true,
        pinned: true,
        bookmarks: const [StoredBookmark(atMs: 500, note: 'نشان')],
        timedSegments: const [StoredTimedSegment(startMs: 0, endMs: 900, text: 'متن اصلی')],
        segments: [
          StoredTranscriptSegment(createdAtMs: 1500, text: 'بخش دوم', audioPath: segAudio, durationMs: 500),
        ],
      ));
      final record = (await repo.getById(id))!;
      final result = await store.deleteAudioForRecord(repo, record);

      expect(result.updated.audioPath, isNull);
      expect(result.freedBytes, greaterThan(0));
      expect(await File(mainAudio).exists(), isFalse);
      expect(await File(segAudio).exists(), isFalse);

      final after = (await repo.getById(id))!;
      expect(after.audioPath, isNull);
      expect(after.text, 'متن اصلی');
      expect(after.title, 'عنوان');
      expect(after.summary, 'خلاصه');
      expect(after.richContent, '{"blocks":[]}');
      expect(after.folderId, 'work');
      expect(after.starred, isTrue);
      expect(after.pinned, isTrue);
      expect(after.bookmarks.length, 1);
      expect(after.timedSegments.length, 1);
      expect(after.segments.length, 1);
      expect(after.segments.first.text, 'بخش دوم');
      expect(after.segments.first.audioPath, isNull);
      await db.close();
      // ignore: avoid_print
    });
  });

  // -------------------------------------------------------------------------
  // 3. Time-based retention cleanup with real SQLite
  // -------------------------------------------------------------------------
  group('HistoryRetentionService', () {
    test('audio-only cleanup removes old audio, keeps text, respects pinned, dry-run makes no changes', () async {
      final db = AppDatabase(overridePath: p.join(tmp.path, 'voiceaccept.db'));
      final repo = TranscriptionRepository(db);
      final store = HistoryAudioStore(
        directoryOverride: Directory(p.join(tmp.path, 'audio')),
        keyStoreOverride: AudioMasterKeyStore(store: MemoryCloudKeyStore()),
      );
      final now = DateTime(2026, 12, 27, 12);
      final oldMs = now.subtract(const Duration(days: 40)).millisecondsSinceEpoch;
      final recentMs = now.subtract(const Duration(days: 2)).millisecondsSinceEpoch;

      final oldAudio = (await store.saveSamplesWav(_tone(samples: 800), prefix: 'old', encrypt: true))!;
      final pinnedAudio = (await store.saveSamplesWav(_tone(samples: 800), prefix: 'pin', encrypt: true))!;
      final recentAudio = (await store.saveSamplesWav(_tone(samples: 800), prefix: 'new', encrypt: true))!;
      final oldAudioSize = await File(oldAudio).length();

      final oldId = await repo.insert(TranscriptionRecord(text: 'قدیمی', createdAtMs: oldMs, audioPath: oldAudio));
      await repo.insert(TranscriptionRecord(text: 'سنجاق‌شده', createdAtMs: oldMs, audioPath: pinnedAudio, pinned: true));
      final recentId = await repo.insert(TranscriptionRecord(text: 'جدید', createdAtMs: recentMs, audioPath: recentAudio));
      await repo.insert(TranscriptionRecord(text: 'قدیمی بدون صدا', createdAtMs: oldMs));

      final service = HistoryRetentionService(repo: repo, audioStore: store);

      // Disabled → no-op.
      final disabled = await service.run(
          enabled: false, retentionDays: 30, retentionTarget: 'audio', retentionSkipPinned: true, now: now);
      expect(disabled.isEmpty, isTrue);
      expect(await File(oldAudio).exists(), isTrue);

      // Dry run → reports counts but touches nothing.
      final preview = await service.preview(
          enabled: true, retentionDays: 30, retentionTarget: 'audio', retentionSkipPinned: true, now: now);
      expect(preview.dryRun, isTrue);
      expect(preview.itemsAffected, 1);
      expect(preview.freedBytes, oldAudioSize);
      expect(preview.pinnedSkipped, 1);
      expect(await File(oldAudio).exists(), isTrue);

      // Real run.
      final result = await service.run(
          enabled: true, retentionDays: 30, retentionTarget: 'audio', retentionSkipPinned: true, now: now);
      expect(result.itemsAffected, 1);
      expect(result.recordsDeleted, 0);
      expect(result.freedBytes, oldAudioSize);
      expect(result.pinnedSkipped, 1);
      expect(result.summaryFa, contains('پاک‌سازی'));
      expect(await File(oldAudio).exists(), isFalse);
      expect(await File(pinnedAudio).exists(), isTrue);
      expect(await File(recentAudio).exists(), isTrue);

      final oldAfter = (await repo.getById(oldId))!;
      expect(oldAfter.text, 'قدیمی');
      expect(oldAfter.audioPath, isNull);
      expect((await repo.getById(recentId))!.audioPath, recentAudio);

      // Second run finds nothing left to clean.
      final again = await service.run(
          enabled: true, retentionDays: 30, retentionTarget: 'audio', retentionSkipPinned: true, now: now);
      expect(again.itemsAffected, 0);
      await db.close();
    });

    test('target=all deletes old records completely (audio + text) and custom day counts work', () async {
      final db = AppDatabase(overridePath: p.join(tmp.path, 'voiceaccept.db'));
      final repo = TranscriptionRepository(db);
      final store = HistoryAudioStore(
        directoryOverride: Directory(p.join(tmp.path, 'audio')),
        keyStoreOverride: AudioMasterKeyStore(store: MemoryCloudKeyStore()),
      );
      final now = DateTime(2026, 12, 27, 12);
      final oldAudio = (await store.saveSamplesWav(_tone(samples: 400), prefix: 'old', encrypt: true))!;
      await repo.insert(TranscriptionRecord(
          text: 'حذف کامل', createdAtMs: now.subtract(const Duration(days: 12)).millisecondsSinceEpoch, audioPath: oldAudio));
      await repo.insert(TranscriptionRecord(
          text: 'تازه', createdAtMs: now.subtract(const Duration(days: 3)).millisecondsSinceEpoch));

      final service = HistoryRetentionService(repo: repo, audioStore: store);
      final result = await service.run(
          enabled: true, retentionDays: 10, retentionTarget: 'all', retentionSkipPinned: false, now: now);
      expect(result.recordsDeleted, 1);
      expect(result.itemsAffected, 1);
      expect(result.audioFilesDeleted, 1);
      expect(result.freedBytes, greaterThan(0));
      expect(await File(oldAudio).exists(), isFalse);
      final remaining = await repo.all();
      expect(remaining.map((r) => r.text).toList(), ['تازه']);

      // Summary formatting helper.
      expect(RetentionRunResult.formatBytesFa(1536), contains('کیلوبایت'));
      expect(RetentionRunResult.formatBytesFa(5 * 1024 * 1024), contains('مگابایت'));
      expect(RetentionRunResult.formatBytesFa(42), contains('بایت'));
      await db.close();
    });
  });

  // -------------------------------------------------------------------------
  // 4. New settings: serialization, defaults, legacy migration
  // -------------------------------------------------------------------------
  group('v2.0.0 AppSettings fields', () {
    test('safe defaults', () {
      const d = AppSettings();
      expect(d.saveHistoryAudio, isTrue);
      expect(d.encryptHistoryAudio, isTrue);
      expect(d.retentionEnabled, isFalse);
      expect(d.retentionDays, 30);
      expect(d.retentionTarget, 'audio');
      expect(d.retentionSkipPinned, isTrue);
      expect(d.desktopMicDeviceId, isNull);
      expect(d.desktopMicEnabled, isTrue);
      expect(d.textInjectionMode, 'auto');
      expect(d.desktopHotkey, 'Ctrl+Shift+Space');
      expect(d.desktopHotkeyEnabled, isTrue);
      expect(d.desktopPillEnabled, isTrue);
    });

    test('round-trips through JSON and clamps invalid values', () {
      final s = const AppSettings().copyWith(
        saveHistoryAudio: false,
        encryptHistoryAudio: false,
        retentionEnabled: true,
        retentionDays: 14,
        retentionTarget: 'all',
        retentionSkipPinned: false,
        desktopMicDeviceId: 'pulse:alsa_input.demo',
        desktopMicEnabled: false,
        textInjectionMode: 'clipboardPaste',
        desktopHotkey: 'Alt+Shift+D',
        desktopHotkeyEnabled: false,
        desktopPillEnabled: false,
      );
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back, equals(s));

      final bad = AppSettings.fromJson({
        'retentionDays': 0,
        'retentionTarget': 'everything',
        'textInjectionMode': 'telepathy',
        'desktopHotkey': '   ',
        'desktopMicDeviceId': '   ',
      });
      expect(bad.retentionDays, 1);
      expect(bad.retentionTarget, 'audio');
      expect(bad.textInjectionMode, 'auto');
      expect(bad.desktopHotkey, 'Ctrl+Shift+Space');
      expect(bad.desktopMicDeviceId, isNull);
    });

    test('legacy keepAudio=false migrates to saveHistoryAudio=false when the new key is absent', () {
      final migrated = AppSettings.fromJson({'keepAudio': false});
      expect(migrated.saveHistoryAudio, isFalse);
      expect(migrated.keepAudio, isFalse);
      final explicit = AppSettings.fromJson({'keepAudio': false, 'saveHistoryAudio': true});
      expect(explicit.saveHistoryAudio, isTrue);
      expect(explicit.keepAudio, isFalse);
    });

    test('new reset sections restore defaults only', () {
      final s = const AppSettings().copyWith(
        retentionEnabled: true,
        retentionDays: 7,
        retentionTarget: 'all',
        encryptHistoryAudio: false,
        desktopHotkey: 'Alt+D',
        textInjectionMode: 'direct',
        desktopMicEnabled: false,
      );
      final hp = s.resetSection(SettingsSection.historyPrivacy);
      expect(hp.retentionEnabled, isFalse);
      expect(hp.retentionDays, 30);
      expect(hp.retentionTarget, 'audio');
      expect(hp.encryptHistoryAudio, isTrue);
      expect(hp.desktopHotkey, 'Alt+D'); // untouched

      final d = s.resetSection(SettingsSection.desktop);
      expect(d.desktopHotkey, 'Ctrl+Shift+Space');
      expect(d.textInjectionMode, 'auto');
      expect(d.desktopMicEnabled, isTrue);
      expect(d.retentionEnabled, isTrue); // untouched
    });
  });

  // -------------------------------------------------------------------------
  // 5. Desktop shortcut manager
  // -------------------------------------------------------------------------
  group('DesktopShortcutManager', () {
    test('builds a valid .desktop entry and quotes executables with spaces', () {
      final m = DesktopShortcutManager(
          support: DesktopPlatformSupport.linux, homeOverride: '/home/demo', executablePathOverride: '/opt/Voice Accept/voiceaccept');
      final entry = m.buildDesktopEntry(execPath: '/opt/Voice Accept/voiceaccept', iconPath: '/home/demo/.local/share/icons/voiceaccept.png');
      expect(entry, contains('[Desktop Entry]'));
      expect(entry, contains('Exec="/opt/Voice Accept/voiceaccept" %U'));
      expect(entry, contains('Icon=/home/demo/.local/share/icons/voiceaccept.png'));
      expect(entry, contains('Categories=Utility;Accessibility;'));
      expect(entry, contains('Type=Application'));
    });

    test('Linux create writes applications + Desktop files, copies the icon and chmods; remove deletes them', () async {
      final home = Directory(p.join(tmp.path, 'home'))..createSync();
      Directory(p.join(home.path, 'Desktop')).createSync();
      final exeDir = Directory(p.join(tmp.path, 'app'))..createSync();
      final fakeExe = File(p.join(exeDir.path, 'voiceaccept'))..writeAsStringSync('bin');
      final chmodded = <String>[];
      final manager = DesktopShortcutManager(
        support: DesktopPlatformSupport.linux,
        homeOverride: home.path,
        executablePathOverride: fakeExe.path,
        chmodExecutable: (path) async => chmodded.add(path),
      );
      final xdg = Platform.environment['XDG_DATA_HOME'];
      if (xdg == null || xdg.isEmpty) {
        expect(manager.applicationDesktopFilePath, startsWith(home.path));
      }

      final iconBytes = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
      final res = await manager.createLinuxWithIcon(iconBytes);
      expect(res.ok, isTrue);
      final appFile = File(manager.applicationDesktopFilePath);
      expect(await appFile.exists(), isTrue);
      final content = await appFile.readAsString();
      expect(content, contains('Exec=${fakeExe.path} %U'));
      expect(content, contains('Icon=${manager.iconTargetPath}'));
      expect(await File(manager.iconTargetPath).readAsBytes(), iconBytes);
      expect(await File(manager.looseDesktopFilePath).exists(), isTrue);
      expect(chmodded, [manager.looseDesktopFilePath]);
      expect(await manager.isInstalled(), isTrue);

      final removed = await manager.remove();
      expect(removed.ok, isTrue);
      expect(await appFile.exists(), isFalse);
      expect(await File(manager.looseDesktopFilePath).exists(), isFalse);
    });

    test('Windows create/remove go through native COM helper (never PowerShell)', () async {
      String? capturedExe;
      var createCalls = 0;
      var removeCalls = 0;
      final m = DesktopShortcutManager(
        support: DesktopPlatformSupport.windows,
        executablePathOverride: r'C:\Apps\VoiceAccept\voiceaccept.exe',
        windowsCreate: ({required String executablePath, String? iconPath, bool includeDesktop = true, bool includeStartMenu = true}) async {
          createCalls++;
          capturedExe = executablePath;
          return {'ok': true, 'message': '', 'path': r'C:\Users\u\Desktop\VoiceAccept.lnk'};
        },
        windowsRemove: ({bool includeDesktop = true, bool includeStartMenu = true}) async {
          removeCalls++;
          return {'ok': true, 'message': ''};
        },
      );
      final created = await m.create();
      expect(created.ok, isTrue);
      expect(createCalls, 1);
      expect(capturedExe, r'C:\Apps\VoiceAccept\voiceaccept.exe');
      expect(created.path, contains('VoiceAccept.lnk'));
      final removed = await m.remove();
      expect(removed.ok, isTrue);
      expect(removeCalls, 1);
    });
  });

  // -------------------------------------------------------------------------
  // 6. Desktop microphone device parsing + command selection
  // -------------------------------------------------------------------------
  group('Desktop microphone devices', () {
    test('parses pactl short sources (skips monitors/auto_null) and arecord -l', () {
      const pactl = '''0\talsa_output.pci-0000_00_1f.3.analog-stereo.monitor\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tSUSPENDED
1\talsa_input.pci-0000_00_1f.3.analog-stereo\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tRUNNING
2\tbluez_input.AA:BB:CC\tmodule-bluez5-device.c\ts16le 1ch 16000Hz\tSUSPENDED
3\tauto_null\tmodule-null-sink.c\ts16le 2ch 44100Hz\tIDLE''';
      final pulse = AudioInputDeviceParser.parsePactlSources(pactl);
      expect(pulse.map((d) => d.id).toList(), [
        'pulse:alsa_input.pci-0000_00_1f.3.analog-stereo',
        'pulse:bluez_input.AA:BB:CC',
      ]);
      expect(pulse.first.isDefault, isTrue);
      expect(pulse.first.name, 'pci-0000_00_1f.3.analog-stereo');
      expect(pulse.last.name, startsWith('Bluetooth'));

      const arecord = '''**** List of CAPTURE Hardware Devices ****
card 0: PCH [HDA Intel PCH], device 0: ALC295 Analog [ALC295 Analog]
  Subdevices: 1/1
  Subdevice #0: subdevice #0
card 1: USB [USB Audio Device], device 0: USB Audio [USB Audio]
  Subdevices: 1/1''';
      final alsa = AudioInputDeviceParser.parseArecordList(arecord);
      expect(alsa.length, 2);
      expect(alsa.first.id, 'alsa:hw:0,0');
      expect(alsa.first.name, contains('HDA Intel PCH'));
      expect(alsa.first.isDefault, isTrue);
      expect(alsa.last.id, 'alsa:hw:1,0');
      expect(alsa.last.isDefault, isFalse);

      final merged = AudioInputDeviceParser.parseLinux(pactlOutput: pactl, arecordOutput: arecord);
      expect(merged.where((d) => d.isDefault).length, 1);
      expect(merged.any((d) => d.id == 'alsa:hw:1,0'), isTrue);
    });

    test('parses ffmpeg dshow audio device list and ignores video devices', () {
      const out = '''[dshow @ 0000] "Microphone (Realtek Audio)" (audio)
[dshow @ 0000] "HD Webcam" (video)
[dshow @ 0000]   "Line In (USB Audio)" (audio)
[dshow @ 0000] "Microphone (Realtek Audio)" (audio)''';
      final devices = AudioInputDeviceParser.parseFfmpegDshow(out);
      expect(devices.length, 2);
      expect(devices.first.id, 'dshow:Microphone (Realtek Audio)');
      expect(devices.first.isDefault, isTrue);
      expect(devices.last.name, 'Line In (USB Audio)');
    });

    test('DesktopMicRecorder picks the selected device command and honors the enable switch', () async {
      final tc = const DesktopToolchain(ffmpegPath: '/usr/bin/ffmpeg', arecordPath: '/usr/bin/arecord');

      final pulseRec = DesktopMicRecorder(
        support: DesktopPlatformSupport.linux,
        toolchain: tc,
        deviceId: 'pulse:alsa_input.usb-mic',
      );
      final pulseCmd = await pulseRec.resolveCommand();
      expect(pulseCmd.executable, '/usr/bin/ffmpeg');
      expect(pulseCmd.arguments, containsAllInOrder(['-f', 'pulse', '-i', 'alsa_input.usb-mic']));

      final alsaRec = DesktopMicRecorder(
        support: DesktopPlatformSupport.linux,
        toolchain: tc,
        deviceId: 'alsa:hw:1,0',
      );
      final alsaCmd = await alsaRec.resolveCommand();
      expect(alsaCmd.executable, '/usr/bin/arecord');
      expect(alsaCmd.arguments, containsAllInOrder(['-D', 'hw:1,0']));

      final winRec = DesktopMicRecorder(
        support: DesktopPlatformSupport.windows,
        toolchain: const DesktopToolchain(ffmpegPath: r'C:\ffmpeg\ffmpeg.exe'),
        deviceId: 'dshow:Microphone (Realtek Audio)',
      );
      final winCmd = await winRec.resolveCommand();
      expect(winCmd.arguments, containsAllInOrder(['-f', 'dshow', '-i', 'audio=Microphone (Realtek Audio)']));

      final disabledRec = DesktopMicRecorder(
        support: DesktopPlatformSupport.linux,
        toolchain: tc,
        enabled: false,
      );
      await expectLater(
        () => disabledRec.resolveCommand(),
        throwsA(isA<AudioCaptureException>().having((e) => e.message, 'message', contains('غیرفعال'))),
      );
    });
  });

  // -------------------------------------------------------------------------
  // 7. Text injection policy + fallback
  // -------------------------------------------------------------------------
  group('DesktopTextInjector policy/fallback', () {
    test('Linux auto: direct typing succeeds with xdotool', () async {
      final calls = <String>[];
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.linux,
        runnerOverride: (exe, args, {String? stdin}) async {
          calls.add('$exe ${args.join(' ')}');
          if (exe == 'xdotool' && args.isNotEmpty && args.first == 'type') return ProcessResult(1, 0, '', '');
          return ProcessResult(1, 127, '', 'missing');
        },
      );
      final res = await injector.inject('سلام', mode: TextInjectionMode.auto);
      expect(res.ok, isTrue);
      expect(res.method, 'direct');
      expect(calls.first, startsWith('xdotool type'));
    });

    test('Linux auto: falls back to clipboard (xclip) + Ctrl+V when direct typing fails', () async {
      final calls = <ProcessResult>[];
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.linux,
        runnerOverride: (exe, args, {String? stdin}) async {
          if (exe == 'xclip') {
            expect(stdin, 'متن آزمایشی');
            return ProcessResult(1, 0, '', '');
          }
          if (exe == 'xdotool' && args.isNotEmpty && args.first == 'key') {
            return ProcessResult(1, 0, '', '');
          }
          return ProcessResult(1, 127, '', 'missing');
        },
        clipboardWriterOverride: (text) async => calls.add(ProcessResult(0, 0, '', '')),
      );
      final res = await injector.inject('متن آزمایشی', mode: TextInjectionMode.auto);
      expect(res.ok, isTrue);
      expect(res.method, 'clipboardPaste');
      expect(res.message, contains('xclip'));
      expect(calls, isEmpty, reason: 'CLI clipboard succeeded so Flutter clipboard fallback unused');
    });

    test('Linux clipboardPaste without xdotool/ydotool keeps text in clipboard and reports honestly', () async {
      var clipboardText = '';
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.linux,
        runnerOverride: (exe, args, {String? stdin}) async {
          if (exe == 'xclip') return ProcessResult(1, 0, '', '');
          return ProcessResult(1, 127, '', 'missing');
        },
        clipboardWriterOverride: (text) async => clipboardText = text,
      );
      final res = await injector.inject('کپی', mode: TextInjectionMode.clipboardPaste);
      expect(res.ok, isTrue);
      expect(res.method, 'clipboard');
      expect(res.message, contains('Ctrl+V'));
      expect(clipboardText, isEmpty);
    });

    test('Linux clipboardOnly writes through the clipboard writer', () async {
      var written = '';
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.linux,
        clipboardWriterOverride: (text) async => written = text,
      );
      final res = await injector.inject('فقط کپی', mode: TextInjectionMode.clipboardOnly);
      expect(res.ok, isTrue);
      expect(res.method, 'clipboard');
      expect(written, 'فقط کپی');
    });

    test('Linux directOnly fails honestly when no typing tool exists', () async {
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.linux,
        runnerOverride: (exe, args, {String? stdin}) async => ProcessResult(1, 127, '', 'missing'),
      );
      final res = await injector.inject('x', mode: TextInjectionMode.direct);
      expect(res.ok, isFalse);
      expect(res.message, contains('xdotool'));
    });

    test('Windows uses the native SendInput helper with clipboard fallback', () async {
      final nativeCalls = <String>[];
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.windows,
        windowsNativeInject: (text, {String mode = 'auto'}) async {
          nativeCalls.add('$mode:$text');
          if (mode == 'auto') return {'ok': true, 'method': 'clipboardPaste', 'message': ''};
          if (mode == 'direct') return {'ok': false, 'method': 'none', 'message': 'sendinput_failed'};
          return {'ok': true, 'method': 'clipboard', 'message': ''};
        },
        clipboardWriterOverride: (text) async {},
      );
      final auto = await injector.inject('سلام', mode: TextInjectionMode.auto);
      expect(auto.ok, isTrue);
      expect(auto.method, 'clipboardPaste');
      final direct = await injector.inject('سلام', mode: TextInjectionMode.direct);
      expect(direct.ok, isFalse);
      expect(direct.message, contains('sendinput_failed'));
      expect(nativeCalls, ['auto:سلام', 'direct:سلام']);
    });

    test('Windows falls back to the Flutter clipboard if the native bridge is missing', () async {
      var copied = '';
      final injector = DesktopTextInjector(
        support: DesktopPlatformSupport.windows,
        windowsNativeInject: (text, {String mode = 'auto'}) async => {'ok': false, 'method': 'none'},
        clipboardWriterOverride: (text) async => copied = text,
      );
      final res = await injector.inject('بکاپ', mode: TextInjectionMode.auto);
      expect(res.ok, isTrue);
      expect(res.method, 'clipboard');
      expect(copied, 'بکاپ');
    });

    test('mode labels and parsing', () {
      expect(TextInjectionModeX.fromKey('direct'), TextInjectionMode.direct);
      expect(TextInjectionModeX.fromKey('unknown'), TextInjectionMode.auto);
      expect(TextInjectionMode.auto.labelFa, contains('خودکار'));
      expect(TextInjectionMode.clipboardPaste.labelFa, contains('Paste'));
      expect(TextInjectionMode.values.every((m) => m.subtitleFa.isNotEmpty), isTrue);
    });
  });

  // -------------------------------------------------------------------------
  // 8. Hotkey parser + --toggle-dictation trigger file
  // -------------------------------------------------------------------------
  group('Desktop hotkey & toggle trigger', () {
    test('parses valid hotkeys and rejects invalid ones', () {
      expect(HotkeySpec.parse('Ctrl+Shift+Space')?.toString(), 'Ctrl+Shift+Space');
      expect(HotkeySpec.parse(' ctrl + alt + d ')?.toString(), 'Ctrl+Alt+D');
      expect(HotkeySpec.parse('Alt+F9')?.toString(), 'Alt+F9');
      expect(HotkeySpec.parse('Win+Shift+1')?.toString(), 'Shift+Win+1');
      expect(HotkeySpec.parse('Space'), isNull);
      expect(HotkeySpec.parse('Ctrl+'), isNull);
      expect(HotkeySpec.parse('Ctrl+A+B'), isNull);
      expect(HotkeySpec.parse('Ctrl+Banana'), isNull);
      expect(HotkeySpec.parse('Alt+F13'), isNull);
    });

    test('ToggleTriggerFile + watcher fire once per signal (--toggle-dictation IPC)', () async {
      final file = File(p.join(tmp.path, 'toggle.trigger'));
      final trigger = ToggleTriggerFile(file);
      var fired = 0;
      final watcher = ToggleTriggerWatcher(trigger: trigger, onTrigger: () => fired++, interval: const Duration(days: 1));
      await watcher.start();
      expect(await watcher.checkNow(), isFalse);
      await trigger.signal(token: '1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await watcher.checkNow(), isTrue);
      expect(fired, 1);
      expect(await watcher.checkNow(), isFalse);
      await trigger.signal(token: '2');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await watcher.checkNow(), isTrue);
      expect(fired, 2);
      watcher.stop();
    });

    test('pillLevelFromRms clamps and scales', () {
      expect(pillLevelFromRms(0), 0.0);
      expect(pillLevelFromRms(0.02), closeTo(0.36, 0.001));
      expect(pillLevelFromRms(5), 1.0);
    });
  });

  // -------------------------------------------------------------------------
  // 9. Desktop native FFI engines: discovery, JSON parsing, router
  // -------------------------------------------------------------------------
  group('Desktop native engines (FFI)', () {
    test('DesktopEngineLibraries finds libraries beside the executable (exe dir, lib/, data/native, ../lib)', () {
      final exeDir = p.join(tmp.path, 'bundle');
      final libDir = p.join(exeDir, 'lib');
      Directory(libDir).createSync(recursive: true);
      final whisper = File(p.join(libDir, 'libvoicewhisper.so'))..writeAsStringSync('x');
      final audio = File(p.join(exeDir, 'libvoiceaudiocpp.so'))..writeAsStringSync('x');
      final libs = DesktopEngineLibraries.detect(executablePath: p.join(exeDir, 'voiceaccept'), platformOverride: 'linux');
      expect(libs.whisperLib, whisper.path);
      expect(libs.audioCppLib, audio.path);
      expect(libs.hasTinyAsr, isFalse);

      final winDir = p.join(tmp.path, 'win');
      Directory(winDir).createSync(recursive: true);
      final dll = File(p.join(winDir, 'voicewhisper.dll'))..writeAsStringSync('x');
      final winLibs = DesktopEngineLibraries.detect(executablePath: p.join(winDir, 'voiceaccept.exe'), platformOverride: 'windows');
      expect(winLibs.whisperLib, dll.path);

      final vad = File(p.join(p.dirname(whisper.path), 'silero_vad.onnx'))..writeAsStringSync('v');
      expect(DesktopEngineLibraries.findSileroVad(modelPath: p.join(libDir, 'fa.tzf.gz')), vad.path);
    });

    test('JSON parsers match the C ABI output of all three desktop engines', () {
      final w = DesktopEngineJson.parseWhisper(jsonEncode({
        'text': 'سلام دنیا',
        'language': 'fa',
        'segments': [
          {'t0': 0, 't1': 600, 'text': 'سلام'},
          {'t0': 600, 't1': 1200, 'text': 'دنیا'},
        ],
      }));
      expect(w.text, 'سلام دنیا');
      expect(w.language, 'fa');
      expect(w.segments.length, 2);
      expect(w.segments.last.t1Ms, 1200);

      final t = DesktopEngineJson.parseTinyAsr(jsonEncode({
        'language': 'fa',
        'error': '',
        'pieces': [
          jsonEncode([
            {'text': 'سلام', 'start': 0.5, 'end': 0.9},
            {'text': 'دنیا', 'start': 0.9, 'end': 1.4},
          ]),
        ],
      }));
      expect(t.text, 'سلام دنیا');
      expect(t.segments.first.t0Ms, 500);
      expect(t.segments.last.t1Ms, 1400);
      expect(t.error, isEmpty);

      final a = DesktopEngineJson.parseAudioCpp(jsonEncode({
        'text': 'تست',
        'language': 'en',
        'segments': [
          {'t0': 0, 't1': 500, 'text': 'تست'},
        ],
        'error': '',
      }));
      expect(a.text, 'تست');
      expect(a.language, 'en');
      expect(DesktopEngineJson.parseLanguageList('["en","fa"]'), ['en', 'fa']);
      expect(DesktopEngineJson.parseLanguageList('not-json'), isEmpty);
    });

    test('RoutedInferenceEngine uses desktop FFI engines when present and falls back to whisper-cli', () async {
      final ffiTiny = _FakeEngine('tiny-ffi');
      final ffiAudio = _FakeEngine('audio-ffi');
      final ffiWhisper = _FakeEngine('whisper-ffi');

      final modelPath = p.join(tmp.path, 'ggml-x.bin');
      File(modelPath).writeAsStringSync('ggml');
      final workRoot = Directory(p.join(tmp.path, 'cli_work'))..createSync();
      final cli = WhisperCliEngine(
        support: DesktopPlatformSupport.linux,
        toolchainOverride: const DesktopToolchain(whisperCliPath: '/usr/bin/whisper-cli'),
        tempDirOverride: workRoot,
        runnerOverride: (exe, args) async {
          final prefix = args[args.indexOf('-of') + 1];
          File('$prefix.json').writeAsStringSync(jsonEncode({
            'result': {'language': 'fa'},
            'transcription': [
              {'offsets': {'from': 0, 'to': 500}, 'text': ' cli'},
            ],
          }));
          return ProcessResult(1, 0, '', '');
        },
      );

      final desktop = RoutedInferenceEngine(
        support: DesktopPlatformSupport.linux,
        whisperCli: cli,
        desktopTinyAsrFfi: ffiTiny,
        desktopAudioCppFfi: ffiAudio,
        desktopWhisperFfi: ffiWhisper,
      );
      await desktop.load(_model(id: 'w', runtime: 'whisperCpp', format: 'ggml', path: modelPath));
      expect(ffiWhisper.loadCalls, 1);
      expect((await desktop.transcribe(_tone())).text, 'whisper-ffi');
      expect(desktop.loadedRuntime, 'whisperCpp');

      await desktop.load(_model(id: 't', runtime: 'tinyAsr', format: 'tzf', path: '/tmp/fa.tzf.gz'));
      expect(ffiTiny.loadCalls, 1);
      expect(desktop.loadedRuntime, 'tinyAsr');

      await desktop.load(_model(id: 'a', runtime: 'audioCpp', format: 'gguf', path: '/tmp/tinyasr.gguf'));
      expect(ffiAudio.loadCalls, 1);
      expect(desktop.loadedRuntime, 'audioCpp');

      // Whisper FFI load failure → whisper-cli fallback.
      final failingFfi = _FakeEngine('bad-ffi', failLoad: true);
      final fallback = RoutedInferenceEngine(
        support: DesktopPlatformSupport.linux,
        whisperCli: cli,
        desktopWhisperFfi: failingFfi,
      );
      await fallback.load(_model(id: 'w2', runtime: 'whisperCpp', format: 'ggml', path: modelPath));
      expect(failingFfi.loadCalls, 1);
      expect(cli.isLoaded, isTrue);
      expect((await fallback.transcribe(_tone())).text, 'cli');

      // Without desktop FFI libraries, TinyASR is still rejected honestly.
      final noLibs = RoutedInferenceEngine(
        support: DesktopPlatformSupport.linux,
        whisperCli: cli,
        desktopLibraries: DesktopEngineLibraries.none,
      );
      await expectLater(
        () => noLibs.load(_model(id: 't2', runtime: 'tinyAsr', format: 'tzf', path: '/tmp/fa.tzf.gz')),
        throwsA(isA<AppException>().having((e) => e.message, 'message', contains('فقط روی اندروید'))),
      );
    });
  });

  // -------------------------------------------------------------------------
  // 10. Window size + Windows AV mitigations static verification
  // -------------------------------------------------------------------------
  group('Desktop window size & Windows AV mitigation files', () {
    test('initial desktop window is responsive and clamped to the work area (v2.1.0)', () {
      final linux = File('linux/runner/my_application.cc').readAsStringSync();
      expect(linux, contains('gtk_window_set_default_size(window, 420, 840)'));
      expect(linux, contains('geometry.min_width = 360'));
      final win = File('windows/runner/main.cpp').readAsStringSync();
      // v2.1.0: compact default size clamped with SPI_GETWORKAREA so small
      // monitors (1366x768) never clip the window.
      expect(win, contains('SPI_GETWORKAREA'));
      expect(win, contains('ResolveInitialWindowSize'));
      expect(win, contains('std::min(430, std::max(340, work_w - 48))'));
      expect(win, contains('std::min(760, std::max(520, work_h - 56))'));
      expect(win, contains('FlutterDesktopGetDpiForMonitor'));
    });

    test('Windows runner metadata, manifest and icon follow the AV-mitigation rules', () {
      final rc = File('windows/runner/Runner.rc').readAsStringSync();
      expect(rc, contains('#define VERSION_AS_NUMBER 2,2,1,21'));
      expect(rc, contains('"CompanyName", "Pars Grand"'));
      expect(rc, contains('"FileDescription", "VoiceAccept Offline Voice Dictation"'));
      expect(rc, contains('"ProductName", "VoiceAccept"'));
      expect(rc, contains('"InternalName", "VoiceAccept"'));
      expect(rc, contains('"OriginalFilename", "voiceaccept.exe"'));
      expect(rc, contains('"LegalCopyright", "Copyright (C) 2026 Pars Grand"'));
      expect(rc, contains('FILEVERSION VERSION_AS_NUMBER'));
      expect(rc, contains('PRODUCTVERSION VERSION_AS_NUMBER'));

      final manifest = File('windows/runner/runner.exe.manifest').readAsStringSync();
      expect(manifest, contains('level="asInvoker"'));
      expect(manifest, contains('8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a'));

      // Icon is a real multi-image ICO generated from the flat blue-green PNG.
      final ico = File('windows/runner/resources/app_icon.ico').readAsBytesSync();
      expect(ico.length, greaterThan(10000));
      expect(ico.sublist(0, 4), [0, 0, 1, 0]);
      final iconEntries = ico[4] | (ico[5] << 8);
      expect(iconEntries, greaterThanOrEqualTo(6));

      // No PowerShell / ExecutionPolicy Bypass anywhere in the Windows runner.
      for (final f in Directory('windows/runner').listSync(recursive: true).whereType<File>()) {
        if (f.path.endsWith('.ico')) continue;
        final text = f.readAsStringSync();
        expect(text.contains('ExecutionPolicy'), isFalse, reason: f.path);
        expect(text.contains('powershell'), isFalse, reason: f.path);
      }
      // Shortcut creation is COM IShellLinkW in the runner; no ps1 helper script.
      final native = File('windows/runner/desktop_native.cpp').readAsStringSync();
      expect(native, contains('IShellLinkW'));
      expect(native, contains('IPersistFile'));
      expect(native, contains('RegisterHotKey'));
      expect(native, contains('SendInput'));
      expect(File('windows/create-shortcut.ps1').existsSync(), isFalse);
    });

    test('desktop workflow reference includes libx11-dev, SHA256SUMS and secret-guarded signtool', () {
      final yml = File('docs/voiceaccept-build-desktop-v2.yml').readAsStringSync();
      expect(yml, contains('libx11-dev'));
      expect(yml, contains('SHA256SUMS.txt'));
      expect(yml, contains('build_desktop_engines.sh'));
      expect(yml, contains('build_desktop_engines.ps1'));
      expect(yml, contains('signtool'));
      expect(yml, contains('WINDOWS_CERT_PFX_BASE64'));
      expect(yml.contains('ExecutionPolicy Bypass'), isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // 11. Responsive 420×840 desktop layout widget test
  // -------------------------------------------------------------------------
  group('Responsive desktop layout at 420×840', () {
    Future<void> pumpApp(WidgetTester tester, {String themeMode = 'light'}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(420, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.reset();
        debugDefaultTargetPlatformOverride = null;
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            initialSettingsProvider.overrideWithValue(
              const AppSettings().copyWith(tutorialDone: true, themeMode: themeMode),
            ),
          ],
          child: const VoiceAcceptApp(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('420×840 light: all tabs render with zero overflow', (tester) async {
      await pumpApp(tester);
      expect(tester.takeException(), isNull);
      for (final label in ['مدل‌ها', 'تاریخچه', 'واژه‌نامه', 'تنظیمات', 'دیکته']) {
        await tester.tap(find.text(label).last);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'tab $label at 420×840');
      }
      expect(find.text('استودیوی دیکته'), findsOneWidget);
    });

    testWidgets('420×840 dark: settings shows new v2 cards without overflow', (tester) async {
      await pumpApp(tester, themeMode: 'dark');
      await tester.tap(find.text('تنظیمات').last);
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.takeException(), isNull);
      final scrollable = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Scrollable),
      );
      // v2.2.0: tabbed settings — desktop integration is under «دستگاه و حباب».
      await tester.tap(find.text('دستگاه و حباب'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(find.textContaining('یکپارچگی دسکتاپ'), 400,
          scrollable: scrollable.first, maxScrolls: 60);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.textContaining('یکپارچگی دسکتاپ'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // …and audio retention is under «حریم خصوصی».
      await tester.tap(find.text('حریم خصوصی'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(find.text('ذخیرهٔ فایل صوتی در تاریخچه'), 400,
          scrollable: scrollable.first, maxScrolls: 60);
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('ذخیرهٔ فایل صوتی در تاریخچه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
