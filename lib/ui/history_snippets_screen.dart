import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/formatting.dart';
import '../editor/document_exporter.dart';
import '../editor/export_saver.dart';
import '../storage/history_retention.dart';
import '../storage/history_search.dart';
import '../storage/models.dart';
import 'append_recording_screen.dart';
import 'karaoke_segments.dart';
import 'providers.dart';
import 'rich_editor_screen.dart';
import 'text_tools.dart';
import 'theme/bento_tokens.dart';
import 'widgets/app_widgets.dart';
import 'widgets/karaoke_transcript.dart';
import 'widgets/waveform_view.dart';

class HistorySnippetsScreen extends ConsumerStatefulWidget {
  const HistorySnippetsScreen({super.key});

  @override
  ConsumerState<HistorySnippetsScreen> createState() => _HistorySnippetsScreenState();
}

class _HistorySnippetsScreenState extends ConsumerState<HistorySnippetsScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _tab = 0; // 0 = تاریخچه, 1 = میان‌برهای صوتی

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Debounced (~200 ms) SQL-backed search so thousands of items stay snappy.
  void _onSearchChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      ref.read(historyProvider.notifier).load(query: value.trim());
    });
  }

  Future<void> _addSnippet({Snippet? existing}) async {
    final triggerCtrl = TextEditingController(text: existing?.trigger ?? '');
    final expansionCtrl = TextEditingController(text: existing?.expansion ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'افزودن میان‌بر صوتی' : 'ویرایش میان‌بر'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: triggerCtrl,
              decoration: const InputDecoration(
                labelText: 'عبارت گفتاری',
                hintText: 'مثلاً: ایمیل من',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: expansionCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'متن جایگزین',
                hintText: 'مثلاً: parsgrand@example.com',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            onPressed: () {
              if (triggerCtrl.text.trim().isEmpty || expansionCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await ref.read(snippetsProvider.notifier).upsert(Snippet(
            id: existing?.id,
            trigger: triggerCtrl.text.trim(),
            expansion: expansionCtrl.text.trim(),
            enabled: true,
          ));
      if (mounted) showAppSnack(context, 'میان‌بر ذخیره شد');
    }
    triggerCtrl.dispose();
    expansionCtrl.dispose();
  }

  Future<void> _clearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('پاک کردن تاریخچه'),
        content: const Text('همهٔ رونویسی‌های ذخیره‌شده پاک شوند؟ این کار برگشت‌پذیر نیست.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('پاک کن'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(historyProvider.notifier).clear();
      if (mounted) showAppSnack(context, 'تاریخچه پاک شد');
    }
  }

  Future<void> _exportHistory(List<TranscriptionRecord> items) async {
    if (items.isEmpty) return;
    final now = DateTime.now();
    final sb = StringBuffer();
    for (final r in items.reversed) {
      final title = r.title?.trim() ?? '';
      sb.writeln('— ${Fmt.dateTimeFa(r.createdAtMs)} ${r.source == 'file' ? '(فایل)' : ''}');
      if (title.isNotEmpty) sb.writeln('عنوان: $title');
      sb.writeln(r.text.trim());
      sb.writeln();
    }
    final content = sb.toString().trim();
    String? savedPath;
    try {
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      savedPath = await ExportSaver.saveText(content, fileName: 'voiceaccept_history_$stamp.txt');
    } catch (_) {}
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('خروجی ${items.length} رونویسی'),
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
              Flexible(
                child: SingleChildScrollView(
                  child: Text(content, style: const TextStyle(fontSize: 12.5, height: 1.7)),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: content));
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) showAppSnack(context, 'متن کپی شد');
            },
            child: const Text('کپی'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(historyProvider);
    final snippets = ref.watch(snippetsProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('تاریخچه و میان‌برها'),
        actions: [
          RoundedIconButton(
            icon: 'download',
            tooltip: 'خروجی تاریخچه',
            onPressed: history.items.isEmpty ? null : () => _exportHistory(history.items),
          ),
          const SizedBox(width: 6),
          RoundedIconButton(
            icon: 'trash',
            tooltip: 'پاک کردن همه',
            color: scheme.error,
            onPressed: history.items.isEmpty ? null : _clearHistory,
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(BentoSpace.page, 2, BentoSpace.page, 6),
              child: AnimatedSegmentedControl<int>(
                values: const [0, 1],
                selected: _tab,
                labelOf: (v) => v == 0 ? 'تاریخچه' : 'میان‌برهای صوتی',
                iconOf: (v) => v == 0 ? 'history' : 'sparkles',
                onChanged: (v) => setState(() => _tab = v),
              ),
            ),
            Expanded(
              child: _tab == 0
                  ? _buildHistoryTab(history, scheme)
                  : _buildSnippetsTab(snippets, scheme),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // History tab
  // ---------------------------------------------------------------------------

  Widget _buildHistoryTab(HistoryState history, ColorScheme scheme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(BentoSpace.page, 2, BentoSpace.page, 6),
          child: TextField(
            key: const ValueKey('history-search-field'),
            controller: _searchController,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'جست‌وجو در رونویسی‌ها…',
              prefixIcon: const AppIcon('search', size: 17),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'پاک کردن جست‌وجو',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                        ref.read(historyProvider.notifier).clearSearch();
                      },
                    ),
            ),
            onChanged: _onSearchChanged,
          ),
        ),
        _filterRow(history),
        const SizedBox(height: 4),
        _folderRow(history),
        const SizedBox(height: 2),
        Expanded(child: _buildHistoryList(history, scheme)),
      ],
    );
  }

  /// v1.6.0: colored folder filter chips (schema v5).
  Widget _folderRow(HistoryState history) {
    final folders = ref.watch(foldersProvider);
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(historyProvider.notifier);
    Widget chip(String label, String? folderId, {String? colorHex}) {
      final selected = history.folderId == folderId;
      final color = colorHex == null ? scheme.primary : _parseColor(colorHex, scheme.primary);
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: PressableScale(
          haptic: false,
          onTap: () => notifier.load(folderId: folderId, clearFolder: folderId == null),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: 0.14) : scheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: selected ? color.withValues(alpha: 0.5) : scheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (colorHex != null) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 4),
                ],
                Text(label,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      color: selected ? color : scheme.onSurfaceVariant,
                    )),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 30,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: BentoSpace.page),
        child: Row(
          children: [
            chip('همهٔ پوشه‌ها', null),
            for (final f in folders) chip(f.name, f.id, colorHex: f.colorHex),
            PressableScale(
              haptic: false,
              onTap: _manageFolders,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.edit_outlined, size: 12, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 3),
                    Text('مدیریت پوشه‌ها',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _parseColor(String hex, Color fallback) => _folderColor(hex, fallback);

  static const List<String> _folderColors = [
    '#3B82F6',
    '#10B981',
    '#F59E0B',
    '#EF4444',
    '#8B5CF6',
    '#EC4899',
    '#14B8A6',
    '#64748B',
  ];

  Future<void> _manageFolders() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _FoldersSheet(colors: _folderColors),
    );
  }

  Widget _filterRow(HistoryState history) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(historyProvider.notifier);
    Widget pill(String label, bool selected, VoidCallback onTap, {String? icon}) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: PressableScale(
          haptic: false,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? scheme.primary.withValues(alpha: 0.13) : scheme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: selected ? scheme.primary.withValues(alpha: 0.4) : scheme.outlineVariant),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  AppIcon(icon, size: 12, color: selected ? scheme.primary : scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final sortLabel = history.sort == HistorySort.newest
        ? 'جدیدترین'
        : history.sort == HistorySort.oldest
            ? 'قدیمی‌ترین'
            : 'طولانی‌ترین';
    return SizedBox(
      height: 32,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: BentoSpace.page),
        child: Row(
          children: [
          pill('همه', history.filter == HistoryFilter.all,
              () => notifier.load(filter: HistoryFilter.all)),
          pill('دارای صدا', history.filter == HistoryFilter.withAudio,
              () => notifier.load(filter: HistoryFilter.withAudio),
              icon: 'volume'),
          pill('فایل صوتی', history.filter == HistoryFilter.filesOnly,
              () => notifier.load(filter: HistoryFilter.filesOnly),
              icon: 'file_audio'),
          pill('ستاره‌دار', history.filter == HistoryFilter.starred,
              () => notifier.load(filter: HistoryFilter.starred),
              icon: 'star'),
          pill('سنجاق‌شده', history.filter == HistoryFilter.pinned,
              () => notifier.load(filter: HistoryFilter.pinned),
              icon: 'star'),
          PopupMenuButton<HistorySort>(
            tooltip: 'ترتیب نمایش',
            padding: EdgeInsets.zero,
            onSelected: (s) => notifier.load(sort: s),
            itemBuilder: (_) => [
              for (final s in HistorySort.values)
                PopupMenuItem(
                  value: s,
                  child: Row(
                    children: [
                      if (history.sort == s)
                        Icon(Icons.check_rounded, size: 16, color: scheme.primary)
                      else
                        const SizedBox(width: 16),
                      const SizedBox(width: 6),
                      Text(s.labelFa, style: const TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.swap_vert_rounded, size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(sortLabel,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant, height: 1.3)),
                ],
              ),
            ),
          ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryList(HistoryState history, ColorScheme scheme) {
    if (history.loading && history.items.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    if (history.items.isEmpty) {
      return EmptyState(
        illustration: 'empty_history',
        title: history.query.isEmpty ? 'هنوز رونویسی‌ای ندارید' : 'رونویسی‌ای پیدا نشد',
        subtitle: history.query.isEmpty
            ? 'هر ضبط یا رونویسی فایلی که ذخیره شود اینجا با زمان، مدت و پخش صدا نمایش داده می‌شود.'
            : 'عبارت دیگری را جست‌وجو کنید یا فیلترها را بردارید.',
        action: history.query.isEmpty
            ? null
            : TonalPillButton(
                label: 'پاک کردن جست‌وجو',
                icon: 'reset',
                onPressed: () {
                  _searchController.clear();
                  setState(() {});
                  ref.read(historyProvider.notifier).clearSearch();
                },
              ),
      );
    }
    final entries = HistoryDateGrouper.entries(history.items, now: DateTime.now());
    final hasFooter = history.hasMore || history.loadingMore;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels >= n.metrics.maxScrollExtent - 240 && history.hasMore && !history.loadingMore) {
          ref.read(historyProvider.notifier).loadMore();
        }
        return false;
      },
      child: ListView.builder(
        key: const ValueKey('history-list'),
        padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
        itemCount: entries.length + (hasFooter ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= entries.length) {
            // Footer: triggers the next bounded page; stops at the end
            // because `hasMore` becomes false.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final st = ref.read(historyProvider);
              if (st.hasMore && !st.loadingMore) {
                ref.read(historyProvider.notifier).loadMore();
              }
            });
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2))),
            );
          }
          final entry = entries[index];
          if (entry.isHeader) {
            return _DateHeader(label: entry.header!);
          }
          final r = entry.record!;
          return _HistoryCard(key: ValueKey('hist-${r.id ?? r.createdAtMs}'), record: r);
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Snippets tab
  // ---------------------------------------------------------------------------

  Widget _buildSnippetsTab(List<Snippet> snippets, ColorScheme scheme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(BentoSpace.page, 2, BentoSpace.page, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'عبارت گفتاری به متن جایگزین تبدیل می‌شود؛ مثلاً «ایمیل من» ← آدرس ایمیل شما.',
                  style: TextStyle(fontSize: 11.8, color: scheme.onSurfaceVariant, height: 1.6),
                ),
              ),
              const SizedBox(width: 8),
              TonalPillButton(
                label: 'افزودن',
                icon: 'sparkles',
                onPressed: () => _addSnippet(),
              ),
            ],
          ),
        ),
        Expanded(
          child: snippets.isEmpty
              ? EmptyState(
                  illustration: 'empty_history',
                  title: 'هنوز میان‌بری نساخته‌اید',
                  subtitle: 'با «افزودن» یک عبارت گفتاری و متن جایگزین آن را بسازید.',
                  action: TonalPillButton(label: 'افزودن میان‌بر', icon: 'sparkles', onPressed: () => _addSnippet()),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 110),
                  itemCount: snippets.length,
                  itemBuilder: (context, i) {
                    final s = snippets[i];
                    return BentoCard(
                      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _addSnippet(existing: s),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('«${s.trigger}»',
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                  const SizedBox(height: 2),
                                  Text(s.expansion,
                                      style: TextStyle(fontSize: 11.8, color: scheme.onSurfaceVariant, height: 1.5),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                          ),
                          Switch(
                            value: s.enabled,
                            onChanged: (v) => ref.read(snippetsProvider.notifier).toggle(s.id!, v),
                          ),
                          IconButton(
                            tooltip: 'حذف',
                            icon: const Icon(Icons.delete_outline_rounded, size: 19),
                            color: scheme.error,
                            onPressed: () => ref.read(snippetsProvider.notifier).remove(s.id!),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _DateHeader extends StatelessWidget {
  final String label;

  const _DateHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
              letterSpacing: 0.1,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Divider(color: scheme.outlineVariant.withValues(alpha: 0.7))),
        ],
      ),
    );
  }
}

