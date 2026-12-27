import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../audio/wav_codec.dart';
import '../security/audio_file_crypto.dart';
import '../system_integration/app_paths.dart';
import '../system_integration/desktop_support.dart';
import 'models.dart';
import 'repositories.dart';

/// Result of removing the audio attachment of one history note while keeping
/// its text, title, summary, folder, bookmarks and rich content.
class AudioDeletionResult {
  final TranscriptionRecord updated;
  final int filesDeleted;
  final int freedBytes;

  const AudioDeletionResult({
    required this.updated,
    required this.filesDeleted,
    required this.freedBytes,
  });
}

/// Persists, encrypts, decrypts and securely deletes history audio files
/// across Android, Linux, Windows and macOS.
///
/// - [encrypt] true → AES-256-GCM (`VAAU1` header, `.vaenc` file) using the
///   master key in [AudioMasterKeyStore].
/// - [encrypt] false → plain `.wav` (or original extension for imported files).
/// - Legacy unencrypted files are read transparently.
class HistoryAudioStore {
  final Directory? directoryOverride;
  final Future<Directory> Function()? directoryProvider;
  final AudioMasterKeyStore? keyStoreOverride;

  HistoryAudioStore({
    this.directoryOverride,
    this.directoryProvider,
    this.keyStoreOverride,
  });

  AudioMasterKeyStore? _cachedKeys;
  AudioMasterKeyStore get _keys => _cachedKeys ??= (keyStoreOverride ?? AudioMasterKeyStore());

  static const MethodChannel _systemChannel = MethodChannel('com.parsgrand.voiceaccept/system');

