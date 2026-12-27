/// Small formatting helpers (bytes, durations, Persian digits, relative time).
library;

class Fmt {
  Fmt._();

  static String bytes(int value) {
    if (value < 1024) return '$value B';
    final kb = value / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
    final mb = kb / 1024;
    if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
    final gb = mb / 1024;
    return '${gb.toStringAsFixed(2)} GB';
  }

  static String speed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 KB/s';
    return '${bytes(bytesPerSecond.round())}/s';
  }

  static String duration(int ms) {
    final totalSeconds = (ms / 1000).round();
    final m = totalSeconds ~/ 60;
    final s = totalSeconds % 60;
    if (m == 0) return '$s ثانیه';
    return '$m:$s'.padLeft(4, '0');
  }

  static String clock(int ms) {
    final totalSeconds = ms ~/ 1000;
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Zero-padded `HH:MM:SS` clock used by the player / file progress.
  static String hms(int ms) {
    final totalSeconds = ms < 0 ? 0 : ms ~/ 1000;
    final h = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
    final m = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static int wordCount(String text) {
    final t = text.trim();
    if (t.isEmpty) return 0;
    return t.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  }

  static String percent(double progress) => '${(progress.clamp(0.0, 1.0) * 100).round()}٪';

  static String eta(int seconds) {
    if (seconds <= 0) return '—';
    if (seconds < 60) return '$seconds ث';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')} دقیقه';
  }

  static String persianDigits(String input) {
    const latin = '0123456789';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    final out = StringBuffer();
    for (final ch in input.split('')) {
      final i = latin.indexOf(ch);
      out.write(i >= 0 ? persian[i] : ch);
    }
    return out.toString();
  }

  static String dateTimeFa(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int n) => n.toString().padLeft(2, '0');
    return persianDigits('${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}');
  }

  /// Compact `HH:MM` time of day in Persian digits (History card timestamp).
  static String timeOfDayFa(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int n) => n.toString().padLeft(2, '0');
    return persianDigits('${two(d.hour)}:${two(d.minute)}');
  }

  static String timeAgoFa(int millis, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final diff = ref.difference(DateTime.fromMillisecondsSinceEpoch(millis));
    if (diff.inSeconds < 60) return 'همین الآن';
    if (diff.inMinutes < 60) return '${diff.inMinutes} دقیقه پیش';
    if (diff.inHours < 24) return '${diff.inHours} ساعت پیش';
    if (diff.inDays < 30) return '${diff.inDays} روز پیش';
    return dateTimeFa(millis);
  }
}
