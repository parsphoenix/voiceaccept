import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../cloud/translation_gate.dart';
import '../core/draft_store.dart';
import '../core/formatting.dart';
import '../core/theme.dart';
import '../inference/model_advisor.dart';
import '../post_processing/auto_paragraph.dart';
import '../post_processing/edit_learner.dart';
import '../editor/document_exporter.dart';
import '../editor/export_saver.dart';
import '../post_processing/exporters.dart';
import '../post_processing/language_mode.dart';
import '../post_processing/smart_formatting.dart';
import '../storage/models.dart';
import '../storage/session_journal.dart';
import '../system_integration/platform_bridge.dart';
import 'desktop_file_picker.dart';
import 'focus_dictation_screen.dart';
import 'providers.dart';
import 'rich_editor_screen.dart';
import 'text_tools.dart';
import 'widgets/app_widgets.dart';
import 'widgets/bubble_quick_toggle.dart';
import 'widgets/transcription_toolbar.dart';
import 'widgets/waveform_view.dart';

class DictationStudioScreen extends ConsumerStatefulWidget {
  const DictationStudioScreen({super.key});

  @override
  ConsumerState<DictationStudioScreen> createState() => _DictationStudioScreenState();
}

class _DictationStudioScreenState extends ConsumerState<DictationStudioScreen> with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _editorScroll = ScrollController();
  final ScrollController _previewScroll = ScrollController();
  DraftStore? _draft;
  bool _draftReady = false;

  final List<String> _undo = [];
  final List<String> _redo = [];
  String _lastText = '';
  DateTime _lastUndoPush = DateTime.fromMillisecondsSinceEpoch(0);
  bool _suppressChange = false;

  /// Text as produced by the engine (used by the self-learning dictionary to
  /// compare the user's corrections against).
  String _autoText = '';
  bool _srtEstimated = false;
  bool _srtHasReal = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    _initDraft();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _checkSharedAudio();
        _checkRecoverableSession();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // v1.6.0: the app may have been brought to front by a share intent.
    if (state == AppLifecycleState.resumed && mounted) {
      _checkSharedAudio();
    }
  }

  /// v1.6.0 Share-to-VoiceAccept: transcriber a file shared from Telegram /
  /// WhatsApp / a file app as soon as the studio is visible.
  Future<void> _checkSharedAudio() async {
    if (!mounted) return;
    final state = ref.read(dictationProvider);
    if (state.isListening || state.isBusy || state.batchRunning) return;
    final bridge = ref.read(platformBridgeProvider);
    PickedFile? file;
    try {
      file = await bridge.getSharedAudio();
    } catch (_) {
      file = null;
    }
    if (file == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('فایل صوتی به اشتراک گذاشته شد'),
        content: Text('«${file!.name}» از برنامهٔ دیگری ارسال شده است. همین حالا رونویسی شود؟',
            style: const TextStyle(fontSize: 12.5, height: 1.7)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('بعداً')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('رونویسی فایل')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    ref.read(studioModeProvider.notifier).set(StudioMode.file);
    await _transcribePickedFile(file);
  }

  /// v1.6.0: after an app kill mid-recording, offer one-tap recovery of the
  /// audio + transcript from the crash-safe session journal.
  Future<void> _checkRecoverableSession() async {
    if (!mounted) return;
    try {
      final base = await ref.read(platformBridgeProvider).getAppDocumentsDir();
      if (base == null) return;
      final root = Directory(base);
      final sessions = await SessionJournal.listRecoverable(root);
      if (sessions.isEmpty || !mounted) return;
      final s = sessions.first;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('بازیابی ضبط ناتمام'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'یک ضبط ناتمام از ${Fmt.dateTimeFa(s.startedAtMs)} پیدا شد '
                '(${s.hasAudio ? 'با صدا' : 'بدون صدا'}${s.durationMs > 0 ? ' · ${Fmt.duration(s.durationMs)}' : ''}). '
                'اگر برنامه وسط ضبط بسته یا متوقف شده باشد، می‌توانید متن و صدا را بازیابی کنید.',
                style: const TextStyle(fontSize: 12.3, height: 1.7),
              ),
              if (s.text.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(s.text.trim(), maxLines: 4, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.8, height: 1.7)),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await SessionJournal.discardSession(root, s.id);
                if (ctx.mounted) Navigator.pop(ctx, false);
              },
              child: const Text('دور انداختن'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بازیابی ضبط ناتمام')),
          ],
        ),
      );
      if (ok != true) {
        // Remaining recoverable sessions can be offered next launch.
        return;
      }
      String? audioPath;
      if (s.hasAudio) audioPath = await SessionJournal.recoverAudio(root, s);
      final recoveredText = s.text.trim();
      if (!mounted) return;
      if (recoveredText.isNotEmpty) {
        _setTextProgrammatically(recoveredText);
        ref.read(dictationProvider.notifier).setText(recoveredText);
      }
      if (recoveredText.isNotEmpty || audioPath != null) {
        final savedId = await ref.read(historyProvider.notifier).add(TranscriptionRecord(
              text: recoveredText,
              createdAtMs: s.startedAtMs > 0 ? s.startedAtMs : DateTime.now().millisecondsSinceEpoch,
              durationMs: s.durationMs,
              language: LanguageModeX.fromKey(ref.read(settingsProvider).languageMode).historyLanguage,
              source: 'mic',
              audioPath: audioPath,
            ));
        if (savedId != null) {
          // ignore: unused_local_variable
          final _ = savedId;
        }
      }
      await SessionJournal.discardSession(root, s.id);
      if (mounted) {
        showAppSnack(context, recoveredText.isNotEmpty ? 'ضبط ناتمام بازیابی و در تاریخچه ذخیره شد' : 'صدای ضبط ناتمام بازیابی شد');
      }
    } catch (_) {
      // recovery is best-effort and must never block the studio
    }
  }

  Future<void> _initDraft() async {
    try {
      final base = await ref.read(platformBridgeProvider).getAppDocumentsDir();
      if (base != null) {
        final dir = Directory(p.join(base, 'drafts'));
        if (!await dir.exists()) await dir.create(recursive: true);
        _draft = DraftStore(directory: dir);
        final saved = await _draft!.load();
        if (mounted && saved.trim().isNotEmpty && _controller.text.isEmpty) {
          _suppressChange = true;
          _controller.text = saved;
          _lastText = saved;
          _suppressChange = false;
        }
      }
    } catch (_) {
      // draft persistence is best-effort
    } finally {
      if (mounted) setState(() => _draftReady = true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draft?.flush();
    _draft?.dispose();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _editorScroll.dispose();
    _previewScroll.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (_suppressChange) return;
    if (_focusNode.hasFocus) _scheduleEditorScroll();
    final text = _controller.text;
    if (text == _lastText) return;
    final now = DateTime.now();
    if (_undo.isEmpty || _undo.last != _lastText) {
      if (now.difference(_lastUndoPush) > const Duration(milliseconds: 400)) {
        _undo.add(_lastText);
        if (_undo.length > 60) _undo.removeAt(0);
        _lastUndoPush = now;
        _redo.clear();
      }
    }
    _lastText = text;
    _draft?.save(text);
    if (mounted) setState(() {});
  }

  void _scheduleEditorScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_editorScroll.hasClients) return;
      final sel = _controller.selection;
      if (!sel.isValid) return;
      final max = _editorScroll.position.maxScrollExtent;
      if (max <= 0) return;
      // Keep the caret comfortably visible while typing/streaming long text.
      final ratio = _controller.text.isEmpty ? 0.0 : (sel.extentOffset / _controller.text.length).clamp(0.0, 1.0);
      final target = (ratio * max).clamp(0.0, max);
      if ((target - _editorScroll.offset).abs() > 24) {
        _editorScroll.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
      }
    });
  }

  double _editorFontSize(AppSettings s) => switch (s.editorFontSize) {
        'small' => 12.6,
        'large' => 16.4,
        _ => 14.2,
      };

  void _cycleEditorFontSize(AppSettings s) {
    final next = switch (s.editorFontSize) {
      'small' => 'medium',
      'medium' => 'large',
      _ => 'small',
    };
    ref.read(settingsProvider.notifier).update((cur) => cur.copyWith(editorFontSize: next));
  }

  /// v1.8.0: «حالت تمرکز» entry — opened from the button below the
  /// transcription box (no longer in the top app bar).
  Future<void> _openFocus() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const FocusDictationScreen(),
    ));
    if (!mounted) return;
    final s = ref.read(dictationProvider);
    if (s.confirmedText.trim().isNotEmpty && _controller.text != s.confirmedText && !_focusNode.hasFocus) {
      _setTextProgrammatically(s.confirmedText);
      _autoText = s.confirmedText;
    }
  }

  /// v1.8.0: dispatches the grouped transcription toolbar actions.
  void _onToolAction(String id, bool hasText) {
    switch (id) {
      case 'export_txt':
        _export('txt');
      case 'export_md':
        _export('md');
      case 'export_srt':
        _export('srt');
      case 'share':
        _share();
      case 'smart_format':
        _applySmartFormatting();
      case 'auto_paragraph':
        _applyAutoParagraph();
      case 'actions':
        if (hasText) showActionItemsSheet(context, ref, text: _controller.text.trim());
      case 'diarization':
        if (hasText) {
          showDiarizationSheet(
            context,
            ref,
            text: _controller.text.trim(),
            onReplace: (v) {
              _undo.add(_controller.text);
              _setTextProgrammatically(v);
              ref.read(dictationProvider.notifier).setText(v);
              _draft?.save(v);
            },
          );
        }
      case 'rich_edit':
        _openRichEditor();
      case 'edit':
        _focusNode.requestFocus();
        setState(() {});
      case 'copy':
        _copy();
      case 'cut':
        _cut();
      case 'clear':
        _clear();
    }
  }

  Future<void> _openRichEditor() async {
    final text = _currentText();
    final recId = ref.read(dictationProvider).lastRecordId;
    TranscriptionRecord? rec;
    if (recId != null) {
      try {
        rec = await ref.read(transcriptionRepositoryProvider).getById(recId);
      } catch (_) {}
    }
    if (!mounted) return;
    final res = await Navigator.of(context).push<RichEditorResult>(
      MaterialPageRoute(
        builder: (_) => RichEditorScreen(
          initialText: rec?.text.trim().isNotEmpty == true ? rec!.text : text,
          initialRichJson: rec?.richContent,
          record: rec,
        ),
      ),
    );
    if (res == null || !mounted) return;
    _undo.add(_controller.text);
    _setTextProgrammatically(res.text);
    ref.read(dictationProvider.notifier).setText(res.text);
    _draft?.save(res.text);
    if (rec != null) {
      // RichEditorScreen already saved the record when `record.id` existed.
    } else if (recId != null) {
      final items = ref.read(historyProvider).items;
      for (final r in items) {
        if (r.id == recId) {
          await ref.read(historyProvider.notifier).updateRecord(r.copyWith(
                text: res.text,
                richContent: res.richJson,
                summary: res.summary,
                translation: res.translation,
              ));
          break;
        }
      }
    }
    if (mounted) setState(() {});
  }

  void _setTextProgrammatically(String text) {
    _suppressChange = true;
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
    _lastText = text;
    _suppressChange = false;
  }

  void _undoEdit() {
    if (_undo.isEmpty) return;
    _redo.add(_controller.text);
    _setTextProgrammatically(_undo.removeLast());
    ref.read(dictationProvider.notifier).setText(_controller.text);
    if (mounted) setState(() {});
  }

  void _redoEdit() {
    if (_redo.isEmpty) return;
    _undo.add(_controller.text);
    _setTextProgrammatically(_redo.removeLast());
    ref.read(dictationProvider.notifier).setText(_controller.text);
    if (mounted) setState(() {});
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
    if (!_focusNode.hasFocus) {
      final edited = _controller.text.trim();
      final produced = _autoText.trim();
      // Commit the manual edit into the controller state.
      if (edited != ref.read(dictationProvider).confirmedText.trim()) {
        ref.read(dictationProvider.notifier).setText(_controller.text);
      }
      if (produced.isNotEmpty && edited.isNotEmpty && produced != edited) {
        final suggestions = EditLearner.suggest(produced, edited);
        if (suggestions.isNotEmpty) {
          _offerLearning(suggestions);
        }
      }
      _autoText = edited;
    }
  }

  Future<void> _offerLearning(List<DictionarySuggestion> suggestions) async {
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppIconInline('sparkles', color: AppAccent.sky),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('یادگیری از اصلاح شما',
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'این اصلاح‌ها را به دیکشنری شخصی اضافه کنم تا دفعهٔ بعد خودکار درست نوشته شوند؟',
                style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 12.2, height: 1.6),
              ),
              const SizedBox(height: 10),
              for (final s in suggestions)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppAccent.sky.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppAccent.sky.withValues(alpha: 0.2)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('«${s.spoken}»  ←  ${s.replacement}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                      MiniTag(s.kind == 'phonetic' ? 'قاعدهٔ آوایی' : 'عبارت دقیق', AppAccent.sky),
                    ],
                  ),
                ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TonalPillButton(
                      label: 'نه، ممنون',
                      expanded: true,
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GradientPillButton(
                      label: 'افزودن به دیکشنری',
                      icon: 'check',
                      expanded: true,
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (accepted != true) return;
    final added = <int>[];
    final notifier = ref.read(dictionaryProvider.notifier);
    for (final s in suggestions) {
      try {
        final entry = await notifier.addLearned(s.spoken, s.replacement, kind: s.kind);
        if (entry.id != null) added.add(entry.id!);
      } catch (_) {}
    }
    if (!mounted || added.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    messenger?.showSnackBar(SnackBar(
      content: Text('${added.length} قاعده به دیکشنری شخصی اضافه شد'),
      action: SnackBarAction(
        label: 'واگرد',
        onPressed: () async {
          for (final id in added) {
            try {
              await notifier.remove(id);
            } catch (_) {}
          }
        },
      ),
    ));
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  String _currentText() => _controller.text.trim().isEmpty
      ? ref.read(dictationProvider).displayText.trim()
      : _controller.text.trim();

  Future<void> _copy() async {
    final text = _currentText();
    if (text.isEmpty) {
      showAppSnack(context, 'متنی برای کپی وجود ندارد');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showAppSnack(context, 'متن کپی شد');
  }

  Future<void> _cut() async {
    final text = _currentText();
    if (text.isEmpty) {
      showAppSnack(context, 'متنی برای بریدن وجود ندارد');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _undo.add(_controller.text);
    _setTextProgrammatically('');
    ref.read(dictationProvider.notifier).clearText();
    _draft?.clear();
    if (mounted) showAppSnack(context, 'متن بریده و کپی شد');
  }

  void _clear() {
    _undo.add(_controller.text);
    _setTextProgrammatically('');
    ref.read(dictationProvider.notifier).clearText();
    _draft?.clear();
    _autoText = '';
    if (mounted) setState(() {});
  }

  Future<void> _share() async {
    final text = _currentText();
    if (text.isEmpty) {
      showAppSnack(context, 'متنی برای اشتراک‌گذاری وجود ندارد');
      return;
    }
    final support = ref.read(platformSupportProvider);
    final ok = support.supportsShareSheet ? await ref.read(platformBridgeProvider).shareText(text) : false;
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) {
        showAppSnack(
            context,
            support.supportsShareSheet
                ? 'اشتراک‌گذاری در این دستگاه در دسترس نبود؛ متن کپی شد'
                : 'اشتراک‌گذاری سیستمی روی دسکتاپ نیست؛ متن در کلیپ‌بورد کپی شد');
      }
    }
  }

  Future<void> _export(String kind) async {
    final st = ref.read(dictationProvider);
    final text = _currentText();
    if (text.isEmpty) {
      showAppSnack(context, 'متنی برای خروجی وجود ندارد');
      return;
    }
    final settings = ref.read(settingsProvider);
    final now = DateTime.now();
    String content;
    String ext;
    if (kind == 'md') {
      content = Exporters.toMarkdown(
        text,
        title: 'رونویسی VoiceAccept',
        modelName: st.lastModelName,
        language: LanguageModeX.fromKey(settings.languageMode).historyLanguage,
        date: now,
      );
      ext = 'md';
    } else if (kind == 'srt') {
      // v1.5.0: real SRT through SrtExporter — real word/sentence timestamps
      // when available, otherwise proportional sentence estimates (noted below).
      final hasReal = SrtExporter.hasRealTimestamps(st.lastSegments);
      final built = SrtExporter.build(
        text: text,
        segments: st.lastSegments,
        durationMs: st.elapsedMs > 0 ? st.elapsedMs : text.length * 70,
        title: text.trim().split(RegExp(r'\r?\n')).first,
      );
      content = built.content;
      ext = 'srt';
      _srtEstimated = built.estimated;
      _srtHasReal = hasReal;
    } else {
      content = Exporters.toTxt(text);
      ext = 'txt';
      _srtEstimated = false;
    }

    String? savedPath;
    try {
      final stamp = ExportSaver.timestamp(now);
      savedPath = await ExportSaver.saveText(content, fileName: 'voiceaccept_$stamp.$ext');
    } catch (_) {}

    if (!mounted) return;
    final support = ref.read(platformSupportProvider);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('خروجی .$ext'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (savedPath != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('ذخیره شد: $savedPath',
                      style: Theme.of(ctx).textTheme.bodySmall, textDirection: TextDirection.ltr),
                ),
              if (kind == 'srt' && _srtEstimated)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'زمان‌بندی تقریبی است: زمان دقیق کلمه‌ها در دسترس نبود، پس جمله‌ها به‌طور متناسب با مدت صدا زمان‌بندی شدند.',
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: AppAccent.amber),
                  ),
                ),
              if (kind == 'srt' && _srtHasReal)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('زمان‌بندی از زمان‌بندی واقعی کلمه‌ها/جمله‌های موتور ساخته شد.',
                      style: Theme.of(ctx).textTheme.bodySmall),
                ),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(content, style: const TextStyle(fontSize: 12)),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (savedPath != null && (support.supportsShareSheet ? ext == 'srt' : true))
            TextButton(
              onPressed: () async {
                final bridge = ref.read(platformBridgeProvider);
                final ok = support.supportsShareSheet
                    ? await bridge.shareFile(
                        savedPath!,
                        mimeType: SrtExporter.mimeType,
                      )
                    : await bridge.revealFile(savedPath!);
                if (!ok && mounted) {
                  showAppSnack(
                      context,
                      support.supportsShareSheet
                          ? 'اشتراک‌گذاری فایل در دسترس نبود'
                          : 'باز کردن پوشه ناموفق بود؛ مسیر ذخیره در کادر بالا آمده است',
                      error: true);
                }
              },
              child: Text(support.supportsShareSheet ? 'اشتراک‌گذاری فایل' : 'باز کردن پوشه'),
            ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: content));
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) showAppSnack(context, 'خروجی کپی شد');
            },
            child: const Text('کپی'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
        ],
      ),
    );
  }

  Future<void> _pickAudioFile() async {
    if (ref.read(dictationProvider).batchRunning || ref.read(dictationProvider).isListening) return;
    final file = await pickFileForImport(context, ref, kind: 'audio');
    if (file == null || !mounted) return;
    await _transcribePickedFile(file);
  }

  Future<void> _transcribePickedFile(PickedFile file) async {
    if (!mounted) return;
    _autoText = '';
    try {
      final result = await ref.read(dictationProvider.notifier).transcribeFile(file);
      if (!mounted || result == null) return;
      _setTextProgrammatically(result.text);
      if (result.canceled) {
        showAppSnack(context, 'رونویسی فایل لغو شد — متن تا این لحظه نگه داشته شد');
      } else {
        showAppSnack(
            context,
            'رونویسی فایل انجام شد — ${Fmt.duration(result.audioMs)} صدا در ${Fmt.duration(result.elapsedMs)} (RTF ${result.rtf.toStringAsFixed(2)})');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'رونویسی فایل ناموفق بود: $e', error: true);
    }
  }

  /// v1.6.0: drops a bookmark pin at the current second (optional quick note).
  Future<void> _addBookmarkDialog() async {
    final state = ref.read(dictationProvider);
    if (!state.isListening) return;
    final ctrl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('نشانک در ${Fmt.clock(state.elapsedMs)}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: 'یادداشت کوتاه (اختیاری) — مثلاً «تصمیم مهم»'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('ثبت نشانک')),
        ],
      ),
    );
    if (note == null || !mounted) return;
    ref.read(dictationProvider.notifier).addBookmark(note: note);
    showAppSnack(context, 'نشانک در ${Fmt.clock(state.elapsedMs)} ثبت شد');
  }

  void _applySmartFormatting() {
    final src = _controller.text.trim().isEmpty ? ref.read(dictationProvider).confirmedText : _controller.text;
    if (src.trim().isEmpty) return;
    final out = SmartFormatter.apply(src);
    _undo.add(_controller.text);
    _setTextProgrammatically(out);
    ref.read(dictationProvider.notifier).setText(out);
    _draft?.save(out);
    showAppSnack(context, out == src ? 'تغییری لازم نبود' : 'قالب‌بندی هوشمند اعمال شد');
  }

  void _applyAutoParagraph() {
    final src = _controller.text.trim().isEmpty ? ref.read(dictationProvider).confirmedText : _controller.text;
    if (src.trim().isEmpty) return;
    final out = AutoParagraph.apply(src);
    _undo.add(_controller.text);
    _setTextProgrammatically(out);
    ref.read(dictationProvider.notifier).setText(out);
    _draft?.save(out);
    showAppSnack(context, 'بندبندی خودکار اعمال شد');
  }

  void _openModelPicker(AppSettings settings, List<InstalledModel> models) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('انتخاب مدل', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                if (models.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 22),
                    child: Text(
                      'هنوز مدلی نصب نشده است. از تب «مدل‌ها» یک پک پیشنهادی یا مدل GGML/GGUF دانلود کنید.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 12.5, height: 1.7),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: models.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, i) {
                        final m = models[i];
                        return BentoCard(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          onTap: () async {
                            await ref.read(modelsProvider.notifier).select(m);
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            if (mounted) {
                              showAppSnack(context, 'مدل «${m.displayName}» انتخاب شد');
                            }
                          },
                          child: Row(
                            children: [
                              AppIconInline(m.selected ? 'check' : 'model',
                                  color: m.selected ? Theme.of(ctx).colorScheme.primary : null),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(m.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text(
                                        '${m.format.toUpperCase()} · ${Fmt.bytes(m.sizeBytes)}${m.quantization != null ? ' · ${m.quantization}' : ''}${m.supported ? '' : ' · رانتایم ناموجود'}',
                                        style: TextStyle(fontSize: 11, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openLanguagePicker(AppSettings settings) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('حالت زبان', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final mode in LanguageMode.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: BentoCard(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    onTap: () async {
                      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(languageMode: mode.key));
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: Row(
                      children: [
                        AppIconInline(settings.languageMode == mode.key ? 'check' : 'globe',
                            color: settings.languageMode == mode.key ? Theme.of(ctx).colorScheme.primary : null),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(mode.labelFa, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700)),
                              Text(mode.subtitleFa,
                                  style: TextStyle(fontSize: 11, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    ref.listen<DictationState>(dictationProvider, (prev, next) {
      final finishedNow = (prev?.isListening ?? false) && next.status == DictationStatus.idle;
      if (finishedNow && _controller.text != next.confirmedText && !_focusNode.hasFocus) {
        _setTextProgrammatically(next.confirmedText);
        _autoText = next.confirmedText;
      } else if (next.batchRunning && next.confirmedText != prev?.confirmedText && !_focusNode.hasFocus) {
        _setTextProgrammatically(next.confirmedText);
      } else if (next.isListening && next.displayText != (prev?.displayText ?? '') && !_focusNode.hasFocus) {
        // v1.4.0: update the box when ONLY provisional text changes too — the
        // old guard compared confirmedText, so the first live words were hidden.
        _setTextProgrammatically(next.displayText.trim());
      }
    });

    final state = ref.watch(dictationProvider);
    final settings = ref.watch(settingsProvider);
    final models = ref.watch(modelsProvider);
    final history = ref.watch(historyProvider);
    final mode = ref.watch(studioModeProvider);
    final selected = selectedModelOf(settings, models);
    final scheme = Theme.of(context).colorScheme;
    final lang = LanguageModeX.fromKey(settings.languageMode);
    final controller = ref.read(dictationProvider.notifier);
    final text = _controller.text;
    final hasText = text.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: Row(
          children: [
            const AppLogo(size: 28, radius: 9),
            const SizedBox(width: 8),
            const Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('VoiceAccept',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.2)),
                  Text('استودیوی دیکته',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, height: 1.3)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: _HeaderModelPill(
                label: selected == null ? 'بدون مدل' : selected.displayName,
                onTap: () => _openModelPicker(settings, models),
              ),
            ),
          ],
        ),
        actions: [
          RoundedIconButton(
            icon: 'undo',
            tooltip: 'واگرد',
            box: 34,
            size: 17,
            onPressed: _undo.isEmpty ? null : _undoEdit,
          ),
          const SizedBox(width: 4),
          RoundedIconButton(
            icon: 'redo',
            tooltip: 'ازنو',
            box: 34,
            size: 17,
            onPressed: _redo.isEmpty ? null : _redoEdit,
          ),
          const SizedBox(width: 4),
          RoundedIconButton(
            icon: 'share',
            tooltip: 'اشتراک‌گذاری',
            box: 34,
            size: 17,
            onPressed: hasText ? _share : null,
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 820;
            final hero = _buildHero(context, state, settings, mode, selected, lang, controller);
            final switcher = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AnimatedSegmentedControl<StudioMode>(
                  values: StudioMode.values,
                  selected: mode,
                  labelOf: (m) => m.labelFa,
                  iconOf: (m) => switch (m) {
                    StudioMode.live => 'mic',
                    StudioMode.file => 'file_audio',
                    StudioMode.streaming => 'stream',
                  },
                  onChanged: (m) {
                    if (state.isListening || state.batchRunning) {
                      showAppSnack(context, 'ابتدا ضبط یا رونویسی فعلی را تمام کنید');
                      return;
                    }
                    ref.read(studioModeProvider.notifier).set(m);
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 5, 6, 0),
                  child: Text(mode.subtitleFa,
                      style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.5)),
                ),
              ],
            );
            final editor = _buildEditor(context, state, mode, settings, controller, hasText);
            final idleCards = _buildIdleCards(context, state, mode, selected, history, settings, models);
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(BentoSpace.page, 2, BentoSpace.page, 104),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (state.error.isNotEmpty) _Banner(text: state.error, isError: true),
                  if (state.warning.isNotEmpty) _Banner(text: state.warning, isError: false),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: hero),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              switcher,
                              const SizedBox(height: 8),
                              const BubbleQuickToggle(),
                              const SizedBox(height: 8),
                              editor,
                              if (idleCards != null) ..._idleSlot(idleCards),
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    hero,
                    const SizedBox(height: 8),
                    switcher,
                    const SizedBox(height: 8),
                    const BubbleQuickToggle(),
                    const SizedBox(height: 8),
                    editor,
                    if (idleCards != null) ..._idleSlot(idleCards),
                  ],
                ],
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _buildActionBar(state, mode, selected, scheme, controller),
    );
  }

  List<Widget> _idleSlot(Widget w) => [const SizedBox(height: 8), w];

  // ---------------------------------------------------------------------------
  // Hero gradient card (mode pills + tactile mic / waveform / file panel)
  // ---------------------------------------------------------------------------

  Widget _buildHero(
    BuildContext context,
    DictationState state,
    AppSettings settings,
    StudioMode mode,
    InstalledModel? selected,
    LanguageMode lang,
    DictationController controller,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final heroGradient = LinearGradient(
      begin: AlignmentDirectional.topStart,
      end: AlignmentDirectional.bottomEnd,
      colors: isDark
          ? const [Color(0xFF0B6FA4), Color(0xFF0D9488), Color(0xFF16A34A)]
          : const [Color(0xFF0EA5E9), Color(0xFF10B981), Color(0xFF22C55E)],
      stops: const [0.0, 0.55, 1.0],
    );
    return BentoCard(
      gradient: heroGradient,
      borderColor: Colors.white.withValues(alpha: 0.22),
      radius: BentoRadius.cardLarge,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _HeroPill(
                icon: 'model',
                label: selected == null ? 'انتخاب مدل' : selected.displayName,
                tooltip: 'مدل فعال',
                onTap: () => _openModelPicker(settings, ref.read(modelsProvider)),
              ),
              _HeroPill(
                icon: 'globe',
                label: lang.labelFa,
                tooltip: 'حالت زبان',
                onTap: () => _openLanguagePicker(settings),
              ),
              // v1.6.0 «فارسی بگو، انگلیسی تحویل بگیر» — cloud-only mode toggle.
              _HeroPill(
                icon: 'cloud',
                label: settings.translateToEnglish ? 'فارسی ← انگلیسی ✓' : 'فارسی ← انگلیسی',
                tooltip: 'ترجمهٔ مستقیم فارسی به انگلیسی (نیاز به مدل ابری)',
                onTap: () async {
                  final next = !settings.translateToEnglish;
                  await ref.read(settingsProvider.notifier).update((s) => s.copyWith(translateToEnglish: next));
                  if (!mounted) return;
                  if (next) {
                    showAppSnack(context, TranslationGate.offlineNotice);
                  }
                },
              ),
              if (selected != null && selected.quantization != null) _HeroPill(label: selected.quantization!),
            ],
          ),
          if (mode == StudioMode.live || mode == StudioMode.streaming) ...[
            const SizedBox(height: 8),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              child: state.isListening
                  ? WaveformView(
                      key: const ValueKey('wave-active'),
                      levels: state.recentLevels,
                      active: true,
                      level: state.level,
                      color: Colors.white,
                      endColor: Colors.white.withValues(alpha: 0.75),
                      height: 40,
                      barCount: 44,
                    )
                  : const SizedBox(key: ValueKey('wave-idle'), height: 40),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _RoundMicButton(
                  listening: state.isListening,
                  busy: state.isBusy,
                  level: state.level,
                  streaming: mode == StudioMode.streaming,
                  onTap: () async {
                    if (state.isListening) {
                      await controller.stop();
                    } else if (!state.isBusy && !state.batchRunning) {
                      if (mode == StudioMode.streaming) {
                        await controller.startStreaming();
                      } else {
                        await controller.start();
                      }
                    }
                  },
                ),
                if (state.isListening) ...[
                  const SizedBox(width: 14),
                  // v1.5.0 pause / resume control.
                  PressableScale(
                    onTap: () => state.paused ? controller.resume() : controller.pause(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.20),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(state.paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                              size: 20, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(state.paused ? 'ادامه' : 'مکث',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // v1.6.0 bookmark pin at the current second.
                  PressableScale(
                    onTap: state.paused ? null : _addBookmarkDialog,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.20),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.bookmark_add_rounded, size: 19, color: Colors.white),
                          if (state.bookmarks.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            Text('${state.bookmarks.length}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Text(
              Fmt.clock(state.elapsedMs),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: BentoText.heroTimer,
                fontWeight: FontWeight.w700,
                height: 1.1,
                letterSpacing: 0.5,
              ),
              textDirection: TextDirection.ltr,
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: state.isListening
                        ? (state.vadInSpeech ? const Color(0xFFBBF7D0) : const Color(0xFFFDE68A))
                        : Colors.white.withValues(alpha: 0.75),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _statusLabel(state, mode),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.95),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (state.lastRtf != null && state.lastRtf! > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: Tooltip(
                    message: state.lastModelName ?? '',
                    child: _HeroTag(
                      text: ModelAdvisor.speedBadge(state.lastRtf!),
                      icon: 'bolt',
                    ),
                  ),
                ),
              ),
            if (mode == StudioMode.streaming)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'حالت استریمینگ: کلمه‌های خاکستری موقت‌اند و با ادامهٔ صحبت تثبیت می‌شوند؛ با سکوت، بخش فعلی ذخیره و شنیدن ادامه پیدا می‌کند.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.86), fontSize: 10.5, height: 1.55),
                ),
              ),
          ],
          if (mode == StudioMode.file) ...[
            const SizedBox(height: 10),
            _HeroFilePanel(
              state: state,
              onPick: _pickAudioFile,
              onCancel: controller.cancelFileTranscription,
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Editor card
  // ---------------------------------------------------------------------------

  Widget _buildEditor(
    BuildContext context,
    DictationState state,
    StudioMode mode,
    AppSettings settings,
    DictationController controller,
    bool hasText,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = _controller.text;
    final isPersian = !_hasLatinOnly(text) || text.trim().isEmpty;
    final direction = isPersian ? TextDirection.rtl : TextDirection.ltr;
    final words = Fmt.wordCount(text.isEmpty ? state.displayText : text);
    final chars = (text.isEmpty ? state.displayText : text).trim().length;

    return BentoCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AppIconInline('file_audio'),
              const SizedBox(width: 7),
              Expanded(
                child: Text('متن رونویسی',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 4),
              Tooltip(
                message: 'اندازهٔ قلم (${settings.editorFontSize == 'small' ? 'کوچک' : settings.editorFontSize == 'large' ? 'بزرگ' : 'متوسط'})',
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => _cycleEditorFontSize(settings),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('Aa', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: scheme.primary)),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              MiniTag('$words واژه', AppAccent.sky, icon: 'sparkles'),
              const SizedBox(width: 4),
              MiniTag('$chars نویسه', AppAccent.teal),
            ],
          ),
          const SizedBox(height: 8),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: BoxConstraints(minHeight: _focusNode.hasFocus ? 176 : 168, maxHeight: _focusNode.hasFocus ? 320 : 260),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: _focusNode.hasFocus ? scheme.primary.withValues(alpha: 0.6) : Colors.transparent,
                width: 1.3,
              ),
            ),
            padding: const EdgeInsets.all(11),
            child: _focusNode.hasFocus
                ? SizedBox(
                    height: 212,
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      scrollController: _editorScroll,
                      maxLines: null,
                      textDirection: direction,
                      style: TextStyle(
                        fontFamily: AppTheme.persianFamily,
                        fontSize: _editorFontSize(settings),
                        height: 1.9,
                      ),
                      decoration: InputDecoration(
                        hintText: 'متن را اینجا ویرایش کنید…',
                        hintStyle: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant.withValues(alpha: 0.75)),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _focusNode.requestFocus();
                      _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
                      setState(() {});
                    },
                    child: SizedBox(
                      width: double.infinity,
                      child: state.displayText.trim().isEmpty && text.trim().isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                mode == StudioMode.streaming
                                    ? 'میکروفن را بزنید و صحبت کنید… متن زنده اینجا ظاهر می‌شود.'
                                    : 'میکروفن را بزنید و صحبت کنید… متن رونویسی پس از توقف اینجا نمایش داده می‌شود.',
                                textDirection: TextDirection.rtl,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  fontFamily: AppTheme.persianFamily,
                                  height: 1.8,
                                  fontSize: 12.8,
                                ),
                              ),
                            )
                          : Scrollbar(
                              controller: _previewScroll,
                              child: SingleChildScrollView(
                                controller: _previewScroll,
                                child: Directionality(
                                  textDirection: _hasLatinOnly(state.displayText) ? TextDirection.ltr : TextDirection.rtl,
                                  child: SelectableText.rich(
                                    TextSpan(
                                      style: TextStyle(
                                        fontFamily: AppTheme.persianFamily,
                                        fontSize: _editorFontSize(settings),
                                        height: 1.9,
                                      ),
                                      children: [
                                        TextSpan(text: state.displayText),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: state.provisionalText.isNotEmpty
                ? Padding(
                    key: const ValueKey('prov'),
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: Text(
                          'موقت (خاکستری): ${state.provisionalText}',
                          style: TextStyle(
                            color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                            fontStyle: FontStyle.italic,
                            fontFamily: AppTheme.persianFamily,
                            fontSize: 12.5,
                            height: 1.75,
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (_focusNode.hasFocus)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TonalPillButton(
                  label: 'تأیید ویرایش',
                  icon: 'check',
                  onPressed: () {
                    _focusNode.unfocus();
                    setState(() {});
                  },
                ),
              ),
            ),
          const SizedBox(height: 8),
          // v1.8.0: one compact, grouped toolbar (خروجی / قالب‌بندی / ویرایش / پاک‌کردن)
          // instead of tools scattered across the card.
          TranscriptionToolBar(
            hasText: hasText,
            onAction: (id) => _onToolAction(id, hasText),
          ),
          const SizedBox(height: 8),
          // v1.8.0: «حالت تمرکز» button moved from the top app bar to below
          // the transcription box.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Tooltip(
              message: 'حالت تمرکز',
              child: TonalPillButton(
                label: 'حالت تمرکز',
                icon: 'focus',
                onPressed: _openFocus,
              ),
            ),
          ),
          if (state.bookmarks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final b in state.bookmarks)
                    MiniTag(
                      'نشانک ${Fmt.clock(b.atMs)}${b.note != null && b.note!.isNotEmpty ? ' · ${b.note}' : ''}',
                      AppAccent.amber,
                      icon: 'star',
                    ),
                ],
              ),
            ),
          if (state.lastRtf != null && state.lastRtf! > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'آخرین رونویسی: ${Fmt.duration(state.lastElapsedMs)} برای ${Fmt.duration(state.elapsedMs)} صدا · '
                '${ModelAdvisor.rtfLabel(state.lastRtf!)}'
                '${state.lastModelName != null ? ' · ${state.lastModelName}' : ''}',
                style: theme.textTheme.bodySmall
                    ?.copyWith(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.5),
              ),
            ),
          if (_draftReady && _draft != null)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Row(
                children: [
                  Icon(Icons.cloud_done_outlined, size: 12, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text('پیش‌نویس خودکار ذخیره می‌شود',
                      style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Idle mini Bento cards (Active model + Quick stats / last note)
  // ---------------------------------------------------------------------------

  Widget? _buildIdleCards(
    BuildContext context,
    DictationState state,
    StudioMode mode,
    InstalledModel? selected,
    HistoryState history,
    AppSettings settings,
    List<InstalledModel> models,
  ) {
    if (state.isListening || state.isBusy || state.batchRunning || mode == StudioMode.file) return null;
    final scheme = Theme.of(context).colorScheme;
    final lastNote = history.items.isNotEmpty ? history.items.first.text.trim() : '';
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        Expanded(
          child: BentoCard(
            padding: const EdgeInsets.all(11),
            onTap: () => _openModelPicker(settings, models),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AppIconInline('model'),
                    const SizedBox(width: 5),
                    Text('مدل فعال',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  selected == null ? 'بدون مدل' : selected.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  selected == null
                      ? 'برای شروع مدل را انتخاب کنید'
                      : '${selected.format.toUpperCase()} · ${Fmt.bytes(selected.sizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: BentoCard(
            padding: const EdgeInsets.all(11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AppIconInline('history'),
                    const SizedBox(width: 5),
                    Text('آمار سریع',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                  ],
                ),
                const SizedBox(height: 7),
                Text(
                  '${Fmt.persianDigits(history.items.length.toString())} رونویسی',
                  style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  lastNote.isEmpty ? 'آماده برای اولین ضبط' : lastNote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
    );
  }

  // ---------------------------------------------------------------------------
  // Bottom action bar (above the floating dock)
  // ---------------------------------------------------------------------------

  Widget _buildActionBar(
    DictationState state,
    StudioMode mode,
    InstalledModel? selected,
    ColorScheme scheme,
    DictationController controller,
  ) {
    final theme = Theme.of(context);
    final listening = state.isListening;
    final busy = state.isBusy;
    final canStart = !listening && !busy && !state.batchRunning;
    return Container(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8))),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(BentoSpace.page, 7, BentoSpace.page, 7),
          child: Row(
            children: [
              if (mode == StudioMode.file)
                Expanded(
                  child: GradientPillButton(
                    label: state.batchRunning ? 'در حال رونویسی…' : 'انتخاب فایل صوتی',
                    icon: 'file_audio',
                    loading: state.batchRunning,
                    height: 42,
                    onPressed: state.batchRunning || listening ? null : _pickAudioFile,
                  ),
                )
              else if (listening) ...[
                TonalPillButton(
                  label: state.paused ? 'ادامه' : 'مکث',
                  icon: state.paused ? 'play' : 'pause',
                  onPressed: () => state.paused ? controller.resume() : controller.pause(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GradientPillButton(
                    label: mode == StudioMode.streaming ? 'توقف استریم و تثبیت متن' : 'توقف و رونویسی نهایی',
                    icon: 'stop',
                    height: 42,
                    gradient: [scheme.error, AppAccent.peach],
                    onPressed: () => controller.stop(),
                  ),
                ),
              ] else
                Expanded(
                  child: GradientPillButton(
                    label: mode == StudioMode.streaming ? 'شروع استریم' : 'شروع ضبط',
                    icon: mode == StudioMode.streaming ? 'stream' : 'mic',
                    height: 42,
                    loading: state.status == DictationStatus.loadingModel,
                    onPressed: canStart
                        ? () => mode == StudioMode.streaming ? controller.startStreaming() : controller.start()
                        : null,
                  ),
                ),
              const SizedBox(width: 10),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    selected?.displayName ?? 'بدون مدل',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    mode == StudioMode.file
                        ? (state.batchRunning ? Fmt.percent(state.fileProgress) : Fmt.clock(0))
                        : Fmt.clock(state.elapsedMs),
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.primary),
                    textDirection: TextDirection.ltr,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _hasLatinOnly(String text) {
    final t = text.replaceAll(RegExp(r'\s+'), '');
    if (t.isEmpty) return false;
    return !_containsPersian(t) && RegExp(r'[A-Za-z0-9]').hasMatch(t);
  }

  static bool _containsPersian(String text) {
    for (final r in text.runes) {
      if (r >= 0x0600 && r <= 0x06FF) return true;
    }
    return false;
  }

  String _statusLabel(DictationState state, StudioMode mode) {
    switch (state.status) {
      case DictationStatus.idle:
        return state.hasText ? 'آماده' : (mode == StudioMode.streaming ? 'آمادهٔ استریم' : 'آماده برای ضبط');
      case DictationStatus.loadingModel:
        return 'در حال بارگذاری مدل…';
      case DictationStatus.listening:
        if (state.paused) return 'ضبط متوقف شده — برای ادامه «ادامه» را بزنید…';
        if (mode == StudioMode.streaming) {
          return state.vadInSpeech ? 'استریم — در حال شنیدن گفتار…' : 'استریم فعال — گوش می‌دهم…';
        }
        return state.vadInSpeech ? 'در حال شنیدن گفتار…' : 'گوش می‌دهم…';
      case DictationStatus.transcribing:
        return 'در حال رونویسی نهایی…';
    }
  }
}

/// Translucent glass pill used on the gradient hero card.
class _HeroPill extends StatelessWidget {
  final String label;
  final String? icon;
  final String? tooltip;
  final VoidCallback? onTap;

  const _HeroPill({required this.label, this.icon, this.tooltip, this.onTap});

  @override
  Widget build(BuildContext context) {
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            AppIcon(icon!, size: 12, color: Colors.white),
            const SizedBox(width: 4),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 10.8, fontWeight: FontWeight.w700, height: 1.3),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Tooltip(
      message: tooltip ?? '',
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: content),
    );
  }
}

class _HeroTag extends StatelessWidget {
  final String text;
  final String icon;

  const _HeroTag({required this.text, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 11, color: Colors.white),
          const SizedBox(width: 3),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// Compact model pill shown in the studio's top bar.
class _HeaderModelPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _HeaderModelPill({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PressableScale(
      haptic: false,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon('model', size: 12, color: scheme.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 10.8, fontWeight: FontWeight.w700, color: scheme.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final bool isError;

  const _Banner({required this.text, required this.isError});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = isError ? scheme.error : AppAccent.amber;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon('warning', size: 16, color: color),
          const SizedBox(width: 7),
          Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 12, height: 1.6))),
        ],
      ),
    );
  }
}

/// File-mode content inside the gradient hero card: title, description and a
/// single unified progress bar while batch transcription is running.
class _HeroFilePanel extends StatelessWidget {
  final DictationState state;
  final VoidCallback onPick;
  final VoidCallback onCancel;

  const _HeroFilePanel({required this.state, required this.onPick, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final running = state.batchRunning;
    final total = state.fileTotalMs;
    final pos = state.filePositionMs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), shape: BoxShape.circle),
              child: ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (rect) =>
                    const LinearGradient(colors: [Color(0xFF0EA5E9), Color(0xFF22C55E)]).createShader(rect),
                child: const AppIcon('file_audio', size: 22, color: Colors.white),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('رونویسی فایل صوتی (دسته‌ای)',
                      style: TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    'فایل mp3، wav، m4a، ogg یا mp4 را انتخاب کنید؛ صدا به پنجره‌های ۱۸ ثانیه‌ای تقسیم و با پیشرفت واقعی رونویسی می‌شود.',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 10.5, height: 1.55),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (running) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: state.fileProgress.clamp(0.0, 1.0),
              minHeight: 7,
              color: Colors.white,
              backgroundColor: Colors.white.withValues(alpha: 0.26),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Text(
                '${Fmt.clock(pos)} / ${Fmt.clock(total)}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11.5),
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(width: 8),
              Text(Fmt.percent(state.fileProgress),
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 11.5)),
              const Spacer(),
              if (state.fileEtaMs != null)
                _HeroTag(text: 'باقی‌مانده: ${Fmt.duration(state.fileEtaMs!)}', icon: 'clock'),
              const SizedBox(width: 6),
              TonalPillButton(
                label: 'لغو',
                icon: 'stop',
                color: Colors.white,
                onPressed: onCancel,
              ),
            ],
          ),
          if (state.lastRtf != null && state.lastRtf! > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                ModelAdvisor.rtfLabel(state.lastRtf!),
                style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 10.5),
              ),
            ),
        ] else if (!state.isListening)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PressableScale(
              onTap: onPick,
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(19),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (rect) =>
                          const LinearGradient(colors: [Color(0xFF0EA5E9), Color(0xFF22C55E)]).createShader(rect),
                      child: const AppIcon('file_audio', size: 15, color: Colors.white),
                    ),
                    const SizedBox(width: 6),
                    const Text('انتخاب فایل صوتی',
                        style: TextStyle(
                          color: Color(0xFF0F172A),
                          fontWeight: FontWeight.w700,
                          fontSize: 12.2,
                        )),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RoundMicButton extends StatefulWidget {
  final bool listening;
  final bool busy;
  final double level;
  final bool streaming;
  final VoidCallback onTap;

  const _RoundMicButton({
    required this.listening,
    required this.busy,
    required this.level,
    this.streaming = false,
    required this.onTap,
  });

  @override
  State<_RoundMicButton> createState() => _RoundMicButtonState();
}

class _RoundMicButtonState extends State<_RoundMicButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    if (widget.listening) _pulse.repeat();
  }

  @override
  void didUpdateWidget(covariant _RoundMicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.listening && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.listening && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 64.0;
    final bg = widget.listening ? const Color(0xFFEF4444) : Colors.white;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        final ringScale = widget.listening ? 1 + 0.05 * _pulse.value : 1.0;
        return PressableScale(
          onTap: widget.busy ? null : widget.onTap,
          pressedScale: 0.92,
          child: Container(
            width: size + 14,
            height: size + 14,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.listening
                  ? const Color(0xFFEF4444).withValues(alpha: 0.26)
                  : Colors.white.withValues(alpha: 0.20),
            ),
            child: Transform.scale(
              scale: ringScale * (widget.listening ? 1 + widget.level * 0.05 : 1.0),
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: bg,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.20),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: widget.busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFF0EA5E9)),
                      )
                    : widget.listening
                        ? const AppIcon('stop', size: 25, color: Colors.white)
                        : ShaderMask(
                            blendMode: BlendMode.srcIn,
                            shaderCallback: (rect) => const LinearGradient(
                              colors: [Color(0xFF0EA5E9), Color(0xFF22C55E)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ).createShader(rect),
                            child: AppIcon(widget.streaming ? 'stream' : 'mic', size: 27, color: Colors.white),
                          ),
              ),
            ),
          ),
        );
      },
    );
  }
}
