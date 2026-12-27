import 'smart_formatting.dart';

enum ActionKind { task, appointment }

/// One extracted to-do / appointment (v1.6.0 «کارها و قرارها»).
class ExtractedAction {
  final String text;
  final ActionKind kind;
  final String? dueText;
  final DateTime? due; // local time; 09:00 when no explicit time
  final bool hasTime;
  final bool fromCloud;

  const ExtractedAction({
    required this.text,
    this.kind = ActionKind.task,
    this.dueText,
    this.due,
    this.hasTime = false,
    this.fromCloud = false,
  });

  Map<String, Object?> toJson() => {
        'text': text,
        'kind': kind.name,
        if (dueText != null) 'dueText': dueText,
        if (due != null) 'dueMs': due!.millisecondsSinceEpoch,
        'hasTime': hasTime,
        'fromCloud': fromCloud,
      };

  factory ExtractedAction.fromJson(Map<String, Object?> json) {
    final dueMs = (json['dueMs'] as num?)?.toInt();
    return ExtractedAction(
      text: (json['text'] as String? ?? '').trim(),
      kind: (json['kind'] as String? ?? '') == 'appointment' ? ActionKind.appointment : ActionKind.task,
      dueText: json['dueText'] as String?,
      due: dueMs == null ? null : DateTime.fromMillisecondsSinceEpoch(dueMs),
      hasTime: json['hasTime'] == true,
      fromCloud: json['fromCloud'] == true,
    );
  }
}

/// Persian-aware heuristic extractor for action items and appointments
/// (v1.6.0). Works fully offline; a cloud LLM can refine the result when a
/// cloud provider is configured (see SmartTextService.extractActions).
///
/// It detects sentences with task/appointment cues («باید»، «زنگ بزن»،
/// «یادم نره»، «جلسه»، «قرار»، …) and resolves simple Persian date/time
/// expressions relative to [now]: امروز / فردا / پس‌فردا، weekdays، Persian
/// calendar dates («۲۷ آذر»، «پنجم دی») and clock times («ساعت ده»،
/// «ساعت سه و نیم»).
class ActionExtractor {
  ActionExtractor._();

  static const List<String> _taskCues = [
    'باید',
    'لازمه',
    'لازم است',
    'یادم نره',
    'یادآوری',
    'انجام بدم',
    'انجام بدهم',
    'تماس بگیر',
    'زنگ بزن',
    'زنگ بزنم',
    'بفرست',
    'بفرستم',
    'بخرم',
    'پیگیری',
    'چک کن',
    'چک کنم',
    'آماده کن',
    'تمام کن',
    'تموم کن',
    'بپرداز',
    'پرداخت کن',
    'نصب کن',
    'بگیر',
    'بگیرم',
    'دونش کن',
    'ارسال کن',
  ];

  static const List<String> _appointmentCues = [
    'جلسه',
    'قرار',
    'ملاقات',
    'نوبت',
    'وقت دارم',
    'مصاحبه',
    'سخنرانی',
    'سفر',
    'پرواز',
    'می‌بینمت',
    'می بینمت',
    'دیدار',
  ];


  static const List<String> _jalaliMonths = [
    'فروردین',
    'اردیبهشت',
    'خرداد',
    'تیر',
    'مرداد',
    'شهریور',
    'مهر',
    'آبان',
    'آذر',
    'دی',
    'بهمن',
    'اسفند',
  ];

  static const Map<String, int> _ordinalSpecials = {'اول': 1, 'یکم': 1, 'دوم': 2, 'سوم': 3};

  /// Extracts actions and appointments from [text].
  static List<ExtractedAction> extract(String text, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    final out = <ExtractedAction>[];
    final seen = <String>{};
    for (final sentence in splitSentences(text)) {
      final s = sentence.trim();
      if (s.isEmpty || s.length < 3) continue;
      final kind = _classify(s);
      if (kind == null) continue;
      final key = s.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
      if (!seen.add(key)) continue;
      final dueInfo = _dateTimeFrom(s, ref);
      out.add(ExtractedAction(
        text: s,
        kind: kind,
        due: dueInfo.due,
        dueText: dueInfo.dueText,
        hasTime: dueInfo.hasTime,
      ));
    }
    return out;
  }

  static List<String> splitSentences(String text) {
    final out = <String>[];
    for (final block in text.split(RegExp(r'\n+'))) {
      for (final s in block.split(RegExp(r'(?<=[.!?؟…])\s+'))) {
        final t = s.trim();
        if (t.isNotEmpty) out.add(t);
      }
    }
    return out;
  }

  static ActionKind? _classify(String s) {
    for (final c in _appointmentCues) {
      if (s.contains(c)) return ActionKind.appointment;
    }
    for (final c in _taskCues) {
      if (s.contains(c)) return ActionKind.task;
    }
    return null;
  }

