import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../audio/wav_codec.dart';
import '../inference/inference_engine.dart';
import 'cloud_models.dart';

class CloudException implements Exception {
  final String message;
  final String? detail;
  final int? statusCode;
  final bool retryable;

  const CloudException(this.message, {this.detail, this.statusCode, this.retryable = true});

  @override
  String toString() => detail == null || detail!.isEmpty ? message : '$message — $detail';
}

/// Pure parsers for each provider's model-list API (unit tested).
class CloudModelParsers {
  CloudModelParsers._();

  static final RegExp _sttPattern =
      RegExp(r'(whisper|transcri|scrib|stt|speech[-_ ]?to[-_ ]?text)', caseSensitive: false);

  static List<CloudModel> parseOpenAiCompatible(
    Map<String, dynamic> json, {
    required String providerId,
    bool onlySpeech = true,
  }) {
    final list = json['data'];
    final out = <CloudModel>[];
    if (list is! List) return out;
    for (final item in list) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString().trim();
      if (id.isEmpty) continue;
      if (onlySpeech && !_sttPattern.hasMatch(id)) continue;
      // TTS / realtime voice models are not transcription models.
      final lower = id.toLowerCase();
      if (lower.contains('tts') || lower.contains('realtime') || lower.contains('embedding')) {
        continue;
      }
      out.add(CloudModel(
        id: id,
        displayName: id,
        providerId: providerId,
        owner: (item['owned_by'] ?? '').toString(),
      ));
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }

