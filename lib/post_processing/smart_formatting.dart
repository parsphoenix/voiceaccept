/// Smart Persian number / time / currency formatting (v1.6.0).
///
/// A conservative, pure-Dart post-processing pass that rewrites spoken
/// Persian numbers ONLY where the context makes them unambiguous:
///
///  - currency: «دو میلیون و پانصد هزار تومان» → «۲٬۵۰۰٬۰۰۰ تومان»
///  - percentage: «بیست و پنج درصد» → «۲۵ درصد»
///  - clock time after «ساعت»: «ساعت سه و نیم» → «ساعت ۳:۳۰»،
///    «پنجشنبه ساعت ده» → «پنجشنبه ساعت ۱۰:۰۰»، «ساعت هشت عصر» → «ساعت ۸:۰۰ عصر»
///
/// Ordinary prose numbers («یک کتاب»، «دو روز»، «سه تا») are left untouched so
/// natural Persian text is never mangled. The pass is idempotent.
class SmartFormatter {
  SmartFormatter._();

  static const String _thousands = '٬'; // U+066C Arabic thousands separator

  static const Map<String, int> _ones = {
    'صفر': 0,
    'یک': 1,
    'یه': 1,
    'دو': 2,
    'سه': 3,
    'چهار': 4,
    'پنج': 5,
    'شش': 6,
    'شیش': 6,
    'هفت': 7,
    'هشت': 8,
    'نه': 9,
  };

  static const Map<String, int> _teens = {
    'ده': 10,
    'یازده': 11,
    'دوازده': 12,
    'سیزده': 13,
    'چهارده': 14,
    'پانزده': 15,
    'شانزده': 16,
    'هفده': 17,
    'هجده': 18,
    'نوزده': 19,
  };

  static const Map<String, int> _tens = {
    'بیست': 20,
    'سی': 30,
    'چهل': 40,
    'پنجاه': 50,
    'شصت': 60,
    'هفتاد': 70,
    'هشتاد': 80,
    'نود': 90,
  };

  static const Map<String, int> _hundreds = {
    'صد': 100,
    'یکصد': 100,
    'دویست': 200,
    'سیصد': 300,
    'چهارصد': 400,
    'پانصد': 500,
    'ششصد': 600,
    'هفتصد': 700,
    'هشتصد': 800,
    'نهصد': 900,
  };

  static const Map<String, int> _scales = {
    'هزار': 1000,
    'میلیون': 1000000,
    'ملیون': 1000000,
    'میلیارد': 1000000000,
    'تریلیون': 1000000000000,
  };

  static const Set<String> _currency = {
    'تومان',
    'تومن',
    'ریال',
    'دلار',
    'یورو',
    'پوند',
    'درهم',
    'لیر',
  };

  static const Set<String> _ampm = {'صبح', 'بامداد', 'ظهر', 'بعدازظهر', 'عصر', 'غروب', 'شب'};

