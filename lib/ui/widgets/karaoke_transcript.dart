import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../karaoke_segments.dart';

/// v1.7.0 Karaoke transcript: each sentence/segment is a tappable row that
/// seeks the audio player to its start, and the currently spoken segment is
/// smoothly highlighted with a Bento sky/emerald tint and an accent bar.
class KaraokeTranscriptView extends StatelessWidget {
  final KaraokeIndex index;
  final int activeIndex;

  /// Called with the tapped segment index (seek & play). Null = read-only.
  final ValueChanged<int>? onTapSegment;
  final bool isPersian;

  const KaraokeTranscriptView({
    super.key,
    required this.index,
    this.activeIndex = -1,
    this.onTapSegment,
    this.isPersian = true,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (index.approximate)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, size: 13, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'زمان‌بندی تقریبی است (زمان دقیق کلمه‌ها ذخیره نشده؛ زمان هر جمله به نسبت طولش تقسیم شده).',
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
        Directionality(
          textDirection: isPersian ? TextDirection.rtl : TextDirection.ltr,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < index.segments.length; i++)
                _KaraokeRow(
                  segment: index.segments[i],
                  active: i == activeIndex,
                  playable: onTapSegment != null,
                  onTap: onTapSegment == null ? null : () => onTapSegment!(i),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KaraokeRow extends StatelessWidget {
  final KaraokeSegment segment;
  final bool active;
  final bool playable;
  final VoidCallback? onTap;

  const _KaraokeRow({
    required this.segment,
    required this.active,
    required this.playable,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final accent = isDark ? const Color(0xFF34D399) : const Color(0xFF10B981);
    final sky = isDark ? const Color(0xFF38BDF8) : const Color(0xFF0EA5E9);

    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: active
            ? sky.withValues(alpha: isDark ? 0.16 : 0.10)
            : (playable ? Colors.transparent : Colors.transparent),
        gradient: active
            ? LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [
                  sky.withValues(alpha: isDark ? 0.20 : 0.14),
                  accent.withValues(alpha: isDark ? 0.12 : 0.07),
                ],
              )
            : null,
        border: active ? Border.all(color: sky.withValues(alpha: 0.35), width: 1) : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Accent bar on the leading edge (right side in RTL).
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 3.5,
            margin: const EdgeInsets.symmetric(vertical: 7, horizontal: 5),
            decoration: BoxDecoration(
              color: active ? accent : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                segment.text,
                style: TextStyle(
                  fontSize: active ? 14.2 : 13.6,
                  height: 1.85,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.86),
                ),
              ),
            ),
          ),
          if (playable)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (active) ...[
                    Icon(Icons.graphic_eq_rounded, size: 13, color: accent),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    Fmt.clock(segment.startMs),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: active ? accent : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    if (onTap == null) return row;
    return Semantics(
      button: true,
      label: 'پخش از ${Fmt.clock(segment.startMs)}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: row,
      ),
    );
  }
}
