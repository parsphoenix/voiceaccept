import 'package:flutter_test/flutter_test.dart';
import 'package:voiceaccept/hf_hub/download_manager.dart';
import 'package:voiceaccept/hf_hub/download_queue.dart';
import 'package:voiceaccept/hf_hub/model_grouping.dart';
import 'package:voiceaccept/inference/model_format_router.dart';

ModelBundle _bundle({int files = 1}) {
  final entries = [
    for (var i = 0; i < files; i++)
      HfFileEntry(path: 'file$i.bin', size: 1000, sha256: 'ab$i'),
  ];
  return ModelBundle(
    id: 'bundle-1',
    title: 'bundle-1',
    formatInfo: ModelFormatRouter.detectFileName('file0.bin'),
    files: entries,
    totalSizeBytes: 1000 * files,
    primaryFile: 'file0.bin',
  );
}

DownloadTask _task({
  String id = 'owner_repo::bundle-1',
  DownloadState state = DownloadState.downloading,
  int received = 0,
}) {
  return DownloadTask(
    id: id,
    repoId: 'owner/repo',
    bundle: _bundle(),
    revision: 'main',
    targetDir: '/tmp/x',
    createdAt: DateTime(2026),
    state: state,
    receivedBytes: received,
    totalBytes: 1000,
  );
}

void main() {
  group('upsertDownloadTask (A5 download queue dedupe)', () {
    test('many progress events for one id produce exactly ONE entry, updated in place', () {
      var state = <DownloadTask>[];
      for (var i = 1; i <= 2000; i++) {
        state = upsertDownloadTask(state, _task(received: i % 1000));
      }
      expect(state.length, 1);
      expect(state.single.id, 'owner_repo::bundle-1');
      expect(state.single.receivedBytes, 2000 % 1000);
    });

    test('two different downloads keep their own single cards and stable order', () {
      var state = <DownloadTask>[];
      state = upsertDownloadTask(state, _task(id: 'a'));
      state = upsertDownloadTask(state, _task(id: 'b'));
      state = upsertDownloadTask(state, _task(id: 'a', received: 500));
      state = upsertDownloadTask(state, _task(id: 'b', received: 200));
      state = upsertDownloadTask(state, _task(id: 'a', received: 600));
      expect(state.length, 2);
      expect(state.map((t) => t.id).toList(), ['a', 'b']);
      expect(state.first.receivedBytes, 600);
      expect(state.last.receivedBytes, 200);
    });

    test('pre-existing duplicates are collapsed when the same id updates again', () {
      final dup = [_task(id: 'a'), _task(id: 'a', received: 10), _task(id: 'b')];
      final next = upsertDownloadTask(dup, _task(id: 'a', received: 20));
      expect(next.where((t) => t.id == 'a').length, 1);
      expect(next.length, 2);
    });
  });

  group('DownloadTask snapshot & per-file progress', () {
    test('snapshot is immutable copy with file progress rows for multi-file bundles', () {
      final bundle = _bundle(files: 3);
      final task = DownloadTask(
        id: 'x',
        repoId: 'owner/repo',
        bundle: bundle,
        revision: 'main',
        targetDir: '/tmp/x',
        createdAt: DateTime(2026),
        totalBytes: bundle.totalSizeBytes,
      );
      expect(task.filesProgress.length, 3);
      task.state = DownloadState.completed;
      task.receivedBytes = 3000;
      task.filesProgress[0] = const DownloadFileProgress(path: 'file0.bin', receivedBytes: 1000, totalBytes: 1000, done: true);
      final snap = task.snapshot();
      expect(snap.state, DownloadState.completed);
      expect(snap.receivedBytes, 3000);
      expect(snap.filesProgress.first.done, isTrue);
      // Mutating the live task after snapshotting must not change the snapshot.
      task.receivedBytes = 0;
      expect(snap.receivedBytes, 3000);
      expect(snap.progress, 1.0);
    });
  });
}