  static String _norm(String s) => SmartFormatter.normalizeDigits(s).replaceAll('\u200C', '').replaceAll('ي', 'ی').replaceAll('ك', 'ک');

  static ({int hour, int minute})? _timeFromSentence(String s) {
    // SmartFormatter turns «ساعت ده» / «ساعت سه و نیم» into «ساعت ۱۰:۰۰» / «ساعت ۳:۳۰».
    final formatted = SmartFormatter.apply(s);
    final m = RegExp(r'ساعت\s+([۰-۹0-9]{1,2}):([۰-۹0-9]{2})').firstMatch(formatted);
    if (m == null) return null;
    final h = int.tryParse(SmartFormatter.normalizeDigits(m.group(1)!));
    final mi = int.tryParse(SmartFormatter.normalizeDigits(m.group(2)!));
    if (h == null || mi == null || h > 24 || mi > 59) return null;
    return (hour: h, minute: mi);
  }

  static ({DateTime? due, String? dueText, bool hasTime}) _dateTimeFrom(String s, DateTime now) {
    final time = _timeFromSentence(s);
    final date = _dateFromSentence(s, now);
    if (date == null && time == null) return (due: null, dueText: null, hasTime: false);
    final base = date ?? DateTime(now.year, now.month, now.day);
    final hour = time?.hour ?? 9;
    final minute = time?.minute ?? 0;
    final due = DateTime(base.year, base.month, base.day, hour, minute);
    return (due: due, dueText: s.trim(), hasTime: time != null);
  }

  static DateTime? _dateFromSentence(String s, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final n = _norm(s);
    if (n.contains('پس فردا') || n.contains('پس از فردا')) return today.add(const Duration(days: 2));
    if (n.contains('فردا')) return today.add(const Duration(days: 1));
    if (n.contains('امشب') || n.contains('امروز')) return today;

    // Weekday → next upcoming occurrence (today counts). Long names are checked
    // first and «شنبه» only as a whole word, so «پنجشنبه»/«یکشنبه» never match it.
    const weekdayPairs = <(String, int)>[
      ('پنجشنبه', DateTime.thursday),
      ('پنج شنبه', DateTime.thursday),
      ('چهارشنبه', DateTime.wednesday),
      ('سه شنبه', DateTime.tuesday),
      ('سهشنبه', DateTime.tuesday),
      ('یکشنبه', DateTime.sunday),
      ('دوشنبه', DateTime.monday),
      ('جمعه', DateTime.friday),
    ];
    for (final (name, wanted) in weekdayPairs) {
      if (n.contains(name)) {
        var diff = (wanted - today.weekday) % 7;
        if (diff < 0) diff += 7;
        return today.add(Duration(days: diff));
      }
    }
    final wordTokens = n.split(RegExp(r'[\s.,،؛!؟]+'));
    if (wordTokens.contains('شنبه')) {
      var diff = (DateTime.saturday - today.weekday) % 7;
      if (diff < 0) diff += 7;
      return today.add(Duration(days: diff));
    }

    // Persian calendar date: «۲۷ آذر» / «پنجم دی» / «۲۵ ام آذر».
    final tokens = n.split(RegExp(r'\s+'));
    for (var i = 0; i < tokens.length; i++) {
      final monthIdx = _jalaliMonths.indexOf(tokens[i].replaceAll(RegExp(r'[.,،؛]'), ''));
      if (monthIdx < 0) continue;
      final month = monthIdx + 1;
      final day = _dayBeforeMonth(tokens, i);
      if (day == null || day < 1 || day > 31) continue;
      final jToday = _jalaliOf(today);
      for (var addYear = 0; addYear <= 1; addYear++) {
        final jy = jToday.$1 + addYear;
        if (addYear == 1 && (month > jToday.$2)) continue;
        final g = jalaliToGregorian(jy, month, day);
        if (g == null) continue;
        final cand = DateTime(g.$1, g.$2, g.$3);
        if (!cand.isBefore(today)) return cand;
      }
    }
    return null;
  }

  static int? _dayBeforeMonth(List<String> tokens, int monthIndex) {
    final words = <String>[];
    for (var j = monthIndex - 1; j >= 0 && j >= monthIndex - 4; j--) {
      var t = tokens[j].replaceAll(RegExp(r'[.,،؛]'), '');
      if (t == 'ماه' || t == 'ام') continue;
      // ordinal → cardinal
      t = _ordinalToCardinal(t);
      if (t == 'و' || SmartFormatter.parseNumberSequence([t]) != null) {
        words.insert(0, t);
        // stop when we already have a complete day number
        final v = SmartFormatter.parseNumberSequence(words);
        if (v != null && v >= 1 && v <= 31) return v;
      } else {
        break;
      }
    }
    return null;
  }

