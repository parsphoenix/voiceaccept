import 'dart:convert';

/// Block-level types supported by the Word-like editor (v1.4.0).
enum RichBlockType { paragraph, h1, h2, h3, bullet, numbered }

enum RichBlockAlign { start, center, end, justify }

/// Inline formatting over the half-open character range `[start, end)`.
class RichTextSpan {
  int start;
  int end;
  bool bold;
  bool italic;
  bool underline;
  int? color; // ARGB integer
  int? highlight; // ARGB integer

  RichTextSpan({
    required this.start,
    required this.end,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.color,
    this.highlight,
  });

  bool get isEmpty => end <= start;

  bool sameStyle(RichTextSpan other) =>
      bold == other.bold &&
      italic == other.italic &&
      underline == other.underline &&
      color == other.color &&
      highlight == other.highlight;

  RichTextSpan clone() => RichTextSpan(
        start: start,
        end: end,
        bold: bold,
        italic: italic,
        underline: underline,
        color: color,
        highlight: highlight,
      );

  Map<String, Object?> toJson() => {
        'start': start,
        'end': end,
        if (bold) 'bold': true,
        if (italic) 'italic': true,
        if (underline) 'underline': true,
        if (color != null) 'color': color,
        if (highlight != null) 'highlight': highlight,
      };

  factory RichTextSpan.fromJson(Map<String, Object?> json) => RichTextSpan(
        start: ((json['start'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30),
        end: ((json['end'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30),
        bold: json['bold'] == true,
        italic: json['italic'] == true,
        underline: json['underline'] == true,
        color: (json['color'] as num?)?.toInt(),
        highlight: (json['highlight'] as num?)?.toInt(),
      );
}

class RichBlock {
  String text;
  RichBlockType type;
  RichBlockAlign align;
  List<RichTextSpan> spans;

  RichBlock({
    this.text = '',
    this.type = RichBlockType.paragraph,
    this.align = RichBlockAlign.start,
    List<RichTextSpan>? spans,
  }) : spans = spans ?? [];

  bool get isHeading =>
      type == RichBlockType.h1 || type == RichBlockType.h2 || type == RichBlockType.h3;

  bool get isList => type == RichBlockType.bullet || type == RichBlockType.numbered;

  RichBlock clone() => RichBlock(
        text: text,
        type: type,
        align: align,
        spans: [for (final s in spans) s.clone()],
      );

  Map<String, Object?> toJson() => {
        'text': text,
        'type': type.name,
        'align': align.name,
        if (spans.isNotEmpty) 'spans': [for (final s in spans) s.toJson()],
      };

  factory RichBlock.fromJson(Map<String, Object?> json) {
    final rawSpans = json['spans'];
    return RichBlock(
      text: (json['text'] as String?) ?? '',
      type: _enumByName(RichBlockType.values, json['type'], RichBlockType.paragraph),
      align: _enumByName(RichBlockAlign.values, json['align'], RichBlockAlign.start),
      spans: rawSpans is List
          ? [
              for (final item in rawSpans)
                if (item is Map)
                  RichTextSpan.fromJson(item.cast<String, Object?>()),
            ]
          : [],
    );
  }
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name?.toString()) return v;
  }
  return fallback;
}

/// A complete rich-text document: an ordered list of blocks with inline styles.
class RichDocument {
  final List<RichBlock> blocks;

  RichDocument({List<RichBlock>? blocks}) : blocks = blocks ?? [RichBlock()];

  factory RichDocument.fromPlainText(String text) {
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final out = <RichBlock>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('### ')) {
        out.add(RichBlock(text: trimmed.substring(4), type: RichBlockType.h3));
      } else if (trimmed.startsWith('## ')) {
        out.add(RichBlock(text: trimmed.substring(3), type: RichBlockType.h2));
      } else if (trimmed.startsWith('# ')) {
        out.add(RichBlock(text: trimmed.substring(2), type: RichBlockType.h1));
      } else if (RegExp(r'^[-•*]\s+').hasMatch(trimmed)) {
        out.add(RichBlock(
          text: trimmed.replaceFirst(RegExp(r'^[-•*]\s+'), ''),
          type: RichBlockType.bullet,
        ));
      } else if (RegExp(r'^\d+[.)]\s+').hasMatch(trimmed)) {
        out.add(RichBlock(
          text: trimmed.replaceFirst(RegExp(r'^\d+[.)]\s+'), ''),
          type: RichBlockType.numbered,
        ));
      } else {
        out.add(RichBlock(text: line));
      }
    }
    if (out.isEmpty) out.add(RichBlock());
    return RichDocument(blocks: out);
  }

