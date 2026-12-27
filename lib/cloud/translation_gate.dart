/// Availability logic for «فارسی بگو، انگلیسی تحویل بگیر» (v1.6.0).
///
/// Pure and unit-testable: the UI and the dictation controller both use this
/// gate to decide whether Persian→English dictation can run, and to show the
/// honest Persian notice when no cloud provider is configured (offline
/// translation is not bundled in the app).
class TranslationSupport {
  final bool available;

  /// Cloud speech-to-text (Whisper `/audio/translations`) can translate the
  /// recorded audio directly.
  final bool audioTranslation;

  /// Cloud chat model is configured and can translate the transcribed text.
  final bool chatTranslation;

  final String notice;

  const TranslationSupport({
    required this.available,
    this.audioTranslation = false,
    this.chatTranslation = false,
    this.notice = '',
  });
}

class TranslationGate {
  TranslationGate._();

  static const String offlineNotice =
      'برای ترجمهٔ مستقیم فارسی به انگلیسی یک مدل آنلاین تنظیم کنید: مرکز مدل ← آنلاین، کلید OpenAI/Groq/Gemini را وارد و مدل رونویسی/چت را انتخاب کنید.';

  static const String partialNotice =
      'ترجمهٔ مستقیم در دسترس بود اما متن ترجمه‌شده خالی برگشت؛ متن فارسی ذخیره شد.';

  /// Providers whose OpenAI-compatible endpoint exposes `/audio/translations`.
  static bool supportsAudioTranslation(String providerId) {
    final p = providerId.trim().toLowerCase();
    return p == 'openai' || p == 'groq' || p == 'custom';
  }

  /// Whether a model id looks like a Whisper model that can translate audio.
  static bool isWhisperLikeModel(String model) {
    final m = model.trim().toLowerCase();
    return m.contains('whisper') || m == 'whisper-1';
  }

  static TranslationSupport evaluate({
    required bool hasCloudSttKey,
    required bool hasChatKey,
    required bool sttSupportsAudioTranslation,
  }) {
    final audio = hasCloudSttKey && sttSupportsAudioTranslation;
    final chat = hasChatKey;
    if (audio || chat) {
      return TranslationSupport(
        available: true,
        audioTranslation: audio,
        chatTranslation: chat,
      );
    }
    return const TranslationSupport(available: false, notice: offlineNotice);
  }
}
