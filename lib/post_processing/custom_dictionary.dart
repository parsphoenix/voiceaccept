import 'dart:convert';

import 'persian_normalizer.dart';

/// A single custom dictionary rule (exact phrase or phonetic transliteration).
class DictionaryRule {
  final String spoken;
  final String replacement;
  final String kind; // 'phrase' | 'phonetic'
  final bool enabled;

  const DictionaryRule({
    required this.spoken,
    required this.replacement,
    this.kind = 'phonetic',
    this.enabled = true,
  });
}

/// Applies user dictionary + glossary phonetic mappings to transcript text.
///
/// v2.1.1: backed by [CustomDictionaryMatcher], a word-trie matcher that applies
/// tens of thousands of rules in a single left-to-right pass (longest match
/// first at each word boundary) instead of compiling one RegExp per rule on
/// every sentence. A 66k-line dictionary file now costs a few milliseconds per
/// transcription instead of freezing the app.
class CustomDictionary {
  CustomDictionary._();

  /// Applies enabled rules, longest spoken phrase first so multi-word rules win.
  static String apply(String text, Iterable<DictionaryRule> rules) {
    if (text.isEmpty) return text;
    return CustomDictionaryMatcher.compile(rules).apply(text);
  }

  /// Converts a phonetic map (from glossary packs) into rules.
  static List<DictionaryRule> fromMap(Map<String, String> map) {
    return map.entries
        .map((e) => DictionaryRule(spoken: e.key, replacement: e.value, kind: 'phonetic'))
        .toList();
  }
}

// ---------------------------------------------------------------------------
// v2.1.1 — fast multi-pattern matcher
// ---------------------------------------------------------------------------

class _TrieNode {
  final Map<int, _TrieNode> children = <int, _TrieNode>{};
  _TrieNode? sep; // wildcard transition for [ \t\u200C]+ between phrase words
  String? replacement;
  int phraseRunes = 0;
}

bool _isWordChar(int cu) {
  if (cu >= 0x41 && cu <= 0x5A) return true; // A-Z
  if (cu >= 0x61 && cu <= 0x7A) return true; // a-z
  if (cu >= 0x0621 && cu <= 0x06CC) return true; // Arabic/Persian letters
  if (cu == 0x200C) return true; // ZWNJ counts as a word char (boundary rule)
  return false;
}

bool _isSep(int cu) => cu == 0x20 || cu == 0x09 || cu == 0x200C;

bool _isIgnorable(int cu) {
  return cu == 0x0640 || // tatweel
      (cu >= 0x064B && cu <= 0x0652) || // harakat
      cu == 0x0670 ||
      cu == 0x200D; // ZWJ
}

/// Length-preserving character folding mirroring [PersianNormalizer.normalizeChars]
/// for single-code-unit letters (Arabic Yeh/Kaf/Heh/Alef → Persian forms).
int _fold(int cu) {
  switch (cu) {
    case 0x064A:
      return 0x06CC;
    case 0x0643:
      return 0x06A9;
    case 0x06C0:
    case 0x0629:
      return 0x0647;
    case 0x0623:
    case 0x0625:
      return 0x0627;
    default:
      return cu;
  }
}

/// Compiled, immutable rule matcher. Build once and reuse for every transcript.
class CustomDictionaryMatcher {
  final _TrieNode _root = _TrieNode();
  int _ruleCount = 0;

  CustomDictionaryMatcher._();

  int get ruleCount => _ruleCount;

  /// Compiles [rules] (disabled rules and empty/no-op rules are skipped).
  /// When two rules share the same spoken form, the first one wins.
  factory CustomDictionaryMatcher.compile(Iterable<DictionaryRule> rules) {
    final matcher = CustomDictionaryMatcher._();
    final seen = <String>{};
    for (final rule in rules) {
      if (!rule.enabled) continue;
      final spoken = rule.spoken.trim();
      final replacement = rule.replacement;
      if (spoken.isEmpty || replacement.isEmpty) continue;
      final normalized = PersianNormalizer.normalizeChars(spoken).trim();
      if (normalized.isEmpty) continue;
      if (!seen.add(normalized)) continue;
      matcher._insert(normalized, replacement);
      matcher._ruleCount++;
    }
    return matcher;
  }

  void _insert(String normalizedSpoken, String replacement) {
    final parts = normalizedSpoken
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return;
    var node = _root;
    var runes = 0;
    for (var pi = 0; pi < parts.length; pi++) {
      if (pi > 0) {
        node = node.sep ??= _TrieNode();
      }
      final partRunes = parts[pi].runes.toList(growable: false);
      for (final r in partRunes) {
        final folded = _fold(r);
        node = node.children.putIfAbsent(folded, () => _TrieNode());
        runes++;
      }
      // A part may itself contain ZWNJ; the separator wildcard is also allowed
      // between parts, matching the previous `[ \t\u200C]+` regex behaviour.
    }
    final existing = node.replacement;
    if (existing == null || runes > node.phraseRunes) {
      node.replacement = replacement;
      node.phraseRunes = runes;
    }
  }

