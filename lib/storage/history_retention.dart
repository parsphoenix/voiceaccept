import 'history_audio_store.dart';
import 'models.dart';
import 'repositories.dart';

/// Result of one retention cleanup run (or preview).
class RetentionRunResult {
  final bool enabled;
  final bool dryRun;

  /// Number of history notes whose audio was removed (audio-only mode) or
  /// that were deleted completely (all mode).
  final int itemsAffected;

  /// Number of history notes deleted entirely (`all` mode only).
  final int recordsDeleted;

  /// Number of audio files physically deleted.
  final int audioFilesDeleted;

  /// Bytes freed from audio files.
  final int freedBytes;

  /// Notes skipped because they are pinned.
  final int pinnedSkipped;

  const RetentionRunResult({
    required this.enabled,
    required this.dryRun,
    required this.itemsAffected,
    required this.recordsDeleted,
    required this.audioFilesDeleted,
    required this.freedBytes,
    required this.pinnedSkipped,
  });

  static const RetentionRunResult nothing = RetentionRunResult(
    enabled: true,
    dryRun: false,
    itemsAffected: 0,
    recordsDeleted: 0,
    audioFilesDeleted: 0,
    freedBytes: 0,
    pinnedSkipped: 0,
  );

  bool get isEmpty => itemsAffected == 0 && audioFilesDeleted == 0 && freedBytes == 0;

  String get summaryFa {
    if (isEmpty) {
      return dryRun ? 'موردی برای پاک‌سازی پیدا نشد.' : 'چیزی برای پاک‌سازی نبود.';
    }
    final items = _fa(itemsAffected);
    final files = _fa(audioFilesDeleted);
    final size = formatBytesFa(freedBytes);
    final pinned = pinnedSkipped > 0 ? ' · ${_fa(pinnedSkipped)} سنجاق‌شده رد شد' : '';
    if (recordsDeleted > 0) {
      return '${dryRun ? 'پیش‌نمایش' : 'پاک‌سازی انجام شد'}: $items یادداشت (متن و صدا) حذف می‌شود · $files فایل صوتی · $size آزاد می‌شود$pinned';
    }
    return '${dryRun ? 'پیش‌نمایش' : 'پاک‌سازی انجام شد'}: فایل صوتی $items یادداشت حذف شد (متن‌ها ماندند) · $files فایل · $size آزاد شد$pinned';
  }

  static String _fa(int n) {
    const digits = ['۰', '۱', '۲', '۳', '۴', '۵', '۶', '۷', '۸', '۹'];
    return n.toString().split('').map((c) {
      final d = int.tryParse(c);
      return d == null ? c : digits[d];
    }).join();
  }

  static String formatBytesFa(int bytes) {
    if (bytes < 1024) return '${_fa(bytes)} بایت';
    if (bytes < 1024 * 1024) return '${_fa((bytes / 1024).round())} کیلوبایت';
    final mb = (bytes / (1024 * 1024));
    final text = mb >= 10 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1);
    final fa = text.replaceAll('.', '٫').split('').map((c) {
      final d = int.tryParse(c);
      return d == null ? c : _fa(d);
    }).join();
    return '$fa مگابایت';
  }
}

/// Time-based history retention cleanup (v2.0.0).
///
/// - `retentionTarget = 'audio'` (safe default): removes only the audio files
///   of notes older than [retentionDays]; transcript text, title, summary,
///   folder, bookmarks and rich content stay.
/// - `retentionTarget = 'all'`: deletes old notes completely (audio + text).
/// - Pinned notes (`pinned = 1`) are skipped when [retentionSkipPinned] is true.
class HistoryRetentionService {
  final TranscriptionRepository repo;
  final HistoryAudioStore audioStore;

  HistoryRetentionService({required this.repo, required this.audioStore});

