import 'package:material_ui/material_ui.dart';

import '../theme/bento_tokens.dart';
import 'app_widgets.dart';

/// v1.8.0 — grouped tool bar for the transcription box.
///
/// All transcription actions are consolidated into one compact, horizontally
/// scrollable bar of grouped chips (خروجی / قالب‌بندی / ویرایش / پاک‌کردن)
/// instead of twelve buttons scattered across the card. Every action is still
/// one tap (or two: open group → pick tool) away.
enum TranscriptionToolGroup { exports, formatting, edit, clear }

class TranscriptionToolSpec {
  final String id;
  final TranscriptionToolGroup group;
  final String label;
  final String? icon;

  const TranscriptionToolSpec({
    required this.id,
    required this.group,
    required this.label,
    this.icon,
  });
}

/// Pure catalogue of the grouped transcription tools (unit-testable).
class TranscriptionToolBarModel {
  TranscriptionToolBarModel._();

  static const Map<TranscriptionToolGroup, List<TranscriptionToolSpec>> groups = {
    TranscriptionToolGroup.exports: [
      TranscriptionToolSpec(id: 'export_txt', group: TranscriptionToolGroup.exports, label: 'خروجی TXT', icon: 'download'),
      TranscriptionToolSpec(id: 'export_md', group: TranscriptionToolGroup.exports, label: 'خروجی Markdown (.md)', icon: 'file_audio'),
      TranscriptionToolSpec(id: 'export_srt', group: TranscriptionToolGroup.exports, label: 'خروجی زیرنویس SRT', icon: 'file_audio'),
      TranscriptionToolSpec(id: 'share', group: TranscriptionToolGroup.exports, label: 'اشتراک‌گذاری متن', icon: 'share'),
    ],
    TranscriptionToolGroup.formatting: [
      TranscriptionToolSpec(id: 'smart_format', group: TranscriptionToolGroup.formatting, label: 'قالب‌بندی هوشمند', icon: 'sparkles'),
      TranscriptionToolSpec(id: 'auto_paragraph', group: TranscriptionToolGroup.formatting, label: 'بندبندی خودکار', icon: 'file_audio'),
      TranscriptionToolSpec(id: 'actions', group: TranscriptionToolGroup.formatting, label: 'کارها و قرارها', icon: 'check'),
      TranscriptionToolSpec(id: 'diarization', group: TranscriptionToolGroup.formatting, label: 'تشخیص گوینده', icon: 'mic'),
    ],
    TranscriptionToolGroup.edit: [
      TranscriptionToolSpec(id: 'rich_edit', group: TranscriptionToolGroup.edit, label: 'ویرایش کامل', icon: 'edit'),
      TranscriptionToolSpec(id: 'edit', group: TranscriptionToolGroup.edit, label: 'ویرایش متن', icon: 'edit'),
      TranscriptionToolSpec(id: 'copy', group: TranscriptionToolGroup.edit, label: 'کپی سریع', icon: 'copy'),
      TranscriptionToolSpec(id: 'cut', group: TranscriptionToolGroup.edit, label: 'بریدن', icon: 'cut'),
    ],
    TranscriptionToolGroup.clear: [
      TranscriptionToolSpec(id: 'clear', group: TranscriptionToolGroup.clear, label: 'پاک کردن', icon: 'trash'),
    ],
  };

  static const Map<TranscriptionToolGroup, String> groupLabels = {
    TranscriptionToolGroup.exports: 'خروجی',
    TranscriptionToolGroup.formatting: 'قالب‌بندی',
    TranscriptionToolGroup.edit: 'ویرایش',
    TranscriptionToolGroup.clear: 'پاک‌کردن',
  };

  static const Map<TranscriptionToolGroup, String> groupIcons = {
    TranscriptionToolGroup.exports: 'download',
    TranscriptionToolGroup.formatting: 'sparkles',
    TranscriptionToolGroup.edit: 'edit',
    TranscriptionToolGroup.clear: 'trash',
  };

  static List<TranscriptionToolSpec> get allTools =>
      [for (final g in TranscriptionToolGroup.values) ...groups[g]!];

  static List<String> get allIds => [for (final t in allTools) t.id];
}

/// Compact single-row grouped toolbar rendered inside the transcription card.
class TranscriptionToolBar extends StatelessWidget {
  final bool enabled;
  final bool hasText;
  final ValueChanged<String> onAction;

  const TranscriptionToolBar({
    super.key,
    required this.onAction,
    this.enabled = true,
    this.hasText = true,
  });

  bool _canRun(String id) {
    if (!enabled) return false;
    if (id == 'edit') return true;
    return hasText;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.42),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final group in TranscriptionToolGroup.values) ...[
              if (group == TranscriptionToolGroup.clear) _clearChip(context, scheme),
              if (group != TranscriptionToolGroup.clear) _groupMenu(context, scheme, group),
              if (group != TranscriptionToolGroup.clear) const SizedBox(width: 4),
            ],
          ],
        ),
      ),
    );
  }

  Widget _groupMenu(BuildContext context, ColorScheme scheme, TranscriptionToolGroup group) {
    final items = TranscriptionToolBarModel.groups[group]!;
    final label = TranscriptionToolBarModel.groupLabels[group]!;
    final icon = TranscriptionToolBarModel.groupIcons[group]!;
    final groupEnabled = items.any((t) => _canRun(t.id));
    return Tooltip(
      message: 'ابزارهای $label',
      child: PopupMenuButton<String>(
        enabled: enabled,
        tooltip: '',
        position: PopupMenuPosition.under,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        color: scheme.surface,
        onSelected: onAction,
        itemBuilder: (_) => [
          for (final t in items)
            PopupMenuItem<String>(
              value: t.id,
              enabled: _canRun(t.id),
              height: 42,
              child: Row(
                children: [
                  if (t.icon != null) ...[
                    AppIcon(t.icon!, size: 15, color: scheme.primary),
                    const SizedBox(width: 8),
                  ],
                  Text(t.label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
        ],
        child: _chip(
          scheme,
          icon: icon,
          label: label,
          trailing: Icons.keyboard_arrow_down_rounded,
          dimmed: !groupEnabled,
        ),
      ),
    );
  }

  Widget _clearChip(BuildContext context, ColorScheme scheme) {
    final enabled = _canRun('clear');
    return Tooltip(
      message: 'پاک کردن متن',
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: enabled ? () => onAction('clear') : null,
        child: _chip(scheme, icon: 'trash', label: TranscriptionToolBarModel.groupLabels[TranscriptionToolGroup.clear]!, dimmed: !enabled),
      ),
    );
  }

  Widget _chip(
    ColorScheme scheme, {
    required String icon,
    required String label,
    IconData? trailing,
    bool dimmed = false,
  }) {
    final color = dimmed ? scheme.onSurfaceVariant.withValues(alpha: 0.5) : scheme.primary;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11.5, height: 1.2),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 2),
            Icon(trailing, size: 16, color: color),
          ],
        ],
      ),
    );
  }
}

/// Convenience helper mapping the group labels to Bento text style reuse.
const TextStyle kToolbarGroupStyle = TextStyle(fontSize: BentoText.navLabel, fontWeight: FontWeight.w700);
