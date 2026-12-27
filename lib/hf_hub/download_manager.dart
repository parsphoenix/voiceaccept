import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import 'hf_api.dart';
import 'model_grouping.dart';
import 'proxy_support.dart';

enum DownloadState { queued, downloading, paused, verifying, completed, failed, canceled }

/// Per-file progress inside a (possibly multi-file) download task.
class DownloadFileProgress {
  final String path;
  final int receivedBytes;
  final int totalBytes;
  final bool done;

  const DownloadFileProgress({
    required this.path,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.done = false,
  });

  DownloadFileProgress copyWith({int? receivedBytes, bool? done}) => DownloadFileProgress(
        path: path,
        receivedBytes: receivedBytes ?? this.receivedBytes,
        totalBytes: totalBytes,
        done: done ?? this.done,
      );
}

class DownloadTask {
  final String id;
  final String repoId;
  final ModelBundle bundle;
  final String revision;
  final String targetDir;
  final DateTime createdAt;

  DownloadState state;
  int receivedBytes;
  int totalBytes;
  double speedBps;
  int? etaSeconds;
  String? error;
  String? currentFile;
  int filesDone;
  int attempt;
  int completedBytes; // bytes of fully finished files
  List<DownloadFileProgress> filesProgress;

  DownloadTask({
    required this.id,
    required this.repoId,
    required this.bundle,
    required this.revision,
    required this.targetDir,
    required this.createdAt,
    this.state = DownloadState.queued,
    this.receivedBytes = 0,
    required this.totalBytes,
    this.speedBps = 0,
    this.etaSeconds,
    this.error,
    this.currentFile,
    this.filesDone = 0,
    this.attempt = 0,
    this.completedBytes = 0,
    List<DownloadFileProgress>? filesProgress,
  }) : filesProgress = filesProgress ??
            [
              for (final f in bundle.files)
                DownloadFileProgress(path: f.path, totalBytes: f.size),
            ];

  double get progress => totalBytes <= 0 ? 0 : (receivedBytes / totalBytes).clamp(0.0, 1.0);

  bool get isTerminal =>
      state == DownloadState.completed || state == DownloadState.failed || state == DownloadState.canceled;

  String get title => bundle.title;

  /// Immutable snapshot for UI state (the manager keeps mutating the live task).
  DownloadTask snapshot() => DownloadTask(
        id: id,
        repoId: repoId,
        bundle: bundle,
        revision: revision,
        targetDir: targetDir,
        createdAt: createdAt,
        state: state,
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        speedBps: speedBps,
        etaSeconds: etaSeconds,
        error: error,
        currentFile: currentFile,
        filesDone: filesDone,
        attempt: attempt,
        completedBytes: completedBytes,
        filesProgress: List<DownloadFileProgress>.unmodifiable(filesProgress),
      );
}

class _PauseSignal implements Exception {}

class _CancelSignal implements Exception {}

class _TaskHandle {
  bool paused = false;
  bool canceled = false;
  StreamSubscription<List<int>>? subscription;
  IOSink? sink;
}

/// Resumable HTTP `Range` download manager for model bundles.
class DownloadManager {
  final HfClient client;
  final Directory modelsRoot;
  final StreamController<DownloadTask> _updates = StreamController<DownloadTask>.broadcast();
  final Map<String, DownloadTask> _tasks = {};
  final Map<String, _TaskHandle> _handles = {};
  final Map<String, Completer<DownloadTask>> _waiters = {};

  DownloadManager({required this.client, required this.modelsRoot});

  Stream<DownloadTask> get updates => _updates.stream;

  List<DownloadTask> get tasks => _tasks.values.toList(growable: false);

  DownloadTask? taskFor(String repoId, String bundleId) => _tasks[taskIdFor(repoId, bundleId)];

  static String taskIdFor(String repoId, String bundleId) =>
      '${repoId.replaceAll('/', '_')}::${bundleId.replaceAll('/', '_')}';

  static String _safeDir(String input) => input
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .replaceAll(RegExp('_+'), '_');

  void _emit(DownloadTask task) {
    if (!_updates.isClosed) _updates.add(task.snapshot());
    final waiter = _waiters[task.id];
    if (task.isTerminal && waiter != null && !waiter.isCompleted) {
      // Complete on a following microtask so the final progress event is
      // delivered to `updates` listeners before `whenDone` resolves.
      scheduleMicrotask(() {
        if (!waiter.isCompleted) waiter.complete(task);
      });
    }
  }

  void _updateFileProgress(String taskId, String path, int received, {bool? done}) {
    final task = _tasks[taskId];
    if (task == null) return;
    final idx = task.filesProgress.indexWhere((f) => f.path == path);
    if (idx < 0) return;
    task.filesProgress[idx] = task.filesProgress[idx].copyWith(receivedBytes: received, done: done);
  }

