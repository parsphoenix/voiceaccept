import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/formatting.dart';
import '../storage/models.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/waveform_view.dart';

/// «ادامهٔ ضبط» — records a new segment and appends it to an existing history
/// note with its own timestamp (v1.4.0).
class AppendRecordingScreen extends ConsumerStatefulWidget {
  final TranscriptionRecord record;

  const AppendRecordingScreen({super.key, required this.record});

  @override
  ConsumerState<AppendRecordingScreen> createState() => _AppendRecordingScreenState();
}

class _AppendRecordingScreenState extends ConsumerState<AppendRecordingScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = ref.read(dictationProvider.notifier);
      c.clearText();
      c.setAppendTarget(widget.record);
    });
  }

  @override
  void dispose() {
    // If the screen is closed without finishing, make sure the next ordinary
    // dictation does not accidentally append to this note.
    try {
      ref.read(dictationProvider.notifier).setAppendTarget(null);
    } catch (_) {}
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dictationProvider);
    final controller = ref.read(dictationProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final listening = state.isListening;
    final busy = state.isBusy;
    return Scaffold(
      appBar: AppBar(title: const Text('ادامهٔ ضبط')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 40),
          children: [
            BentoCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const AppIconInline('history'),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text('یادداشت فعلی · ${Fmt.dateTimeFa(widget.record.createdAtMs)}',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                      ),
                      MiniTag('${widget.record.segments.length + 1} بخش', AppAccent.sky),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Directionality(
                    textDirection: _isPersian(widget.record.text) ? TextDirection.rtl : TextDirection.ltr,
                    child: Text(widget.record.text,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, height: 1.75, color: scheme.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (state.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(state.error, style: TextStyle(color: scheme.error, fontSize: 12, height: 1.6)),
              ),
            if (state.warning.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(state.warning, style: TextStyle(color: AppAccent.amber, fontSize: 12, height: 1.6)),
              ),
            BentoCard(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (listening)
                    WaveformView(
                      levels: state.recentLevels,
                      active: true,
                      level: state.level,
                      color: scheme.primary,
                      height: 46,
                      barCount: 42,
                    )
                  else
                    const SizedBox(height: 10),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      Fmt.clock(state.elapsedMs),
                      textDirection: TextDirection.ltr,
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: scheme.primary),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (state.displayText.trim().isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(state.displayText,
                          style: const TextStyle(fontSize: 13, height: 1.8)),
                    ),
                  const SizedBox(height: 12),
                  GradientPillButton(
                    label: listening ? 'پایان و افزودن به یادداشت' : 'شروع ضبط ادامه',
                    icon: listening ? 'stop' : 'mic',
                    expanded: true,
                    loading: busy && !listening,
                    onPressed: busy && !listening
                        ? null
                        : () async {
                            if (listening) {
                              await controller.stop();
                              if (!mounted) return;
                              await ref.read(historyProvider.notifier).refresh();
                              if (mounted) {
                                showAppSnack(context, 'بخش جدید به یادداشت اضافه شد');
                                Navigator.of(context).pop(true);
                              }
                            } else {
                              await controller.start();
                              if (mounted) setState(() {});
                            }
                          },
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'صدای ضبط‌شده به‌عنوان بخش جدید با زمان همین حالا ذخیره می‌شود و متن قبلی دست‌نخورده می‌ماند.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.55),
                  ),
                ],
              ),
            ),
              if (widget.record.segments.isNotEmpty) ...[
              const SizedBox(height: 10),
              BentoCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('بخش‌های اضافه‌شده',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    for (final s in widget.record.segments)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text('${Fmt.timeOfDayFa(s.createdAtMs)} · ${s.text}',
                            style: TextStyle(fontSize: 12, height: 1.7, color: scheme.onSurfaceVariant)),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static bool _isPersian(String text) {
    for (final r in text.runes) {
      if (r >= 0x0600 && r <= 0x06FF) return true;
    }
    return false;
  }
}
