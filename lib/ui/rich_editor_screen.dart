import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../cloud/cloud_engine.dart';
import '../core/theme.dart';
import '../editor/document_exporter.dart';
import '../editor/rich_document.dart';
import '../post_processing/auto_paragraph.dart';
import '../post_processing/smart_formatting.dart';
import '../storage/models.dart';
import 'append_recording_screen.dart';
import 'providers.dart';
import 'text_tools.dart';
import 'widgets/app_widgets.dart';
import 'widgets/waveform_view.dart';

class RichEditorResult {
  final String text;
  final String richJson;
  final String? summary;
  final String? translation;

  const RichEditorResult({
    required this.text,
    required this.richJson,
    this.summary,
    this.translation,
  });
}

class RichEditorScreen extends ConsumerStatefulWidget {
  final String initialText;
  final String? initialRichJson;
  final TranscriptionRecord? record;
  final bool autoSummarize;

  const RichEditorScreen({
    super.key,
    this.initialText = '',
    this.initialRichJson,
    this.record,
    this.autoSummarize = false,
  });

  @override
  ConsumerState<RichEditorScreen> createState() => _RichEditorScreenState();
}

class _RichEditorScreenState extends ConsumerState<RichEditorScreen> {
  late RichDocument _doc;
  final List<_RichTextController> _controllers = [];
  final List<FocusNode> _focusNodes = [];
  int _activeBlock = 0;
  bool _suppress = false;

  final List<String> _undoStack = [];
  final List<String> _redoStack = [];
  DateTime _lastTypingUndo = DateTime.fromMillisecondsSinceEpoch(0);

  bool _showFind = false;
  final TextEditingController _findCtrl = TextEditingController();
  final TextEditingController _replaceCtrl = TextEditingController();
  int _findCount = 0;

  late final TextEditingController _summaryCtrl;
  late final TextEditingController _translationCtrl;
  bool _summaryBusy = false;
  bool _translationBusy = false;
  bool _exportBusy = false;

