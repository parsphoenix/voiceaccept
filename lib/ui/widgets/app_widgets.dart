import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/theme.dart';
import '../../hf_hub/persian_support.dart';
import '../../storage/models.dart';
import '../../system_integration/platform_bridge.dart';
import 'waveform_view.dart';

/// Bundled original SVG icon (`assets/icons/<name>.svg`), tinted like a
/// Material icon so it matches every theme.
class AppIcon extends StatelessWidget {
  final String name;
  final double size;
  final Color? color;

  const AppIcon(this.name, {super.key, this.size = 20, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Theme.of(context).colorScheme.onSurface;
    return SvgPicture.asset(
      'assets/icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(c, BlendMode.srcIn),
      placeholderBuilder: (_) => Icon(Icons.circle_outlined, size: size, color: c.withValues(alpha: 0.4)),
    );
  }
}

/// Bundled original vector illustration (`assets/illustrations/<name>.svg`).
class AppIllustration extends StatelessWidget {
  final String name;
  final double height;

  const AppIllustration(this.name, {super.key, this.height = 110});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: SvgPicture.asset(
        'assets/illustrations/$name.svg',
        height: height,
        fit: BoxFit.contain,
      ),
    );
  }
}

/// Bundled app logo (`assets/images/app_logo.png`), a flat blue→green
/// soundwave on a rounded white tile. Works on light and dark themes; set
/// [glow] for a soft blue/green halo on dark backgrounds.
class AppLogo extends StatelessWidget {
  final double size;
  final double radius;
  final bool glow;

  const AppLogo({super.key, this.size = 32, this.radius = 10, this.glow = false});

  static const Color _blue = Color(0xFF0EA5E9);
  static const Color _green = Color(0xFF22C55E);

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        'assets/images/app_logo.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.05),
          width: size >= 64 ? 1.2 : 1,
        ),
        boxShadow: [
          if (isDark && glow) ...[
            BoxShadow(color: _blue.withValues(alpha: 0.42), blurRadius: size * 0.36, spreadRadius: size * 0.02),
            BoxShadow(color: _green.withValues(alpha: 0.26), blurRadius: size * 0.26, offset: Offset(size * 0.05, size * 0.08)),
          ],
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.08),
            blurRadius: size * 0.16,
            offset: Offset(0, size * 0.05),
          ),
        ],
      ),
      child: image,
    );
  }
}

/// Bento glass card surface: squircle radius 20, crisp card fill, hairline
/// border and an ultra-soft shadow.
class BentoCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Gradient? gradient;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final bool shadow;

  const BentoCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(BentoSpace.card),
    this.onTap,
    this.gradient,
    this.color,
    this.borderColor,
    this.radius = BentoRadius.card,
    this.shadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final content = Container(
      decoration: BoxDecoration(
        color: gradient != null ? null : (color ?? BentoColors.cardFor(Theme.of(context).brightness)),
        gradient: gradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor ?? (gradient != null ? Colors.white.withValues(alpha: 0.18) : scheme.outlineVariant),
          width: 1,
        ),
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.045),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      padding: padding,
      child: child,
    );
    if (onTap == null) return content;
    return PressableScale(onTap: onTap, pressedScale: 0.985, haptic: false, child: content);
  }
}

