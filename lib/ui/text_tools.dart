import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/wav_codec.dart';
import '../cloud/cloud_models.dart';
import '../core/formatting.dart';
import '../storage/history_audio_store.dart';
import '../post_processing/action_extractor.dart';
import '../post_processing/calendar_event_text.dart';
import '../storage/models.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/waveform_view.dart';

/// Shared v1.6.0 text tools used by the Dictation Studio and the History
/// detail sheet: «کارها و قرارها» (action items + add to calendar) and
/// «تشخیص گوینده» (speaker diarization).

/// Loads mono 16 kHz samples from a stored WAV recording (null when missing).
/// v2.0.0: transparently decrypts `.vaenc` (`VAAU1`) recordings too.
Future<Float32List?> loadRecordAudio(WidgetRef ref, String? audioPath) async {
  if (audioPath == null || audioPath.trim().isEmpty) return null;
  try {
    final f = File(audioPath);
    if (!await f.exists()) return null;
    final bytes = await HistoryAudioStore().readDecryptedBytes(audioPath);
    if (bytes == null) return null;
    final dec = WavCodec.decodeTo16kMono(bytes);
    return dec?.samples;
  } catch (_) {
    return null;
  }
}

Future<CloudConfig?> _chatConfig(WidgetRef ref) async {
  try {
    return await ref.read(dictationProvider.notifier).chatConfig(ref.read(settingsProvider));
  } catch (_) {
    return null;
  }
}

Future<void> _addToCalendar(BuildContext context, WidgetRef ref, ExtractedAction action) async {
  final bridge = ref.read(platformBridgeProvider);
  final support = ref.read(platformSupportProvider);
  if (!support.supportsAndroidCalendarIntent) {
    // Desktop: no cross-platform calendar intent — copy a clean structured
    // event text to the clipboard with a clear confirmation instead.
    final text = CalendarEventText.format(action);
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showAppSnack(
        context,
        'افزودن مستقیم به تقویم فقط روی اندروید است؛ متن رویداد در کلیپ‌بورد کپی شد — در تقویم خود جای‌گذاری کنید');
    return;
  }
  final due = action.due;
  if (due == null) {
    // No date/time: default to today at 09:00 — the user can adjust in the
    // calendar screen before saving.
    final now = DateTime.now();
    final begin = DateTime(now.year, now.month, now.day, 9);
    final ok = await bridge.addCalendarEvent(
      title: action.text,
      notes: 'از VoiceAccept',
      beginMs: begin.millisecondsSinceEpoch,
      endMs: begin.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    );
    if (!context.mounted) return;
    showAppSnack(context, ok ? 'صفحهٔ ثبت رویداد در تقویم باز شد' : 'برنامهٔ تقویم در دسترس نبود', error: !ok);
    return;
  }
  if (action.hasTime) {
    final end = due.add(const Duration(hours: 1));
    final ok = await bridge.addCalendarEvent(
      title: action.text,
      notes: 'از VoiceAccept',
      beginMs: due.millisecondsSinceEpoch,
      endMs: end.millisecondsSinceEpoch,
    );
    if (!context.mounted) return;
    showAppSnack(context, ok ? 'صفحهٔ ثبت رویداد در تقویم باز شد' : 'برنامهٔ تقویم در دسترس نبود', error: !ok);
  } else {
    // All-day event: Android expects an all-day timestamp (UTC midnight).
    final day = DateTime(due.year, due.month, due.day);
    final utc = DateTime.utc(day.year, day.month, day.day);
    final ok = await bridge.addCalendarEvent(
      title: action.text,
      notes: 'از VoiceAccept',
      beginMs: utc.millisecondsSinceEpoch,
      endMs: utc.add(const Duration(days: 1)).millisecondsSinceEpoch,
      allDay: true,
    );
    if (!context.mounted) return;
    showAppSnack(context, ok ? 'صفحهٔ ثبت رویداد تمام‌روز در تقویم باز شد' : 'برنامهٔ تقویم در دسترس نبود', error: !ok);
  }
}

/// Shows the «کارها و قرارها» bottom sheet (cloud LLM if configured, local
/// Persian heuristics otherwise) with copy and «افزودن به تقویم» buttons.
Future<void> showActionItemsSheet(
  BuildContext context,
  WidgetRef ref, {
  required String text,
  String? title,
}) async {
  final chat = await _chatConfig(ref);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _ActionItemsSheet(text: text, chat: chat, title: title),
  );
}

class _ActionItemsSheet extends ConsumerStatefulWidget {
  final String text;
  final CloudConfig? chat;
  final String? title;

  const _ActionItemsSheet({required this.text, required this.chat, this.title});

  @override
  ConsumerState<_ActionItemsSheet> createState() => _ActionItemsSheetState();
}