  String get plainText {
    final sb = StringBuffer();
    var number = 0;
    for (final b in blocks) {
      if (b.type == RichBlockType.numbered) {
        number++;
      } else {
        number = 0;
      }
      switch (b.type) {
        case RichBlockType.h1:
          sb.writeln('# ${b.text}');
          break;
        case RichBlockType.h2:
          sb.writeln('## ${b.text}');
          break;
        case RichBlockType.h3:
          sb.writeln('### ${b.text}');
          break;
        case RichBlockType.bullet:
          sb.writeln('• ${b.text}');
          break;
        case RichBlockType.numbered:
          sb.writeln('${number > 0 ? number : 1}. ${b.text}');
          break;
        case RichBlockType.paragraph:
          sb.writeln(b.text);
          break;
      }
    }
    return sb.toString().trimRight();
  }

  /// Plain text without markdown markers (used by copy/share/summary).
  String get flatText {
    final sb = StringBuffer();
    var number = 0;
    for (final b in blocks) {
      if (b.type == RichBlockType.numbered) {
        number++;
      } else {
        number = 0;
      }
      if (b.text.isEmpty) {
        sb.writeln();
      } else if (b.type == RichBlockType.bullet) {
        sb.writeln('• ${b.text}');
      } else if (b.type == RichBlockType.numbered) {
        sb.writeln('${number > 0 ? number : 1}. ${b.text}');
      } else {
        sb.writeln(b.text);
      }
    }
    return sb.toString().trimRight();
  }

  int get wordCount {
    final text = flatText.trim();
    if (text.isEmpty) return 0;
    return text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  }

  int get charCount => blocks.fold<int>(0, (sum, b) => sum + b.text.length);

  /// Applies (or toggles) an inline style to `[start, end)` of one block.
  ///
  /// When [toggle] is true and the entire selection already has the requested
  /// attribute, the attribute is removed instead of applied.
  void applyInlineStyle(
    int blockIndex,
    int start,
    int end, {
    bool? bold,
    bool? italic,
    bool? underline,
    int? color,
    int? highlight,
    bool toggle = false,
  }) {
    if (blockIndex < 0 || blockIndex >= blocks.length) return;
    final block = blocks[blockIndex];
    final a = start.clamp(0, block.text.length);
    final b = end.clamp(0, block.text.length);
    if (b <= a) return;

    // Build a character-level coverage map, then re-merge contiguous runs.
    final left = <RichTextSpan>[];
    final middle = <RichTextSpan>[];
    final right = <RichTextSpan>[];
    for (final s in block.spans) {
      if (s.end <= a) {
        left.add(s.clone());
      } else if (s.start >= b) {
        right.add(s.clone());
      } else {
        if (s.start < a) {
          final l = s.clone()..end = a;
          left.add(l);
        }
        if (s.end > b) {
          final r = s.clone()
            ..start = b
            ..end = s.end;
          right.add(r);
        }
        final m = s.clone()
          ..start = s.start < a ? a : s.start
          ..end = s.end > b ? b : s.end;
        if (!m.isEmpty) middle.add(m);
      }
    }

    // Determine whether the whole selection already has all requested attributes.
    var allHave = true;
    for (var pos = a; pos < b; pos++) {
      RichTextSpan? active;
      for (final s in middle) {
        if (s.start <= pos && pos < s.end) {
          active = s;
          break;
        }
      }
      if (bold != null && (active?.bold ?? false) != bold) allHave = false;
      if (italic != null && (active?.italic ?? false) != italic) allHave = false;
      if (underline != null && (active?.underline ?? false) != underline) allHave = false;
      if (color != null && active?.color != color) allHave = false;
      if (highlight != null && active?.highlight != highlight) allHave = false;
    }

    // Partition [a,b) by existing span boundaries so styles merge cleanly.
    final cuts = <int>{a, b};
    for (final s in middle) {
      cuts.add(s.start.clamp(a, b));
      cuts.add(s.end.clamp(a, b));
    }
    final sorted = cuts.toList()..sort();
    final rebuilt = <RichTextSpan>[];
    for (var i = 0; i + 1 < sorted.length; i++) {
      final s0 = sorted[i];
      final s1 = sorted[i + 1];
      if (s1 <= s0) continue;
      RichTextSpan? active;
      for (final s in middle) {
        if (s.start <= s0 && s0 < s.end) {
          active = s;
          break;
        }
      }
      var nb = active?.bold ?? false;
      var ni = active?.italic ?? false;
      var nu = active?.underline ?? false;
      int? nc = active?.color;
      int? nh = active?.highlight;
      if (toggle && allHave) {
        if (bold != null) nb = false;
        if (italic != null) ni = false;
        if (underline != null) nu = false;
        if (color != null) nc = null;
        if (highlight != null) nh = null;
      } else {
        if (bold != null) nb = bold;
        if (italic != null) ni = italic;
        if (underline != null) nu = underline;
        if (color != null) nc = color;
        if (highlight != null) nh = highlight;
      }
      if (!nb && !ni && !nu && nc == null && nh == null) continue;
      rebuilt.add(RichTextSpan(
        start: s0,
        end: s1,
        bold: nb,
        italic: ni,
        underline: nu,
        color: nc,
        highlight: nh,
      ));
    }
    block.spans = _mergeSpans([...left, ...rebuilt, ...right]);
  }

