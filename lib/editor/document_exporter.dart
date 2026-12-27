import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../post_processing/exporters.dart';
import '../storage/models.dart';
import 'rich_document.dart';

/// Real .docx (WordprocessingML) exporter. Keeps RTL paragraphs, heading
/// styles, bold/italic/underline runs and list markers.
class DocxExporter {
  DocxExporter._();

  static String _esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static bool _hasPersian(String s) {
    for (final r in s.runes) {
      if (r >= 0x0600 && r <= 0x06FF) return true;
    }
    return false;
  }

  static String _align(RichBlockAlign a) => switch (a) {
        RichBlockAlign.center => 'center',
        RichBlockAlign.end => 'left',
        RichBlockAlign.justify => 'both',
        RichBlockAlign.start => 'right', // RTL start
      };

  static String _styleId(RichBlockType t) => switch (t) {
        RichBlockType.h1 => 'Heading1',
        RichBlockType.h2 => 'Heading2',
        RichBlockType.h3 => 'Heading3',
        _ => 'Normal',
      };

  /// Builds run XML for a block, splitting text at span boundaries.
  static String _runsXml(RichBlock block) {
    final text = block.text;
    if (text.isEmpty) return '';
    final boundaries = <int>{0, text.length};
    for (final s in block.spans) {
      if (s.start > 0 && s.start < text.length) boundaries.add(s.start);
      if (s.end > 0 && s.end < text.length) boundaries.add(s.end);
    }
    final sorted = boundaries.toList()..sort();
    final sb = StringBuffer();
    for (var i = 0; i + 1 < sorted.length; i++) {
      final a = sorted[i];
      final b = sorted[i + 1];
      if (b <= a) continue;
      RichTextSpan? active;
      for (final s in block.spans) {
        if (s.start <= a && a < s.end) {
          active = s;
          break;
        }
      }
      final part = text.substring(a, b);
      final rPr = StringBuffer();
      if (active?.bold == true) rPr.write('<w:b/>');
      if (active?.italic == true) rPr.write('<w:i/>');
      if (active?.underline == true) rPr.write('<w:u w:val="single"/>');
      if (active?.color != null) {
        final hex = (active!.color! & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
        rPr.write('<w:color w:val="$hex"/>');
      }
      if (_hasPersian(part)) {
        rPr.write('<w:rtl/><w:lang w:bidi="fa-IR"/>');
      }
      final rPrXml = rPr.isEmpty ? '' : '<w:rPr>$rPr</w:rPr>';
      sb.write('<w:r>$rPrXml<w:t xml:space="preserve">${_esc(part)}</w:t></w:r>');
    }
    return sb.toString();
  }

  static String documentXml(RichDocument doc) {
    final sb = StringBuffer();
    sb.write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>');
    sb.write('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">');
    sb.write('<w:body>');
    var listNumber = 0;
    for (final block in doc.blocks) {
      if (block.type == RichBlockType.numbered) {
        listNumber++;
      } else {
        listNumber = 0;
      }
      final paragraph = StringBuffer();
      paragraph.write('<w:pPr>');
      paragraph.write('<w:bidi/>');
      paragraph.write('<w:jc w:val="${_align(block.align)}"/>');
      paragraph.write('<w:pStyle w:val="${_styleId(block.type)}"/>');
      paragraph.write('</w:pPr>');
      var prefix = '';
      if (block.type == RichBlockType.bullet) prefix = '• ';
      if (block.type == RichBlockType.numbered) prefix = '${listNumber > 0 ? listNumber : 1}. ';
      final content = prefix.isEmpty ? block : RichBlock.fromJson(block.toJson());
      if (prefix.isNotEmpty) {
        content.text = '$prefix${block.text}';
      }
      sb.write('<w:p>$paragraph${_runsXml(content)}</w:p>');
      if (block.type == RichBlockType.h1 ||
          block.type == RichBlockType.h2 ||
          block.type == RichBlockType.h3) {
        // Section break/next paragraph spacing comes from the heading style.
      }
    }
    // A4 page setup with RTL section.
    sb.write('<w:sectPr><w:bidi/><w:pgSz w:w="11906" w:h="16838"/>'
        '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr>');
    sb.write('</w:body></w:document>');
    return sb.toString();
  }

  static String stylesXml() => '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Vazirmatn" w:hAnsi="Vazirmatn" w:cs="Vazirmatn"/>'
      '<w:sz w:val="24"/><w:szCs w:val="24"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:bidi/><w:spacing w:after="120" w:line="360" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/>'
      '<w:rPr><w:b/><w:sz w:val="40"/><w:szCs w:val="40"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/>'
      '<w:rPr><w:b/><w:sz w:val="32"/><w:szCs w:val="32"/></w:rPr></w:style>'
      '<w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/>'
      '<w:rPr><w:b/><w:sz w:val="28"/><w:szCs w:val="28"/></w:rPr></w:style>'
      '</w:styles>';

  static Uint8List buildBytes(RichDocument doc, {String? title}) {
    final archive = Archive();
    void add(String name, String content) {
      final bytes = utf8.encode(content);
      archive.addFile(ArchiveFile.bytes(name, bytes));
    }

    add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
        '</Types>');
    add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '</Relationships>');
    add('word/_rels/document.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>');
    add('word/document.xml', documentXml(
      (title != null && title.trim().isNotEmpty)
          ? RichDocument(blocks: [
              RichBlock(text: title.trim(), type: RichBlockType.h2, align: RichBlockAlign.center),
              ...doc.blocks.map((b) => b.clone()),
            ])
          : doc,
    ));
    add('word/styles.xml', stylesXml());
    final encoded = ZipEncoder().encodeBytes(archive);
    return Uint8List.fromList(encoded);
  }
}