/// Wraps any tappable surface with a subtle press-scale animation and light
/// haptic feedback.
class PressableScale extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final bool haptic;

  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.96,
    this.haptic = true,
  });

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: enabled
          ? () {
              if (widget.haptic) HapticFeedback.lightImpact();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Primary gradient pill button (sky → emerald) with press animation,
/// optional icon and a loading spinner. Clearly disabled when [onPressed] is
/// null.
class GradientPillButton extends StatelessWidget {
  final String label;
  final String? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final bool expanded;
  final List<Color>? gradient;
  final double height;

  const GradientPillButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.loading = false,
    this.expanded = false,
    this.gradient,
    this.height = 46,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = onPressed != null && !loading;
    final colors = enabled
        ? (gradient ?? (isDark ? BentoColors.brandGradientDark : BentoColors.brandGradient))
        : [scheme.outlineVariant, scheme.outlineVariant];
    final child = Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(height / 2),
        gradient: LinearGradient(colors: colors, begin: AlignmentDirectional.centerStart, end: AlignmentDirectional.centerEnd),
        boxShadow: enabled
            ? [
                BoxShadow(
                  color: colors.first.withValues(alpha: 0.28),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (loading)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            )
          else if (icon != null) ...[
            AppIcon(icon!, size: 17, color: enabled ? Colors.white : scheme.onSurfaceVariant.withValues(alpha: 0.7)),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: enabled ? Colors.white : scheme.onSurfaceVariant.withValues(alpha: 0.8),
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
    return PressableScale(
      onTap: enabled ? onPressed : null,
      child: expanded ? SizedBox(width: double.infinity, child: child) : child,
    );
  }
}

/// Secondary tonal pill button (compact squircle chip, Bento style).
class TonalPillButton extends StatelessWidget {
  final String label;
  final String? icon;
  final VoidCallback? onPressed;
  final Color? color;
  final bool expanded;

  const TonalPillButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.color,
    this.expanded = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    final enabled = onPressed != null;
    final child = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: c.withValues(alpha: enabled ? 0.10 : 0.04),
        border: Border.all(color: c.withValues(alpha: enabled ? 0.26 : 0.12)),
      ),
      child: Row(
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            AppIcon(icon!, size: 15, color: c.withValues(alpha: enabled ? 1 : 0.4)),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: c.withValues(alpha: enabled ? 1 : 0.4),
                fontWeight: FontWeight.w700,
                fontSize: 12.3,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
    return PressableScale(
      onTap: enabled ? onPressed : null,
      child: expanded ? SizedBox(width: double.infinity, child: child) : child,
    );
  }
}

/// Icon button in a consistent compact rounded container.
class RoundedIconButton extends StatelessWidget {
  final String icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final double size;
  final double box;

  const RoundedIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.color,
    this.size = 18,
    this.box = 36,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final c = color ?? scheme.onSurfaceVariant;
    return Tooltip(
      message: tooltip,
      child: PressableScale(
        onTap: onPressed,
        child: Container(
          width: box,
          height: box,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.withValues(alpha: enabled ? 0.09 : 0.035),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.withValues(alpha: enabled ? 0.12 : 0.05)),
          ),
          child: AppIcon(icon, size: size, color: c.withValues(alpha: enabled ? 1 : 0.32)),
        ),
      ),
    );
  }
}

/// Explicit «فارسی» / «بدون فارسی» / «فقط انگلیسی» badge for model cards.
class PersianBadge extends StatelessWidget {
  final PersianSupportInfo info;
  final bool compact;

  const PersianBadge(this.info, {super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    if (info.badgeFa.isEmpty) return const SizedBox.shrink();
    final supports = info.supportsPersian;
    final color = supports ? AppAccent.teal : AppAccent.amber;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.22 : 0.13),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.36)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(supports ? 'globe' : 'warning', size: compact ? 10 : 11, color: color),
          const SizedBox(width: 3),
          Text(
            info.badgeFa,
            style: TextStyle(fontSize: compact ? 10 : 10.5, fontWeight: FontWeight.w700, color: color, height: 1.3),
          ),
        ],
      ),
    );
  }
}

/// Small rounded tag used across cards (format, size, quant, speed…).
class MiniTag extends StatelessWidget {
  final String text;
  final Color color;
  final String? icon;
  final bool strong;

  const MiniTag(this.text, this.color, {super.key, this.icon, this.strong = false});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: strong ? (isDark ? 0.24 : 0.16) : (isDark ? 0.14 : 0.09)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            AppIcon(icon!, size: 10, color: color),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w700, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// Empty-state block with an original vector illustration.
class EmptyState extends StatelessWidget {
  final String illustration;
  final String title;
  final String subtitle;
  final Widget? action;

  const EmptyState({
    super.key,
    required this.illustration,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIllustration(illustration, height: 112),
            const SizedBox(height: 12),
            Text(title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 5),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12.5, height: 1.7)),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    );
  }
}

/// Animated pill segmented control (used for the studio's 3 modes and tabs).
class AnimatedSegmentedControl<T> extends StatelessWidget {
  final List<T> values;
  final T selected;
  final String Function(T) labelOf;
  final String Function(T) iconOf;
  final ValueChanged<T> onChanged;

