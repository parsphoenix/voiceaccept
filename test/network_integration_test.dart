import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:voiceaccept/hf_hub/download_manager.dart';
import 'package:voiceaccept/hf_hub/hf_api.dart';
import 'package:voiceaccept/hf_hub/model_grouping.dart';
import 'package:voiceaccept/hf_hub/proxy_support.dart';
import 'package:voiceaccept/inference/model_format_router.dart';

/// Local SOCKS5 server (no-auth) for testing the bridge end-to-end.
class _TestSocks5Server {
  final ServerSocket _server;
  final List<int> _ports = [];
  int connections = 0;

  _TestSocks5Server._(this._server) {
    _server.listen(_handle);
  }

  int get port => _server.port;

  static Future<_TestSocks5Server> start() async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    return _TestSocks5Server._(server);
  }

  Future<void> _handle(Socket client) async {
    connections++;
    final reader = _TestSocketReader(client);
    try {
      final greeting = await reader.readExactly(2);
      await reader.readExactly(greeting[1]);
      client.add([5, 0]);
      final hdr = await reader.readExactly(4);
      String host = '127.0.0.1';
      if (hdr[3] == 3) {
        final l = (await reader.readExactly(1))[0];
        host = utf8.decode(await reader.readExactly(l));
      } else if (hdr[3] == 1) {
        host = (await reader.readExactly(4)).join('.');
      } else if (hdr[3] == 4) {
        await reader.readExactly(16);
        host = '::1';
      }
      final pb = await reader.readExactly(2);
      final port = (pb[0] << 8) | pb[1];
      final upstream = await Socket.connect(host, port);
      _ports.add(port);
      client.add([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      final remainder = reader.detach();
      remainder.listen(upstream.add, onDone: upstream.destroy, onError: (_) => upstream.destroy());
      upstream.listen(client.add, onDone: client.destroy, onError: (_) => client.destroy());
    } catch (_) {
      client.destroy();
    }
  }

  Future<void> close() async {
    await _server.close();
    _ports.clear();
  }
}

class _TestSocketReader {
  final List<int> _buf = [];
  final StreamController<Uint8List> _out = StreamController<Uint8List>();
  Completer<void>? _waiter;
  bool _done = false;
  bool _detached = false;

  _TestSocketReader(Socket socket) {
    socket.listen((data) {
      if (_detached) {
        _out.add(data);
        return;
      }
      _buf.addAll(data);
      final w = _waiter;
      _waiter = null;
      if (w != null && !w.isCompleted) w.complete();
    }, onDone: () {
      _done = true;
      if (_detached && !_out.isClosed) _out.close();
    }, onError: (_) {
      _done = true;
      if (_detached && !_out.isClosed) _out.close();
    });
  }

  Future<Uint8List> readExactly(int n) async {
    while (_buf.length < n) {
      if (_done) throw const SocketException('closed');
      _waiter = Completer<void>();
      await _waiter!.future;
    }
    final out = Uint8List.fromList(_buf.sublist(0, n));
    _buf.removeRange(0, n);
    return out;
  }

  Stream<Uint8List> detach() {
    _detached = true;
    if (_buf.isNotEmpty) {
      _out.add(Uint8List.fromList(_buf));
      _buf.clear();
    }
    if (_done && !_out.isClosed) _out.close();
    return _out.stream;
  }
}

void main() {
  late HttpServer server;
  late Directory tempDir;
  late Uint8List payload;
  late String payloadSha;
  var rangeRequests = 0;
  var slowMode = false;

  const repoId = 'owner/repo';
  const fileName = 'ggml-big-q5_1.bin';

  setUpAll(() async {
    payload = Uint8List.fromList(List.generate(200000, (i) => (i * 31) % 251));
    payloadSha = crypto.sha256.convert(payload).toString();
    tempDir = await Directory.systemTemp.createTemp('voiceaccept_test_');

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      try {
        if (path == '/api/models') {
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode([
            {
              'id': repoId,
              'downloads': 4321,
              'likes': 12,
              'pipeline_tag': 'automatic-speech-recognition',
              'tags': ['fa', 'gguf', 'whisper'],
              'siblings': [
                {'rfilename': fileName}
              ],
              'gated': false,
            }
          ]));
          await response.close();
          return;
        }
        if (path == '/api/models/$repoId/tree/main') {
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode([
            {
              'type': 'file',
              'path': fileName,
              'size': payload.length,
              'lfs': {'oid': payloadSha, 'size': payload.length},
            },
            {'type': 'file', 'path': 'README.md', 'size': 100},
          ]));
          await response.close();
          return;
        }
        if (path == '/$repoId/resolve/main/$fileName') {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          int start = 0;
          if (range != null && range.startsWith('bytes=')) {
            rangeRequests++;
            start = int.parse(range.substring('bytes='.length).split('-').first);
            response.statusCode = HttpStatus.partialContent;
            response.headers.set(
                HttpHeaders.contentRangeHeader, 'bytes $start-${payload.length - 1}/${payload.length}');
          } else {
            response.statusCode = HttpStatus.ok;
          }
          final slice = Uint8List.sublistView(payload, start);
          response.headers.contentLength = slice.length;
          if (slowMode) {
            const chunk = 6000;
            var offset = 0;
            while (offset < slice.length) {
              final end = (offset + chunk) > slice.length ? slice.length : offset + chunk;
              response.add(slice.sublist(offset, end));
              await response.flush();
              offset = end;
              await Future<void>.delayed(const Duration(milliseconds: 35));
            }
          } else {
            response.add(slice);
          }
          await response.close();
          return;
        }
        if (path == '/hello') {
          response.write('world');
          await response.close();
          return;
        }
        response.statusCode = 404;
        response.write('not found');
        await response.close();
      } catch (_) {
        try {
          await response.close();
        } catch (_) {}
      }
    });
  });

  tearDownAll(() async {
    await server.close(force: true);
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  test('HfClient searchModels parses local API response', () async {
    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final list = await client.searchModels(query: 'whisper', language: 'fa', format: 'gguf');
    expect(list.length, 1);
    expect(list.first.id, repoId);
    expect(list.first.downloads, 4321);
    expect(list.first.languages, contains('fa'));
    expect(list.first.formats, contains('gguf'));
    expect(list.first.formats, contains('ggml'));
  });

  test('fetchBundles builds a supported bundle with sha256 from the tree API', () async {
    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final bundles = await client.fetchBundles(repoId);
    expect(bundles.length, 1);
    final b = bundles.single;
    expect(b.title, fileName);
    expect(b.supported, isTrue);
    expect(b.quantization, 'Q5_1');
    expect(b.files.single.sha256, payloadSha);
    expect(b.totalSizeBytes, payload.length);
  });

  test('DownloadManager downloads, verifies SHA-256 and completes', () async {
    final root = Directory(p.join(tempDir.path, 'models_a'))..createSync(recursive: true);
    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final bundles = await client.fetchBundles(repoId);
    final manager = DownloadManager(client: client, modelsRoot: root);
    final events = <DownloadState>[];
    final sub = manager.updates.listen((t) => events.add(t.state));

    final task = manager.enqueue(repoId: repoId, bundle: bundles.single);
    final done = await manager.whenDone(task.id).timeout(const Duration(seconds: 20));
    await sub.cancel();

    expect(done.state, DownloadState.completed);
    expect(done.receivedBytes, payload.length);
    expect(done.progress, 1.0);
    expect(events, contains(DownloadState.downloading));
    expect(events, contains(DownloadState.completed));

    final dir = p.join(root.path, 'owner_repo', fileName);
    final file = File(p.join(dir, fileName));
    expect(file.existsSync(), isTrue);
    expect(file.readAsBytesSync(), payload);
    expect(File('${file.path}.part').existsSync(), isFalse);

    manager.dispose();
  });

  test('DownloadManager resumes from an existing .part file using HTTP Range', () async {
    final root = Directory(p.join(tempDir.path, 'models_b'))..createSync(recursive: true);
    final dir = p.join(root.path, 'owner_repo', fileName);
    Directory(dir).createSync(recursive: true);
    final part = File(p.join(dir, '$fileName.part'))
      ..writeAsBytesSync(payload.sublist(0, 50000));

    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final bundles = await client.fetchBundles(repoId);
    final before = rangeRequests;
    final manager = DownloadManager(client: client, modelsRoot: root);
    final task = manager.enqueue(repoId: repoId, bundle: bundles.single);
    final done = await manager.whenDone(task.id).timeout(const Duration(seconds: 20));

    expect(done.state, DownloadState.completed);
    expect(rangeRequests, greaterThan(before));
    expect(File(p.join(dir, fileName)).readAsBytesSync(), payload);
    expect(part.existsSync(), isFalse);
    manager.dispose();
  });

  test('DownloadManager pause → resume continues to completion', () async {
    final root = Directory(p.join(tempDir.path, 'models_c'))..createSync(recursive: true);
    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final bundles = await client.fetchBundles(repoId);
    slowMode = true;
    final manager = DownloadManager(client: client, modelsRoot: root);
    final task = manager.enqueue(repoId: repoId, bundle: bundles.single);

    // Wait until some bytes have arrived.
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (task.receivedBytes < 10000 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(task.receivedBytes, greaterThan(0));
    manager.pause(task.id);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(task.state, DownloadState.paused);

    slowMode = false;
    manager.resume(task.id);
    final done = await manager.whenDone(task.id).timeout(const Duration(seconds: 20));
    expect(done.state, DownloadState.completed);
    final file = File(p.join(root.path, 'owner_repo', fileName, fileName));
    expect(file.readAsBytesSync(), payload);
    manager.dispose();
  });

  test('DownloadManager fails on SHA-256 mismatch', () async {
    final root = Directory(p.join(tempDir.path, 'models_d'))..createSync(recursive: true);
    final client = HfClient(endpoint: 'http://127.0.0.1:${server.port}');
    final badBundle = ModelBundle(
      id: 'bad',
      title: 'bad.bin',
      formatInfo: const ModelFormatInfo(
        format: ModelFormat.ggml,
        runtime: ModelRuntime.whisperCpp,
        supported: true,
        requiresConversion: false,
        titleFa: 'GGML',
        noteFa: 'stub',
      ),
      files: [
        HfFileEntry(path: fileName, size: payload.length, sha256: '0' * 64, lfs: true),
      ],
      totalSizeBytes: payload.length,
      primaryFile: fileName,
    );
    final manager = DownloadManager(client: client, modelsRoot: root);
    final task = manager.enqueue(repoId: repoId, bundle: badBundle);
    final done = await manager.whenDone(task.id).timeout(const Duration(seconds: 30));
    expect(done.state, DownloadState.failed);
    expect(done.error, contains('SHA-256'));
    manager.dispose();
  });

  test('SOCKS5 proxy bridge tunnels plain HTTP through a real SOCKS5 handshake', () async {
    final socks = await _TestSocks5Server.start();
    final client = await ProxySupport.createClient('socks5://127.0.0.1:${socks.port}');
    try {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/hello'));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      expect(res.statusCode, 200);
      expect(body, 'world');
      expect(socks.connections, greaterThanOrEqualTo(1));
    } finally {
      client.close(force: true);
      await socks.close();
    }
  });

  test('ProxySupport builds PROXY rules for http and socks5 URLs', () async {
    expect(await ProxySupport.ruleFor(''), 'DIRECT');
    expect(await ProxySupport.ruleFor('http://127.0.0.1:8080'), 'PROXY 127.0.0.1:8080');
    expect(await ProxySupport.ruleFor('127.0.0.1:3128'), 'PROXY 127.0.0.1:3128');
    expect(ProxySupport.isSocks('socks5://127.0.0.1:1080'), isTrue);
    expect(ProxySupport.isSocks('http://127.0.0.1:8080'), isFalse);
  });
}
