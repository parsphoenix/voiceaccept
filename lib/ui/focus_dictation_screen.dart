import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/formatting.dart';
import 'providers.dart';
import 'theme/bento_tokens.dart';
import 'widgets/app_widgets.dart';
import 'widgets/desktop_frame.dart';
import 'widgets/waveform_view.dart';

/// v1.8.0 — «حالت تمرکز» (Zen / Focus dictation view): a calm, minimal Bento
/// Glass screen whose large transcription box starts at the top and reaches
/// down through the middle of the screen (vertically centred block), with the
/// live streaming text rendered inside that same box and a single compact
/// frosted capsule (logo + real-RMS waveform + pause + timer + start/stop)
/// sitting below it.
///
/// It reads the same [DictationController] session as the Studio screen, so
/// text streams in live (confirmed + gray provisional) only in «استریمینگ»
/// mode; in «زنده» the complete transcript appears here after stop. Start,
/// pause and stop stay in sync both ways. Deliberately no copy-and-exit
/// button, no font-size stepper, no word-count bar and no undo/redo gesture bar.
class FocusDictationScreen extends ConsumerStatefulWidget {
  const FocusDictationScreen({super.key});

  @override
  ConsumerState<FocusDictationScreen> createState() => _FocusDictationScreenState();
}

class _FocusDictationScreenState extends ConsumerState<FocusDictationScreen> {
  final ScrollController _scroll = ScrollController();
  String _lastShown = '';

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _followBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  static bool _isPersian(String text) => RegExp(r'[\u0600-\u06FF]').hasMatch(text);