/// Persian-capable vector PDF exporter. Embeds a TTF font (Vazirmatn) and
/// uses the pdf package's Arabic shaper + bidi with RTL paragraphs.
class PdfExporter {
  PdfExporter._();

  static RichDocument _effectiveDoc(RichDocument doc, String? title) {
    if (title == null || title.trim().isEmpty) return doc;
    return RichDocument(blocks: [
      RichBlock(text: title.trim(), type: RichBlockType.h2, align: RichBlockAlign.center),
      ...doc.blocks.map((b) => b.clone()),
    ]);
  }

  static Future<Uint8List> buildBytes(
    RichDocument doc, {
    required Uint8List fontBytes,
    Uint8List? boldFontBytes,
    String? title,
  }) async {
    final pdf = pw.Document();
    final base = pw.Font.ttf(ByteData.sublistView(fontBytes));
    final bold = boldFontBytes != null ? pw.Font.ttf(ByteData.sublistView(boldFontBytes)) : base;
    final theme = pw.ThemeData.withFont(base: base, bold: bold, italic: base, boldItalic: bold);
    final effective = _effectiveDoc(doc, title);

    pw.TextStyle baseStyle({double size = 12, bool isBold = false, bool underline = false, PdfColor? color}) =>
        pw.TextStyle(
          font: isBold ? bold : base,
          fontNormal: base,
          fontBold: bold,
          fontSize: size,
          fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          decoration: underline ? pw.TextDecoration.underline : pw.TextDecoration.none,
          color: color ?? PdfColors.grey900,
        );

    pw.TextAlign alignOf(RichBlockAlign a) => switch (a) {
          RichBlockAlign.center => pw.TextAlign.center,
          RichBlockAlign.end => pw.TextAlign.left,
          RichBlockAlign.justify => pw.TextAlign.justify,
          RichBlockAlign.start => pw.TextAlign.right,
        };

    final widgets = <pw.Widget>[];
    var number = 0;
    for (final block in effective.blocks) {
      if (block.type == RichBlockType.numbered) {
        number++;
      } else {
        number = 0;
      }
      final headingSize = switch (block.type) {
        RichBlockType.h1 => 20.0,
        RichBlockType.h2 => 17.0,
        RichBlockType.h3 => 14.5,
        _ => 12.0,
      };
      final isHeading = block.isHeading;
      final prefix = block.type == RichBlockType.bullet
          ? '• '
          : block.type == RichBlockType.numbered
              ? '${number > 0 ? number : 1}. '
              : '';
      final text = block.text.isEmpty ? ' ' : '$prefix${block.text}';
      // Inline rich text when the block has styled spans.
      pw.Widget child;
      final textAlign = alignOf(block.align);
      if (block.spans.isEmpty || block.text.isEmpty) {
        child = pw.Text(
          text,
          textDirection: pw.TextDirection.rtl,
          textAlign: textAlign,
          style: baseStyle(size: headingSize, isBold: isHeading),
        );
      } else {
        final boundaries = <int>{0, text.length};
        final offset = prefix.length;
        for (final s in block.spans) {
          if (s.start + offset > 0 && s.start + offset < text.length) {
            boundaries.add(s.start + offset);
          }
          if (s.end + offset > 0 && s.end + offset < text.length) {
            boundaries.add(s.end + offset);
          }
        }
        final sorted = boundaries.toList()..sort();
        final children = <pw.InlineSpan>[];
        for (var i = 0; i + 1 < sorted.length; i++) {
          final a = sorted[i];
          final b = sorted[i + 1];
          if (b <= a) continue;
          RichTextSpan? active;
          for (final s in block.spans) {
            if (s.start + offset <= a && a < s.end + offset) {
              active = s;
              break;
            }
          }
          children.add(pw.TextSpan(
            text: text.substring(a, b),
            style: baseStyle(
              size: headingSize,
              isBold: isHeading || (active?.bold ?? false),
              underline: active?.underline ?? false,
            ).copyWith(
              fontStyle: (active?.italic ?? false) ? pw.FontStyle.italic : pw.FontStyle.normal,
              color: active?.color != null && active!.color! != 0
                  ? PdfColor.fromInt(active.color!)
                  : (active?.highlight != null && active!.highlight! != 0
                      ? PdfColor.fromInt(active.highlight!)
                      : PdfColors.grey900),
            ),
          ));
        }
        child = pw.RichText(
          text: pw.TextSpan(children: children, style: baseStyle(size: headingSize, isBold: isHeading)),
          textDirection: pw.TextDirection.rtl,
          textAlign: textAlign,
        );
      }
      widgets.add(pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 6),
        child: child,
      ));
    }
    if (widgets.isEmpty) {
      widgets.add(pw.Text(' ', style: baseStyle()));
    }

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      textDirection: pw.TextDirection.rtl,
      theme: theme,
      build: (_) => widgets,
    ));
    return Uint8List.fromList(await pdf.save());
  }
}