  DownloadTask enqueue({
    required String repoId,
    required ModelBundle bundle,
    String? revision,
  }) {
    final id = taskIdFor(repoId, bundle.id);
    final existing = _tasks[id];
    if (existing != null && !existing.isTerminal) return existing;

    final dir = p.join(modelsRoot.path, _safeDir(repoId), _safeDir(bundle.id));
    final task = DownloadTask(
      id: id,
      repoId: repoId,
      bundle: bundle,
      revision: revision ?? 'main',
      targetDir: dir,
      createdAt: DateTime.now(),
      totalBytes: bundle.totalSizeBytes,
    );
    _tasks[id] = task;
    _waiters[id] = Completer<DownloadTask>();
    final handle = _TaskHandle();
    _handles[id] = handle;
    // Resume from existing .part files if any.
    unawaited(_run(task, handle));
    _emit(task);
    return task;
  }

  /// Completes when the task reaches a terminal state.
  Future<DownloadTask> whenDone(String taskId) {
    final task = _tasks[taskId];
    if (task != null && task.isTerminal) return Future.value(task);
    return (_waiters[taskId] ??= Completer<DownloadTask>()).future;
  }

  void pause(String taskId) {
    final task = _tasks[taskId];
    final handle = _handles[taskId];
    if (task == null || handle == null) return;
    if (task.state != DownloadState.downloading && task.state != DownloadState.verifying) return;
    handle.paused = true;
    handle.subscription?.cancel();
    handle.sink?.close();
    task.state = DownloadState.paused;
    task.speedBps = 0;
    _emit(task);
  }

  void resume(String taskId) {
    final task = _tasks[taskId];
    if (task == null || task.state != DownloadState.paused) return;
    final handle = _TaskHandle();
    _handles[taskId] = handle;
    task.error = null;
    task.state = DownloadState.queued;
    _emit(task);
    unawaited(_run(task, handle));
  }

  Future<void> cancel(String taskId) async {
    final task = _tasks[taskId];
    final handle = _handles[taskId];
    if (task == null) return;
    handle?.canceled = true;
    handle?.subscription?.cancel();
    try {
      await handle?.sink?.close();
    } catch (_) {}
    // Delete partial files and anything downloaded for this bundle.
    try {
      final dir = Directory(task.targetDir);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    task.state = DownloadState.canceled;
    task.speedBps = 0;
    task.receivedBytes = 0;
    _emit(task);
  }

  void dispose() {
    for (final h in _handles.values) {
      h.canceled = true;
      h.subscription?.cancel();
    }
    _updates.close();
  }

  Future<void> _run(DownloadTask task, _TaskHandle handle) async {
    try {
      task.state = DownloadState.downloading;
      task.error = null;
      _emit(task);
      final samples = <(int, int)>[]; // (millis, receivedBytes)

      for (final file in task.bundle.files) {
        if (handle.canceled) throw _CancelSignal();
        if (handle.paused) throw _PauseSignal();
        task.currentFile = file.path;
        await _downloadFile(task, handle, file, samples);
        task.filesDone += 1;
        task.completedBytes = task.receivedBytes;
      }

      task.state = DownloadState.completed;
      task.speedBps = 0;
      task.etaSeconds = 0;
      task.currentFile = null;
      _emit(task);
    } on _PauseSignal {
      task.state = DownloadState.paused;
      task.speedBps = 0;
      _emit(task);
    } on _CancelSignal {
      task.state = DownloadState.canceled;
      _emit(task);
    } catch (e) {
      if (handle.paused) {
        task.state = DownloadState.paused;
        task.speedBps = 0;
        _emit(task);
        return;
      }
      task.state = DownloadState.failed;
      task.error = e is HfApiException ? e.toString() : 'خطا در دانلود: $e';
      task.speedBps = 0;
      _emit(task);
    }
  }

  Future<void> _downloadFile(
    DownloadTask task,
    _TaskHandle handle,
    HfFileEntry file,
    List<(int, int)> samples,
  ) async {
    final rel = task.bundle.relativePathOf(file);
    final finalPath = p.join(task.targetDir, rel);
    final finalFile = File(finalPath);
    final partFile = File('$finalPath.part');
    await finalFile.parent.create(recursive: true);

    if (await finalFile.exists() && await finalFile.length() == file.size && file.size > 0) {
      task.receivedBytes = task.completedBytes + file.size;
      _updateFileProgress(task.id, file.path, file.size, done: true);
      _emit(task);
      return;
    }
    _updateFileProgress(task.id, file.path, 0);

    const maxAttempts = 3;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      task.attempt = attempt;
      if (handle.canceled) throw _CancelSignal();
      if (handle.paused) throw _PauseSignal();

      var existing = await partFile.exists() ? await partFile.length() : 0;
      if (existing > file.size) {
        await partFile.delete();
        existing = 0;
      }

      final HttpClient http;
      try {
        http = await ProxySupport.createClient(client.proxyUrl, timeout: const Duration(seconds: 25));
      } catch (e) {
        throw HfApiException('پروکسی قابل استفاده نیست', detail: e.toString());
      }
      try {
        final url = client.resolveUrl(task.repoId, file.path, revision: task.revision);
        final req = await http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 25));
        req.headers.set(HttpHeaders.userAgentHeader, 'VoiceAccept/1.0 (Flutter; Android)');
        final token = client.token.trim();
        if (token.isNotEmpty) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (existing > 0) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
        }

