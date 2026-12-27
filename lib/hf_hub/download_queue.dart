import 'download_manager.dart';

/// Immutable update helper for the download queue.
///
/// A download task is keyed by its [DownloadTask.id]; every progress event
/// replaces the existing entry **in place** so the UI shows exactly ONE card
/// per download — never a growing list of duplicate cards.
List<DownloadTask> upsertDownloadTask(List<DownloadTask> current, DownloadTask update) {
  final index = current.indexWhere((t) => t.id == update.id);
  final next = current.where((t) => t.id != update.id).toList();
  if (index < 0) {
    next.add(update);
  } else {
    final insertAt = index > next.length ? next.length : index;
    next.insert(insertAt, update);
  }
  return next;
}
