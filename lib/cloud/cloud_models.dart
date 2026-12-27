/// Cloud speech-to-text / chat provider metadata and helpers (v1.4.0).
library;

class CloudProviderInfo {
  final String id;
  final String labelFa;
  final String defaultBaseUrl;
  final bool supportsChat;
  final bool supportsModelList;
  final String defaultChatModel;
  final String keyHint;
  final String noteFa;

  const CloudProviderInfo({
    required this.id,
    required this.labelFa,
    required this.defaultBaseUrl,
    required this.supportsChat,
    this.supportsModelList = true,
    this.defaultChatModel = '',
    this.keyHint = '',
    this.noteFa = '',
  });

  static const List<CloudProviderInfo> all = [
    CloudProviderInfo(
      id: 'openai',
      labelFa: 'OpenAI',
      defaultBaseUrl: 'https://api.openai.com/v1',
      supportsChat: true,
      defaultChatModel: 'gpt-4o-mini',
      keyHint: 'sk-…',
      noteFa: 'Whisper API و مدل‌های gpt-4o-transcribe؛ خلاصه/ترجمه با مدل‌های چت OpenAI.',
    ),
    CloudProviderInfo(
      id: 'groq',
      labelFa: 'Groq',
      defaultBaseUrl: 'https://api.groq.com/openai/v1',
      supportsChat: true,
      defaultChatModel: 'llama-3.3-70b-versatile',
      keyHint: 'gsk_…',
      noteFa: 'Whisper بزرگ Groq با سرعت بالا؛ خلاصه/ترجمه با مدل‌های چت Groq.',
    ),
    CloudProviderInfo(
      id: 'deepgram',
      labelFa: 'Deepgram',
      defaultBaseUrl: 'https://api.deepgram.com',
      supportsChat: false,
      keyHint: 'توکن Deepgram',
      noteFa: 'مدل‌های Nova/Whisper با تشخیص خودکار زبان. برای خلاصه/ترجمه به OpenAI/Groq/Gemini نیاز است.',
    ),
    CloudProviderInfo(
      id: 'gemini',
      labelFa: 'Google Gemini',
      defaultBaseUrl: 'https://generativelanguage.googleapis.com',
      supportsChat: true,
      defaultChatModel: 'gemini-2.5-flash',
      keyHint: 'AIza…',
      noteFa: 'رونویسی فایل صوتی و خلاصه/ترجمه با مدل‌های Gemini دارای generateContent.',
    ),
    CloudProviderInfo(
      id: 'custom',
      labelFa: 'سفارشی (OpenAI-compatible)',
      defaultBaseUrl: '',
      supportsChat: true,
      defaultChatModel: '',
      keyHint: 'کلید API سرویس شما',
      noteFa: 'آدرس پایه مانند https://example.com/v1 — مسیر /audio/transcriptions و /chat/completions استفاده می‌شود.',
    ),
  ];

  static CloudProviderInfo byId(String id) {
    for (final p in all) {
      if (p.id == id) return p;
    }
    return all.first;
  }

  static CloudProviderInfo? chatProviderFor(String id) {
    for (final p in all) {
      if (p.id == id && p.supportsChat) return p;
    }
    return null;
  }
}

/// Runtime configuration for one cloud provider/model. [apiKey] is only held
/// in memory for the duration of a request and is never logged.
class CloudConfig {
  final String providerId;
  final String apiKey;
  final String baseUrl;
  final String model;

  const CloudConfig({
    required this.providerId,
    required this.apiKey,
    this.baseUrl = '',
    this.model = '',
  });

  CloudProviderInfo get info => CloudProviderInfo.byId(providerId);

  String get resolvedBase {
    final raw = baseUrl.trim().isEmpty ? info.defaultBaseUrl : baseUrl.trim();
    var b = raw;
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (providerId == 'custom' && b.isNotEmpty && !b.endsWith('/v1')) {
      b = '$b/v1';
    }
    return b;
  }

  bool get isCustom => providerId == 'custom';

  CloudConfig copyWith({String? providerId, String? apiKey, String? baseUrl, String? model}) =>
      CloudConfig(
        providerId: providerId ?? this.providerId,
        apiKey: apiKey ?? this.apiKey,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
      );

  /// Stable id used for an [InstalledModel] row backed by the cloud.
  String get modelRowId => 'cloud:$providerId:$model';

  static String modelRowIdFor(String providerId, String model) => 'cloud:$providerId:$model';

  static ({String providerId, String model})? parseModelRowId(String id) {
    if (!id.startsWith('cloud:')) return null;
    final rest = id.substring(6);
    final idx = rest.indexOf(':');
    if (idx <= 0 || idx >= rest.length - 1) return null;
    return (providerId: rest.substring(0, idx), model: rest.substring(idx + 1));
  }
}

class CloudModel {
  final String id;
  final String displayName;
  final String providerId;
  final String owner;

  const CloudModel({
    required this.id,
    required this.displayName,
    required this.providerId,
    this.owner = '',
  });

  @override
  bool operator ==(Object other) =>
      other is CloudModel && other.id == id && other.providerId == providerId;

  @override
  int get hashCode => Object.hash(providerId, id);
}
