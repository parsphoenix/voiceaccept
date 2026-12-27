import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_exception.dart';

/// Optional "Smart Rewrite" refiner that talks to an OpenAI-compatible local
/// endpoint (Ollama: http://127.0.0.1:11434/v1, LM Studio: .../v1).
class LlmRefiner {
  final String endpoint; // base such as http://127.0.0.1:11434/v1
  final String model;
  final String tone; // neutral | formal | casual | code
  final String promptExtra;
  final String proxyUrl;

  LlmRefiner({
    required this.endpoint,
    required this.model,
    this.tone = 'neutral',
    this.promptExtra = '',
    this.proxyUrl = '',
  });

  static const Map<String, String> _toneInstructions = {
    'neutral': 'متن را روان و با نگارش درست فارسی بنویس.',
    'formal': 'متن را رسمی و اداری بازنویسی کن (مناسب ایمیل و مکاتبه).',
    'casual': 'متن را خودمانی و دوستانه بازنویسی کن (مناسب چت).',
    'code': 'متن را برای محیط برنامه‌نویسی مرتب کن؛ نام فایل‌ها و کدها را دست‌نخورده نگه دار.',
  };

  String get systemPrompt {
    final toneLine = _toneInstructions[tone] ?? _toneInstructions['neutral']!;
    return 'تو یک ویراستار گفتار فارسی هستی. '
        '$toneLine '
        'قواعد مهم: ۱) همهٔ واژه‌های انگلیسی و اصطلاحات فنی را دقیقاً به همان شکل لاتین حفظ کن و ترجمه نکن. '
        '۲) خودتصحیح‌های وسط جمله («نه منظورم»، «ببخشید») را حذف کن. '
        '۳) معنا را تغییر نده و چیزی اضافه نکن. '
        '۴) فقط متن نهایی را برگردان، بدون توضیح. '
        '${promptExtra.trim()}';
  }

  Future<bool> ping({Duration timeout = const Duration(seconds: 3)}) async {
    final client = _client(timeout);
    try {
      final uri = Uri.parse('${_base()}/models');
      final req = await client.getUrl(uri);
      final res = await req.close();
      await res.drain<void>();
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> refine(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    if (model.trim().isEmpty) {
      throw AppException('مدل بازنویسی تنظیم نشده است', detail: 'نام مدل LLM محلی را در تنظیمات وارد کنید');
    }
    final client = _client(const Duration(seconds: 60));
    try {
      final uri = Uri.parse('${_base()}/chat/completions');
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'model': model.trim(),
        'temperature': 0.2,
        'stream': false,
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': trimmed},
        ],
      })));
      final res = await req.close();
      final body = await utf8.decoder.bind(res).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw AppException('پاسخ خطا از سرویس بازنویسی', detail: 'HTTP ${res.statusCode}: ${body.trim()}');
      }
      final decoded = jsonDecode(body);
      final content = decoded?['choices']?[0]?['message']?['content'];
      if (content is String && content.trim().isNotEmpty) return content.trim();
      throw AppException('پاسخ سرویس بازنویسی خالی بود');
    } on AppException {
      rethrow;
    } catch (e) {
      throw AppException('اتصال به سرویس بازنویسی محلی ناموفق بود',
          detail: '$endpoint — $e');
    } finally {
      client.close(force: true);
    }
  }

  String _base() {
    var e = endpoint.trim();
    while (e.endsWith('/')) {
      e = e.substring(0, e.length - 1);
    }
    if (!e.endsWith('/v1')) e = '$e/v1';
    return e;
  }

  HttpClient _client(Duration timeout) {
    final client = HttpClient()..connectionTimeout = timeout;
    final proxy = proxyUrl.trim();
    if (proxy.isNotEmpty) {
      client.findProxy = (uri) {
        var p = proxy;
        if (p.startsWith('http://')) p = p.substring(7);
        if (p.startsWith('socks5://')) p = 'SOCKS5 ${p.substring(9)}';
        return 'PROXY $p';
      };
    }
    return client;
  }
}
