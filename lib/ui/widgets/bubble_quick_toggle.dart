import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../system_integration/platform_bridge.dart';
import '../providers.dart';
import 'app_widgets.dart';
import 'waveform_view.dart';

/// v1.8.0 — one-tap «حباب شناور» switch on the Home screen (Dictation Studio).
/// It reflects the same native state as the Settings switch
/// (`DeviceStatus.overlayRunning` / `FloatingBubbleService`) and starts or
/// stops the bubble service directly.
///
/// On desktop (Linux/Windows/macOS) the floating Android bubble does not
/// exist: the switch is replaced by a crisp «فقط اندروید» badge card instead
/// of a broken toggle.
class BubbleQuickToggle extends ConsumerStatefulWidget {
  const BubbleQuickToggle({super.key});

  @override
  ConsumerState<BubbleQuickToggle> createState() => _BubbleQuickToggleState();
}

class _BubbleQuickToggleState extends ConsumerState<BubbleQuickToggle> {
  bool _busy = false;

  Future<void> _toggle(bool value, DeviceStatus status) async {
    final bridge = ref.read(platformBridgeProvider);
    if (!status.overlayGranted) {
      await bridge.openSettings('overlay');
      if (mounted) {
        showAppSnack(context, 'برای نمایش حباب، اجازهٔ «نمایش روی برنامه‌های دیگر» را به VoiceAccept بدهید', error: true);
      }
      return;
    }
    setState(() => _busy = true);
    final ok = value ? await bridge.startOverlay() : await bridge.stopOverlay();
    await ref.read(deviceStatusProvider.notifier).refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      showAppSnack(context, 'تغییر وضعیت حباب ناموفق بود', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final support = ref.watch(platformSupportProvider);
    final scheme = Theme.of(context).colorScheme;

    if (!support.supportsOverlayBubble) {
      return BentoCard(
        key: const ValueKey('bubble-quick-toggle'),
        padding: const EdgeInsets.fromLTRB(12, 7, 10, 7),
        radius: 18,
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: AppIcon('stream', size: 17, color: scheme.primary),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text('حباب شناور',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, height: 1.3)),
                      const SizedBox(width: 6),
                      const MiniTag('فقط اندروید', AppAccent.amber, strong: true),
                    ],
                  ),
                  Text(
                    'حباب شناور روی صفحه در نسخهٔ دسکتاپ در دسترس نیست',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final status = ref.watch(deviceStatusProvider);
    final on = status.overlayRunning;
    return BentoCard(
      key: const ValueKey('bubble-quick-toggle'),
      padding: const EdgeInsets.fromLTRB(12, 7, 6, 7),
      radius: 18,
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: on ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(11),
            ),
            child: AppIcon('stream', size: 17, color: scheme.primary),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('حباب شناور',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, height: 1.3)),
                Text(
                  on
                      ? 'حباب روی صفحه فعال است — برای دیکته روی آن بزنید'
                      : 'نمایش حباب میکروفن روی همهٔ برنامه‌ها',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.4),
                ),
              ],
            ),
          ),
          Switch(
            key: const ValueKey('bubble-quick-switch'),
            value: on,
            onChanged: _busy ? null : (v) => _toggle(v, status),
          ),
        ],
      ),
    );
  }
}