  static List<CloudModel> parseDeepgram(Map<String, dynamic> json) {
    final raw = json['stt'] ?? json['data'] ?? const [];
    final out = <CloudModel>[];
    final seen = <String>{};
    if (raw is List) {
      for (final item in raw) {
        String id = '';
        String name = '';
        if (item is Map) {
          id = (item['canonical_name'] ?? item['name'] ?? item['model'] ?? '').toString().trim();
          name = (item['name'] ?? item['display_name'] ?? id).toString().trim();
        } else if (item is String) {
          id = item.trim();
          name = id;
        }
        if (id.isEmpty || !seen.add(id)) continue;
        out.add(CloudModel(id: id, displayName: name.isEmpty ? id : name, providerId: 'deepgram'));
      }
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }

  static List<CloudModel> parseGemini(Map<String, dynamic> json) {
    final raw = json['models'];
    final out = <CloudModel>[];
    if (raw is! List) return out;
    for (final item in raw) {
      if (item is! Map) continue;
      final full = (item['name'] ?? '').toString();
      if (full.isEmpty) continue;
      final methods = item['supportedGenerationMethods'];
      if (methods is List && !methods.any((m) => m.toString() == 'generateContent')) continue;
      final id = full.startsWith('models/') ? full.substring(7) : full;
      final lower = id.toLowerCase();
      if (lower.contains('embedding') || lower.contains('aqa')) continue;
      out.add(CloudModel(
        id: id,
        displayName: (item['displayName'] ?? id).toString(),
        providerId: 'gemini',
      ));
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    return out;
  }
}

class CloudService {
  final http.Client? _injected;

  CloudService({http.Client? client}) : _injected = client;

  http.Client _client() => _injected ?? http.Client();
  void _close(http.Client c) {
    if (_injected == null) c.close();
  }

  String _clean(String s, String apiKey) {
    if (apiKey.isEmpty) return s;
    return s.replaceAll(apiKey, '***');
  }

  CloudException _networkError(Object e, CloudConfig cfg) {
    final clean = _clean(e.toString(), cfg.apiKey);
    if (e is SocketException || e is TimeoutException || e is HandshakeException) {
      return CloudException(
        'اتصال اینترنت یا سرویس ابری برقرار نیست',
        detail: 'خطای شبکه: $clean',
        retryable: true,
      );
    }
    return CloudException('درخواست به سرویس ابری ناموفق بود', detail: clean, retryable: true);
  }

  CloudException _statusError(int status, String body, CloudConfig cfg, String action) {
    final safeBody = _clean(body.trim(), cfg.apiKey);
    final shortBody = safeBody.length > 240 ? safeBody.substring(0, 240) : safeBody;
    if (status == 401 || status == 403) {
      return CloudException(
        'کلید API نامعتبر است یا دسترسی به این مدل ندارد',
        detail: 'HTTP $status در $action — کلید ${cfg.info.labelFa} را دوباره بررسی کنید.',
        statusCode: status,
        retryable: false,
      );
    }
    if (status == 429) {
      return CloudException(
        'محدودیت یا سهمیهٔ سرویس ابری پر شده است',
        detail: 'HTTP 429 در $action — کمی بعد دوباره امتحان کنید.',
        statusCode: status,
      );
    }
    if (status == 404) {
      return CloudException(
        'مدل یا آدرس انتخاب‌شده پیدا نشد',
        detail: 'HTTP 404 در $action — نام مدل/Base URL را بررسی کنید.',
        statusCode: status,
        retryable: false,
      );
    }
    return CloudException(
      status >= 500 ? 'سرور سرویس ابری موقتاً در دسترس نیست' : 'درخواست توسط سرویس ابری رد شد',
      detail: 'HTTP $status در $action${shortBody.isEmpty ? '' : ': $shortBody'}',
      statusCode: status,
    );
  }

  Map<String, dynamic> _decodeObject(String body, CloudConfig cfg, String action) {
    try {
      final d = jsonDecode(body);
      if (d is Map) return d.cast<String, dynamic>();
    } catch (_) {}
    throw CloudException(
      'پاسخ سرویس ابری نامعتبر بود',
      detail: 'پاسخ $action JSON معتبر نبود.',
    );
  }

  Future<List<CloudModel>> fetchModels(CloudConfig cfg) async {
    if (cfg.apiKey.trim().isEmpty) {
      throw const CloudException(
        'کلید API وارد نشده است',
        detail: 'برای دریافت فهرست مدل‌ها ابتدا کلید API را ذخیره کنید.',
        retryable: false,
      );
    }
    final client = _client();
    try {
      final base = cfg.resolvedBase;
      if (base.isEmpty) {
        throw const CloudException(
          'آدرس Base URL برای ارائه‌دهندهٔ سفارشی لازم است',
          retryable: false,
        );
      }
      http.Response res;
      if (cfg.providerId == 'deepgram') {
        res = await client
            .get(Uri.parse('$base/v1/models'), headers: {
              'Authorization': 'Token ${cfg.apiKey}',
            })
            .timeout(const Duration(seconds: 25));
      } else if (cfg.providerId == 'gemini') {
        final uri = Uri.parse('$base/v1beta/models').replace(queryParameters: {'key': cfg.apiKey});
        res = await client.get(uri).timeout(const Duration(seconds: 25));
      } else {
        res = await client
            .get(Uri.parse('$base/models'), headers: {
              'Authorization': 'Bearer ${cfg.apiKey}',
            })
            .timeout(const Duration(seconds: 25));
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'فهرست مدل‌ها');
      }
      final json = _decodeObject(res.body, cfg, 'فهرست مدل‌ها');
      switch (cfg.providerId) {
        case 'deepgram':
          return CloudModelParsers.parseDeepgram(json);
        case 'gemini':
          return CloudModelParsers.parseGemini(json);
        default:
          return CloudModelParsers.parseOpenAiCompatible(json, providerId: cfg.providerId);
      }
    } on CloudException {
      rethrow;
    } catch (e) {
      throw _networkError(e, cfg);
    } finally {
      _close(client);
    }
  }

  /// Transcribes 16 kHz mono samples with the configured cloud provider.
  Future<InferenceResult> transcribe(
    CloudConfig cfg,
    Float32List samples, {
    String language = 'auto',
    String fileName = 'voiceaccept.wav',
    String prompt = '',
  }) async {
    if (samples.isEmpty) return const InferenceResult(text: '');
    if (cfg.apiKey.trim().isEmpty) {
      throw const CloudException('کلید API این ارائه‌دهنده ذخیره نشده است', retryable: false);
    }
    if (cfg.model.trim().isEmpty) {
      throw const CloudException('مدل ابری انتخاب نشده است', retryable: false);
    }
    final stopwatch = Stopwatch()..start();
    final wav = WavCodec.encodeWav16(samples);
    final audioMs = (samples.length * 1000 / 16000).round();
    try {
      final text = switch (cfg.providerId) {
        'deepgram' => await _deepgramTranscribe(cfg, wav, language),
        'gemini' => await _geminiTranscribe(cfg, wav, language),
        _ => await _openAiCompatibleTranscribe(cfg, wav, language, fileName, prompt),
      };
      stopwatch.stop();
      return InferenceResult(
        text: text.trim(),
        language: language == 'auto' ? '' : language,
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: audioMs,
      );
    } on CloudException {
      rethrow;
    } catch (e) {
      throw _networkError(e, cfg);
    }
  }

  Future<String> _openAiCompatibleTranscribe(
    CloudConfig cfg,
    Uint8List wav,
    String language,
    String fileName,
    String prompt,
  ) async {
    final client = _client();
    try {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('${cfg.resolvedBase}/audio/transcriptions'),
      );
      req.headers['Authorization'] = 'Bearer ${cfg.apiKey}';
      req.fields['model'] = cfg.model.trim();
      req.fields['response_format'] = 'json';
      if (language == 'fa' || language == 'en') {
        req.fields['language'] = language;
      }
      // v1.6.0: a short bilingual sample steers single English words inside a
      // Persian sentence to Latin script (no user-specific word list).
      if (prompt.trim().isNotEmpty) {
        req.fields['prompt'] = prompt.trim();
      }
      req.files.add(http.MultipartFile.fromBytes('file', wav, filename: fileName));
      final streamed = await client.send(req).timeout(const Duration(seconds: 120));
      final res = await http.Response.fromStream(streamed);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'رونویسی');
      }
      final json = _decodeObject(res.body, cfg, 'رونویسی');
      final text = (json['text'] ?? json['transcript'] ?? '').toString();
      if (text.trim().isEmpty) {
        throw const CloudException('سرویس ابری متنی برنگرداند', detail: 'ممکن است صدا خیلی کوتاه یا ساکت باشد.');
      }
      return text;
    } finally {
      _close(client);
    }
  }

  Future<String> _deepgramTranscribe(CloudConfig cfg, Uint8List wav, String language) async {
    final client = _client();
    try {
      final params = <String, String>{
        'model': cfg.model.trim(),
        'smart_format': 'true',
        'punctuate': 'true',
      };
      if (language == 'fa' || language == 'en') {
        params['language'] = language;
      } else {
        params['detect_language'] = 'true';
      }
      final uri = Uri.parse('${cfg.resolvedBase}/v1/listen').replace(queryParameters: params);
      final res = await client
          .post(uri, headers: {
            'Authorization': 'Token ${cfg.apiKey}',
            'Content-Type': 'audio/wav',
          }, body: wav)
          .timeout(const Duration(seconds: 120));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'رونویسی');
      }
      final json = _decodeObject(res.body, cfg, 'رونویسی');
      final results = json['results'];
      final channels = results is Map ? results['channels'] : null;
      if (channels is List && channels.isNotEmpty && channels.first is Map) {
        final alts = (channels.first as Map)['alternatives'];
        if (alts is List && alts.isNotEmpty && alts.first is Map) {
          final text = ((alts.first as Map)['transcript'] ?? '').toString();
          if (text.trim().isEmpty) {
            throw const CloudException('سرویس ابری متنی برنگرداند');
          }
          return text;
        }
      }
      throw const CloudException('پاسخ Deepgram ساختار مورد انتظار را نداشت');
    } finally {
      _close(client);
    }
  }

  Future<String> _geminiTranscribe(CloudConfig cfg, Uint8List wav, String language) async {
    final client = _client();
    try {
      final model = cfg.model.trim().replaceFirst(RegExp(r'^models/'), '');
      final prompt = switch (language) {
        'fa' => 'این فایل صوتی فارسی است. دقیقاً متن گفتار را به فارسی با نگارش درست بنویس. واژه‌های انگلیسی را لاتین نگه دار؛ حتی اگر یک کلمهٔ انگلیسی تنها وسط جملهٔ فارسی باشد (مثل «امروز با Flutter کار کردم») همان را با حروف لاتین بنویس. فقط متن نهایی را برگردان.',
        'en' => 'Transcribe this English audio accurately with punctuation. Return only the transcript text.',
        _ => 'این فایل صوتی ممکن است فارسی، انگلیسی یا ترکیبی باشد. متن گفتار را دقیقاً رونویسی کن، زبان را خودکار تشخیص بده و واژه‌های انگلیسی داخل جملهٔ فارسی را به حروف لاتین نگه دار. فقط متن نهایی را برگردان.',
      };
      final body = {
        'contents': [
          {
            'parts': [
              {'text': prompt},
              {
                'inline_data': {
                  'mime_type': 'audio/wav',
                  'data': base64Encode(wav),
                }
              }
            ]
          }
        ],
        'generationConfig': {'temperature': 0.0},
      };
      final uri = Uri.parse('${cfg.resolvedBase}/v1beta/models/$model:generateContent')
          .replace(queryParameters: {'key': cfg.apiKey});
      final res = await client
          .post(uri, headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(const Duration(seconds: 150));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'رونویسی');
      }
      final json = _decodeObject(res.body, cfg, 'رونویسی');
      final text = _geminiText(json);
      if (text.trim().isEmpty) {
        throw const CloudException('سرویس ابری متنی برنگرداند');
      }
      return text;
    } finally {
      _close(client);
    }
  }

  String _geminiText(Map<String, dynamic> json) {
    final candidates = json['candidates'];
    if (candidates is List) {
      for (final c in candidates) {
        if (c is! Map) continue;
        final content = c['content'];
        if (content is! Map) continue;
        final parts = content['parts'];
        if (parts is! List) continue;
        final sb = StringBuffer();
        for (final p in parts) {
          if (p is Map && p['text'] != null) sb.write(p['text']);
        }
        if (sb.isNotEmpty) return sb.toString();
      }
    }
    return '';
  }

  /// Chat/LLM call used for meeting summaries and translation.
  /// v1.6.0 «فارسی بگو، انگلیسی تحویل بگیر»: Whisper `/audio/translations`
  /// translates spoken audio directly to English (OpenAI/Groq/OpenAI-compatible).
  Future<InferenceResult> translateAudio(
    CloudConfig cfg,
    Float32List samples, {
    String language = 'fa',
    String fileName = 'voiceaccept.wav',
  }) async {
    if (samples.isEmpty) return const InferenceResult(text: '');
    if (cfg.apiKey.trim().isEmpty) {
      throw const CloudException('کلید API این ارائه‌دهنده ذخیره نشده است', retryable: false);
    }
    if (cfg.model.trim().isEmpty) {
      throw const CloudException('مدل ابری انتخاب نشده است', retryable: false);
    }
    final wav = WavCodec.encodeWav16(samples);
    final stopwatch = Stopwatch()..start();
    final client = _client();
    try {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('${cfg.resolvedBase}/audio/translations'),
      );
      req.headers['Authorization'] = 'Bearer ${cfg.apiKey}';
      req.fields['model'] = cfg.model.trim();
      req.fields['response_format'] = 'json';
      if (language.isNotEmpty) req.fields['language'] = language;
      req.files.add(http.MultipartFile.fromBytes('file', wav, filename: fileName));
      final streamed = await client.send(req).timeout(const Duration(seconds: 120));
      final res = await http.Response.fromStream(streamed);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'ترجمهٔ صوتی');
      }
      final json = _decodeObject(res.body, cfg, 'ترجمهٔ صوتی');
      final text = (json['text'] ?? json['transcript'] ?? '').toString().trim();
      if (text.isEmpty) {
        throw const CloudException('سرویس ابری متن ترجمه‌شده‌ای برنگرداند');
      }
      stopwatch.stop();
      return InferenceResult(
        text: text,
        language: 'en',
        elapsedMs: stopwatch.elapsedMilliseconds,
        audioMs: (samples.length * 1000 / 16000).round(),
      );
    } on CloudException {
      rethrow;
    } catch (e) {
      throw _networkError(e, cfg);
    } finally {
      _close(client);
    }
  }

  /// v1.6.0: translates already-transcribed Persian text to English via chat.
  Future<String> translateTextToEnglish(CloudConfig chatCfg, String persianText) async {
    final trimmed = persianText.trim();
    if (trimmed.isEmpty) return '';
    final out = await chat(
      chatCfg,
      'You are a professional translator. Translate the user\'s Persian transcript to natural, accurate English. '
          'Keep proper nouns, technical terms and any English words exactly as they are. '
          'Return ONLY the translated English text, with no explanations or quotes.',
      trimmed,
    );
    return out.trim();
  }

  Future<String> chat(CloudConfig cfg, String systemPrompt, String userPrompt) async {
    if (cfg.apiKey.trim().isEmpty) {
      throw const CloudException('کلید API این ارائه‌دهنده ذخیره نشده است', retryable: false);
    }
    if (!cfg.info.supportsChat) {
      throw CloudException(
        'ارائه‌دهندهٔ ${cfg.info.labelFa} برای خلاصه‌سازی/ترجمه پشتیبانی چت ندارد',
        detail: 'برای این قابلیت در مرکز مدل → آنلاین یک ارائه‌دهندهٔ OpenAI/Groq/Gemini انتخاب کنید.',
        retryable: false,
      );
    }
    if (cfg.model.trim().isEmpty) {
      throw const CloudException('مدل خلاصه/ترجمه انتخاب نشده است', retryable: false);
    }
    final client = _client();
    try {
      if (cfg.providerId == 'gemini') {
        final model = cfg.model.trim().replaceFirst(RegExp(r'^models/'), '');
        final uri = Uri.parse('${cfg.resolvedBase}/v1beta/models/$model:generateContent')
            .replace(queryParameters: {'key': cfg.apiKey});
        final res = await client
            .post(uri,
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'contents': [
                    {
                      'parts': [
                        {'text': '$systemPrompt\n\n$userPrompt'}
                      ]
                    }
                  ],
                  'generationConfig': {'temperature': 0.2},
                }))
            .timeout(const Duration(seconds: 90));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw _statusError(res.statusCode, res.body, cfg, 'خلاصه/ترجمه');
        }
        final json = _decodeObject(res.body, cfg, 'خلاصه/ترجمه');
        final text = _geminiText(json);
        if (text.trim().isEmpty) throw const CloudException('پاسخ سرویس ابری خالی بود');
        return text.trim();
      }
      final uri = Uri.parse('${cfg.resolvedBase}/chat/completions');
      final res = await client
          .post(uri,
              headers: {
                'Authorization': 'Bearer ${cfg.apiKey}',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'model': cfg.model.trim(),
                'temperature': 0.2,
                'messages': [
                  {'role': 'system', 'content': systemPrompt},
                  {'role': 'user', 'content': userPrompt},
                ],
              }))
          .timeout(const Duration(seconds: 90));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _statusError(res.statusCode, res.body, cfg, 'خلاصه/ترجمه');
      }
      final json = _decodeObject(res.body, cfg, 'خلاصه/ترجمه');
      final choices = json['choices'];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final msg = (choices.first as Map)['message'];
        if (msg is Map && msg['content'] != null) {
          final text = msg['content'].toString().trim();
          if (text.isNotEmpty) return text;
        }
      }
      throw const CloudException('پاسخ سرویس ابری خالی بود');
    } on CloudException {
      rethrow;
    } catch (e) {
      throw _networkError(e, cfg);
    } finally {
      _close(client);
    }
  }
}
