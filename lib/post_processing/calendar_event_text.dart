import '../core/formatting.dart';
import 'action_extractor.dart';

/// Builds a plain-text calendar event for the desktop fallback of
/// «افزودن به تقویم».
///
/// Android opens `ACTION_INSERT` directly; desktop systems have no single
/// cross-platform calendar intent, so the structured event is copied to the
/// clipboard with a clear confirmation and can be pasted into any calendar
/// app.
class CalendarEventText {
  CalendarEventText._();

  static String format(ExtractedAction action, {DateTime? now}) {
    final base = now ?? DateTime.now();
    final due = action.due ?? DateTime(base.year, base.month, base.day, 9);
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${due.year}/${two(due.month)}/${two(due.day)}';
    final hasExplicitTime = action.due != null && action.hasTime;
    final time = hasExplicitTime
        ? '${two(due.hour)}:${two(due.minute)}'
        : (action.due != null ? 'تمام روز' : '${two(due.hour)}:${two(due.minute)}');
    final kind = action.kind == ActionKind.appointment ? 'قرار' : 'کار';
    final lines = <String>[
      'عنوان: ${action.text.trim().isEmpty ? 'بدون عنوان' : action.text.trim()}',
      'نوع: $kind',
      'تاریخ: ${Fmt.persianDigits(date)}',
      'ساعت: ${Fmt.persianDigits(time)}',
      if (action.dueText != null && action.dueText!.trim().isNotEmpty)
        'زمان گفته‌شده در متن: ${action.dueText!.trim()}',
      'یادداشت: از VoiceAccept',
    ];
    return lines.join('\n');
  }
}