  @override
  Widget build(BuildContext context) {
    ref.listen<DictationState>(dictationProvider, (prev, next) {
      final shown = next.displayText.trim();
      if (shown != _lastShown) {
        _lastShown = shown;
        _followBottom();
      }
    });

    final state = ref.watch(dictationProvider);
    final studioMode = ref.watch(studioModeProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final controller = ref.read(dictationProvider.notifier);
    final confirmed = state.confirmedText.trim();
    final provisional = state.provisionalText.trim();
    final shown = state.displayText.trim();
    final rtl = _isPersian(shown) || shown.isEmpty;

    final listening = state.isListening;
    final busy = state.isBusy;
    // While listening the session itself tells which mode is running; before
    // start, follow the Studio's selected mode (زنده vs استریمینگ).
    final streamingMode = listening ? state.streaming : studioMode == StudioMode.streaming;

    return Scaffold(
      backgroundColor: BentoColors.canvasFor(theme.brightness),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 380;
            final wide = constraints.maxWidth >= 900;
            return Center(
              child: ConstrainedBox(
                key: const ValueKey('focus-content-frame'),
                constraints: const BoxConstraints(maxWidth: DesktopContentFrame.focusMaxWidth),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      compact ? 12 : (wide ? 30 : 16), wide ? 20 : 8, compact ? 12 : (wide ? 30 : 16), 12),
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Minimal header: back + logo + title + slim status.
                  Row(
                    children: [
                      RoundedIconButton(
                        icon: 'back',
                        tooltip: 'بازگشت',
                        box: 38,
                        size: 19,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 8),
                      const AppLogo(size: 28, radius: 9),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('حالت تمرکز',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.2)),
                            Text('دیکتهٔ زنده بدون شلوغی',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, height: 1.3)),
                          ],
                        ),
                      ),
                      _StatusDot(listening: listening, paused: state.paused, busy: busy),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // v1.8.0: the transcription box starts at the top and spans down
                  // through the middle of the screen; live streaming text is
                  // rendered inside this same surface.
                  Expanded(
                    flex: 6,
                    child: BentoCard(
                      key: const ValueKey('focus-transcription-box'),
                      padding: EdgeInsets.fromLTRB(
                          wide ? 28 : 18, wide ? 22 : 14, wide ? 28 : 18, wide ? 24 : 16),
                      radius: BentoRadius.cardLarge,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const AppIconInline('stream'),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  streamingMode ? 'استریم زنده' : 'متن رونویسی',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (listening && streamingMode && provisional.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: BentoColors.sky.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text('متن زنده',
                                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: BentoColors.sky)),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (state.error.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                state.error.trim(),
                                style: TextStyle(fontSize: 12, color: scheme.error, fontWeight: FontWeight.w600),
                              ),
                            ),
                          Expanded(
                            child: SingleChildScrollView(
                              controller: _scroll,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 120),
                                child: shown.isEmpty
                                    ? Center(
                                        child: Text(
                                          listening
                                              ? (streamingMode
                                                  ? 'گوش می‌دهم… استریم زنده کلمه‌به‌کلمه اینجا نوشته می‌شود'
                                                  : 'گوش می‌دهم… متن پس از توقف اینجا نمایش داده می‌شود')
                                              : 'برای شروع، دکمهٔ میکروفن پایین را بزنید',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 15,
                                            height: 1.8,
                                            color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      )
                                    : Directionality(
                                        textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                                        child: SelectableText.rich(
                                          TextSpan(
                                            children: [
                                              if (confirmed.isNotEmpty)
                                                TextSpan(text: confirmed, style: TextStyle(color: scheme.onSurface)),
                                              if (confirmed.isNotEmpty && provisional.isNotEmpty) const TextSpan(text: ' '),
                                              if (provisional.isNotEmpty)
                                                TextSpan(
                                                  text: provisional,
                                                  style: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: 0.62)),
                                                ),
                                            ],
                                          ),
                                          textAlign: rtl ? TextAlign.right : TextAlign.left,
                                          style: TextStyle(
                                            fontSize: compact ? 21 : (wide ? 29 : 23.5),
                                            height: 1.95,
                                            fontWeight: FontWeight.w500,
                                            color: scheme.onSurface,
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Compact frosted capsule sits below the transcription box:
                  // logo · real-RMS waveform · pause · timer · start/stop.
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: _FocusCapsule(
                        listening: listening,
                        paused: state.paused,
                        busy: busy,
                        level: state.level,
                        levels: state.recentLevels,
                        elapsedMs: state.elapsedMs,
                        isDark: isDark,
                        onToggle: () async {
                          if (listening) {
                            await controller.stop();
                          } else if (!busy && !state.batchRunning) {
                            if (streamingMode) {
                              await controller.startStreaming();
                            } else {
                              await controller.start();
                            }
                          }
                        },
                        onPauseResume: () {
                          if (state.paused) {
                            controller.resume();
                          } else {
                            controller.pause();
                          }
                        },
                      ),
                    ),
                  ),
                  // Keeps the box + capsule block vertically centred (box from
                  // the top through the screen centre, calm empty area below).
                  const Expanded(flex: 4, child: SizedBox.shrink()),
                ],
              ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  final bool listening;
  final bool paused;
  final bool busy;

  const _StatusDot({required this.listening, required this.paused, required this.busy});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = listening
        ? (paused ? const Color(0xFFF59E0B) : const Color(0xFF22C55E))
        : (busy ? BentoColors.sky : scheme.outline);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
          const SizedBox(width: 5),
          Text(
            listening ? (paused ? 'مکث' : 'در حال شنیدن') : (busy ? 'در حال رونویسی' : 'آماده'),
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _FocusCapsule extends StatelessWidget {
  final bool listening;
  final bool paused;
  final bool busy;
  final double level;
  final List<double> levels;
  final int elapsedMs;
  final bool isDark;
  final VoidCallback onToggle;
  final VoidCallback onPauseResume;

  const _FocusCapsule({
    required this.listening,
    required this.paused,
    required this.busy,
    required this.level,
    required this.levels,
    required this.elapsedMs,
    required this.isDark,
    required this.onToggle,
    required this.onPauseResume,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sky = isDark ? BentoColors.skyDark : BentoColors.sky;
    final green = isDark ? BentoColors.emeraldDark : BentoColors.green;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xE6141C24) : Colors.white.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(34),
        border: Border.all(
          color: listening
              ? sky.withValues(alpha: 0.45)
              : (isDark ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFE2EBF2)),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: listening ? sky.withValues(alpha: 0.22) : Colors.black.withValues(alpha: isDark ? 0.35 : 0.07),
            blurRadius: listening ? 22 : 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          const AppLogo(size: 32, radius: 16, glow: true),
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 32,
              child: listening
                  ? WaveformView(
                      levels: levels,
                      active: !paused,
                      level: level,
                      height: 32,
                      barCount: 24,
                      color: sky,
                      endColor: green,
                    )
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        'برای دیکته میکروفن را بزنید',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                      ),
                    ),
            ),
          ),
          if (listening) ...[
            const SizedBox(width: 6),
            PressableScale(
              onTap: onPauseResume,
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.surfaceContainerHighest,
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Icon(
                  paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  size: 19,
                  color: scheme.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 40,
              child: Text(
                Fmt.clock(elapsedMs),
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
          const SizedBox(width: 8),
          PressableScale(
            onTap: busy ? null : onToggle,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: listening
                      ? const [Color(0xFFEF4444), Color(0xFFFB923C)]
                      : [sky, green],
                  begin: AlignmentDirectional.topStart,
                  end: AlignmentDirectional.bottomEnd,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (listening ? const Color(0xFFEF4444) : sky).withValues(alpha: 0.32),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : AppIcon(listening ? 'stop' : 'mic', size: 20, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
