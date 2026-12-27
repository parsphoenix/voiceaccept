/// BiDi (bidirectional text) helpers for mixed Persian (RTL) + English (LTR)
/// text such as «لطفاً API رو روی Docker دیپلوی کن».
library;

enum ScriptKind { rtl, ltr, neutral }

class ScriptRun {
  final ScriptKind kind;
  final String text;
  const ScriptRun(this.kind, this.text);

  @override
  String toString() => 'ScriptRun($kind, "$text")';

  @override
  bool operator ==(Object other) =>
      other is ScriptRun && other.kind == kind && other.text == text;

  @override
  int get hashCode => Object.hash(kind, text);
}

class BidiText {
  BidiText._();

  /// Unicode directions used for explicit isolation of embedded runs.
  static const String lri = '\u2066'; // LEFT-TO-RIGHT ISOLATE
  static const String rli = '\u2067'; // RIGHT-TO-LEFT ISOLATE
  static const String pdi = '\u2069'; // POP DIRECTIONAL ISOLATE
  static const String lrm = '\u200E'; // LEFT-TO-RIGHT MARK
  static const String rlm = '\u200F'; // RIGHT-TO-LEFT MARK

  /// True for Arabic/Persian/Hebrew code points (RTL letters).
  static bool isRtlRune(int rune) {
    return (rune >= 0x0590 && rune <= 0x08FF) ||
        (rune >= 0xFB1D && rune <= 0xFDFF) ||
        (rune >= 0xFE70 && rune <= 0xFEFF) ||
        (rune >= 0x1EE00 && rune <= 0x1EEFF);
  }

  /// True for Persian/Arabic script letters specifically (not digits).
  static bool isPersianLetter(int rune) {
    if (rune >= 0x0621 && rune <= 0x064A) return true;
    if (rune >= 0x066E && rune <= 0x06D3) return true;
    if (rune >= 0x06FA && rune <= 0x06FF) return true;
    if (rune >= 0x0750 && rune <= 0x077F) return true;
    if (rune >= 0xFB50 && rune <= 0xFDFF) return true;
    if (rune >= 0xFE70 && rune <= 0xFEFF) return true;
    return false;
  }

  static bool isLatinLetter(int rune) {
    return (rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A) ||
        (rune >= 0x00C0 && rune <= 0x024F);
  }

  static bool isDigit(int rune) =>
      (rune >= 0x30 && rune <= 0x39) || (rune >= 0x06F0 && rune <= 0x06F9);

  static bool containsPersian(String text) {
    for (final r in text.runes) {
      if (isPersianLetter(r)) return true;
    }
    return false;
  }

  static bool containsLatin(String text) {
    for (final r in text.runes) {
      if (isLatinLetter(r)) return true;
    }
    return false;
  }

  /// Dominant direction of a whole text (RTL when Persian letters are present).
  static ScriptKind dominantScript(String text) {
    var rtl = 0;
    var ltr = 0;
    for (final r in text.runes) {
      if (isPersianLetter(r)) {
        rtl++;
      } else if (isLatinLetter(r)) {
        ltr++;
      }
    }
    if (rtl == 0 && ltr == 0) return ScriptKind.neutral;
    return rtl >= ltr ? ScriptKind.rtl : ScriptKind.ltr;
  }

  /// Splits text into maximal runs of RTL letters, LTR letters/digits and
  /// neutral characters (spaces/punctuation).
  static List<ScriptRun> segment(String text) {
    final runs = <ScriptRun>[];
    if (text.isEmpty) return runs;
    final buf = StringBuffer();
    ScriptKind? current;

    ScriptKind kindOf(int rune) {
      if (isPersianLetter(rune)) return ScriptKind.rtl;
      if (isLatinLetter(rune) || isDigit(rune)) return ScriptKind.ltr;
      return ScriptKind.neutral;
    }

    for (final rune in text.runes) {
      final k = kindOf(rune);
      // Neutral characters stick to the current run so spacing/punctuation stays
      // attached to the word it precedes.
      final effective = (k == ScriptKind.neutral && current != null) ? current : k;
      if (current == null || effective == current || k == ScriptKind.neutral) {
        current ??= effective;
        buf.writeCharCode(rune);
      } else {
        runs.add(ScriptRun(current, buf.toString()));
        buf.clear();
        buf.writeCharCode(rune);
        current = effective;
      }
    }
    if (buf.isNotEmpty) runs.add(ScriptRun(current ?? ScriptKind.neutral, buf.toString()));
    return runs;
  }

  /// Wraps embedded Latin runs with LRI…PDI so they keep their order inside an
  /// RTL paragraph. Used only for display; never stored in the transcript.
  static String isolateLatinRuns(String text, {bool rtlContext = true}) {
    if (!rtlContext || text.isEmpty) return text;
    final out = StringBuffer();
    for (final run in segment(text)) {
      if (run.kind == ScriptKind.ltr) {
        final trimmedRight = run.text.trimRight();
        final trailing = run.text.substring(trimmedRight.length);
        out.write('$lri$trimmedRight$pdi$trailing');
      } else {
        out.write(run.text);
      }
    }
    return out.toString();
  }

  /// Wraps a single token with LRI…PDI (e.g. for a model badge next to Persian).
  static String isolateLtr(String token) => '$lri$token$pdi';

  /// Removes explicit isolate/embedding control characters.
  static String stripIsolates(String text) {
    return text.replaceAll(RegExp('[\u2066-\u2069\u202A-\u202E\u200E\u200F]'), '');
  }

  /// True when the text contains Arabic presentation / isolate characters that
  /// could disturb rendering or copy-paste.
  static bool hasControlChars(String text) {
    for (final r in text.runes) {
      if (r == 0x2066 || r == 0x2067 || r == 0x2068 || r == 0x2069) return true;
      if (r >= 0x202A && r <= 0x202E) return true;
    }
    return false;
  }
}
