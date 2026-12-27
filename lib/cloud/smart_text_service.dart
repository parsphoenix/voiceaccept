import 'dart:convert';
import 'dart:typed_data';

import '../post_processing/action_extractor.dart';
import '../post_processing/meeting_summarizer.dart';
import '../post_processing/speaker_diarization.dart';
import '../storage/models.dart';
import 'bilingual_polish.dart';
import 'cloud_engine.dart';
import 'cloud_models.dart';

class TextActionResult {
  final String text;
  final bool usedCloud;
  final String notice;

  const TextActionResult({required this.text, this.usedCloud = false, this.notice = ''});
}

/// Meeting summary + translation facade: cloud chat when configured, honest
/// offline extractive summary otherwise, and an explicit offline notice for
/// translation (no translation model is bundled).
class SmartTextService {
  final CloudService cloud;

  SmartTextService({CloudService? cloud}) : cloud = cloud ?? CloudService();

  static bool _usable(CloudConfig? c) =>
      c != null && c.apiKey.trim().isNotEmpty && c.model.trim().isNotEmpty && c.info.supportsChat;

  Future<TextActionResult> summarize(String text, CloudConfig? chatConfig) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TextActionResult(text: '', notice: 'متنی برای خلاصه‌سازی وجود ندارد');
    }
    if (_usable(chatConfig)) {
      try {
        final out = await cloud.chat(
          chatConfig!,
          'تو دستیار جلسه هستی. متن رونویسی را به فارسی خلاصه کن. '
              'خروجی را در دو بخش کوتاه بنویس: «خلاصهٔ جلسه» به صورت چند نکتهٔ فشرده، و در صورت وجود «اقدامات» با فهرست کارهایی که باید انجام شوند. '
              'چیزی به متن اضافه نکن و اگر اقدام مشخصی نبود آن بخش را حذف کن. فقط خروجی نهایی را برگردان.',
          trimmed,
        );
        if (out.trim().isNotEmpty) {
          return TextActionResult(text: out.trim(), usedCloud: true);
        }
      } catch (e) {
        final reason = e is CloudException ? e.message : 'خطای سرویس ابری';
        final local = MeetingSummarizer.summarize(trimmed).toEditableText();
        return TextActionResult(
          text: local,
          usedCloud: false,
          notice: 'خلاصهٔ ابری انجام نشد ($reason)؛ خلاصهٔ آفلاین ساخته شد.',
        );
      }
    }
    final local = MeetingSummarizer.summarize(trimmed).toEditableText();
    return TextActionResult(
      text: local,
      usedCloud: false,
      notice: 'کلید مدل ابری تنظیم نشده؛ خلاصهٔ استخراجی آفلاین ساخته شد.',
    );
  }

  Future<TextActionResult> translate(
    String text, {
    required String target, // 'en' | 'fa'
    CloudConfig? chatConfig,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TextActionResult(text: '', notice: 'متنی برای ترجمه وجود ندارد');
    }
    if (!_usable(chatConfig)) {
      throw const CloudException(
        'ترجمهٔ زنده به مدل ابری نیاز دارد',
        detail: 'ترجمه در حالت آفلاین در برنامه بسته‌بندی نشده است. از مرکز مدل → آنلاین کلید OpenAI/Groq/Gemini را وارد و مدل خلاصه/ترجمه را انتخاب کنید.',
        retryable: false,
      );
    }
    final targetName = target == 'en' ? 'انگلیسی' : 'فارسی';
    final out = await cloud.chat(
      chatConfig!,
      'تو یک مترجم حرفه‌ای هستی. متن کاربر را به $targetName روان و دقیق ترجمه کن. '
          'نام‌ها، اصطلاحات فنی و واژه‌های انگلیسی را در صورت نیاز حفظ کن. فقط متن ترجمه‌شده را برگردان، بدون توضیح.',
      trimmed,
    );
    if (out.trim().isEmpty) {
      throw const CloudException('سرویس ابری ترجمه‌ای برنگرداند');
    }
    return TextActionResult(text: out.trim(), usedCloud: true);
  }

  /// v1.6.0 «کارها و قرارها»: LLM extraction when a cloud chat is configured,
  /// otherwise (or on failure) the local Persian heuristic extractor.
  Future<({List<ExtractedAction> actions, bool usedCloud, String notice})> extractActions(
    String text,
    CloudConfig? chatConfig, {
    DateTime? now,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return (actions: const <ExtractedAction>[], usedCloud: false, notice: 'متنی برای بررسی وجود ندارد');
    if (_usable(chatConfig)) {
      try {
        final out = await cloud.chat(
          chatConfig!,
          'You extract action items and appointments from a Persian transcript. '
              'Return ONLY a JSON array. Each element: {"text": string (the Persian sentence), '
              '"kind": "task" or "appointment", "dueText": string or null, '
              '"dueIso": ISO-8601 local date-time string or null, "hasTime": boolean}. '
              'Use the current date-time given by the user to resolve relative dates (فردا، پنجشنبه، ساعت ده). '
              'If there is nothing, return []. No commentary.',
          'Now: ${(now ?? DateTime.now()).toIso8601String()}\n\n$trimmed',
        );
        final parsed = _parseActionsJson(out);
        if (parsed != null && parsed.isNotEmpty) {
          return (actions: parsed, usedCloud: true, notice: 'با مدل آنلاین استخراج شد');
        }
      } catch (e) {
        final reason = e is CloudException ? e.message : 'خطای سرویس ابری';
        final local = ActionExtractor.extract(trimmed, now: now);
        return (actions: local, usedCloud: false, notice: 'استخراج ابری انجام نشد ($reason)؛ استخراج محلی ساخته شد.');
      }
    }
    final local = ActionExtractor.extract(trimmed, now: now);
    return (
      actions: local,
      usedCloud: false,
      notice: local.isEmpty ? 'کار یا قراری پیدا نشد' : 'با استخراج محلی فارسی ساخته شد',
    );
  }

  /// v1.6.0 «تشخیص گوینده»: LLM labeling when cloud chat is configured, else
  /// the honest offline heuristic from [SpeakerDiarizer].
  Future<({String text, bool usedCloud, String notice})> diarize(
    String text,
    CloudConfig? chatConfig, {
    List<StoredTimedSegment> segments = const [],
    Float32List? audio,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return (text: '', usedCloud: false, notice: 'متنی برای تشخیص گوینده وجود ندارد');
    if (_usable(chatConfig)) {
      try {
        final out = await cloud.chat(
          chatConfig!,
          'You are labeling who speaks each sentence of this Persian transcript. '
              'Use «نفر ۱:» and «نفر ۲:» at the start of lines and merge consecutive lines of the same speaker. '
              'Do not change the text. If it is clearly one speaker, output «نفر ۱: ...». Return only the labeled transcript.',
          trimmed,
        );
        if (out.trim().isNotEmpty && out.contains('نفر')) {
          return (text: out.trim(), usedCloud: true, notice: 'با مدل آنلاین تشخیص داده شد');
        }
      } catch (e) {
        final reason = e is CloudException ? e.message : 'خطای سرویس ابری';
        final local = SpeakerDiarizer.diarizeText(trimmed, segments: segments, audio: audio);
        return (
          text: local,
          usedCloud: false,
          notice: 'تشخیص ابری انجام نشد ($reason)؛ تشخیص آفلاین (تقریبی بر اساس صدا و مکث) نمایش داده شد.',
        );
      }
    }
    final local = SpeakerDiarizer.diarizeText(trimmed, segments: segments, audio: audio);
    return (
      text: local,
      usedCloud: false,
      notice: 'تشخیص گویندهٔ آفلاین تقریبی است (بر اساس زیر و بمی صدا، انرژی و مکث‌ها) و وقتی صدای دو نفر و مکث بین نوبت‌ها واضح باشد بهتر عمل می‌کند.',
    );
  }

  /// v1.7.0 — optional bilingual second pass (cloud chat): keeps Persian
  /// verbatim and restores spoken English words written in Persian script back
  /// to Latin spelling. When no usable chat config exists (or on failure) the
  /// original text is returned untouched with an honest notice.
  Future<TextActionResult> polishBilingual(String text, CloudConfig? chatConfig) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TextActionResult(text: '', notice: 'متنی برای اصلاح نهایی وجود ندارد');
    }
    if (!_usable(chatConfig)) {
      return TextActionResult(text: trimmed, usedCloud: false, notice: BilingualPolish.noCloudNotice);
    }
    try {
      final out = await cloud.chat(
        chatConfig!,
        BilingualPolish.systemPrompt,
        BilingualPolish.buildUserMessage(trimmed),
      );
      final accepted = BilingualPolish.acceptResult(trimmed, _stripFence(out));
      if (accepted == trimmed) {
        final outTrim = _stripFence(out).trim();
        final rejected = outTrim.isNotEmpty && outTrim != trimmed;
        return TextActionResult(
          text: trimmed,
          usedCloud: false,
          notice: rejected ? BilingualPolish.rejectedNotice : BilingualPolish.unchangedNotice,
        );
      }
      return TextActionResult(text: accepted, usedCloud: true, notice: BilingualPolish.changedNotice);
    } catch (e) {
      final reason = e is CloudException ? e.message : 'خطای سرویس ابری';
      return TextActionResult(
        text: trimmed,
        usedCloud: false,
        notice: 'اصلاح نهایی آنلاین انجام نشد ($reason)؛ متن اصلی حفظ شد.',
      );
    }
  }

  static String _stripFence(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      final firstNl = s.indexOf('\n');
      if (firstNl >= 0) s = s.substring(firstNl + 1);
      if (s.endsWith('```')) s = s.substring(0, s.length - 3);
      s = s.trim();
    }
    return s;
  }

  static List<ExtractedAction>? _parseActionsJson(String raw) {
    var s = raw.trim();
    if (s.startsWith('```')) {
      final firstNl = s.indexOf('\n');
      if (firstNl >= 0) s = s.substring(firstNl + 1);
      if (s.endsWith('```')) s = s.substring(0, s.length - 3);
      s = s.trim();
    }
    final start = s.indexOf('[');
    final end = s.lastIndexOf(']');
    if (start < 0 || end <= start) return null;
    try {
      final decoded = jsonDecode(s.substring(start, end + 1));
      if (decoded is! List) return null;
      final out = <ExtractedAction>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final m = item.cast<String, Object?>();
        final text = (m['text'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        DateTime? due;
        final iso = m['dueIso']?.toString();
        if (iso != null && iso.trim().isNotEmpty) {
          due = DateTime.tryParse(iso.trim());
        }
        out.add(ExtractedAction(
          text: text,
          kind: (m['kind'] ?? '').toString() == 'appointment' ? ActionKind.appointment : ActionKind.task,
          dueText: m['dueText']?.toString(),
          due: due,
          hasTime: m['hasTime'] == true,
          fromCloud: true,
        ));
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}