  static String normalizeDigits(String s) {
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const latin = '0123456789';
    final sb = StringBuffer();
    for (final ch in s.split('')) {
      final p = persian.indexOf(ch);
      final a = arabic.indexOf(ch);
      if (p >= 0) {
        sb.write(latin[p]);
      } else if (a >= 0) {
        sb.write(latin[a]);
      } else {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  static String toPersianDigits(String s) {
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    final sb = StringBuffer();
    for (final ch in normalizeDigits(s).split('')) {
      final i = '0123456789'.indexOf(ch);
      sb.write(i >= 0 ? persian[i] : ch);
    }
    return sb.toString();
  }

  /// Groups a non-negative integer with the Persian thousands separator and
  /// converts digits to Persian: 2500000 → «۲٬۵۰۰٬۰۰۰».
  static String formatNumber(int value, {bool negative = false}) {
    final s = value.abs().toString();
    final sb = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) sb.write(_thousands);
      sb.write(s[i]);
    }
    return '${negative ? '−' : ''}${toPersianDigits(sb.toString())}';
  }

  static String _normalizeWord(String core) {
    var w = normalizeDigits(core.trim().toLowerCase());
    w = w.replaceAll('\u200C', '').replaceAll('ي', 'ی').replaceAll('ك', 'ک');
    return w;
  }

  static int? _valueOf(String word) {
    if (word.isEmpty) return null;
    final w = _normalizeWord(word);
    if (RegExp(r'^\d+$').hasMatch(w)) {
      final v = int.tryParse(w);
      if (v != null) return v;
    }
    return _ones[w] ?? _teens[w] ?? _tens[w] ?? _hundreds[w];
  }

  static bool _isScale(String word) => _scales.containsKey(_normalizeWord(word));

  /// Parses a sequence like «دو میلیون و پانصد هزار و سی» → 2500030.
  /// Returns null when any token is not a number word / connector / digit.
  static int? parseNumberSequence(List<String> words) {
    var total = 0;
    var current = 0;
    var any = false;
    for (final raw in words) {
      final w = _normalizeWord(raw);
      if (w.isEmpty || w == 'و') continue;
      if (_isScale(w)) {
        final scale = _scales[w]!;
        if (current == 0) current = 1;
        total += current * scale;
        current = 0;
        any = true;
        continue;
      }
      final v = _valueOf(w);
      if (v == null) return null;
      current += v;
      any = true;
    }
    if (!any) return null;
    return total + current;
  }

  static bool _isConnectorOrNumber(String core) {
    final w = _normalizeWord(core);
    return w == 'و' || _isScale(w) || _valueOf(w) != null;
  }

  /// Applies the formatting pass to [text].
  static String apply(String text) {
    if (text.trim().isEmpty) return text;
    final tokens = _splitTokens(text);
    final out = _rewrite(tokens);
    return out.join();
  }

  static List<_Tok> _splitTokens(String text) {
    final out = <_Tok>[];
    final re = RegExp(r'\s+|\S+');
    for (final m in re.allMatches(text)) {
      final s = m.group(0)!;
      if (RegExp(r'^\s+$').hasMatch(s)) {
        out.add(_Tok.space(s));
      } else {
        out.add(_Tok.word(s));
      }
    }
    return out;
  }

  static List<String> _rewrite(List<_Tok> tokens) {
    // Work on a mutable list of strings; spaces stay as-is.
    final result = <String>[];
    var i = 0;
    while (i < tokens.length) {
      final tok = tokens[i];
      if (tok.isSpace) {
        result.add(tok.raw);
        i++;
        continue;
      }

      // ---- time: «ساعت …» ------------------------------------------------
      if (tok.core == 'ساعت') {
        final consumed = _matchTime(tokens, i, result);
        if (consumed > 0) {
          i += consumed;
          continue;
        }
      }

      // ---- currency / percent: number words followed by a unit -----------
      if (_isConnectorOrNumber(tok.core) && _canStartNumber(tok.core)) {
        final span = _matchNumberThenUnit(tokens, i);
        if (span != null) {
          result.add(span.replacement);
          i = span.endIndex;
          continue;
        }
      }

      result.add(tok.raw);
      i++;
    }
    return result;
  }

  static bool _canStartNumber(String core) {
    final w = _normalizeWord(core);
    if (w == 'و') return false;
    if (_isScale(w)) return true;
    final v = _valueOf(w);
    return v != null;
  }

  static ({String replacement, int endIndex})? _matchNumberThenUnit(List<_Tok> tokens, int start) {
    // Collect number tokens (with «و» connectors) skipping spaces.
    final words = <_Tok>[];
    var j = start;
    while (j < tokens.length) {
      final t = tokens[j];
      if (t.isSpace) {
        j++;
        continue;
      }
      final w = _normalizeWord(t.core);
      if (w == 'و' || _isScale(w) || _valueOf(w) != null) {
        words.add(t);
        j++;
        continue;
      }
      break;
    }
    while (words.isNotEmpty && _normalizeWord(words.last.core) == 'و') {
      words.removeLast();
    }
    if (words.isEmpty) return null;
    // Find the unit token right after (skipping spaces).
    var k = j;
    while (k < tokens.length && tokens[k].isSpace) {
      k++;
    }
    if (k >= tokens.length) return null;
    final unit = _normalizeWord(tokens[k].core);
    final isCurrency = _currency.contains(unit);
    final isPercent = unit == 'درصد';
    if (!isCurrency && !isPercent) return null;
    final value = parseNumberSequence(words.map((t) => t.core).toList());
    if (value == null) return null;
    // Require at least one non-trivial clue: a scale word, a digit token, or a
    // number >= 20, so «یک درصد» / «دو درصد» stays natural? Percent is fine
    // either way; currency always formats.
    final hasScale = words.any((t) => _isScale(_normalizeWord(t.core)));
    final hasDigit = words.any((t) => RegExp(r'\d').hasMatch(normalizeDigits(t.core)));
    if (!isCurrency && !isPercent) return null;
    if (isCurrency && !hasScale && !hasDigit && value < 10 && words.length > 1) {
      // «سه چهار تومان» odd sequences: leave untouched.
      return null;
    }
    // Preserve the first token's leading punctuation (e.g. «(») and the
    // unit's own trailing punctuation (e.g. «تومان.»); the number words
    // themselves are replaced by the formatted value.
    final unitRaw = tokens[k].raw;
    final formatted = formatNumber(value);
    final sb = StringBuffer();
    sb.write(tokens[start].pre);
    sb.write(formatted);
    sb.write(' ');
    sb.write(unitRaw);
    return (replacement: sb.toString(), endIndex: k + 1);
  }

  static bool _isTimeNumberToken(String core) {
    final w = _normalizeWord(core);
    return w == 'و' || w == 'نیم' || w == 'ربع' || w == 'دقیقه' || w == 'دقیقه‌ای' || _isScale(w) || _valueOf(w) != null;
  }

  /// Tries to consume a time expression starting at the «ساعت» token [hourTok].
  /// Writes the formatted text into [result] and returns the number of tokens
  /// consumed (including spaces), or 0 when the expression is not a clock time.
  static int _matchTime(List<_Tok> tokens, int hourTok, List<String> result) {
    var j = hourTok + 1;
    final body = <int>[]; // token indices of number/time words
    while (j < tokens.length) {
      final t = tokens[j];
      if (t.isSpace) {
        j++;
        continue;
      }
      if (_isTimeNumberToken(t.core)) {
        body.add(j);
        j++;
        continue;
      }
      break;
    }
    if (body.isEmpty) return 0;
    // Optional am/pm right after.
    var k = j;
    while (k < tokens.length && tokens[k].isSpace) {
      k++;
    }
    String? ampm;
    if (k < tokens.length && _ampm.contains(_normalizeWord(tokens[k].core))) {
      ampm = _normalizeWord(tokens[k].core);
    }

    final cores = body.map((idx) => _normalizeWord(tokens[idx].core)).toList();
    int? hour;
    int? minute;

    // Handle «نیم» / «ربع» / «دقیقه».
    final hasNim = cores.contains('نیم');
    final hasRob = cores.contains('ربع');
    final hasDaqiqa = cores.contains('دقیقه') || cores.contains('دقیقه‌ای');

    if (hasNim) {
      minute = 30;
      final without = <String>[];
      for (final c in cores) {
        if (c == 'نیم' || c == 'و') continue;
        without.add(c);
      }
      if (without.isEmpty) {
        hour = null;
      } else {
        hour = parseNumberSequence(without);
      }
      // «نیم ساعت» has no number before نیم → not a clock time.
      if (hour == null) return 0;
    } else if (hasRob) {
      minute = 15;
      final without = <String>[];
      for (final c in cores) {
        if (c == 'ربع' || c == 'و' || c == 'یک') continue;
        without.add(c);
      }
      hour = without.isEmpty ? null : parseNumberSequence(without);
      if (hour == null) return 0;
    } else if (hasDaqiqa) {
      final cleaned = cores.where((c) => c != 'دقیقه' && c != 'دقیقه‌ای').toList();
      // Split at the last «و»: hour part / minutes part.
      final lastVa = cleaned.lastIndexOf('و');
      if (lastVa <= 0 || lastVa >= cleaned.length - 1) return 0;
      hour = parseNumberSequence(cleaned.sublist(0, lastVa));
      minute = parseNumberSequence(cleaned.sublist(lastVa + 1));
      if (hour == null || minute == null) return 0;
    } else {
      final all = parseNumberSequence(cores);
      if (all == null) return 0;
      if (all <= 24) {
        hour = all;
        minute = 0;
      } else {
        // e.g. «ساعت بیست و پنج» → 20:25
        final lastVa = cores.lastIndexOf('و');
        if (lastVa <= 0 || lastVa >= cores.length - 1) return 0;
        hour = parseNumberSequence(cores.sublist(0, lastVa));
        minute = parseNumberSequence(cores.sublist(lastVa + 1));
        if (hour == null || minute == null) return 0;
      }
    }

    if (hour < 0 || hour > 24) return 0;
    if (minute < 0 || minute > 59) return 0;
    if (minute == 0 && hour == 24) return 0;
    if (ampm != null) {
      if ((ampm == 'عصر' || ampm == 'بعدازظهر' || ampm == 'غروب') && hour < 12) {
        hour += 12;
      } else if (ampm == 'شب' && hour < 12 && hour >= 5) {
        hour += 12;
      } else if ((ampm == 'صبح' || ampm == 'بامداد') && hour == 12) {
        hour = 0;
      }
    }
    if (hour > 24) return 0;

    final hh = toPersianDigits(hour.toString());
    final mm = toPersianDigits(minute.toString().padLeft(2, '0'));
    // Emit «ساعت» + spaces between hour words + «HH:MM» + rest up to ampm.
    final endIndex = (ampm != null) ? k + 1 : body.last + 1;
    final sb = StringBuffer();
    sb.write(tokens[hourTok].raw);
    // one space if original had any space between ساعت and first body token
    final firstBody = body.first;
    sb.write(tokens.sublist(hourTok + 1, firstBody).map((t) => t.raw).join());
    sb.write('$hh:$mm');
    // The am/pm word is consumed (the 24h value already encodes it).
    result.add(sb.toString());
    return endIndex - hourTok;
  }
}

class _Tok {
  final String raw;
  final String pre;
  final String core;
  final String suf;
  final bool isSpace;

  const _Tok._(this.raw, this.pre, this.core, this.suf, this.isSpace);

  factory _Tok.space(String raw) => _Tok._(raw, '', '', '', true);

  factory _Tok.word(String raw) {
    final m = RegExp(r'^([^\p{L}\p{N}]*)(.*?)([^\p{L}\p{N}]*)$', unicode: true).firstMatch(raw);
    if (m == null) return _Tok._(raw, '', raw, '', false);
    return _Tok._(raw, m.group(1) ?? '', m.group(2) ?? raw, m.group(3) ?? '', false);
  }
}