  const AnimatedSegmentedControl({
    super.key,
    required this.values,
    required this.selected,
    required this.labelOf,
    required this.iconOf,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurfaceAlt : AppTheme.lightSurfaceAlt,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.8)),
      ),
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (v != selected) {
                    HapticFeedback.selectionClick();
                    onChanged(v);
                  }
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                  decoration: BoxDecoration(
                    color: v == selected ? (isDark ? AppTheme.darkSurface : Colors.white) : Colors.transparent,
                    borderRadius: BorderRadius.circular(13),
                    boxShadow: v == selected
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.06),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AppIcon(iconOf(v),
                          size: 15, color: v == selected ? scheme.primary : scheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          labelOf(v),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.8,
                            fontWeight: v == selected ? FontWeight.w700 : FontWeight.w600,
                            color: v == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// v1.7.0: external handle for [MiniAudioPlayer] so a karaoke transcript can
/// seek playback to a segment and start it (tap any sentence to listen from
/// there). Attach it with `MiniAudioPlayer(controller: ctrl)`.
class MiniAudioPlayerController {
  _MiniAudioPlayerState? _state;

  void _attach(_MiniAudioPlayerState s) {
    _state = s;
  }

  void _detach(_MiniAudioPlayerState s) {
    if (identical(_state, s)) _state = null;
  }

  bool get isAttached => _state != null;
  bool get isPlaying => _state?._playing ?? false;
  int get positionMs => _state?._positionMs ?? 0;

  /// Seeks to [positionMs] and starts/continues playback from there.
  Future<void> playFrom(int positionMs) async {
    final s = _state;
    if (s == null) return;
    await s._playFrom(positionMs);
  }

  /// Moves the playhead without changing play/pause state.
  Future<void> seekTo(int positionMs) async {
    final s = _state;
    if (s == null) return;
    await s._seekTo(positionMs);
  }
}

/// Compact audio mini player shown beside a history transcript: play/pause
/// circle, deterministic minimal waveform strip with played progress, and
/// compact time label.
class MiniAudioPlayer extends StatefulWidget {
  final String path;
  final int durationMs;
  final int seed;

  /// v1.6.0: recording bookmarks drawn as pins on the waveform; tapping a pin
  /// seeks playback directly to that second.
  final List<StoredBookmark> bookmarks;

  /// v1.7.0: optional external controller for karaoke seek/play.
  final MiniAudioPlayerController? controller;

  /// v1.7.0: called whenever the playback position or play state changes
  /// (every ticker step, seek, play, pause, finish).
  final void Function(int positionMs, bool playing)? onPositionChanged;

  const MiniAudioPlayer({
    super.key,
    required this.path,
    required this.durationMs,
    this.seed = 7,
    this.bookmarks = const [],
    this.controller,
    this.onPositionChanged,
  });

  @override
  State<MiniAudioPlayer> createState() => _MiniAudioPlayerState();
}

class _MiniAudioPlayerState extends State<MiniAudioPlayer> {
  bool _playing = false;
  int _positionMs = 0;
  int _totalMs = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(covariant MiniAudioPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _stopTimer();
    if (_playing) {
      PlatformBridge().stopAudio();
    }
    super.dispose();
  }

  void _notifyPosition() {
    widget.onPositionChanged?.call(_positionMs, _playing);
  }

  int get _effectiveTotal => _totalMs > 0 ? _totalMs : widget.durationMs;

  /// v1.7.0 karaoke: jump to [positionMs] and play from there.
  Future<void> _playFrom(int positionMs) async {
    final total = _effectiveTotal;
    final target = total > 0 ? positionMs.clamp(0, total) : positionMs.clamp(0, 1 << 31);
    if (_playing) {
      await _seekTo(target);
      return;
    }
    _positionMs = target;
    _notifyPosition();
    await _toggle();
  }

  Future<void> _seekTo(int positionMs) async {
    final total = _effectiveTotal;
    final target = total > 0 ? positionMs.clamp(0, total) : positionMs.clamp(0, 1 << 31);
    if (_playing) {
      await PlatformBridge().seekAudio(target);
    }
    if (mounted) {
      setState(() => _positionMs = target);
    } else {
      _positionMs = target;
    }
    _notifyPosition();
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _toggle() async {
    final bridge = PlatformBridge();
    if (_playing) {
      await bridge.stopAudio();
      _stopTimer();
      if (mounted) setState(() => _playing = false);
      _notifyPosition();
      return;
    }
    final duration = await bridge.playAudio(widget.path);
    if (!mounted) return;
    if (duration <= 0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('پخش این فایل ممکن نشد')),
      );
      return;
    }
    final total = duration > 0 ? duration : widget.durationMs;
    if (_positionMs > 0 && _positionMs < total) {
      await bridge.seekAudio(_positionMs);
    } else {
      _positionMs = 0;
    }
    setState(() {
      _playing = true;
      _totalMs = total;
    });
    _notifyPosition();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) async {
      if (!mounted) return;
      // Prefer the native MediaPlayer position when available, fall back to a
      // local tick so the UI stays smooth on hosts without the bridge.
      final nativePos = await bridge.audioPosition();
      if (!mounted) return;
      final next = nativePos >= 0 ? nativePos : _positionMs + 200;
      if (next >= _totalMs || _positionMs + 200 >= _totalMs) {
        _stopTimer();
        await bridge.stopAudio();
        if (mounted) {
          setState(() {
            _playing = false;
            _positionMs = 0;
          });
        }
        _notifyPosition();
      } else {
        setState(() => _positionMs = next);
        _notifyPosition();
      }
    });
  }

  Future<void> _seekFraction(double fraction) async {
    final total = _totalMs > 0 ? _totalMs : widget.durationMs;
    if (total <= 0) return;
    final pos = (fraction.clamp(0.0, 1.0) * total).round().clamp(0, total);
    await PlatformBridge().seekAudio(pos);
    if (mounted) setState(() => _positionMs = pos);
    _notifyPosition();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final total = _totalMs > 0 ? _totalMs : widget.durationMs;
    final progress = total <= 0 ? 0.0 : (_positionMs / total).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurfaceAlt.withValues(alpha: 0.7) : AppTheme.lightSurfaceAlt.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          PressableScale(
            onTap: _toggle,
            child: Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: isDark ? BentoColors.brandGradientDark : BentoColors.brandGradient,
                  begin: AlignmentDirectional.topStart,
                  end: AlignmentDirectional.bottomEnd,
                ),
              ),
              child: AppIcon(_playing ? 'pause' : 'play', size: 14, color: Colors.white),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                void seek(Offset local) {
                  final w = constraints.maxWidth;
                  if (w <= 0) return;
                  _seekFraction(local.dx / w);
                }

                Widget wave = GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => seek(d.localPosition),
                  onHorizontalDragUpdate: (d) => seek(d.localPosition),
                  child: MiniWaveformStrip(
                    progress: progress,
                    seed: widget.seed,
                    height: 22,
                    bars: 34,
                    active: _playing,
                  ),
                );
                if (widget.bookmarks.isNotEmpty && constraints.maxWidth > 0) {
                  final w = constraints.maxWidth;
                  wave = Stack(
                    clipBehavior: Clip.none,
                    children: [
                      wave,
                      for (final b in widget.bookmarks)
                        if (total > 0)
                          Positioned(
                            left: ((b.atMs / total).clamp(0.0, 1.0) * w - 7).clamp(0.0, w - 14),
                            top: -5,
                            child: Tooltip(
                              message:
                                  'نشانک ${Fmt.clock(b.atMs)}${b.note != null && b.note!.isNotEmpty ? ' · ${b.note}' : ''}',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _seekFraction((b.atMs / total).clamp(0.0, 1.0)),
                                child: Container(
                                  width: 14,
                                  height: 30,
                                  alignment: Alignment.topCenter,
                                  child: Icon(Icons.push_pin_rounded, size: 14, color: AppAccent.amber),
                                ),
                              ),
                            ),
                          ),
                    ],
                  );
                }
                return wave;
              },
            ),
          ),
          const SizedBox(width: 8),
          Text(
            Fmt.clock(_positionMs > 0 ? _positionMs : total),
            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700),
            textDirection: TextDirection.ltr,
          ),
        ],
      ),
    );
  }
}
