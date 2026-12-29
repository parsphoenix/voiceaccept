import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'model_grouping.dart';
import 'proxy_support.dart';

class HfApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? detail;

  /// v2.1.1: true for transient failures (HTTP 5xx/408/429) that the download
  /// manager may retry automatically after a short backoff.
  final bool retryable;

  HfApiException(this.message, {this.statusCode, this.detail, this.retryable = false});

  @override
  String toString() => detail == null ? message : '$message ($detail)';
}

class HfModelSummary {
  final String id;
  final int downloads;
  final int likes;
  final String? lastModified;
  final String? pipelineTag;
  final List<String> tags;
  final List<String> languages;
  final List<String> formats;
  final bool gated;

  const HfModelSummary({
    required this.id,
    this.downloads = 0,
    this.likes = 0,
    this.lastModified,
    this.pipelineTag,
    this.tags = const [],
    this.languages = const [],
    this.formats = const [],
    this.gated = false,
  });

  String get author => id.contains('/') ? id.split('/').first : '';
  String get name => id.contains('/') ? id.split('/').last : id;

  factory HfModelSummary.fromJson(Map<String, dynamic> json) {
    final tags = (json['tags'] is List) ? (json['tags'] as List).whereType<String>().toList() : <String>[];
    final siblings = (json['siblings'] is List) ? json['siblings'] as List : const [];
    final fileNames = siblings
        .whereType<Map>()
        .map((m) => (m['rfilename'] ?? '').toString().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();

    final languages = <String>[];
    final formats = <String>{};
    for (final tag in tags) {
      final t = tag.toLowerCase();
      if (RegExp(r'^[a-z]{2,3}(-[a-z]{2,4})?$').hasMatch(t) && !_nonLanguageTags.contains(t)) {
        languages.add(t);
      }
      if (t == 'gguf' || t == 'ggml' || t == 'onnx' || t == 'tflite' || t == 'vosk') {
        formats.add(t);
      }
    }
    for (final f in fileNames) {
      if (f.endsWith('.gguf')) formats.add('gguf');
      if (f.endsWith('.tzf.gz') || f.endsWith('.tzf')) formats.add('tzf');
      if (f.endsWith('.gz') && f.contains('.tzf')) formats.add('tzf');
      if (f.endsWith('.onnx')) formats.add('onnx');
      if (f.endsWith('.tflite') || f.endsWith('.task')) formats.add('tflite');
      if (f.endsWith('.bin') && f.contains('ggml')) formats.add('ggml');
      if (f.contains('conf/model.conf') || f.contains('final.mdl')) formats.add('vosk');
    }

    return HfModelSummary(
      id: (json['id'] ?? json['modelId'] ?? '').toString(),
      downloads: (json['downloads'] as num?)?.toInt() ?? 0,
      likes: (json['likes'] as num?)?.toInt() ?? 0,
      lastModified: json['lastModified']?.toString(),
      pipelineTag: json['pipeline_tag']?.toString(),
      tags: tags,
      languages: languages,
      formats: formats.toList()..sort(),
      gated: json['gated'] == true || (json['gated']?.toString() ?? 'false') == 'true',
    );
  }

  static const Set<String> _nonLanguageTags = {
    'asr', 'tts', 'stt', 'ml', 'ai', 'en-us', 'en-gb', 'zh-cn', 'zh-tw', 'fa-ir',
  };
}

class HfRepoTree {
  final String repoId;
  final String revision;
  final List<HfFileEntry> files;

  const HfRepoTree({required this.repoId, required this.revision, required this.files});
}

class HfClient {
  String endpoint; // https://huggingface.co (or custom mirror)
  String token;
  String proxyUrl;

  HfClient({this.endpoint = 'https://huggingface.co', this.token = '', this.proxyUrl = ''});

  String get _base {
    var e = endpoint.trim();
    if (e.isEmpty) e = 'https://huggingface.co';
    while (e.endsWith('/')) {
      e = e.substring(0, e.length - 1);
    }
    if (!e.startsWith('http://') && !e.startsWith('https://')) e = 'https://$e';
    return e;
  }

  /// URL used to download a file from the repo.
  String resolveUrl(String repoId, String filePath, {String revision = 'main'}) {
    final encodedPath = filePath.split('/').map(Uri.encodeComponent).join('/');
    return '$_base/$repoId/resolve/$revision/$encodedPath';
  }

  Future<HttpClient> _client() => ProxySupport.createClient(proxyUrl, timeout: const Duration(seconds: 20));

  Map<String, String> get _headers {
    final h = <String, String>{
      HttpHeaders.userAgentHeader: 'VoiceAccept/1.0 (Flutter; Android)',
      HttpHeaders.acceptHeader: 'application/json',
    };
    final t = token.trim();
    if (t.isNotEmpty) h[HttpHeaders.authorizationHeader] = 'Bearer $t';
    return h;
  }

