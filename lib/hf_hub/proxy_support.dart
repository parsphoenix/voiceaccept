import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A live SOCKS5 tunnel: the connected [socket] plus a stream of the bytes
/// that arrived after the handshake (including any already buffered ones).
class Socks5Tunnel {
  final Socket socket;
  final Stream<Uint8List> incoming;

  const Socks5Tunnel({required this.socket, required this.incoming});

  void destroy() {
    try {
      socket.destroy();
    } catch (_) {}
  }
}

/// Minimal local SOCKS5 bridge: `dart:io` HttpClient only understands HTTP
/// proxies (`PROXY host:port`), so for a `socks5://host:port` setting we start
/// a loopback HTTP proxy that tunnels every request through a real SOCKS5
/// handshake (RFC 1928, no-auth) and point HttpClient at it.
class Socks5Bridge {
  final String socksHost;
  final int socksPort;
  HttpServer? _server;
  Future<void>? _starting;

  Socks5Bridge(this.socksHost, this.socksPort);

  int get port => _server!.port;
  bool get isRunning => _server != null;

  Future<void> ensureStarted() {
    if (_server != null) return Future.value();
    return _starting ??= _start();
  }

  Future<void> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen(_handle, onError: (_) {});
  }

  Future<void> _handle(HttpRequest req) async {
    if (req.method == 'CONNECT') {
      final targetHost = req.uri.host.isNotEmpty ? req.uri.host : req.requestedUri.host;
      final targetPort = req.uri.hasPort ? req.uri.port : 443;
      Socks5Tunnel tunnel;
      try {
        tunnel = await Socks5Handshake.connect(socksHost, socksPort, targetHost, targetPort);
      } catch (_) {
        req.response.statusCode = HttpStatus.badGateway;
        await req.response.close();
        return;
      }
      final clientSocket = await req.response.detachSocket(writeHeaders: false);
      clientSocket.add(utf8.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
      _pipe(clientSocket, tunnel);
      return;
    }

    // Plain HTTP proxy request: GET http://host/path HTTP/1.1
    final uri = req.requestedUri;
    final host = uri.host;
    final port = uri.hasPort ? uri.port : 80;
    Socks5Tunnel tunnel;
    try {
      tunnel = await Socks5Handshake.connect(socksHost, socksPort, host, port);
    } catch (_) {
      req.response.statusCode = HttpStatus.badGateway;
      await req.response.close();
      return;
    }
    final path = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
    final head = StringBuffer('${req.method} ${path.isEmpty ? '/' : path} HTTP/1.1\r\n');
    req.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == 'proxy-connection' || lower == 'connection') return;
      for (final v in values) {
        head.write('$name: $v\r\n');
      }
    });
    head.write('Connection: close\r\n\r\n');

    final clientSocket = await req.response.detachSocket(writeHeaders: false);
    tunnel.socket.add(utf8.encode(head.toString()));
    req.listen(
      (chunk) => tunnel.socket.add(chunk),
      onDone: () {},
      onError: (_) => tunnel.destroy(),
      cancelOnError: false,
    );
    _pipe(clientSocket, tunnel);
  }

  void _pipe(Socket clientSocket, Socks5Tunnel tunnel) {
    var closed = false;
    void closeBoth() {
      if (closed) return;
      closed = true;
      try {
        clientSocket.destroy();
      } catch (_) {}
      tunnel.destroy();
    }

    tunnel.incoming.listen(
      (data) {
        try {
          clientSocket.add(data);
        } catch (_) {
          closeBoth();
        }
      },
      onDone: closeBoth,
      onError: (_) => closeBoth(),
      cancelOnError: true,
    );
    clientSocket.listen(
      (data) {
        try {
          tunnel.socket.add(data);
        } catch (_) {
          closeBoth();
        }
      },
      onDone: closeBoth,
      onError: (_) => closeBoth(),
      cancelOnError: true,
    );
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    _starting = null;
  }
}

/// RFC 1928 SOCKS5 (no-auth) CONNECT handshake that keeps the socket's single
/// subscription alive and hands back the remaining bytes as a stream.
class Socks5Handshake {
  Socks5Handshake._();

