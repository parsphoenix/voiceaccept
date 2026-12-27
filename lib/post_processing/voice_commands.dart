/// Voice punctuation & editing commands in Persian and English.
///
/// «سلام نقطه حال شما چطوره علامت سؤال» → «سلام. حال شما چطوره؟»
/// "hello comma how are you question mark" → "hello, how are you?"
class VoiceCommandProcessor {
  VoiceCommandProcessor._();

  static const Map<String, String> persianCommands = {
    'نقطه': '.',
    'ویرگول': '،',
    'سؤال': '؟',
    'سوال': '؟',
    'علامت سوال': '؟',
    'علامت سؤال': '؟',
    'تعجب': '!',
    'علامت تعجب': '!',
    'دو نقطه': ':',
    'نقطه ویرگول': '؛',
    'سمی کولن': '؛',
    'خط جدید': '\n',
    'خط بعدی': '\n',
    'پاراگراف': '\n\n',
    'پرانتز باز': '(',
    'پرانتز بسته': ')',
    'گیومه باز': '«',
    'گیومه بسته': '»',
    'کوتیشن باز': '"',
    'کوتیشن بسته': '"',
    'خط تیره': '-',
    'اسلش': '/',
  };

  static const Map<String, String> englishCommands = {
    'period': '.',
    'full stop': '.',
    'comma': ',',
    'question mark': '?',
    'exclamation mark': '!',
    'exclamation point': '!',
    'colon': ':',
    'semicolon': ';',
    'new line': '\n',
    'newline': '\n',
    'new paragraph': '\n\n',
    'open parenthesis': '(',
    'close parenthesis': ')',
    'open quote': '"',
    'close quote': '"',
    'hyphen': '-',
    'slash': '/',
  };

  static const Set<String> deleteCommands = {
    'delete that',
    'delete last',
    'delete last word',
    'پاک کن',
    'اینو پاک کن',
    'این را پاک کن',
    'حذف کن',
  };

  /// UI-friendly list of the built-in Persian punctuation commands.
  static List<MapEntry<String, String>> get builtInPersianCommands =>
      persianCommands.entries.where((e) =>
          // Hide duplicate spelling aliases from the editor list.
          e.key != 'سوال' &&
          e.key != 'علامت سوال' &&
          e.key != 'علامت سؤال' &&
          e.key != 'علامت تعجب' &&
          e.key != 'خط بعدی' &&
          e.key != 'سمی کولن' &&
          e.key != 'کوتیشن باز' &&
          e.key != 'کوتیشن بسته').toList(growable: false);

  /// Parses stored rules in `گفتار=>جایگزین` form into an override map.
  static Map<String, String> parseRules(List<String> rules) {
    final out = <String, String>{};
    for (final raw in rules) {
      final idx = raw.indexOf('=>');
      if (idx <= 0) continue;
      final spoken = raw.substring(0, idx).trim();
      var replacement = raw.substring(idx + 2);
      if (spoken.isEmpty) continue;
      // Allow the literal marker \\n in the editor.
      replacement = replacement.replaceAll(r'\n', '\n');
      if (replacement.isEmpty && raw.substring(idx + 2).isNotEmpty) continue;
      out[spoken] = replacement;
    }
    return out;
  }

  static String encodeRule(String spoken, String replacement) {
    final safe = replacement.replaceAll('\n', r'\n');
    return '${spoken.trim()}=>$safe';
  }

  static Map<String, String> _allWith(List<String> customRules) {
    final all = <String, String>{...persianCommands, ...englishCommands};
    final parsed = parseRules(customRules);
    if (parsed.isNotEmpty) all.addAll(parsed);
    return all;
  }

  static int _maxPhraseWordsFor(Map<String, String> all) {
    var max = 1;
    for (final k in [...all.keys, ...deleteCommands]) {
      final n = k.split(' ').length;
      if (n > max) max = n;
    }
    return max;
  }


  static String _normalizeToken(String token) =>
      token.toLowerCase().replaceAll(RegExp(r'[.,!?;:،؛؟«»"]'), '').trim();

  /// Processes a raw transcript. `delete that` removes the trailing word
  /// (or trailing punctuation block) of the text produced so far.
  ///
  /// [customRules] are optional `گفتار=>جایگزین` overrides from settings so the
  /// user can edit the command list in واژه‌نامه.
  static String apply(String input, {List<String> customRules = const []}) {
    if (input.trim().isEmpty) return input;
    final tokens = input.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final output = <String>[];
    final all = _allWith(customRules);
    final maxWords = _maxPhraseWordsFor(all);
    var i = 0;

    while (i < tokens.length) {
      var matched = false;
      for (var len = maxWords; len >= 1; len--) {
        if (i + len > tokens.length) continue;
        final window = tokens.sublist(i, i + len);
        // A command phrase must consist of clean words only (no punctuation glued).
        final cleaned = window.map(_normalizeToken).join(' ');
        if (cleaned.isEmpty) continue;
        if (deleteCommands.contains(cleaned)) {
          _deleteLast(output);
          i += len;
          matched = true;
          break;
        }
        final replacement = all[cleaned];
        if (replacement != null) {
          _appendSymbol(output, replacement);
          i += len;
          matched = true;
          break;
        }
      }
      if (matched) continue;
      output.add(tokens[i]);
      i++;
    }

    // Merge: tokens that start with punctuation were inserted as standalone
    // symbols — attach them to the previous word without a space.
    final sb = StringBuffer();
    for (final part in output) {
      if (sb.isEmpty) {
        sb.write(part);
      } else if (part.startsWith('\n') || part == '\n\n') {
        final cur = sb.toString().replaceFirst(RegExp(r'[ \t]+$'), '');
        sb.clear();
        sb.write(cur);
        sb.write(part);
      } else if (_isSymbol(part)) {
        sb.write(part);
      } else if (sb.toString().endsWith('\n') ||
          sb.toString().endsWith('(') ||
          sb.toString().endsWith('«') ||
          sb.toString().endsWith('"')) {
        sb.write(part);
      } else {
        sb.write(' $part');
      }
    }
    return sb.toString().trim();
  }

  static bool _isSymbol(String s) {
    return s == '.' ||
        s == '،' ||
        s == ',' ||
        s == '؟' ||
        s == '?' ||
        s == '!' ||
        s == ':' ||
        s == '؛' ||
        s == ';' ||
        s == '(' ||
        s == ')' ||
        s == '«' ||
        s == '»' ||
        s == '"' ||
        s == '-' ||
        s == '/' ||
        s == '…';
  }

  static void _appendSymbol(List<String> output, String symbol) {
    if (symbol == '\n' || symbol == '\n\n') {
      // drop trailing space tokens, then push newline marker
      output.add(symbol);
      return;
    }
    output.add(symbol);
  }

  static void _deleteLast(List<String> output) {
    // Skip trailing punctuation symbols.
    while (output.isNotEmpty && _isSymbol(output.last)) {
      output.removeLast();
    }
    if (output.isNotEmpty) output.removeLast();
  }
}