class _ActionItemsSheetState extends ConsumerState<_ActionItemsSheet> {
  bool _loading = true;
  String _notice = '';
  List<ExtractedAction> _actions = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await ref.read(smartTextServiceProvider).extractActions(widget.text, widget.chat);
    if (!mounted) return;
    setState(() {
      _actions = res.actions;
      _notice = res.notice;
      _loading = false;
    });
  }

  String _copyText() {
    if (_actions.isEmpty) return widget.text;
    return [
      for (final a in _actions)
        '• ${a.text}${a.due != null ? '  (${Fmt.dateTimeFa(a.due!.millisecondsSinceEpoch)})' : ''}',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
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
                    child: Text('کارها و قرارها',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  RoundedIconButton(
                    icon: 'copy',
                    tooltip: 'کپی فهرست',
                    box: 32,
                    size: 15,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _copyText()));
                      if (context.mounted) showAppSnack(context, 'کپی شد');
                    },
                  ),
                ],
              ),
              if (_notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 6),
                  child: Text(_notice, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.5)),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                )
              else if (_actions.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text('کار یا قرار مشخصی در این متن پیدا نشد.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _actions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final a = _actions[i];
                      final isAppointment = a.kind == ActionKind.appointment;
                      return BentoCard(
                        padding: const EdgeInsets.all(10),
                        color: (isAppointment ? AppAccent.teal : AppAccent.sky).withValues(alpha: 0.08),
                        shadow: false,
                        radius: 14,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                MiniTag(isAppointment ? 'قرار' : 'کار', isAppointment ? AppAccent.teal : AppAccent.sky),
                                if (a.due != null) ...[
                                  const SizedBox(width: 6),
                                  MiniTag(Fmt.dateTimeFa(a.due!.millisecondsSinceEpoch), AppAccent.amber),
                                ],
                                if (a.fromCloud) ...[
                                  const SizedBox(width: 6),
                                  const MiniTag('آنلاین', AppAccent.sky),
                                ],
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(a.text, style: const TextStyle(fontSize: 12.8, height: 1.7)),
                            const SizedBox(height: 6),
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: TonalPillButton(
                                label: 'افزودن به تقویم',
                                icon: 'calendar',
                                onPressed: () => _addToCalendar(context, ref, a),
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
    );
  }
}

/// Shows «تشخیص گوینده» — cloud LLM labeling if a chat provider is configured,
/// otherwise the honest offline heuristic (audio features + timed segments).
Future<void> showDiarizationSheet(
  BuildContext context,
  WidgetRef ref, {
  required String text,
  List<StoredTimedSegment> segments = const [],
  Float32List? audio,
  ValueChanged<String>? onReplace,
}) async {
  final chat = await _chatConfig(ref);
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _DiarizationSheet(
      text: text,
      chat: chat,
      segments: segments,
      audio: audio,
      onReplace: onReplace,
    ),
  );
}

class _DiarizationSheet extends ConsumerStatefulWidget {
  final String text;
  final CloudConfig? chat;
  final List<StoredTimedSegment> segments;
  final Float32List? audio;
  final ValueChanged<String>? onReplace;

  const _DiarizationSheet({
    required this.text,
    required this.chat,
    required this.segments,
    required this.audio,
    required this.onReplace,
  });

  @override
  ConsumerState<_DiarizationSheet> createState() => _DiarizationSheetState();
}

class _DiarizationSheetState extends ConsumerState<_DiarizationSheet> {
  bool _loading = true;
  String _notice = '';
  String _result = '';
  bool _usedCloud = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await ref.read(smartTextServiceProvider).diarize(
          widget.text,
          widget.chat,
          segments: widget.segments,
          audio: widget.audio,
        );
    if (!mounted) return;
    setState(() {
      _result = res.text;
      _notice = res.notice;
      _usedCloud = res.usedCloud;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppIconInline('mic', color: AppAccent.teal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('تشخیص گوینده',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  if (_usedCloud) const MiniTag('آنلاین', AppAccent.sky),
                  const SizedBox(width: 6),
                  RoundedIconButton(
                    icon: 'copy',
                    tooltip: 'کپی',
                    box: 32,
                    size: 15,
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: _result));
                      if (context.mounted) showAppSnack(context, 'کپی شد');
                    },
                  ),
                ],
              ),
              if (_notice.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 6),
                  child: Text(_notice, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.5)),
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: SelectableText(_result.isEmpty ? '—' : _result,
                        style: const TextStyle(fontSize: 13, height: 1.9)),
                  ),
                ),
              if (!_loading && widget.onReplace != null && _result.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                GradientPillButton(
                  label: 'جایگزینی متن با خروجی',
                  icon: 'check',
                  expanded: true,
                  onPressed: () {
                    widget.onReplace!(_result);
                    Navigator.pop(context);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