  Future<dynamic> _getJson(String url, {Duration timeout = const Duration(seconds: 25)}) async {
    final client = await _client();
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      _headers.forEach(req.headers.set);
      final res = await req.close().timeout(timeout);
      final body = await utf8.decoder.bind(res).join().timeout(timeout);
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw HfApiException('دسترسی رد شد (توکن نامعتبر است یا مدل محدود/خصوصی است)',
            statusCode: res.statusCode, detail: _short(body));
      }
      if (res.statusCode == 404) {
        throw HfApiException('مدل یا مخزن پیدا نشد (404)', statusCode: 404, detail: _short(body));
      }
      if (res.statusCode >= 400) {
        throw HfApiException('خطای سرور هاگینگ فیس (HTTP ${res.statusCode})',
            statusCode: res.statusCode, detail: _short(body));
      }
      try {
        return jsonDecode(body);
      } catch (_) {
        throw HfApiException('پاسخ سرور قابل خواندن نبود', detail: _short(body));
      }
    } on HfApiException {
      rethrow;
    } on TimeoutException {
      throw HfApiException('زمان اتصال به هاگینگ فیس تمام شد', detail: _base);
    } on SocketException catch (e) {
      throw HfApiException('اتصال به هاگینگ فیس برقرار نشد', detail: e.message);
    } on HandshakeException catch (e) {
      throw HfApiException('خطای امنیتی TLS در اتصال', detail: e.message);
    } finally {
      client.close(force: true);
    }
  }

  String _short(String s) => s.length > 200 ? '${s.substring(0, 200)}…' : s;

  /// Search ASR models. [language] = 'fa' | 'en' | null; [format] = 'gguf' |
  /// 'ggml' | 'onnx' | 'tflite' | 'vosk' | null; [sort] = downloads | likes |
  /// lastModified.
  Future<List<HfModelSummary>> searchModels({
    String query = '',
    String? language,
    String? format,
    String sort = 'downloads',
    int limit = 24,
  }) async {
    final params = <String, String>{
      'pipeline_tag': 'automatic-speech-recognition',
      'sort': sort,
      'direction': '-1',
      'limit': '$limit',
      'full': 'true',
    };
    if (query.trim().isNotEmpty) params['search'] = query.trim();
    if (language != null && language.isNotEmpty) params['language'] = language;
    if (format != null && format.isNotEmpty) params['filter'] = format;
    final uri = Uri.parse('$_base/api/models').replace(queryParameters: params);
    final data = await _getJson(uri.toString());
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((m) => HfModelSummary.fromJson(m.cast<String, dynamic>()))
        .where((m) => m.id.isNotEmpty)
        .toList();
  }

  /// Lists files of a repo (with sizes and LFS sha256).
  Future<HfRepoTree> getRepoTree(String repoId, {String revision = 'main'}) async {
    final encoded = repoId.split('/').map(Uri.encodeComponent).join('/');
    final url = '$_base/api/models/$encoded/tree/$revision?recursive=true';
    final data = await _getJson(url);
    final files = <HfFileEntry>[];
    if (data is List) {
      for (final item in data) {
        if (item is! Map) continue;
        final type = (item['type'] ?? 'file').toString();
        if (type != 'file') continue;
        final path = (item['path'] ?? '').toString();
        if (path.isEmpty) continue;
        final size = (item['size'] as num?)?.toInt() ?? 0;
        final lfs = item['lfs'];
        String? sha;
        bool isLfs = false;
        if (lfs is Map) {
          isLfs = true;
          sha = lfs['oid']?.toString();
        }
        files.add(HfFileEntry(path: path, size: size, sha256: sha, lfs: isLfs));
      }
    }
    return HfRepoTree(repoId: repoId, revision: revision, files: files);
  }

  /// Whole-repo info (gating flag, tags).
  Future<Map<String, dynamic>?> getModelInfo(String repoId) async {
    final encoded = repoId.split('/').map(Uri.encodeComponent).join('/');
    final data = await _getJson('$_base/api/models/$encoded');
    return data is Map ? data.cast<String, dynamic>() : null;
  }

  /// Fetches the repo tree and groups it into selectable model bundles.
  Future<List<ModelBundle>> fetchBundles(String repoId, {String revision = 'main'}) async {
    final tree = await getRepoTree(repoId, revision: revision);
    return ModelGrouping.group(tree.files, repoId: repoId);
  }

  /// For a raw PyTorch repo, finds community-converted GGUF/ONNX repos.
  Future<List<HfModelSummary>> findCompatibleAlternatives(String repoId) async {
    final baseName = repoId.split('/').last;
    // Strip common suffixes like -whisper, -v3, -turbo, etc.
    final words = baseName.split(RegExp(r'[-_]')).where((w) => w.length > 2).take(2).join(' ');
    final queries = <String>{baseName, if (words.isNotEmpty) words};
    final results = <String, HfModelSummary>{};
    for (final q in queries) {
      for (final format in const ['gguf', 'onnx']) {
        try {
          final list = await searchModels(query: q, format: format, sort: 'downloads', limit: 8);
          for (final m in list) {
            if (m.id == repoId) continue;
            if (m.formats.contains('gguf') || m.formats.contains('onnx')) {
              results[m.id] = m;
            }
          }
        } catch (_) {
          // one failed query should not kill the whole lookup
        }
      }
    }
    final out = results.values.toList()
      ..sort((a, b) => b.downloads.compareTo(a.downloads));
    return out.take(12).toList();
  }
}