        final res = await req.close().timeout(const Duration(seconds: 30));
        if (res.statusCode == HttpStatus.unauthorized || res.statusCode == HttpStatus.forbidden) {
          await res.drain<void>();
          throw HfApiException('دسترسی به فایل رد شد (توکن یا دسترسی مدل را بررسی کنید)',
              statusCode: res.statusCode);
        }
        if (res.statusCode == HttpStatus.requestedRangeNotSatisfiable && existing == file.size) {
          await res.drain<void>();
          break; // already complete
        }
        if (res.statusCode != HttpStatus.ok && res.statusCode != HttpStatus.partialContent) {
          await res.drain<void>();
          throw HfApiException('دانلود ناموفق بود (HTTP ${res.statusCode})', statusCode: res.statusCode);
        }
        if (res.statusCode == HttpStatus.ok && existing > 0) {
          existing = 0; // server ignored Range; restart from zero
        }

        task.receivedBytes = task.completedBytes + existing;
        final baseReceived = task.completedBytes;
        _updateFileProgress(task.id, file.path, existing);
        final sink = partFile.openWrite(
            mode: existing > 0 ? FileMode.append : FileMode.write);
        handle.sink = sink;
        _emit(task);

        final completer = Completer<void>();
        var lastEmit = 0;
        final sub = res.listen(
          (chunk) {
            if (handle.paused || handle.canceled) return;
            sink.add(chunk);
            task.receivedBytes += chunk.length;
            _updateFileProgress(task.id, file.path, task.receivedBytes - baseReceived);
            final now = DateTime.now().millisecondsSinceEpoch;
            samples.add((now, task.receivedBytes));
            while (samples.length > 2 && now - samples.first.$1 > 3000) {
              samples.removeAt(0);
            }
            if (samples.length >= 2) {
              final dtMs = samples.last.$1 - samples.first.$1;
              if (dtMs > 0) {
                task.speedBps = (samples.last.$2 - samples.first.$2) * 1000 / dtMs;
                final remaining = task.totalBytes - task.receivedBytes;
                task.etaSeconds =
                    task.speedBps > 1 ? (remaining / task.speedBps).ceil().clamp(0, 86400) : null;
              }
            }
            if (now - lastEmit > 150) {
              lastEmit = now;
              _emit(task);
            }
          },
          onDone: () {
            if (!completer.isCompleted) completer.complete();
          },
          onError: (Object e) {
            if (!completer.isCompleted) completer.completeError(e);
          },
          cancelOnError: true,
        );
        handle.subscription = sub;

        await completer.future;
        await sink.flush();
        await sink.close();
        handle.sink = null;
        handle.subscription = null;

        if (handle.paused) throw _PauseSignal();
        if (handle.canceled) throw _CancelSignal();

        final written = await partFile.length();
        final expected = res.statusCode == HttpStatus.partialContent ? null : file.size;
        final completeSize = file.size > 0 ? file.size : written;
        if (file.size > 0 && written < completeSize) {
          // Connection dropped early → retry with Range from current size.
          if (attempt < maxAttempts) {
            await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
            continue;
          }
          throw HfApiException('دانلود ناقص ماند ($written از $completeSize بایت)');
        }
        if (expected != null && file.size > 0 && written != file.size) {
          // size mismatch but no error → retry
          if (attempt < maxAttempts) continue;
        }

        // Integrity check.
        final sha = file.sha256;
        if (sha != null && sha.isNotEmpty) {
          task.state = DownloadState.verifying;
          _emit(task);
          final digest = await _sha256OfFile(partFile);
          if (digest.toLowerCase() != sha.toLowerCase()) {
            await partFile.delete();
            task.receivedBytes = task.completedBytes;
            if (attempt < maxAttempts) {
              task.state = DownloadState.downloading;
              _emit(task);
              continue;
            }
            throw HfApiException('بررسی یکپارچگی SHA-256 ناموفق بود');
          }
          task.state = DownloadState.downloading;
        }

        if (await finalFile.exists()) await finalFile.delete();
        await partFile.rename(finalPath);
        task.receivedBytes = task.completedBytes + (file.size > 0 ? file.size : written);
        _updateFileProgress(task.id, file.path, file.size > 0 ? file.size : written, done: true);
        _emit(task);
        return;
      } on HfApiException {
        rethrow;
      } catch (e) {
        if (handle.paused) throw _PauseSignal();
        if (handle.canceled) throw _CancelSignal();
        if (attempt >= maxAttempts) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * attempt));
      } finally {
        http.close(force: true);
      }
    }
  }

  static Future<String> _sha256OfFile(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
