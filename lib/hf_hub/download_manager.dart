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

class _PauseSignal implements Exception {
  const _PauseSignal();
}

class _CancelSignal implements Exception {
  const _CancelSignal();
}

/// Raised when an attempt finished but the `.part` file is still shorter than
/// the expected size (dropped connection). Retried with HTTP Range.
class _IncompleteDownload implements Exception {
  final int written;
  final int expected;
  const _IncompleteDownload(this.written, this.expected);
  @override
  String toString() => '$written/$expected';
}

class _TaskHandle {
  bool paused = false;
  bool canceled = false;
  void Function()? abort;
  StreamSubscription<List<int>>? subscription;
  Completer<void> done = Completer<void>();
}

/// Resumable HTTP `Range` download manager for model bundles.
///
/// v2.1.1 robustness:
///  * follows HuggingFace 302/307 CDN redirects (up to 8 hops);
///  * connection, response-header and idle-read timeouts (a stalled transfer
///    is aborted and retried instead of hanging forever);
///  * automatic retry with short backoff for transient network errors, HTTP
///    5xx/408/429, early disconnects and checksum-induced restarts;
///  * HTTP Range resume from `.part`; if the server ignores Range (HTTP 200)
///    the `.part` file is deleted and the download restarts from zero;
///  * closes the `IOSink` completely before rename and deletes an existing
///    destination first (Windows `rename` fails over an existing file);
///  * pause/resume/cancel abort an in-flight attempt through one signal and
///    never race with a newer run (resume waits for the old run to unwind).
class DownloadManager {
  final HfClient client;
  final Directory modelsRoot;

  /// Timeout for establishing the TCP connection / sending the request.
  final Duration connectTimeout;

  /// Timeout for receiving the response headers.
  final Duration responseTimeout;

  /// Maximum silence between two body chunks before the attempt is aborted
  /// and retried from the current `.part` offset.
  final Duration idleTimeout;

  /// Total attempts per file (first try + retries).
  final int maxAttempts;

  /// Backoff between attempts (the last entry is reused for later attempts).
  final List<Duration> retryBackoff;

  final StreamController<DownloadTask> _updates = StreamController<DownloadTask>.broadcast();
  final Map<String, DownloadTask> _tasks = {};
  final Map<String, _TaskHandle> _handles = {};
  final Map<String, Completer<DownloadTask>> _waiters = {};