  Future<Directory> _audioDir() async {
    if (directoryOverride != null) {
      final d = directoryOverride!;
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    if (directoryProvider != null) {
      final d = await directoryProvider!();
      if (!await d.exists()) await d.create(recursive: true);
      return d;
    }
    String? base;
    try {
      if (DesktopPlatformSupport.current().isDesktop) {
        base = (await AppPaths.appDataDir()).path;
      } else {
        base = await _systemChannel.invokeMethod<String>('getAppDocumentsDir');
      }
    } catch (_) {
      base = null;
    }
    base ??= Directory.systemTemp.path;
    final dir = Directory(p.join(base, 'audio'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Uint8List?> readMasterKey() => _keys.read();

  Future<Uint8List> _masterKeyForWrite() => _keys.getOrCreate();

  /// Saves raw 16 kHz mono samples as a history audio file.
  /// Returns the file path, or `null` when nothing was written.
  Future<String?> saveSamplesWav(
    Float32List samples, {
    String prefix = 'mic',
    required bool encrypt,
  }) async {
    try {
      if (samples.isEmpty) return null;
      final wav = WavCodec.encodeWav16(samples);
      final dir = await _audioDir();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      if (encrypt) {
        final key = await _masterKeyForWrite();
        final packed = await AudioFileCrypto.encrypt(wav, key);
        final file = File(p.join(dir.path, '${prefix}_$stamp.vaenc'));
        await file.writeAsBytes(packed, flush: true);
        return file.path;
      }
      final file = File(p.join(dir.path, '${prefix}_$stamp.wav'));
      await file.writeAsBytes(wav, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Copies an imported audio file (any extension) into the history audio
  /// directory, encrypting it when [encrypt] is true.
  Future<String?> saveFileCopy(
    String sourcePath, {
    String prefix = 'file',
    required bool encrypt,
    String? originalName,
  }) async {
    try {
      final src = File(sourcePath);
      if (!await src.exists()) return null;
      final bytes = await src.readAsBytes();
      final dir = await _audioDir();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      if (encrypt) {
        final key = await _masterKeyForWrite();
        final packed = await AudioFileCrypto.encrypt(bytes, key);
        final file = File(p.join(dir.path, '${prefix}_$stamp.vaenc'));
        await file.writeAsBytes(packed, flush: true);
        return file.path;
      }
      final name = originalName ?? p.basename(sourcePath);
      var ext = p.extension(name);
      if (ext.isEmpty) ext = '.wav';
      final file = File(p.join(dir.path, '${prefix}_$stamp$ext'));
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// Reads a history audio file's original bytes (decrypting `.vaenc` or
  /// returning legacy unencrypted bytes unchanged). `null` when missing.
  Future<Uint8List?> readDecryptedBytes(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (!AudioFileCrypto.isEncryptedBytes(bytes)) return bytes;
      final key = await _keys.read();
      return await AudioFileCrypto.decryptOrPassthrough(bytes, key);
    } catch (_) {
      return null;
    }
  }

  /// Returns a path that a player/decoder can read directly:
  /// legacy files are returned as-is; encrypted files are decrypted to a
  /// temporary file whose path the caller must pass to [cleanupTemp].
  Future<String?> resolveReadablePath(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      if (!await AudioFileCrypto.isEncryptedFile(path)) return path;
      final clear = await readDecryptedBytes(path);
      if (clear == null) return null;
      final tempDir = Directory(p.join(Directory.systemTemp.path, 'voiceaccept_audio_tmp'));
      if (!await tempDir.exists()) await tempDir.create(recursive: true);
      final looksWav = clear.length >= 4 &&
          clear[0] == 0x52 &&
          clear[1] == 0x49 &&
          clear[2] == 0x46 &&
          clear[3] == 0x46;
      final temp = File(p.join(
        tempDir.path,
        'dec_${DateTime.now().microsecondsSinceEpoch}_${p.basenameWithoutExtension(path)}${looksWav ? '.wav' : '.bin'}',
      ));
      await temp.writeAsBytes(clear, flush: true);
      return temp.path;
    } catch (_) {
      return null;
    }
  }

  /// Deletes a temporary decrypted file created by [resolveReadablePath]
  /// (never deletes the original history audio path).
  Future<void> cleanupTemp(String? tempPath, String originalPath) async {
    if (tempPath == null || tempPath == originalPath) return;
    try {
      final f = File(tempPath);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Overwrites the file with zero bytes and deletes it. Returns the number of
  /// bytes freed (0 when the file did not exist or could not be removed).
  Future<int> deleteAudioFileSecure(String? path) async {
    if (path == null || path.trim().isEmpty) return 0;
    try {
      final f = File(path);
      if (!await f.exists()) return 0;
      final length = await f.length();
      try {
        final raf = await f.open(mode: FileMode.write);
        try {
          const chunk = 64 * 1024;
          final zeros = Uint8List(chunk);
          var remaining = length;
          while (remaining > 0) {
            final n = remaining < chunk ? remaining : chunk;
            await raf.writeFrom(zeros, 0, n);
            remaining -= n;
          }
          await raf.flush();
        } finally {
          await raf.close();
        }
      } catch (_) {
        // Best effort zero-fill; still delete below.
      }
      await f.delete();
      return length;
    } catch (_) {
      return 0;
    }
  }

  /// Removes the main audio file and every appended-segment audio file of
  /// [record], clears `audio_path` (and segment audio paths) in SQLite, and
  /// returns the updated record. Text, title, summary, folder, bookmarks and
  /// rich content stay intact.
  Future<AudioDeletionResult> deleteAudioForRecord(
    TranscriptionRepository repo,
    TranscriptionRecord record,
  ) async {
    final paths = <String>[];
    if (record.audioPath != null && record.audioPath!.trim().isNotEmpty) {
      paths.add(record.audioPath!);
    }
    final nextSegments = <StoredTranscriptSegment>[];
    for (final seg in record.segments) {
      if (seg.audioPath != null && seg.audioPath!.trim().isNotEmpty) {
        paths.add(seg.audioPath!);
      }
      nextSegments.add(StoredTranscriptSegment(
        createdAtMs: seg.createdAtMs,
        text: seg.text,
        audioPath: null,
        durationMs: seg.durationMs,
      ));
    }
    var files = 0;
    var freed = 0;
    for (final path in paths) {
      final size = await deleteAudioFileSecure(path);
      if (size > 0) {
        files++;
        freed += size;
      } else {
        // File might already be missing; still count removal if it was listed.
        try {
          if (!await File(path).exists()) files++;
        } catch (_) {}
      }
    }
    final updated = record.copyWith(
      clearAudio: true,
      segments: record.segments.isEmpty ? record.segments : nextSegments,
    );
    if (record.id != null) {
      await repo.update(updated);
    }
    return AudioDeletionResult(updated: updated, filesDeleted: files, freedBytes: freed);
  }

  /// Size of one audio file in bytes (0 when missing).
  Future<int> fileSize(String? path) async {
    if (path == null || path.trim().isEmpty) return 0;
    try {
      final f = File(path);
      if (await f.exists()) return await f.length();
    } catch (_) {}
    return 0;
  }

  /// Total bytes of the audio files attached to [record] (0 when missing).
  Future<int> audioBytesFor(TranscriptionRecord record) async {
    var total = 0;
    final paths = <String>[
      if (record.audioPath != null && record.audioPath!.trim().isNotEmpty) record.audioPath!,
      for (final s in record.segments)
        if (s.audioPath != null && s.audioPath!.trim().isNotEmpty) s.audioPath!,
    ];
    for (final path in paths) {
      try {
        final f = File(path);
        if (await f.exists()) total += await f.length();
      } catch (_) {}
    }
    return total;
  }
}