/// Result of building an .srt file.
class SrtBuildResult {
  final String content;
  final int segmentCount;

  /// True when the file was built from sentence estimation instead of real
  /// word/sentence timestamps (the UI tells the user «زمان‌بندی تقریبی»).
  final bool estimated;

  const SrtBuildResult({required this.content, required this.segmentCount, required this.estimated});
}

/// Real .srt subtitle exporter (UTF-8, `HH:MM:SS,mmm --> HH:MM:SS,mmm`).
///
/// Sits next to [DocxExporter] / [PdfExporter] and is shared by the dictation
/// studio (after a recording) and the history records (v1.5.0).
///  - When real word/sentence timestamps exist ([segments] or the record's
///    stored [StoredTimedSegment]s), they are used as-is.
///  - Otherwise the text is split into sentences and the times are estimated
///    proportionally from the audio duration (`estimated = true`).
class SrtExporter {
  SrtExporter._();

  static String get mimeType => 'application/x-subrip';

  static List<TranscriptSegment> fromStored(List<StoredTimedSegment> timed) => [
        for (final s in timed)
          if (s.text.trim().isNotEmpty)
            TranscriptSegment(startMs: s.startMs, endMs: s.endMs, text: s.text.trim()),
      ];

  /// Builds the .srt content from [text], optional timed [segments] and the
  /// audio [durationMs].
  static SrtBuildResult build({
    required String text,
    List<TranscriptSegment> segments = const [],
    int durationMs = 0,
    String? title,
  }) {
    final clean = text.trim();
    final valid = segments.where((s) => s.text.trim().isNotEmpty).toList();
    if (valid.isNotEmpty) {
      final sorted = [...valid]..sort((a, b) => a.startMs.compareTo(b.startMs));
      return SrtBuildResult(
        content: Exporters.toSrt(sorted),
        segmentCount: sorted.length,
        estimated: false,
      );
    }
    if (clean.isEmpty) {
      return const SrtBuildResult(content: '', segmentCount: 0, estimated: false);
    }
    final dur = durationMs > 0 ? durationMs : clean.length * 70;
    final approx = Exporters.approximateSegments(clean, dur);
    return SrtBuildResult(
      content: Exporters.toSrt(approx),
      segmentCount: approx.length,
      estimated: true,
    );
  }

  /// True when the model output carries real timestamps that justify a
  /// «real» SRT (used for the UI hint).
  static bool hasRealTimestamps(List<TranscriptSegment> segments) =>
      segments.any((s) => s.endMs > s.startMs && s.text.trim().isNotEmpty);

  /// Default file name for an SRT export using the record title when present.
  static String fileName({String? title, DateTime? now}) {
    final d = now ?? DateTime.now();
    final stamp = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}_'
        '${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}${d.second.toString().padLeft(2, '0')}';
    final raw = (title ?? '').trim();
    if (raw.isEmpty) return 'voiceaccept_$stamp.srt';
    final safe = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = safe.length > 48 ? safe.substring(0, 48).trim() : safe;
    return short.isEmpty ? 'voiceaccept_$stamp.srt' : '$short.srt';
  }
}