  /// Replaces every boundary-aligned occurrence of a rule phrase in [text].
  /// Matches are found left to right; at one position the longest rule wins.
  String apply(String text) {
    if (text.isEmpty || _ruleCount == 0) return text;
    final n = text.length;
    final out = StringBuffer();
    var i = 0;
    var copiedUpTo = 0;
    while (i < n) {
      final cu = text.codeUnitAt(i);
      if (!_isWordChar(cu) && !_isIgnorable(cu)) {
        i++;
        continue;
      }
      final atBoundary = i == 0 || !_isWordChar(text.codeUnitAt(i - 1));
      if (!atBoundary) {
        i++;
        continue;
      }
      final match = _matchAt(text, i);
      if (match != null) {
        out.write(text.substring(copiedUpTo, i));
        out.write(match.replacement);
        i = match.end;
        copiedUpTo = i;
      } else {
        i++;
      }
    }
    if (copiedUpTo == 0) return text;
    if (copiedUpTo < n) out.write(text.substring(copiedUpTo));
    return out.toString();
  }

  ({int end, String replacement})? _matchAt(String text, int start) {
    final n = text.length;
    final stack = <_TrieNode>[ _root ];
    final positions = <int>[ start ];
    int bestEnd = -1;
    String? bestRepl;
    int bestRunes = -1;
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      final pos = positions.removeLast();
      if (node.replacement != null && pos > start) {
        final boundaryAfter = pos >= n || !_isWordChar(text.codeUnitAt(pos));
        if (boundaryAfter && node.phraseRunes > bestRunes) {
          bestRunes = node.phraseRunes;
          bestEnd = pos;
          bestRepl = node.replacement;
        }
      }
      if (pos >= n) continue;
      var p = pos;
      while (p < n && _isIgnorable(text.codeUnitAt(p))) {
        p++;
      }
      if (p >= n) continue;
      final folded = _fold(text.codeUnitAt(p));
      final child = node.children[folded];
      if (child != null) {
        stack.add(child);
        positions.add(p + 1);
      }
      final sep = node.sep;
      if (sep != null && _isSep(text.codeUnitAt(pos))) {
        var q = pos;
        while (q < n && _isSep(text.codeUnitAt(q))) {
          q++;
        }
        if (q > pos && q < n) {
          stack.add(sep);
          positions.add(q);
        }
      }
    }
    if (bestEnd < 0 || bestRepl == null) return null;
    return (end: bestEnd, replacement: bestRepl);
  }
}

// ---------------------------------------------------------------------------
// v2.1.1 — dictionary file parser (.txt / .tsv / .csv / .json)
// ---------------------------------------------------------------------------

class ParsedDictionaryFile {
  final List<DictionaryRule> rules;

  /// Lines that were blank/comments/identity rules/already seen.
  final int skipped;

  /// Rules dropped because `spoken` and `replacement` are identical (no-ops
  /// such as `pesos => pesos`).
  final int noopSkipped;

  const ParsedDictionaryFile({
    required this.rules,
    this.skipped = 0,
    this.noopSkipped = 0,
  });
}

/// Parses the dictionary file formats accepted by the import dialog:
///
/// * `.txt` / `.tsv` / `.dict` — one rule per line: `spoken => replacement`
///   optionally followed by `| phonetic` or `| phrase` (and `| 1`/`0`),
///   or `spoken<TAB>replacement`; lines starting with `#` are comments.
/// * `.csv` — `spoken,replacement[,kind]` (optional header row).
/// * `.json` — a list of `{spoken, replacement, kind}`, a map
///   `{spoken: replacement}`, or `{ "rules": [...] }`.
class DictionaryFileParser {
  DictionaryFileParser._();

  static const Set<String> supportedExtensions = {'txt', 'tsv', 'csv', 'json', 'dict', 'list'};