  static String _ordinalToCardinal(String w) {
    final n = _norm(w);
    if (_ordinalSpecials.containsKey(n)) return _ordinalSpecials[n]!.toString();
    if (n.length > 1 && n.endsWith('م')) {
      final base = n.substring(0, n.length - 1);
      if (SmartFormatter.parseNumberSequence([base]) != null) return base;
    }
    return n;
  }

  // -------------------------------------------------------------------------
  // Jalali ↔ Gregorian (the standard jalaali algorithm, pure Dart)
  // -------------------------------------------------------------------------

  static const List<int> _jalBreaks = [
    -61, 9, 38, 199, 426, 686, 756, 818, 1111, 1181, 1210, 1635, 2060, 2097, 2192, 2262, 2324, 2394, 2456, 3178,
  ];

  static int _div(int a, int b) => a ~/ b;
  static int _mod(int a, int b) => a % b;

  static ({int leap, int gy, int march}) _jalCal(int jy) {
    final bl = _jalBreaks.length;
    final gy = jy + 621;
    var leapJ = -14;
    var jp = _jalBreaks[0];
    var jm = 0;
    var jump = 0;
    for (var i = 1; i < bl; i++) {
      jm = _jalBreaks[i];
      jump = jm - jp;
      if (jy < jm) break;
      leapJ = leapJ + _div(jump, 33) * 8 + _div(_mod(jump, 33), 4);
      jp = jm;
    }
    var n = jy - jp;
    leapJ = leapJ + _div(n, 33) * 8 + _div(_mod(n, 33) + 3, 4);
    if (_mod(jump, 33) == 4 && jump - n == 4) leapJ += 1;
    final leapG = _div(gy, 4) - _div((_div(gy, 100) + 1) * 3, 4) - 150;
    final march = 20 + leapJ - leapG;
    if (jump - n < 6) n = n - jump + _div(jump + 4, 33) * 33;
    var leap = _mod(_mod(n + 1, 33) - 1, 4);
    if (leap == -1) leap = 4;
    return (leap: leap, gy: gy, march: march);
  }

  static int _g2d(int gy, int gm, int gd) {
    var d = _div((gy + _div(gm - 8, 6) + 100100) * 1461, 4) +
        _div(153 * _mod(gm + 9, 12) + 2, 5) +
        gd -
        34840408;
    d = d - _div(_div(gy + 100100 + _div(gm - 8, 6), 100) * 3, 4) + 752;
    return d;
  }

  static (int, int, int) _d2g(int jdn) {
    var j = 4 * jdn + 139361631;
    j = j + _div(_div(4 * jdn + 183187720, 146097) * 3, 4) * 4 - 3908;
    final i = _div(_mod(j, 1461), 4) * 5 + 308;
    final gd = _div(_mod(i, 153), 5) + 1;
    final gm = _mod(_div(i, 153), 12) + 1;
    final gy = _div(j, 1461) - 100100 + _div(8 - gm, 6);
    return (gy, gm, gd);
  }

  static int _j2d(int jy, int jm, int jd) {
    final r = _jalCal(jy);
    return _g2d(r.gy, 3, r.march) + (jm - 1) * 31 - _div(jm, 7) * (jm - 7) + jd - 1;
  }

  static (int, int, int) _d2j(int jdn) {
    final gy = _d2g(jdn).$1;
    var jy = gy - 621;
    final r = _jalCal(jy);
    final jdn1f = _g2d(gy, 3, r.march);
    var k = jdn - jdn1f;
    if (k >= 0) {
      if (k <= 185) {
        return (jy, 1 + _div(k, 31), _mod(k, 31) + 1);
      }
      k -= 186;
    } else {
      jy -= 1;
      k += 179;
      if (r.leap == 1) k += 1;
    }
    return (jy, 7 + _div(k, 30), _mod(k, 30) + 1);
  }

  /// Gregorian [date] → (jy, jm, jd).
  static (int, int, int) _jalaliOf(DateTime date) {
    final jdn = _g2d(date.year, date.month, date.day);
    return _d2j(jdn);
  }

  /// Jalali date → Gregorian (y, m, d), or null when out of range.
  static (int, int, int)? jalaliToGregorian(int jy, int jm, int jd) {
    if (jm < 1 || jm > 12 || jd < 1 || jd > 31) return null;
    final jdn = _j2d(jy, jm, jd);
    return _d2g(jdn);
  }

  /// Exposed for tests: Jalali date of a Gregorian date.
  static (int, int, int) jalaliOf(DateTime date) => _jalaliOf(date);
}