class _HistoryCard extends ConsumerWidget {
  final TranscriptionRecord record;

  const _HistoryCard({super.key, required this.record});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final folders = ref.watch(foldersProvider);
    Folder? folder;
    for (final f in folders) {
      if (f.id == record.folderId) folder = f;
    }
    final sourceLabel = switch (record.source) {
      'mic' => 'میکروفن',
      'file' => 'فایل صوتی',
      'ime' => 'کیبورد',
      'overlay' => 'حباب شناور',
      _ => '',
    };
    final hasAudio = record.audioPath != null && record.audioPath!.isNotEmpty;
    return BentoCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      onTap: () => _openDetail(context, ref),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      Fmt.timeOfDayFa(record.createdAtMs),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                      textDirection: TextDirection.ltr,
                    ),
                    if (record.durationMs > 0) MiniTag(Fmt.duration(record.durationMs), AppAccent.sky),
                    if (sourceLabel.isNotEmpty) MiniTag(sourceLabel, AppAccent.teal),
                    if (record.rtf != null) MiniTag('RTF ${record.rtf!.toStringAsFixed(2)}', AppAccent.amber, icon: 'bolt'),
                    if (folder != null)
                      MiniTag(folder.name, _folderColor(folder.colorHex, scheme.primary)),
                    if (record.bookmarks.isNotEmpty)
                      MiniTag('${record.bookmarks.length} نشانک', AppAccent.amber, icon: 'star'),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              RoundedIconButton(
                icon: 'pin',
                tooltip: record.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن (بالای لیست)',
                box: 32,
                size: 16,
                color: record.pinned ? AppAccent.teal : scheme.onSurfaceVariant,
                onPressed: () => ref.read(historyProvider.notifier).togglePinned(record),
              ),
              const SizedBox(width: 4),
              RoundedIconButton(
                icon: 'star',
                tooltip: record.starred ? 'حذف ستاره' : 'ستاره‌دار کردن',
                box: 32,
                size: 16,
                color: record.starred ? AppAccent.amber : scheme.onSurfaceVariant,
                onPressed: () => ref.read(historyProvider.notifier).toggleStarred(record),
              ),
              const SizedBox(width: 4),
              RoundedIconButton(
                icon: 'copy',
                tooltip: 'کپی',
                box: 32,
                size: 16,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: record.text));
                  if (context.mounted) showAppSnack(context, 'کپی شد');
                },
              ),
              const SizedBox(width: 4),
              if (hasAudio)
                PopupMenuButton<String>(
                  tooltip: 'گزینه‌های بیشتر',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert_rounded, size: 18, color: scheme.onSurfaceVariant),
                  onSelected: (value) {
                    if (value == 'delete_audio') {
                      _deleteAudioOnly(context, ref);
                    }
                  },
                  itemBuilder: (ctx) => const [
                    PopupMenuItem<String>(
                      value: 'delete_audio',
                      child: Row(
                        children: [
                          Icon(Icons.audio_file_outlined, size: 17),
                          SizedBox(width: 8),
                          Flexible(child: Text('حذف فایل صوتی (نگه‌داشتن متن)', style: TextStyle(fontSize: 12.5))),
                        ],
                      ),
                    ),
                  ],
                ),
              const SizedBox(width: 4),
              RoundedIconButton(
                icon: 'trash',
                tooltip: 'حذف',
                box: 32,
                size: 16,
                color: scheme.error,
                onPressed: () => ref.read(historyProvider.notifier).remove(record.id!),
              ),
            ],
          ),
          if (record.pinned || (record.title?.trim().isNotEmpty ?? false)) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Row(
                children: [
                  if (record.pinned)
                    Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Icon(Icons.push_pin_rounded, size: 13, color: AppAccent.teal),
                    ),
                  if (record.title?.trim().isNotEmpty ?? false)
                    Expanded(
                      child: Text(
                        record.title!.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    )
                  else
                    const Spacer(),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _renameTitle(context, ref),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.edit_outlined, size: 14, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (hasAudio) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: MiniAudioPlayer(
                path: record.audioPath!,
                durationMs: record.durationMs,
                seed: record.id ?? record.createdAtMs.remainder(9973),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: Directionality(
              textDirection: _isPersian(record.text) || record.text.trim().isEmpty
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: Text(
                record.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(height: 1.75, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDetail(BuildContext context, WidgetRef ref) async {
    final hasAudio = record.audioPath != null && record.audioPath!.isNotEmpty;
    Folder? folder;
    for (final f in ref.read(foldersProvider)) {
      if (f.id == record.folderId) folder = f;
    }
    // v1.7.0 karaoke: timed (or honest proportional) segments + player handle.
    final karaoke = KaraokeIndex.fromRecord(record);
    final karaokeEnabled = hasAudio && !karaoke.isEmpty;
    final karaokePlayer = MiniAudioPlayerController();
    var karaokeActive = -1;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const AppIcon('history', size: 18),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            record.title?.trim().isNotEmpty == true
                                ? record.title!.trim()
                                : 'رونویسی ${Fmt.dateTimeFa(record.createdAtMs)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          if (record.title?.trim().isNotEmpty == true)
                            Text(
                              Fmt.dateTimeFa(record.createdAtMs),
                              style: TextStyle(fontSize: 10.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    RoundedIconButton(
                      icon: 'edit',
                      tooltip: 'تغییر عنوان',
                      onPressed: () => _renameTitle(context, ref),
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'pin',
                      tooltip: record.pinned ? 'برداشتن سنجاق' : 'سنجاق کردن',
                      color: record.pinned ? AppAccent.teal : Theme.of(ctx).colorScheme.onSurfaceVariant,
                      onPressed: () => ref.read(historyProvider.notifier).togglePinned(record),
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'sparkles',
                      tooltip: 'خلاصهٔ جلسه',
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _openRichEditor(context, ref, autoSummarize: true);
                      },
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'star',
                      tooltip: record.starred ? 'حذف ستاره' : 'ستاره‌دار کردن',
                      color: record.starred ? AppAccent.amber : Theme.of(ctx).colorScheme.onSurfaceVariant,
                      onPressed: () => ref.read(historyProvider.notifier).toggleStarred(record),
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'edit',
                      tooltip: 'ویرایش کامل',
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await _openRichEditor(context, ref);
                      },
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'share',
                      tooltip: 'اشتراک',
                      onPressed: () async {
                        final support = ref.read(platformSupportProvider);
                        final ok = support.supportsShareSheet
                            ? await ref.read(platformBridgeProvider).shareText(record.text)
                            : false;
                        if (!ok) await Clipboard.setData(ClipboardData(text: record.text));
                      },
                    ),
                    const SizedBox(width: 4),
                    RoundedIconButton(
                      icon: 'download',
                      tooltip: 'خروجی زیرنویس SRT',
                      onPressed: () => _exportSrt(context, ref),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (hasAudio) ...[
                  MiniAudioPlayer(
                    path: record.audioPath!,
                    durationMs: record.durationMs,
                    seed: record.id ?? record.createdAtMs.remainder(9973),
                    bookmarks: record.bookmarks,
                    controller: karaokeEnabled ? karaokePlayer : null,
                    onPositionChanged: karaokeEnabled
                        ? (posMs, playing) {
                            final idx = karaoke.highlightIndexAt(posMs);
                            if (idx != karaokeActive) {
                              setSheetState(() => karaokeActive = idx);
                            }
                          }
                        : null,
                  ),
                  if (karaokeEnabled && karaokeActive >= 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 5, left: 4, right: 4),
                      child: Text(
                        karaoke.approximate
                            ? 'در حال پخش · جملهٔ «${Fmt.clock(karaoke.segments[karaokeActive].startMs)}» (زمان تقریبی)'
                            : 'در حال پخش · جملهٔ «${Fmt.clock(karaoke.segments[karaokeActive].startMs)}»',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const SizedBox(height: 10),
                ],
                // v1.6.0 text tools: action items / appointments + diarization
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    TonalPillButton(
                      label: 'کارها و قرارها',
                      icon: 'check',
                      onPressed: () => showActionItemsSheet(context, ref, text: record.text, title: record.displayTitle),
                    ),
                    TonalPillButton(
                      label: 'تشخیص گوینده',
                      icon: 'mic',
                      onPressed: () async {
                        final audio = await loadRecordAudio(ref, record.audioPath);
                        if (!context.mounted) return;
                        await showDiarizationSheet(
                          context,
                          ref,
                          text: record.text,
                          segments: record.timedSegments,
                          audio: audio,
                        );
                      },
                    ),
                    TonalPillButton(
                      label: folder == null ? 'انتقال به پوشه' : 'پوشه: ${folder.name}',
                      icon: 'file_audio',
                      onPressed: () => _moveToFolder(context, ref, record),
                    ),
                    if (hasAudio)
                      TonalPillButton(
                        label: 'حذف فایل صوتی (نگه‌داشتن متن)',
                        icon: 'trash',
                        color: Theme.of(ctx).colorScheme.error,
                        onPressed: () async {
                          final ok = await _deleteAudioOnly(context, ref);
                          if (ok && ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (karaokeEnabled)
                          KaraokeTranscriptView(
                            index: karaoke,
                            activeIndex: karaokeActive,
                            isPersian: _isPersian(record.text) || record.text.trim().isEmpty,
                            onTapSegment: (i) => karaokePlayer.playFrom(karaoke.segments[i].startMs),
                          )
                        else
                          Directionality(
                            textDirection: _isPersian(record.text) ? TextDirection.rtl : TextDirection.ltr,
                            child: SelectableText(record.text, style: const TextStyle(height: 1.9, fontSize: 14)),
                          ),
                        if (record.segments.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          for (final seg in record.segments)
                            Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('بخش اضافه‌شده · ${Fmt.timeOfDayFa(seg.createdAtMs)}',
                                      style: TextStyle(fontSize: 10.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                                  const SizedBox(height: 2),
                                  Text(seg.text, style: const TextStyle(fontSize: 12.8, height: 1.75)),
                                  if (seg.audioPath != null && seg.audioPath!.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    MiniAudioPlayer(
                                      path: seg.audioPath!,
                                      durationMs: seg.durationMs,
                                      seed: seg.createdAtMs.remainder(9973),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                        if (record.summary != null && record.summary!.trim().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppAccent.sky.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppAccent.sky.withValues(alpha: 0.2)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('خلاصهٔ جلسه', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                const SizedBox(height: 4),
                                SelectableText(record.summary!, style: const TextStyle(fontSize: 12.3, height: 1.75)),
                              ],
                            ),
                          ),
                        ],
                        if (record.translation != null && record.translation!.trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppAccent.teal.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppAccent.teal.withValues(alpha: 0.2)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('ترجمه', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                const SizedBox(height: 4),
                                SelectableText(record.translation!, style: const TextStyle(fontSize: 12.3, height: 1.75)),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: GradientPillButton(
                        label: 'ویرایش کامل',
                        icon: 'edit',
                        expanded: true,
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _openRichEditor(context, ref);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TonalPillButton(
                        label: 'ادامهٔ ضبط',
                        icon: 'mic',
                        expanded: true,
                        onPressed: () async {
                          Navigator.pop(ctx);
                          if (!context.mounted) return;
                          await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => AppendRecordingScreen(record: record),
                          ));
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TonalPillButton(
                        label: 'کپی متن',
                        icon: 'copy',
                        expanded: true,
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: record.text));
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) showAppSnack(context, 'کپی شد');
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TonalPillButton(
                        label: 'حذف',
                        icon: 'trash',
                        color: Theme.of(ctx).colorScheme.error,
                        expanded: true,
                        onPressed: () {
                          Navigator.pop(ctx);
                          ref.read(historyProvider.notifier).remove(record.id!);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  /// v2.0.0: deletes only the audio file(s) of this note after a concise
  /// confirmation, keeping the transcript text and all metadata.
  Future<bool> _deleteAudioOnly(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف فایل صوتی؟'),
        content: const Text(
          'فایل صوتی این یادداشت برای همیشه پاک می‌شود، اما متن، خلاصه، عنوان، پوشه و نشانک‌ها دست‌نخورده می‌مانند.',
          style: TextStyle(fontSize: 13, height: 1.7),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('حذف فایل صوتی'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    try {
      final result = await ref.read(historyProvider.notifier).deleteAudio(record);
      if (context.mounted) {
        showAppSnack(
          context,
          result.freedBytes > 0
              ? 'فایل صوتی حذف شد و متن نگه داشته شد (${RetentionRunResult.formatBytesFa(result.freedBytes)} آزاد شد)'
              : 'فایل صوتی حذف شد و متن نگه داشته شد',
        );
      }
      return true;
    } catch (_) {
      if (context.mounted) showAppSnack(context, 'حذف فایل صوتی ناموفق بود', error: true);
      return false;
    }
  }

  Future<void> _moveToFolder(BuildContext context, WidgetRef ref, TranscriptionRecord record) async {
    final folders = ref.read(foldersProvider);
    final picked = await showModalBottomSheet<String?>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('انتخاب پوشه', style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final f in folders)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: BentoCard(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    onTap: () => Navigator.pop(ctx, f.id),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: _folderColor(f.colorHex, Theme.of(ctx).colorScheme.primary),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(f.name, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700)),
                        ),
                        if (record.folderId == f.id)
                          Icon(Icons.check_rounded, size: 16, color: Theme.of(ctx).colorScheme.primary),
                      ],
                    ),
                  ),
                ),
              BentoCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                onTap: () => Navigator.pop(ctx, ''),
                child: const Row(
                  children: [
                    Icon(Icons.folder_off_outlined, size: 16),
                    SizedBox(width: 8),
                    Text('بدون پوشه', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    await ref.read(historyProvider.notifier).setFolder(record, picked.isEmpty ? null : picked);
    if (context.mounted) showAppSnack(context, picked.isEmpty ? 'از پوشه خارج شد' : 'به پوشه منتقل شد');
  }

  Future<void> _renameTitle(BuildContext context, WidgetRef ref) async {
    final ctrl = TextEditingController(text: record.title ?? '');
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('نام رونویسی'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(
            hintText: 'عنوان دلخواه… (خالی بگذارید تا خط اول متن نمایش داده شود)',
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('ذخیره')),
        ],
      ),
    );
    if (res != null && context.mounted) {
      await ref.read(historyProvider.notifier).setTitle(record, res);
      if (context.mounted) showAppSnack(context, res.trim().isEmpty ? 'عنوان پاک شد؛ خط اول متن نمایش داده می‌شود' : 'عنوان ذخیره شد');
    }
  }

  /// v1.5.0: writes a real .srt (stored timestamps, else proportional
  /// estimates) and offers to share it through the FileProvider share sheet.
  Future<void> _exportSrt(BuildContext context, WidgetRef ref) async {
    final built = SrtExporter.build(
      text: record.text,
      segments: SrtExporter.fromStored(record.timedSegments),
      durationMs: record.durationMs,
      title: record.displayTitle,
    );
    if (built.content.trim().isEmpty) {
      if (context.mounted) showAppSnack(context, 'متنی برای زیرنویس وجود ندارد', error: true);
      return;
    }
    String? savedPath;
    try {
      savedPath = await ExportSaver.saveText(
        built.content,
        fileName: SrtExporter.fileName(title: record.title),
        avoidOverwrite: true,
      );
    } catch (_) {}
    if (!context.mounted) return;
    final support = ref.read(platformSupportProvider);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('زیرنویس SRT · ${built.segmentCount} بخش'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (built.estimated)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'زمان‌بندی تقریبی است: زمان دقیق کلمه‌ها برای این رونویسی ذخیره نشده بود، پس جمله‌ها متناسب با مدت صدا زمان‌بندی شدند.',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: AppAccent.amber),
                ),
              ),
            if (savedPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('ذخیره شد: $savedPath',
                    style: Theme.of(ctx).textTheme.bodySmall, textDirection: TextDirection.ltr),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: Text(built.content, style: const TextStyle(fontSize: 11.5, height: 1.6), textDirection: TextDirection.ltr),
              ),
            ),
          ],
        ),
        actions: [
          if (savedPath != null)
            TextButton(
              onPressed: () async {
                final bridge = ref.read(platformBridgeProvider);
                final ok = support.supportsShareSheet
                    ? await bridge.shareFile(savedPath!, mimeType: SrtExporter.mimeType)
                    : await bridge.revealFile(savedPath!);
                if (!ok && context.mounted) {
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
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
        ],
      ),
    );
  }

  Future<void> _openRichEditor(BuildContext context, WidgetRef ref, {bool autoSummarize = false}) async {
    TranscriptionRecord latest = record;
    try {
      if (record.id != null) {
        final fetched = await ref.read(transcriptionRepositoryProvider).getById(record.id!);
        if (fetched != null) latest = fetched;
      }
    } catch (_) {}
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RichEditorScreen(
        record: latest,
        initialText: latest.text,
        initialRichJson: latest.richContent,
        autoSummarize: autoSummarize,
      ),
    ));
  }

  static bool _isPersian(String text) {
    for (final r in text.runes) {
      if (r >= 0x0600 && r <= 0x06FF) return true;
    }
    return false;
  }
}

/// v1.6.0: parses a `#RRGGBB` folder color.
Color _folderColor(String hex, Color fallback) {
  var h = hex.trim().replaceFirst('#', '');
  if (h.length == 6) h = 'FF$h';
  final v = int.tryParse(h, radix: 16);
  return v == null ? fallback : Color(v);
}

/// v1.6.0: manage colored folders — add (name + color), rename, delete.
/// Deleting a folder never deletes notes (they become «بدون پوشه»).
class _FoldersSheet extends ConsumerStatefulWidget {
  final List<String> colors;

  const _FoldersSheet({required this.colors});

  @override
  ConsumerState<_FoldersSheet> createState() => _FoldersSheetState();
}

class _FoldersSheetState extends ConsumerState<_FoldersSheet> {
  final TextEditingController _name = TextEditingController();
  String _color = '#3B82F6';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final folders = ref.read(foldersProvider);
    final id = 'f${DateTime.now().millisecondsSinceEpoch}';
    await ref.read(foldersProvider.notifier).upsert(Folder(
          id: id,
          name: name,
          colorHex: _color,
          sortOrder: folders.length,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
        ));
    _name.clear();
    if (mounted) setState(() {});
  }

  Future<void> _rename(Folder f) async {
    final ctrl = TextEditingController(text: f.name);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تغییر نام پوشه'),
        content: TextField(controller: ctrl, autofocus: true, maxLength: 40, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('ذخیره')),
        ],
      ),
    );
    final clean = res?.trim() ?? '';
    if (clean.isEmpty) return;
    await ref.read(foldersProvider.notifier).upsert(f.copyWith(name: clean));
  }

  Future<void> _delete(Folder f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف پوشهٔ «${f.name}»'),
        content: const Text('یادداشت‌های این پوشه حذف نمی‌شوند و به «بدون پوشه» منتقل می‌شوند.', style: TextStyle(fontSize: 12.5, height: 1.7)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف پوشه')),
        ],
      ),
    );
    if (ok == true) await ref.read(foldersProvider.notifier).remove(f.id);
  }

  @override
  Widget build(BuildContext context) {
    final folders = ref.watch(foldersProvider);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('پوشه‌های رنگی', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('یادداشت‌ها را دسته‌بندی کنید: کاری، جلسه، ایده یا هر پوشهٔ دلخواه.',
                  style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.6)),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final f in folders)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: BentoCard(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(color: _folderColor(f.colorHex, scheme.primary), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(f.name, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700))),
                              RoundedIconButton(
                                icon: 'edit',
                                tooltip: 'تغییر نام',
                                box: 30,
                                size: 14,
                                onPressed: () => _rename(f),
                              ),
                              const SizedBox(width: 4),
                              RoundedIconButton(
                                icon: 'trash',
                                tooltip: 'حذف پوشه',
                                box: 30,
                                size: 14,
                                color: scheme.error,
                                onPressed: () => _delete(f),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _name,
                      maxLength: 40,
                      decoration: const InputDecoration(hintText: 'نام پوشهٔ جدید…', counterText: ''),
                      onSubmitted: (_) => _add(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TonalPillButton(label: 'افزودن', icon: 'check', onPressed: _add),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in widget.colors)
                    PressableScale(
                      haptic: false,
                      onTap: () => setState(() => _color = c),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: _folderColor(c, scheme.primary),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _color == c ? scheme.onSurface : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