  @override
  void initState() {
    super.initState();
    _doc = RichDocument.tryParse(widget.initialRichJson) ??
        RichDocument.fromPlainText(widget.initialText);
    _summaryCtrl = TextEditingController(text: widget.record?.summary ?? '');
    _translationCtrl = TextEditingController(text: widget.record?.translation ?? '');
    _rebuildControllers();
    if (widget.autoSummarize) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _summarize();
      });
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _summaryCtrl.dispose();
    _translationCtrl.dispose();
    super.dispose();
  }

  void _rebuildControllers() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    _controllers.clear();
    _focusNodes.clear();
    for (var i = 0; i < _doc.blocks.length; i++) {
      final block = _doc.blocks[i];
      final c = _RichTextController(block);
      c.text = block.text;
      final idx = i;
      c.addListener(() => _onBlockChanged(idx));
      final f = FocusNode();
      f.addListener(() {
        if (f.hasFocus && mounted) {
          setState(() => _activeBlock = idx);
        }
      });
      _controllers.add(c);
      _focusNodes.add(f);
    }
    if (_activeBlock >= _doc.blocks.length) _activeBlock = _doc.blocks.length - 1;
  }

  void _onBlockChanged(int index) {
    if (_suppress || index >= _doc.blocks.length) return;
    final ctrl = _controllers[index];
    final block = _doc.blocks[index];
    if (block.text == ctrl.text) return;
    final now = DateTime.now();
    if (now.difference(_lastTypingUndo) > const Duration(milliseconds: 650)) {
      _pushUndo();
      _lastTypingUndo = now;
    }
    RichDocument.adjustSpansForEdit(block, block.text, ctrl.text);
    block.text = ctrl.text;
    if (mounted) setState(() {});
  }

  void _pushUndo() {
    _undoStack.add(_doc.toJsonString());
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _restore(String json) {
    final parsed = RichDocument.tryParse(json);
    if (parsed == null) return;
    _suppress = true;
    setState(() {
      _doc = parsed;
      _rebuildControllers();
    });
    _suppress = false;
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(_doc.toJsonString());
    _restore(_undoStack.removeLast());
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(_doc.toJsonString());
    _restore(_redoStack.removeLast());
  }

  void _syncActiveBlockText() {
    final ctrl = _controllers[_activeBlock];
    final block = _doc.blocks[_activeBlock];
    if (block.text != ctrl.text) {
      RichDocument.adjustSpansForEdit(block, block.text, ctrl.text);
      block.text = ctrl.text;
    }
  }

  ({int start, int end})? _selection() {
    if (_activeBlock < 0 || _activeBlock >= _controllers.length) return null;
    final c = _controllers[_activeBlock];
    if (!c.selection.isValid || c.selection.isCollapsed) return null;
    final start = c.selection.start < c.selection.end ? c.selection.start : c.selection.end;
    final end = c.selection.start < c.selection.end ? c.selection.end : c.selection.start;
    if (end <= start) return null;
    return (start: start, end: end);
  }

  void _formatInline({bool? bold, bool? italic, bool? underline, int? color, int? highlight, bool toggle = true}) {
    _syncActiveBlockText();
    final sel = _selection();
    if (sel == null) {
      showAppSnack(context, 'ابتدا بخشی از متن را انتخاب کنید');
      return;
    }
    _pushUndo();
    _doc.applyInlineStyle(
      _activeBlock,
      sel.start,
      sel.end,
      bold: bold,
      italic: italic,
      underline: underline,
      color: color,
      highlight: highlight,
      toggle: toggle,
    );
    setState(() {});
  }

  void _setBlockType(RichBlockType type) {
    _pushUndo();
    _doc.blocks[_activeBlock].type = type;
    setState(() {});
  }

  void _setAlign(RichBlockAlign align) {
    _pushUndo();
    _doc.blocks[_activeBlock].align = align;
    setState(() {});
  }

  void _addBlock({RichBlockType type = RichBlockType.paragraph}) {
    _pushUndo();
    setState(() {
      _doc.blocks.add(RichBlock(type: type));
      _rebuildControllers();
      _activeBlock = _doc.blocks.length - 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_activeBlock < _focusNodes.length) _focusNodes[_activeBlock].requestFocus();
    });
  }

  void _applyFindReplace() {
    final find = _findCtrl.text;
    if (find.isEmpty) return;
    final replace = _replaceCtrl.text;
    _pushUndo();
    var count = 0;
    for (final block in _doc.blocks) {
      if (block.text.contains(find)) {
        count += find.allMatches(block.text).length;
        block.text = block.text.replaceAll(find, replace);
        block.spans.clear();
      }
    }
    _suppress = true;
    for (var i = 0; i < _controllers.length; i++) {
      _controllers[i].text = _doc.blocks[i].text;
    }
    _suppress = false;
    setState(() {
      _findCount = count;
    });
    showAppSnack(context, count == 0 ? 'موردی پیدا نشد' : '$count مورد جایگزین شد');
  }

  void _countMatches() {
    final find = _findCtrl.text;
    var count = 0;
    if (find.isNotEmpty) {
      for (final block in _doc.blocks) {
        count += find.allMatches(block.text).length;
      }
    }
    setState(() => _findCount = count);
  }

  RichDocument _documentWithExtrasForExport() {
    final blocks = [..._doc.blocks.map((b) => b.clone())];
    final summary = _summaryCtrl.text.trim();
    if (summary.isNotEmpty) {
      blocks.add(RichBlock(text: 'خلاصهٔ جلسه', type: RichBlockType.h2));
      for (final line in summary.split('\n')) {
        blocks.add(RichBlock(text: line));
      }
    }
    final translation = _translationCtrl.text.trim();
    if (translation.isNotEmpty) {
      blocks.add(RichBlock(text: 'ترجمه', type: RichBlockType.h2));
      for (final line in translation.split('\n')) {
        blocks.add(RichBlock(text: line));
      }
    }
    return RichDocument(blocks: blocks);
  }

  /// Heading / filename base: the record's editable title when set, else the
  /// classic default title (v1.5.0).
  String get _docTitle {
    final t = widget.record?.title?.trim() ?? '';
    return t.isNotEmpty ? t : 'رونویسی VoiceAccept';
  }

  String _safeFileBase(String raw) {
    final safe = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final short = safe.length > 48 ? safe.substring(0, 48).trim() : safe;
    return short.isEmpty ? 'voiceaccept' : short;
  }

  Future<void> _export(String kind) async {
    if (_exportBusy) return;
    _exportBusy = true;
    try {
      final doc = _documentWithExtrasForExport();
      final base = await ref.read(platformBridgeProvider).getAppDocumentsDir();
      if (base == null) {
        if (mounted) showAppSnack(context, 'مسیر ذخیره در این دستگاه در دسترس نیست', error: true);
        return;
      }
      final dir = Directory(p.join(base, 'exports'));
      if (!await dir.exists()) await dir.create(recursive: true);
      final now = DateTime.now();
      final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
          '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      String path;
      String title = _docTitle;
      var srtEstimated = false;
      String mimeType;
      if (kind == 'docx') {
        final bytes = DocxExporter.buildBytes(doc, title: title);
        final f = File(p.join(dir.path, '${_safeFileBase(title)}_$stamp.docx'));
        await f.writeAsBytes(bytes, flush: true);
        path = f.path;
        mimeType = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      } else if (kind == 'srt') {
        final stored = widget.record?.timedSegments ?? const <StoredTimedSegment>[];
        final dur = (widget.record?.durationMs ?? 0) > 0
            ? widget.record!.durationMs
            : doc.flatText.length * 70;
        final built = SrtExporter.build(
          text: doc.flatText,
          segments: SrtExporter.fromStored(stored),
          durationMs: dur,
          title: title,
        );
        srtEstimated = built.estimated;
        final f = File(p.join(dir.path, '${_safeFileBase(title)}_$stamp.srt'));
        await f.writeAsString(built.content, flush: true);
        path = f.path;
        mimeType = SrtExporter.mimeType;
      } else {
        final regular = await rootBundle.load('assets/fonts/Vazirmatn-Regular.ttf');
        final bold = await rootBundle.load('assets/fonts/Vazirmatn-Bold.ttf');
        final bytes = await PdfExporter.buildBytes(
          doc,
          fontBytes: regular.buffer.asUint8List(),
          boldFontBytes: bold.buffer.asUint8List(),
          title: title,
        );
        final f = File(p.join(dir.path, '${_safeFileBase(title)}_$stamp.pdf'));
        await f.writeAsBytes(bytes, flush: true);
        path = f.path;
        mimeType = 'application/pdf';
      }
      if (!mounted) return;
      final share = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('خروجی .$kind آماده شد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (kind == 'srt' && srtEstimated)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'زمان‌بندی تقریبی است: زمان دقیق کلمه‌ها برای این رونویسی ذخیره نشده بود، پس جمله‌ها متناسب با مدت صدا زمان‌بندی شدند.',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: AppAccent.amber),
                  ),
                ),
              SelectableText(path, style: const TextStyle(fontSize: 11.5)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('بستن')),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.share_rounded, size: 17),
              label: const Text('اشتراک‌گذاری'),
            ),
          ],
        ),
      );
      if (share == true) {
        final ok = await ref.read(platformBridgeProvider).shareFile(
              path,
              mimeType: mimeType,
            );
        if (!ok && mounted) showAppSnack(context, 'اشتراک‌گذاری فایل در دسترس نبود', error: true);
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'خروجی ناموفق بود: $e', error: true);
    } finally {
      _exportBusy = false;
    }
  }

  Future<void> _shareText() async {
    final text = _doc.flatText;
    if (text.trim().isEmpty) return;
    final ok = await ref.read(platformBridgeProvider).shareText(text);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) showAppSnack(context, 'متن کپی شد');
    }
  }

  Future<void> _summarize() async {
    if (_summaryBusy) return;
    setState(() => _summaryBusy = true);
    try {
      final settings = ref.read(settingsProvider);
      final chat = await ref.read(dictationProvider.notifier).chatConfig(settings);
      final res = await ref.read(smartTextServiceProvider).summarize(_doc.flatText, chat);
      _summaryCtrl.text = res.text;
      if (mounted) {
        showAppSnack(context, res.notice.isNotEmpty ? res.notice : 'خلاصهٔ جلسه ساخته شد');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'خلاصه‌سازی ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _summaryBusy = false);
    }
  }

  Future<void> _translate(String target) async {
    if (_translationBusy) return;
    setState(() => _translationBusy = true);
    try {
      final settings = ref.read(settingsProvider);
      final chat = await ref.read(dictationProvider.notifier).chatConfig(settings);
      final res = await ref.read(smartTextServiceProvider).translate(_doc.flatText, target: target, chatConfig: chat);
      _translationCtrl.text = res.text;
      if (mounted) showAppSnack(context, target == 'en' ? 'ترجمه به انگلیسی آماده شد' : 'ترجمه به فارسی آماده شد');
    } on CloudException catch (e) {
      if (mounted) {
        showAppSnack(context, e.detail == null || e.detail!.isEmpty ? e.message : '${e.message} — ${e.detail}', error: true);
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'ترجمه ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _translationBusy = false);
    }
  }

  Future<TranscriptionRecord?> _save() async {
    _syncActiveBlockText();
    final text = _doc.flatText;
    final rich = _doc.toJsonString();
    final summary = _summaryCtrl.text.trim();
    final translation = _translationCtrl.text.trim();
    final record = widget.record;
    if (record?.id != null) {
      final updated = record!.copyWith(
        text: text.trim(),
        richContent: rich,
        summary: summary.isEmpty ? null : summary,
        translation: translation.isEmpty ? null : translation,
      );
      await ref.read(historyProvider.notifier).updateRecord(updated);
      return updated;
    }
    return null;
  }

  Future<void> _saveAndClose() async {
    final updated = await _save();
    if (!mounted) return;
    Navigator.of(context).pop(
      RichEditorResult(
        text: _doc.flatText.trim(),
        richJson: _doc.toJsonString(),
        summary: _summaryCtrl.text.trim().isEmpty ? null : _summaryCtrl.text.trim(),
        translation: _translationCtrl.text.trim().isEmpty ? null : _translationCtrl.text.trim(),
      ),
    );
    if (updated != null && mounted) {
      // ignore: use_build_context_synchronously
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ویرایش کامل متن'),
        actions: [
          RoundedIconButton(icon: 'undo', tooltip: 'واگرد', box: 34, size: 17, onPressed: _undoStack.isEmpty ? null : _undo),
          const SizedBox(width: 4),
          RoundedIconButton(icon: 'redo', tooltip: 'ازنو', box: 34, size: 17, onPressed: _redoStack.isEmpty ? null : _redo),
          const SizedBox(width: 4),
          RoundedIconButton(icon: 'share', tooltip: 'اشتراک‌گذاری', box: 34, size: 17, onPressed: _shareText),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: _saveAndClose,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text('ذخیره'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildToolbar(context, scheme, isDark),
            if (_showFind) _buildFindBar(context, scheme),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 120),
                children: [
                  _buildEditorCard(context, scheme, isDark),
                  const SizedBox(height: 8),
                  _buildActionsCard(context, scheme),
                  if (widget.record?.id != null) ...[
                    const SizedBox(height: 8),
                    _buildAppendCard(context, scheme),
                  ],
                  const SizedBox(height: 8),
                  if (_summaryCtrl.text.isNotEmpty || _summaryBusy) _buildSummaryCard(context, scheme),
                  if (_translationCtrl.text.isNotEmpty || _translationBusy) ...[
                    if (_summaryCtrl.text.isNotEmpty || _summaryBusy) const SizedBox(height: 8),
                    _buildTranslationCard(context, scheme),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, ColorScheme scheme, bool isDark) {
    Widget group(List<Widget> children) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        );
    Widget btn(IconData icon, String tip, VoidCallback? onTap, {Color? color}) => Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: Icon(icon, size: 18, color: onTap == null ? scheme.onSurfaceVariant.withValues(alpha: 0.35) : (color ?? scheme.onSurface)),
            ),
          ),
        );
    Widget textBtn(String label, String tip, VoidCallback? onTap) => Tooltip(
          message: tip,
          child: InkWell(
            borderRadius: BorderRadius.circular(9),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
              child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface)),
            ),
          ),
        );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 4, BentoSpace.page, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            group([
              btn(Icons.format_bold_rounded, 'درشت', () => _formatInline(bold: true)),
              btn(Icons.format_italic_rounded, 'کج', () => _formatInline(italic: true)),
              btn(Icons.format_underlined_rounded, 'زیرخط', () => _formatInline(underline: true)),
              btn(Icons.format_color_text_rounded, 'رنگ متن', () => _pickColor(highlight: false)),
              btn(Icons.format_color_fill_rounded, 'هایلایت', () => _pickColor(highlight: true)),
            ]),
            const SizedBox(width: 6),
            group([
              textBtn('H1', 'عنوان ۱', () => _setBlockType(RichBlockType.h1)),
              textBtn('H2', 'عنوان ۲', () => _setBlockType(RichBlockType.h2)),
              textBtn('H3', 'عنوان ۳', () => _setBlockType(RichBlockType.h3)),
              textBtn('¶', 'متن معمولی', () => _setBlockType(RichBlockType.paragraph)),
            ]),
            const SizedBox(width: 6),
            group([
              btn(Icons.format_list_bulleted_rounded, 'فهرست نقطه‌ای', () => _setBlockType(RichBlockType.bullet)),
              btn(Icons.format_list_numbered_rounded, 'فهرست شماره‌دار', () => _setBlockType(RichBlockType.numbered)),
              btn(Icons.add_rounded, 'بلوک جدید', () => _addBlock()),
            ]),
            const SizedBox(width: 6),
            group([
              btn(Icons.format_align_right_rounded, 'راست‌چین (شروع RTL)', () => _setAlign(RichBlockAlign.start)),
              btn(Icons.format_align_center_rounded, 'وسط‌چین', () => _setAlign(RichBlockAlign.center)),
              btn(Icons.format_align_left_rounded, 'چپ‌چین', () => _setAlign(RichBlockAlign.end)),
              btn(Icons.format_align_justify_rounded, 'تراز دوطرفه', () => _setAlign(RichBlockAlign.justify)),
            ]),
            const SizedBox(width: 6),
            btn(Icons.search_rounded, 'جست‌وجو و جایگزینی', () {
              setState(() => _showFind = !_showFind);
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _pickColor({required bool highlight}) async {
    final colors = <int>[
      0xFF0F172A, 0xFFEF4444, 0xFFF59E0B, 0xFF10B981, 0xFF0EA5E9, 0xFF2563EB, 0xFF64748B,
    ];
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(highlight ? 'رنگ هایلایت' : 'رنگ متن',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final c in colors)
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => Navigator.pop(ctx, c),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
                        ),
                      ),
                    ),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => Navigator.pop(ctx, 0),
                    child: Container(
                      width: 38,
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Theme.of(ctx).colorScheme.outlineVariant),
                      ),
                      child: const Icon(Icons.format_color_reset_rounded, size: 18),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (highlight) {
      _formatInline(highlight: selected == 0 ? null : selected, toggle: false);
      if (selected == 0) {
        final sel = _selection();
        _pushUndo();
        if (sel != null) _doc.clearInlineStyle(_activeBlock, sel.start, sel.end);
        setState(() {});
      }
    } else {
      _formatInline(color: selected == 0 ? null : selected, toggle: false);
      if (selected == 0) {
        final sel = _selection();
        _pushUndo();
        if (sel != null) _doc.clearInlineStyle(_activeBlock, sel.start, sel.end);
        setState(() {});
      }
    }
  }

  Widget _buildFindBar(BuildContext context, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 6),
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _findCtrl,
              onChanged: (_) => _countMatches(),
              decoration: const InputDecoration(hintText: 'جست‌وجو…', isDense: true),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _replaceCtrl,
              decoration: const InputDecoration(hintText: 'جایگزین…', isDense: true),
            ),
          ),
          const SizedBox(width: 6),
          TonalPillButton(label: 'جایگزینی همه', icon: 'reset', onPressed: _applyFindReplace),
          if (_findCount > 0) ...[
            const SizedBox(width: 6),
            Text('$_findCount', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
        ],
      ),
    );
  }

  Widget _buildEditorCard(BuildContext context, ColorScheme scheme, bool isDark) {
    return BentoCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AppIconInline('edit'),
              const SizedBox(width: 7),
              Expanded(
                child: Text('سند',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w700)),
              ),
              MiniTag('${_doc.wordCount} واژه', AppAccent.sky, icon: 'sparkles'),
              const SizedBox(width: 4),
              MiniTag('${_doc.charCount} نویسه', AppAccent.teal),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _doc.blocks.length; i++) _buildBlock(i, scheme, isDark),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TonalPillButton(
              label: 'افزودن پاراگراف',
              icon: 'sparkles',
              onPressed: () => _addBlock(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBlock(int i, ColorScheme scheme, bool isDark) {
    final block = _doc.blocks[i];
    final ctrl = _controllers[i];
    final rtl = _containsPersian(block.text) || block.text.trim().isEmpty;
    final headingSize = switch (block.type) {
      RichBlockType.h1 => 22.0,
      RichBlockType.h2 => 18.5,
      RichBlockType.h3 => 16.0,
      _ => 14.2,
    };
    final align = switch (block.align) {
      RichBlockAlign.center => TextAlign.center,
      RichBlockAlign.end => (rtl ? TextAlign.left : TextAlign.right),
      RichBlockAlign.justify => TextAlign.justify,
      RichBlockAlign.start => (rtl ? TextAlign.right : TextAlign.left),
    };
    return Padding(
      padding: EdgeInsets.only(bottom: block.type == RichBlockType.paragraph ? 2 : 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (block.type == RichBlockType.bullet)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 7, end: 6),
              child: Text('•', style: TextStyle(fontSize: headingSize, fontWeight: FontWeight.w700, color: scheme.primary)),
            )
          else if (block.type == RichBlockType.numbered)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 7, end: 6),
              child: Text('${_numberFor(i)}.', style: TextStyle(fontSize: headingSize, fontWeight: FontWeight.w700, color: scheme.primary)),
            ),
          Expanded(
            child: TextField(
              controller: ctrl,
              focusNode: _focusNodes[i],
              maxLines: null,
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              textAlign: align,
              style: TextStyle(
                fontFamily: AppTheme.persianFamily,
                fontSize: headingSize,
                height: block.isHeading ? 1.55 : 1.9,
                fontWeight: block.isHeading ? FontWeight.w700 : FontWeight.w400,
              ),
              decoration: InputDecoration(
                hintText: i == 0 ? 'متن را اینجا بنویسید…' : '',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _numberFor(int index) {
    var n = 0;
    for (var i = 0; i <= index; i++) {
      if (_doc.blocks[i].type == RichBlockType.numbered) {
        n++;
      } else if (i < index) {
        n = 0;
      }
    }
    return n == 0 ? 1 : n;
  }

  void _replaceDocWithText(String text) {
    _undoStack.add(_doc.toJsonString());
    _redoStack.clear();
    _doc = RichDocument.fromPlainText(text);
    _activeBlock = 0;
    _rebuildControllers();
    if (mounted) setState(() {});
  }

  Widget _buildActionsCard(BuildContext context, ColorScheme scheme) {
    return BentoCard(
      padding: const EdgeInsets.all(11),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          TonalPillButton(
            label: 'کارها و قرارها',
            icon: 'check',
            onPressed: () => showActionItemsSheet(context, ref, text: _doc.flatText),
          ),
          TonalPillButton(
            label: 'قالب‌بندی هوشمند',
            icon: 'sparkles',
            onPressed: () {
              final before = _doc.flatText;
              final out = SmartFormatter.apply(before);
              _replaceDocWithText(out);
              showAppSnack(context, out == before ? 'تغییری لازم نبود' : 'قالب‌بندی هوشمند اعمال شد');
            },
          ),
          TonalPillButton(
            label: 'بندبندی خودکار',
            icon: 'file_audio',
            onPressed: () {
              _replaceDocWithText(AutoParagraph.apply(_doc.flatText));
              showAppSnack(context, 'بندبندی خودکار اعمال شد');
            },
          ),
          TonalPillButton(
            label: _summaryBusy ? 'در حال خلاصه…' : 'خلاصهٔ جلسه',
            icon: 'sparkles',
            onPressed: _summaryBusy ? null : _summarize,
          ),
          PopupMenuButton<String>(
            tooltip: 'ترجمهٔ زنده',
            onSelected: _translate,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'en', child: Text('ترجمه به انگلیسی')),
              PopupMenuItem(value: 'fa', child: Text('ترجمه به فارسی')),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon('globe', size: 15, color: scheme.primary),
                  const SizedBox(width: 5),
                  Text(_translationBusy ? 'در حال ترجمه…' : 'ترجمهٔ زنده',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary)),
                ],
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'خروجی سند',
            onSelected: _export,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'docx', child: Text('خروجی Word (.docx)')),
              PopupMenuItem(value: 'pdf', child: Text('خروجی PDF (فارسی)')),
              PopupMenuItem(value: 'srt', child: Text('خروجی زیرنویس SRT')),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: AppAccent.teal.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppAccent.teal.withValues(alpha: 0.24)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon('download', size: 15, color: AppAccent.teal),
                  const SizedBox(width: 5),
                  Text(_exportBusy ? 'در حال خروجی…' : 'خروجی Word/PDF/SRT',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppAccent.teal)),
                ],
              ),
            ),
          ),
          TonalPillButton(
            label: 'کپی همه',
            icon: 'copy',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: _doc.flatText));
              if (mounted) showAppSnack(context, 'متن کپی شد');
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAppendCard(BuildContext context, ColorScheme scheme) {
    return BentoCard(
      padding: const EdgeInsets.all(11),
      child: Row(
        children: [
          const AppIconInline('mic'),
          const SizedBox(width: 8),
          Expanded(
            child: Text('این یادداشت را می‌توانید ادامه دهید؛ ضبط جدید با زمان به همین سند اضافه می‌شود.',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6)),
          ),
          const SizedBox(width: 8),
          TonalPillButton(
            label: 'ادامهٔ ضبط',
            icon: 'mic',
            onPressed: () async {
              await _save();
              if (!mounted) return;
              final rec = widget.record;
              if (rec == null) return;
              await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => AppendRecordingScreen(record: rec),
              ));
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(BuildContext context, ColorScheme scheme) {
    return BentoCard(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AppIconInline('sparkles', color: AppAccent.sky),
              const SizedBox(width: 7),
              Expanded(
                child: Text('خلاصه و اقدامات جلسه',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              RoundedIconButton(
                icon: 'copy',
                tooltip: 'کپی خلاصه',
                box: 30,
                size: 15,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _summaryCtrl.text));
                  if (mounted) showAppSnack(context, 'خلاصه کپی شد');
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _summaryCtrl,
            maxLines: null,
            minLines: 4,
            style: const TextStyle(fontFamily: AppTheme.persianFamily, fontSize: 12.8, height: 1.8),
            decoration: const InputDecoration(
              hintText: 'خلاصه اینجا نمایش داده می‌شود و قابل ویرایش است…',
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTranslationCard(BuildContext context, ColorScheme scheme) {
    return BentoCard(
      padding: const EdgeInsets.all(11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AppIconInline('globe', color: AppAccent.teal),
              const SizedBox(width: 7),
              Expanded(
                child: Text('ترجمه',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              ),
              RoundedIconButton(
                icon: 'copy',
                tooltip: 'کپی ترجمه',
                box: 30,
                size: 15,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _translationCtrl.text));
                  if (mounted) showAppSnack(context, 'ترجمه کپی شد');
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _translationCtrl,
            maxLines: null,
            minLines: 3,
            style: const TextStyle(fontFamily: AppTheme.persianFamily, fontSize: 12.8, height: 1.8),
            decoration: const InputDecoration(isDense: true),
          ),
        ],
      ),
    );
  }

  static bool _containsPersian(String text) {
    for (final r in text.runes) {
      if (r >= 0x0600 && r <= 0x06FF) return true;
    }
    return false;
  }
}

class _RichTextController extends TextEditingController {
  RichBlock block;

  _RichTextController(this.block);

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, bool? withComposing}) {
    final base = style ?? const TextStyle(fontSize: 14);
    final text = this.text;
    if (text.isEmpty || block.spans.isEmpty) {
      return TextSpan(style: base, text: text);
    }
    final boundaries = <int>{0, text.length};
    for (final s in block.spans) {
      if (s.start > 0 && s.start < text.length) boundaries.add(s.start);
      if (s.end > 0 && s.end < text.length) boundaries.add(s.end);
    }
    final sorted = boundaries.toList()..sort();
    final children = <InlineSpan>[];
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
      TextStyle s = base;
      if (active != null) {
        if (active.bold) s = s.copyWith(fontWeight: FontWeight.w700);
        if (active.italic) s = s.copyWith(fontStyle: FontStyle.italic);
        if (active.underline) s = s.copyWith(decoration: TextDecoration.underline);
        if (active.color != null) s = s.copyWith(color: Color(active.color!));
        if (active.highlight != null) {
          s = s.copyWith(backgroundColor: Color(active.highlight!).withValues(alpha: 0.35));
        }
      }
      children.add(TextSpan(style: s, text: text.substring(a, b)));
    }
    return TextSpan(style: base, children: children);
  }
}