  static Future<Socks5Tunnel> connect(
    String proxyHost,
    int proxyPort,
    String targetHost,
    int targetPort, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final socket = await Socket.connect(proxyHost, proxyPort, timeout: timeout);
    final reader = _BufferedSocketReader(socket);
    try {
      // 1) Greeting: VER=5, NMETHODS=1, METHOD=0 (no auth)
      socket.add(<int>[0x05, 0x01, 0x00]);
      final greeting = await reader.readExactly(2).timeout(timeout);
      if (greeting[0] != 0x05 || greeting[1] != 0x00) {
        throw const SocketException('SOCKS5 proxy rejected no-auth method');
      }

      // 2) CONNECT request with a domain-name address.
      final hostBytes = utf8.encode(targetHost);
      if (hostBytes.length > 255) {
        throw const SocketException('Host name too long for SOCKS5');
      }
      socket.add(<int>[
        0x05, 0x01, 0x00, 0x03, hostBytes.length, ...hostBytes,
        (targetPort >> 8) & 0xFF, targetPort & 0xFF,
      ]);
      final reply = await reader.readExactly(4).timeout(timeout);
      if (reply[0] != 0x05 || reply[1] != 0x00) {
        throw SocketException('SOCKS5 connect failed with code ${reply[1]}');
      }
      switch (reply[3]) {
        case 0x01:
          await reader.readExactly(4 + 2).timeout(timeout);
          break;
        case 0x03:
          final lenBytes = await reader.readExactly(1).timeout(timeout);
          await reader.readExactly(lenBytes[0] + 2).timeout(timeout);
          break;
        case 0x04:
          await reader.readExactly(16 + 2).timeout(timeout);
          break;
        default:
          throw SocketException('SOCKS5 unknown address type ${reply[3]}');
      }
      return Socks5Tunnel(socket: socket, incoming: reader.detach());
    } catch (_) {
      reader.discard();
      try {
        socket.destroy();
      } catch (_) {}
      rethrow;
    }
  }
}

/// Keeps the single subscription on a Socket alive: bytes are buffered for
/// `readExactly` during the handshake, then everything (buffered + future) is
/// forwarded through [detach]'s stream.
class _BufferedSocketReader {
  final List<int> _buffer = [];
  final StreamController<Uint8List> _out = StreamController<Uint8List>();
  StreamSubscription<Uint8List>? _sub;
  Completer<void>? _waiter;
  bool _done = false;
  bool _detached = false;

  _BufferedSocketReader(Socket socket) {
    _sub = socket.listen(
      (data) {
        if (_detached) {
          _out.add(data);
          return;
        }
        _buffer.addAll(data);
        _notify();
      },
      onDone: () {
        _done = true;
        if (_detached && !_out.isClosed) _out.close();
        _notify();
      },
      onError: (_) {
        _done = true;
        if (_detached && !_out.isClosed) _out.close();
        _notify();
      },
      cancelOnError: true,
    );
  }

  void _notify() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<Uint8List> readExactly(int n) async {
    while (_buffer.length < n) {
      if (_done) throw const SocketException('SOCKS5 connection closed early');
      _waiter = Completer<void>();
      await _waiter!.future;
    }
    final out = Uint8List.fromList(_buffer.sublist(0, n));
    _buffer.removeRange(0, n);
    return out;
  }

  Stream<Uint8List> detach() {
    _detached = true;
    if (_buffer.isNotEmpty) {
      _out.add(Uint8List.fromList(_buffer));
      _buffer.clear();
    }
    if (_done && !_out.isClosed) _out.close();
    return _out.stream;
  }

  void discard() {
    _detached = true;
    _sub?.cancel();
    _sub = null;
    if (!_out.isClosed) _out.close();
    _notify();
  }
}

/// Builds HttpClient instances honoring `http://` proxies and `socks5://`
/// proxies (through a loopback [Socks5Bridge]).
class ProxySupport {
  ProxySupport._();

  static final Map<String, Socks5Bridge> _bridges = {};

  static Future<String> ruleFor(String proxyUrl) async {
    final raw = proxyUrl.trim();
    if (raw.isEmpty) return 'DIRECT';
    final lower = raw.toLowerCase();
    if (lower.startsWith('socks5://') || lower.startsWith('socks5h://') || lower.startsWith('socks://')) {
      final rest = raw.substring(raw.indexOf('://') + 3).split('/').first;
      final host = rest.contains(':') ? rest.substring(0, rest.lastIndexOf(':')) : rest;
      final port = rest.contains(':') ? int.tryParse(rest.substring(rest.lastIndexOf(':') + 1)) ?? 1080 : 1080;
      final bridge = _bridges.putIfAbsent('$host:$port', () => Socks5Bridge(host, port));
      await bridge.ensureStarted();
      return 'PROXY 127.0.0.1:${bridge.port}';
    }
    var hostPort = raw.replaceFirst(RegExp(r'^[a-zA-Z]+://'), '');
    hostPort = hostPort.split('/').first;
    if (!hostPort.contains(':')) hostPort = '$hostPort:8080';
    return 'PROXY $hostPort';
  }

  static bool isSocks(String proxyUrl) {
    final lower = proxyUrl.trim().toLowerCase();
    return lower.startsWith('socks5://') || lower.startsWith('socks5h://') || lower.startsWith('socks://');
  }

  static Future<HttpClient> createClient(String proxyUrl, {Duration? timeout}) async {
    final client = HttpClient();
    if (timeout != null) client.connectionTimeout = timeout;
    final rule = await ruleFor(proxyUrl);
    if (rule != 'DIRECT') {
      client.findProxy = (_) => rule;
    }
    return client;
  }
}