  DownloadManager({
    required this.client,
    required this.modelsRoot,
    this.connectTimeout = const Duration(seconds: 25),
    this.responseTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 30),
    this.maxAttempts = 3,
    this.retryBackoff = const [Duration(milliseconds: 500), Duration(milliseconds: 1200)],
  });

  Stream<DownloadTask> get updates => _updates.stream;

  List<DownloadTask> get tasks => _tasks.values.toList(growable: false);

  DownloadTask? taskFor(String repoId, String bundleId) => _tasks[taskIdFor(repoId, bundleId)];

  static String taskIdFor(String repoId, String bundleId) =>
      '${repoId.replaceAll('/', '_')}::${bundleId.replaceAll('/', '_')}';

  static String _safeDir(String input) => input
      .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
      .replaceAll(RegExp('_+'), '_');

  Duration _backoffFor(int attempt) {
    if (retryBackoff.isEmpty) return const Duration(milliseconds: 300);
    final idx = (attempt - 1).clamp(0, retryBackoff.length - 1);
    return retryBackoff[idx];
  }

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
    if (existing != null) {
      // A finished (completed/failed/canceled) task is replaced; complete the
      // old waiter defensively if it was never resolved.
      final oldWaiter = _waiters[id];
      if (oldWaiter != null && !oldWaiter.isCompleted) oldWaiter.complete(existing);
    }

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
    handle.abort?.call();
    if (identical(_handles[taskId], handle)) {
      task.state = DownloadState.paused;
      task.speedBps = 0;
      _emit(task);
    }
  }

  void resume(String taskId) {
    final task = _tasks[taskId];
    if (task == null || task.state != DownloadState.paused) return;
    final previous = _handles[taskId];
    final handle = _TaskHandle();
    _handles[taskId] = handle;
    task.error = null;
    task.state = DownloadState.queued;
    _emit(task);
    unawaited(() async {
      // Wait until the aborted attempt from the pause has fully closed its
      // sink / connection, so the new Range offset is measured on a quiet file.
      if (previous != null && !previous.done.isCompleted) {
        try {
          await previous.done.future.timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
      if (handle.canceled || !identical(_handles[taskId], handle)) return;
      await _run(task, handle);
    }());
  }

  Future<void> cancel(String taskId) async {
    final task = _tasks[taskId];
    if (task == null) return;
    final handle = _handles.remove(taskId);
    if (handle != null) {
      handle.canceled = true;
      handle.abort?.call();
      if (!handle.done.isCompleted) {
        try {
          await handle.done.future.timeout(const Duration(seconds: 5));
        } catch (_) {}
      }
    }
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
      h.abort?.call();
    }
    _handles.clear();
    _updates.close();
  }

  Future<void> _run(DownloadTask task, _TaskHandle handle) async {
    try {
      if (handle.canceled) throw const _CancelSignal();
      if (handle.paused) throw const _PauseSignal();
      task.state = DownloadState.downloading;
      task.error = null;
      _emit(task);
      final samples = <(int, int)>[]; // (millis, receivedBytes)

      for (final file in task.bundle.files) {
        if (handle.canceled) throw const _CancelSignal();
        if (handle.paused) throw const _PauseSignal();
        task.currentFile = file.path;
        await _downloadFile(task, handle, file, samples);
        task.filesDone += 1;
        task.completedBytes = task.receivedBytes;
      }

      if (!identical(_handles[task.id], handle)) return;
      task.state = DownloadState.completed;
      task.speedBps = 0;
      task.etaSeconds = 0;
      task.currentFile = null;
      _emit(task);
    } on _PauseSignal {
      if (identical(_handles[task.id], handle) && task.state != DownloadState.paused) {
        task.state = DownloadState.paused;
        task.speedBps = 0;
        _emit(task);
      }
    } on _CancelSignal {
      if (identical(_handles[task.id], handle)) {
        task.state = DownloadState.canceled;
        task.speedBps = 0;
        _emit(task);
      }
    } catch (e) {
      if (!identical(_handles[task.id], handle)) return;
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
    } finally {
      if (!handle.done.isCompleted) handle.done.complete();
    }
  }

  bool _isTransientHttp(int code) =>
      code == HttpStatus.requestTimeout ||
      code == HttpStatus.tooManyRequests ||
      (code >= 500 && code < 600);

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

    if (file.size > 0 && await finalFile.exists() && await finalFile.length() == file.size) {
      task.receivedBytes = task.completedBytes + file.size;
      _updateFileProgress(task.id, file.path, file.size, done: true);
      _emit(task);
      return;
    }
    _updateFileProgress(task.id, file.path, 0);

    final attempts = maxAttempts < 1 ? 1 : maxAttempts;
    Object? lastError;

    for (var attempt = 1; attempt <= attempts; attempt++) {
      task.attempt = attempt;
      if (handle.canceled) throw const _CancelSignal();
      if (handle.paused) throw const _PauseSignal();

      var existing = await partFile.exists() ? await partFile.length() : 0;
      if (file.size > 0 && existing > file.size) {
        await _deleteQuiet(partFile);
        existing = 0;
      }

      final HttpClient http;
      try {
        http = await ProxySupport.createClient(client.proxyUrl, timeout: connectTimeout);
      } catch (e) {
        throw HfApiException('پروکسی قابل استفاده نیست', detail: e.toString());
      }
      http.autoUncompress = false;
      IOSink? sink;
      StreamSubscription<List<int>>? subscription;
      Timer? idleTimer;
      var abortInstalled = false;
      try {
        final url = client.resolveUrl(task.repoId, file.path, revision: task.revision);
        final req = await http.getUrl(Uri.parse(url)).timeout(connectTimeout);
        req.followRedirects = true;
        req.maxRedirects = 8;
        req.headers.set(HttpHeaders.userAgentHeader, 'VoiceAccept/1.0 (Flutter; Android)');
        final token = client.token.trim();
        if (token.isNotEmpty) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        if (existing > 0) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
        }

        final res = await req.close().timeout(responseTimeout);
        final status = res.statusCode;

        if (status == HttpStatus.unauthorized || status == HttpStatus.forbidden) {
          await res.drain<void>();
          throw HfApiException('دسترسی به فایل رد شد (توکن یا دسترسی مدل را بررسی کنید)',
              statusCode: status);
        }
        if (status == HttpStatus.requestedRangeNotSatisfiable) {
          await res.drain<void>();
          if (file.size > 0 && existing >= file.size) {
            break; // already complete — verify/hash/rename below
          }
          // Stale/corrupt .part length: restart from zero.
          await _deleteQuiet(partFile);
          existing = 0;
          throw _IncompleteDownload(0, file.size > 0 ? file.size : -1);
        }
        if (status == HttpStatus.ok && existing > 0) {
          // Server ignored/does not support Range: delete `.part` and restart
          // from zero instead of appending a full body onto a partial file.
          await _deleteQuiet(partFile);
          existing = 0;
        } else if (status == HttpStatus.partialContent && existing > 0) {
          final range = res.headers.value(HttpHeaders.contentRangeHeader);
          final start = _parseContentRangeStart(range);
          if (start != null && start != existing) {
            await res.drain<void>();
            await _deleteQuiet(partFile);
            existing = 0;
            throw _IncompleteDownload(0, file.size > 0 ? file.size : -1);
          }
        } else if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
          String body = '';
          try {
            body = await res.transform(const SystemEncoding().decoder).join().timeout(const Duration(seconds: 3));
          } catch (_) {}
          final detail = body.length > 160 ? '${body.substring(0, 160)}…' : body.trim();
          if (_isTransientHttp(status)) {
            throw HfApiException('خطای موقت سرور در دانلود (HTTP $status)',
                statusCode: status, detail: detail.isEmpty ? null : detail, retryable: true);
          }
          throw HfApiException('دانلود ناموفق بود (HTTP $status)',
              statusCode: status, detail: detail.isEmpty ? null : detail);
        }

        task.receivedBytes = task.completedBytes + existing;
        final baseReceived = task.completedBytes;
        _updateFileProgress(task.id, file.path, existing);

        sink = partFile.openWrite(mode: existing > 0 ? FileMode.append : FileMode.write);
        _emit(task);

        final completer = Completer<void>();
        final currentSink = sink;
        void failRead(Object error) {
          if (!completer.isCompleted) completer.completeError(error);
        }

        void resetIdle() {
          idleTimer?.cancel();
          idleTimer = Timer(idleTimeout, () {
            failRead(TimeoutException('idle timeout: no data for ${idleTimeout.inSeconds}s'));
          });
        }

        var lastEmit = 0;
        resetIdle();
        final sub = res.listen(
          (chunk) {
            if (handle.paused || handle.canceled) return;
            try {
              currentSink.add(chunk);
            } catch (e) {
              failRead(e);
              return;
            }
            resetIdle();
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
            failRead(e);
          },
          cancelOnError: true,
        );
        subscription = sub;
        abortInstalled = true;
        handle.subscription = sub;
        handle.abort = () {
          try {
            sub.cancel();
          } catch (_) {}
          idleTimer?.cancel();
          if (!completer.isCompleted) {
            completer.completeError(handle.canceled ? const _CancelSignal() : const _PauseSignal());
          }
        };

        try {
          await completer.future;
        } finally {
          idleTimer?.cancel();
          handle.abort = null;
          try {
            await sub.cancel();
          } catch (_) {}
          handle.subscription = null;
          await _closeSink(currentSink);
          if (identical(sink, currentSink)) sink = null;
        }

        if (handle.paused) throw const _PauseSignal();
        if (handle.canceled) throw const _CancelSignal();

        final written = await partFile.length();
        if (file.size > 0 && written > file.size) {
          // Server sent more bytes than expected — the partial file is corrupt.
          await _deleteQuiet(partFile);
          task.receivedBytes = task.completedBytes;
          throw _IncompleteDownload(0, file.size);
        }
        if (file.size > 0 && written < file.size) {
          // Connection dropped early → retry with Range from the current size.
          throw _IncompleteDownload(written, file.size);
        }

        // Integrity check.
        final sha = file.sha256;
        if (sha != null && sha.isNotEmpty) {
          task.state = DownloadState.verifying;
          _emit(task);
          final digest = await _sha256OfFile(partFile);
          if (digest.toLowerCase() != sha.toLowerCase()) {
            await _deleteQuiet(partFile);
            task.receivedBytes = task.completedBytes;
            task.state = DownloadState.downloading;
            _emit(task);
            if (attempt < attempts) {
              lastError = HfApiException('بررسی یکپارچگی SHA-256 ناموفق بود');
              await Future<void>.delayed(_backoffFor(attempt));
              continue;
            }
            throw HfApiException('بررسی یکپارچگی SHA-256 ناموفق بود (فایل چند بار خراب دانلود شد)');
          }
          task.state = DownloadState.downloading;
        }

        // Windows: rename over an existing file fails — delete the destination
        // first. The IOSink is already flushed and closed above.
        await _deleteQuiet(finalFile);
        await _renameWithRetry(partFile, finalPath);
        task.receivedBytes = task.completedBytes + (file.size > 0 ? file.size : written);
        _updateFileProgress(task.id, file.path, file.size > 0 ? file.size : written, done: true);
        _emit(task);
        return;
      } on _PauseSignal {
        rethrow;
      } on _CancelSignal {
        rethrow;
      } on HfApiException catch (e) {
        if (!e.retryable || attempt >= attempts) rethrow;
        lastError = e;
      } catch (e) {
        if (handle.paused) throw const _PauseSignal();
        if (handle.canceled) throw const _CancelSignal();
        lastError = e;
        if (attempt >= attempts) {
          throw HfApiException(_describeNetworkError(e), detail: e is _IncompleteDownload ? e.toString() : null);
        }
      } finally {
        if (abortInstalled) handle.abort = null;
        idleTimer?.cancel();
        try {
          await subscription?.cancel();
        } catch (_) {}
        await _closeSink(sink);
        http.close(force: true);
      }

      if (attempt < attempts) {
        await Future<void>.delayed(_backoffFor(attempt));
      }
    }

    // Only reached when a 416 confirmed the `.part` file already had the full
    // expected size: verify hash + move it into place.
    final sha = file.sha256;
    if (sha != null && sha.isNotEmpty && await partFile.exists()) {
      final digest = await _sha256OfFile(partFile);
      if (digest.toLowerCase() != sha.toLowerCase()) {
        await _deleteQuiet(partFile);
        throw HfApiException('بررسی یکپارچگی SHA-256 ناموفق بود');
      }
    }
    if (await partFile.exists()) {
      await _deleteQuiet(finalFile);
      await _renameWithRetry(partFile, finalPath);
    }
    final written = await finalFile.exists() ? await finalFile.length() : 0;
    task.receivedBytes = task.completedBytes + (file.size > 0 ? file.size : written);
    _updateFileProgress(task.id, file.path, file.size > 0 ? file.size : written, done: true);
    _emit(task);
    if (lastError != null && written <= 0) {
      throw lastError;
    }
  }

  static int? _parseContentRangeStart(String? header) {
    if (header == null) return null;
    // e.g. "bytes 123-456/789"
    final m = RegExp(r'bytes\s+(\d+)-').firstMatch(header);
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  static String _describeNetworkError(Object e) {
    if (e is _IncompleteDownload) {
      return 'دانلود ناقص ماند (${e.written} از ${e.expected} بایت)';
    }
    if (e is TimeoutException) return 'زمان اتصال دانلود تمام شد؛ دوباره تلاش کنید';
    if (e is HandshakeException) return 'خطای امنیتی TLS در اتصال دانلود';
    if (e is SocketException) return 'اتصال شبکه هنگام دانلود قطع شد';
    if (e is HttpException) return 'خطای HTTP هنگام دانلود: ${e.message}';
    return 'خطا در دانلود: $e';
  }

  static Future<void> _closeSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.flush();
    } catch (_) {}
    try {
      await sink.close();
    } catch (_) {}
  }

  static Future<void> _deleteQuiet(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<void> _renameWithRetry(File source, String destination) async {
    Object? last;
    for (var i = 0; i < 4; i++) {
      try {
        await source.rename(destination);
        return;
      } catch (e) {
        last = e;
        // Antivirus/indexers on Windows can briefly lock the file.
        await Future<void>.delayed(Duration(milliseconds: 120 * (i + 1)));
      }
    }
    throw FileSystemException('انتقال فایل نهایی ناموفق بود: $last', destination);
  }

  static Future<String> _sha256OfFile(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}