  Future<RetentionRunResult> run({
    required bool enabled,
    required int retentionDays,
    required String retentionTarget,
    required bool retentionSkipPinned,
    DateTime? now,
    bool dryRun = false,
  }) async {
    if (!enabled) {
      return RetentionRunResult(
        enabled: false,
        dryRun: dryRun,
        itemsAffected: 0,
        recordsDeleted: 0,
        audioFilesDeleted: 0,
        freedBytes: 0,
        pinnedSkipped: 0,
      );
    }
    final days = retentionDays < 1 ? 1 : retentionDays;
    final ref = now ?? DateTime.now();
    final cutoffMs = ref.subtract(Duration(days: days)).millisecondsSinceEpoch;
    final target = retentionTarget == 'all' ? 'all' : 'audio';
    final all = await repo.olderThan(cutoffMs, skipPinned: false);
    var pinnedSkipped = 0;
    final candidates = <TranscriptionRecord>[];
    for (final r in all) {
      if (retentionSkipPinned && r.pinned) {
        pinnedSkipped++;
        continue;
      }
      candidates.add(r);
    }

    var itemsAffected = 0;
    var recordsDeleted = 0;
    var audioFilesDeleted = 0;
    var freedBytes = 0;
    final deleteIds = <int>[];

    for (final record in candidates) {
      if (target == 'all') {
        final paths = <String>[
          if (record.audioPath != null && record.audioPath!.trim().isNotEmpty) record.audioPath!,
          for (final s in record.segments)
            if (s.audioPath != null && s.audioPath!.trim().isNotEmpty) s.audioPath!,
        ];
        for (final path in paths) {
          if (dryRun) {
            final size = await audioStore.fileSize(path);
            if (size > 0) {
              audioFilesDeleted++;
              freedBytes += size;
            }
          } else {
            final size = await audioStore.deleteAudioFileSecure(path);
            if (size > 0) {
              audioFilesDeleted++;
              freedBytes += size;
            }
          }
        }
        itemsAffected++;
        recordsDeleted++;
        if (record.id != null) deleteIds.add(record.id!);
      } else {
        // Audio-only: only notes that actually have an audio file.
        final paths = <String>[
          if (record.audioPath != null && record.audioPath!.trim().isNotEmpty) record.audioPath!,
          for (final s in record.segments)
            if (s.audioPath != null && s.audioPath!.trim().isNotEmpty) s.audioPath!,
        ];
        if (paths.isEmpty) continue;
        var removedAny = false;
        for (final path in paths) {
          if (dryRun) {
            final size = await audioStore.fileSize(path);
            if (size > 0) {
              audioFilesDeleted++;
              freedBytes += size;
              removedAny = true;
            }
          } else {
            final size = await audioStore.deleteAudioFileSecure(path);
            if (size > 0) {
              audioFilesDeleted++;
              freedBytes += size;
            }
            removedAny = true;
          }
        }
        if (!removedAny) continue;
        itemsAffected++;
        if (!dryRun && record.id != null) {
          final strippedSegments = [
            for (final s in record.segments)
              StoredTranscriptSegment(
                createdAtMs: s.createdAtMs,
                text: s.text,
                audioPath: null,
                durationMs: s.durationMs,
              ),
          ];
          await repo.clearAudioPath(record.id!, segments: strippedSegments);
        }
      }
    }

    if (!dryRun && deleteIds.isNotEmpty) {
      await repo.deleteMany(deleteIds);
    }

    return RetentionRunResult(
      enabled: true,
      dryRun: dryRun,
      itemsAffected: itemsAffected,
      recordsDeleted: recordsDeleted,
      audioFilesDeleted: audioFilesDeleted,
      freedBytes: freedBytes,
      pinnedSkipped: pinnedSkipped,
    );
  }

  Future<RetentionRunResult> preview({
    required bool enabled,
    required int retentionDays,
    required String retentionTarget,
    required bool retentionSkipPinned,
    DateTime? now,
  }) =>
      run(
        enabled: enabled,
        retentionDays: retentionDays,
        retentionTarget: retentionTarget,
        retentionSkipPinned: retentionSkipPinned,
        now: now,
        dryRun: true,
      );
}