  static String extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }

  static bool isSupportedFileName(String fileName) =>
      supportedExtensions.contains(extensionOf(fileName));

  static ParsedDictionaryFile parse(String raw, {String fileName = 'dictionary.txt'}) {
    var text = raw;
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final ext = extensionOf(fileName);
    if (ext == 'json') return _parseJson(text);
    if (ext == 'csv') return _parseDelimited(text, ',');
    if (ext == 'tsv') return _parseDelimited(text, '\t');
    return _parseLines(text);
  }

  static bool _isNoop(String spoken, String replacement) {
    final a = PersianNormalizer.normalizeChars(spoken).replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    final b = replacement.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    return a == b;
  }

  static String _normalizeKind(String raw) {
    final k = raw.trim().toLowerCase();
    if (k == 'phrase' || k == 'exact' || k == 'عبارت' || k == 'عبارت دقیق') return 'phrase';
    return 'phonetic';
  }

  static ParsedDictionaryFile _parseLines(String text) {
    final rules = <DictionaryRule>[];
    final seen = <String>{};
    var skipped = 0;
    var noop = 0;
    for (final line in const LineSplitter().convert(text)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) {
        if (t.isNotEmpty) skipped++;
        continue;
      }
      String spoken;
      String replacement;
      String kind = 'phonetic';
      final arrow = t.indexOf('=>');
      if (arrow > 0) {
        spoken = t.substring(0, arrow).trim();
        final tail = t.substring(arrow + 2).split('|').map((e) => e.trim()).toList();
        replacement = tail.isNotEmpty ? tail[0] : '';
        if (tail.length > 1 && tail[1].isNotEmpty) kind = _normalizeKind(tail[1]);
      } else if (t.contains('\t')) {
        final cols = t.split('\t');
        spoken = cols.isNotEmpty ? cols[0].trim() : '';
        replacement = cols.length > 1 ? cols[1].trim() : '';
        if (cols.length > 2 && cols[2].isNotEmpty) kind = _normalizeKind(cols[2]);
      } else {
        skipped++;
        continue;
      }
      if (spoken.isEmpty || replacement.isEmpty) {
        skipped++;
        continue;
      }
      if (_isNoop(spoken, replacement)) {
        noop++;
        continue;
      }
      final key = PersianNormalizer.normalizeChars(spoken).trim();
      if (!seen.add(key)) {
        skipped++;
        continue;
      }
      rules.add(DictionaryRule(spoken: spoken, replacement: replacement, kind: kind));
    }
    return ParsedDictionaryFile(rules: rules, skipped: skipped, noopSkipped: noop);
  }

  static List<String> _splitCsvLine(String line, String delimiter) {
    final out = <String>[];
    final cur = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          cur.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == delimiter && !inQuotes) {
        out.add(cur.toString());
        cur.clear();
      } else {
        cur.write(ch);
      }
    }
    out.add(cur.toString());
    return out;
  }

  static ParsedDictionaryFile _parseDelimited(String text, String delimiter) {
    final rules = <DictionaryRule>[];
    final seen = <String>{};
    var skipped = 0;
    var noop = 0;
    var first = true;
    for (final line in const LineSplitter().convert(text)) {
      final t = line.trim();
      if (t.isEmpty || t.startsWith('#')) {
        if (t.isNotEmpty) skipped++;
        continue;
      }
      if (t.contains('=>')) {
        // Mixed: reuse the arrow parser for this line.
        final parsed = _parseLines(t);
        for (final r in parsed.rules) {
          final key = PersianNormalizer.normalizeChars(r.spoken).trim();
          if (seen.add(key)) rules.add(r);
        }
        noop += parsed.noopSkipped;
        continue;
      }
      final cols = _splitCsvLine(t, delimiter).map((e) => e.trim()).toList();
      if (first) {
        first = false;
        final head = cols.isNotEmpty ? cols[0].toLowerCase() : '';
        if (head == 'spoken' || head == 'phrase' || head == 'word' || head == 'کلمه' || head == 'گفتار') {
          skipped++;
          continue;
        }
      }
      if (cols.length < 2) {
        skipped++;
        continue;
      }
      final spoken = cols[0];
      final replacement = cols[1];
      if (spoken.isEmpty || replacement.isEmpty) {
        skipped++;
        continue;
      }
      if (_isNoop(spoken, replacement)) {
        noop++;
        continue;
      }
      final kind = cols.length > 2 && cols[2].isNotEmpty ? _normalizeKind(cols[2]) : 'phonetic';
      final key = PersianNormalizer.normalizeChars(spoken).trim();
      if (!seen.add(key)) {
        skipped++;
        continue;
      }
      rules.add(DictionaryRule(spoken: spoken, replacement: replacement, kind: kind));
    }
    return ParsedDictionaryFile(rules: rules, skipped: skipped, noopSkipped: noop);
  }

  static ParsedDictionaryFile _parseJson(String text) {
    final rules = <DictionaryRule>[];
    final seen = <String>{};
    var skipped = 0;
    var noop = 0;
    void add(String spoken, String replacement, String? kind) {
      final s = spoken.trim();
      final r = replacement.trim();
      if (s.isEmpty || r.isEmpty) {
        skipped++;
        return;
      }
      if (_isNoop(s, r)) {
        noop++;
        return;
      }
      final key = PersianNormalizer.normalizeChars(s).trim();
      if (!seen.add(key)) {
        skipped++;
        return;
      }
      rules.add(DictionaryRule(spoken: s, replacement: r, kind: _normalizeKind(kind ?? 'phonetic')));
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const FormatException('فایل JSON معتبر نیست');
    }
    if (decoded is Map && decoded['rules'] is List) decoded = decoded['rules'];
    if (decoded is List) {
      for (final item in decoded) {
        if (item is Map) {
          final spoken = (item['spoken'] ?? item['word'] ?? item['phrase'] ?? '').toString();
          final replacement = (item['replacement'] ?? item['replace'] ?? item['value'] ?? '').toString();
          add(spoken, replacement, item['kind']?.toString());
        } else {
          skipped++;
        }
      }
    } else if (decoded is Map) {
      decoded.forEach((k, v) {
        add(k.toString(), v.toString(), null);
      });
    } else {
      throw const FormatException('ساختار JSON فایل واژه‌نامه پشتیبانی نمی‌شود');
    }
    return ParsedDictionaryFile(rules: rules, skipped: skipped, noopSkipped: noop);
  }
}
