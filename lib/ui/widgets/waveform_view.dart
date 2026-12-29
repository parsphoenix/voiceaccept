import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../audio/waveform_mapping.dart';
import '../theme/bento_tokens.dart';
import 'app_widgets.dart';

/// Named palette accents shared across screens (Bento Glass palette — calm
/// sky/emerald/amber tones, no neon purple).
class AppAccent {
  AppAccent._();
  static const Color teal = BentoColors.emerald;
  static const Color sky = BentoColors.sky;
  static const Color amber = BentoColors.amber;
  /// Kept under its historical name; now a calm Bento blue (no purple).
  static const Color violet = Color(0xFF3B82F6);
  static const Color green = BentoColors.green;
  static const Color red = BentoColors.danger;
  static const Color peach = Color(0xFFFB923C);
}

/// v1.8.0 — bar waveform fed by the real microphone RMS levels (50 ms
/// packets, already mapped to 0..1 by [WaveformMapping]). Every bar height is
/// the measured level of its packet: silence settles to a calm flat line and
/// speech visibly lifts the bars. There is no synthetic timer wave anymore.
class WaveformView extends StatelessWidget {
  final List<double> levels;
  final bool active;
  final double level;
  final Color color;
  final Color? endColor;
  final double height;
  final int barCount;

  const WaveformView({
    super.key,
    required this.levels,
    required this.active,
    required this.level,
    required this.color,
    this.endColor,
    this.height = 72,
    this.barCount = 48,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _WavePainter(
          levels: levels,
          active: active,
          level: level,
          color: color,
          endColor: endColor,
          trackColor: scheme.outlineVariant.withValues(alpha: 0.55),
          barCount: barCount,
          textDirection: textDirection,
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final List<double> levels;
  final bool active;
  final double level;
  final Color color;
  final Color? endColor;
  final Color trackColor;
  final int barCount;
  final TextDirection textDirection;

  _WavePainter({
    required this.levels,
    required this.active,
    required this.level,
    required this.color,
    this.endColor,
    required this.trackColor,
    required this.barCount,
    this.textDirection = TextDirection.ltr,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = barCount;
    if (count <= 0) return;
    final barWidth = size.width / (count * 1.95);
    final gap = (size.width - count * barWidth) / math.max(1, count - 1);
    final midY = size.height / 2;
    final paint = Paint()..style = PaintingStyle.fill;

    // Real RMS history resampled into exactly [count] bars. When the history
    // is empty (not listening yet) the bars rest at their silent height.
    final values = WaveformMapping.bars(levels, count);

    final gradient = endColor != null
        ? LinearGradient(colors: [color, endColor!], begin: AlignmentDirectional.centerStart, end: AlignmentDirectional.centerEnd)
        : null;

    for (var i = 0; i < count; i++) {
      final x = i * (barWidth + gap);
      final v = values[i].clamp(0.0, 1.0);
      // Height is driven purely by the measured RMS — no synthetic motion.
      final h = math.max(3.0, WaveformMapping.barHeightFraction(v) * (size.height - 8));
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x + barWidth / 2, midY), width: barWidth, height: h),
        Radius.circular(barWidth),
      );
      if (active) {
        paint.color = color.withValues(alpha: 0.32 + 0.68 * v);
        if (gradient != null) {
          paint.shader = gradient.createShader(Rect.fromLTWH(0, 0, size.width, size.height), textDirection: textDirection);
        }
        canvas.drawRRect(rect, paint);
        paint.shader = null;
      } else {
        paint.color = trackColor;
        canvas.drawRRect(rect, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WavePainter oldDelegate) =>
      !identical(oldDelegate.levels, levels) ||
      oldDelegate.levels.length != levels.length ||
      oldDelegate.active != active ||
      oldDelegate.level != level ||
      oldDelegate.color != color ||
      oldDelegate.endColor != endColor ||
      oldDelegate.barCount != barCount ||
      oldDelegate.textDirection != textDirection;
}

/// Minimal rounded waveform strip used inside compact history audio cards.
/// Bar heights are deterministic for a given [seed] so the strip is stable
/// across rebuilds; bars before [progress] (0..1) are tinted with the brand
/// gradient while the rest stay muted.
class MiniWaveformStrip extends StatelessWidget {
  final double progress;
  final int seed;
  final double height;
  final int bars;
  final bool active;

  const MiniWaveformStrip({
    super.key,
    this.progress = 0,
    this.seed = 7,
    this.height = 26,
    this.bars = 32,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _MiniWavePainter(
          progress: progress.clamp(0.0, 1.0),
          seed: seed,
          bars: bars,
          active: active,
          start: isDark ? BentoColors.skyDark : BentoColors.sky,
          end: isDark ? BentoColors.emeraldDark : BentoColors.emerald,
          idle: scheme.outlineVariant.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

class _MiniWavePainter extends CustomPainter {
  final double progress;
  final int seed;
  final int bars;
  final bool active;
  final Color start;
  final Color end;
  final Color idle;

  _MiniWavePainter({
    required this.progress,
    required this.seed,
    required this.bars,
    required this.active,
    required this.start,
    required this.end,
    required this.idle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final barWidth = size.width / (bars * 1.9);
    final gap = (size.width - bars * barWidth) / (bars - 1);
    final midY = size.height / 2;
    final paint = Paint()..style = PaintingStyle.fill;
    final shader = LinearGradient(colors: [start, end]).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final rnd = math.Random(seed * 7919 + 13);
    for (var i = 0; i < bars; i++) {
      final base = 0.25 + 0.75 * rnd.nextDouble();
      final envelope = 0.55 + 0.45 * math.sin(math.pi * (i + 0.5) / bars);
      final activeBoost = active ? 0.15 * math.sin(i / 2.0) : 0.0;
      final v = (base * envelope + activeBoost).clamp(0.14, 1.0);
      final h = math.max(3.0, v * (size.height - 4));
      final x = i * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x + barWidth / 2, midY), width: barWidth, height: h),
        Radius.circular(barWidth),
      );
      final played = progress > 0 && (i + 0.5) / bars <= progress;
      if (played) {
        paint.shader = shader;
      } else {
        paint.shader = null;
      }
      paint.color = played ? start : idle;
      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniWavePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.seed != seed ||
      oldDelegate.active != active ||
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.idle != idle;
}

/// Small rounded badge/pill used for language, model and format labels.
class InfoPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? color;
  final VoidCallback? onTap;
  final String? tooltip;
  final String? assetIcon;
  final bool filled;

  const InfoPill({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.onTap,
    this.tooltip,
    this.assetIcon,
    this.filled = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.withValues(alpha: filled ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: c.withValues(alpha: filled ? 0.45 : 0.24)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: c),
            const SizedBox(width: 4),
          ],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 168),
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c, fontWeight: FontWeight.w700, fontSize: 11.5, height: 1.3),
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return content;
    return Tooltip(
      message: tooltip ?? '',
      child: InkWell(borderRadius: BorderRadius.circular(30), onTap: onTap, child: content),
    );
  }
}

/// Grouped Bento section card with compact title and optional trailing widget.
class SectionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final String? icon;

  const SectionCard({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(BentoSpace.card),
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: AppIconInline(icon!),
                  ),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: theme.textTheme.titleMedium?.copyWith(fontSize: 13.8, fontWeight: FontWeight.w700)),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(subtitle!,
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(fontSize: 11.5, color: theme.colorScheme.onSurfaceVariant, height: 1.6)),
                        ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 142),
                    child: trailing,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

/// Tiny 18px rounded icon tile used inside section headers.
class AppIconInline extends StatelessWidget {
  final String name;
  final Color? color;

  const AppIconInline(this.name, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(9),
      ),
      child: AppIcon(name, size: 14, color: c),
    );
  }
}

void showAppSnack(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final isDark = theme.brightness == Brightness.dark;
  // v2.2.1: always pass an explicit background+text pair so a snack bar can
  // never end up white-on-white in dark mode.
  final surface = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
  final onSurface = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
  messenger.clearSnackBars();
  messenger.showSnackBar(SnackBar(
    content: Text(message, style: TextStyle(color: error ? scheme.onError : onSurface)),
    backgroundColor: error ? scheme.error : surface,
    duration: Duration(seconds: error ? 5 : 3),
  ));
}