  /// Removes inline formatting from `[start, end)` of a block.
  void clearInlineStyle(int blockIndex, int start, int end) {
    if (blockIndex < 0 || blockIndex >= blocks.length) return;
    final block = blocks[blockIndex];
    final a = start.clamp(0, block.text.length);
    final b = end.clamp(0, block.text.length);
    if (b <= a) return;
    final next = <RichTextSpan>[];
    for (final s in block.spans) {
      if (s.end <= a || s.start >= b) {
        next.add(s.clone());
      } else {
        if (s.start < a) next.add(s.clone()..end = a);
        if (s.end > b) next.add(s.clone()..start = b);
      }
    }
    block.spans = _mergeSpans(next);
  }

  static List<RichTextSpan> _mergeSpans(List<RichTextSpan> spans) {
    final usable = spans.where((s) => s.end > s.start).toList()
      ..sort((x, y) => x.start.compareTo(y.start));
    final out = <RichTextSpan>[];
    for (final s in usable) {
      if (out.isNotEmpty &&
          out.last.end == s.start &&
          out.last.sameStyle(s)) {
        out.last.end = s.end;
      } else {
        out.add(s);
      }
    }
    return out;
  }

  /// Adjusts span offsets when text is edited. [oldText]/[newText] diff is
  /// reduced to a common prefix/suffix; spans inside the replaced range are
  /// dropped or clipped and later spans shift by the delta.
  static void adjustSpansForEdit(
    RichBlock block,
    String oldText,
    String newText,
  ) {
    if (oldText == newText) return;
    var prefix = 0;
    final minLen = oldText.length < newText.length ? oldText.length : newText.length;
    while (prefix < minLen && oldText.codeUnitAt(prefix) == newText.codeUnitAt(prefix)) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < minLen - prefix &&
        oldText.codeUnitAt(oldText.length - 1 - suffix) ==
            newText.codeUnitAt(newText.length - 1 - suffix)) {
      suffix++;
    }
    final oldEnd = oldText.length - suffix;
    final delta = newText.length - oldText.length;
    final next = <RichTextSpan>[];
    for (final s in block.spans) {
      if (s.end <= prefix) {
        next.add(s.clone());
      } else if (s.start >= oldEnd) {
        next.add(s.clone()
          ..start = s.start + delta
          ..end = s.end + delta);
      } else {
        // Overlaps the edited region: clip the left part; newly typed text
        // inherits no style (simple, predictable behaviour).
        if (s.start < prefix) {
          next.add(s.clone()..end = prefix);
        }
      }
    }
    block.spans = _mergeSpans(next);
  }

  String toJsonString() => jsonEncode(toJson());

  Map<String, Object?> toJson() => {
        'version': 1,
        'blocks': [for (final b in blocks) b.toJson()],
      };

  factory RichDocument.fromJson(Map<String, Object?> json) {
    final raw = json['blocks'];
    final blocks = <RichBlock>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) blocks.add(RichBlock.fromJson(item.cast<String, Object?>()));
      }
    }
    if (blocks.isEmpty) blocks.add(RichBlock());
    return RichDocument(blocks: blocks);
  }

  static RichDocument? tryParse(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) return RichDocument.fromJson(decoded.cast<String, Object?>());
    } catch (_) {}
    return null;
  }

  RichDocument clone() => RichDocument(blocks: [for (final b in blocks) b.clone()]);
}
