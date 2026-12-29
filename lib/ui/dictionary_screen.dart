import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/formatting.dart';
import '../editor/export_saver.dart';
import '../post_processing/custom_dictionary.dart';
import '../post_processing/glossary_packs.dart';
import '../post_processing/language_mode.dart';
import '../post_processing/voice_commands.dart';
import '../storage/models.dart';
import 'desktop_file_picker.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/waveform_view.dart';

class DictionaryScreen extends ConsumerStatefulWidget {
  const DictionaryScreen({super.key});

  @override
  ConsumerState<DictionaryScreen> createState() => _DictionaryScreenState();
}

class _DictionaryScreenState extends ConsumerState<DictionaryScreen> {
  final TextEditingController _searchController = TextEditingController();
  late final TextEditingController _promptExtra;
  late final TextEditingController _llmEndpoint;
  late final TextEditingController _llmModel;
  late final TextEditingController _llmExtra;
  bool _initialized = false;
  bool _testingLlm = false;
  bool _dictionaryBusy = false;
  bool _manualExpanded = false;

  @override
  void dispose() {
    _searchController.dispose();
    if (_initialized) {
      _promptExtra.dispose();
      _llmEndpoint.dispose();
      _llmModel.dispose();
      _llmExtra.dispose();
    }
    super.dispose();
  }

  void _initFromSettings(AppSettings s) {
    if (_initialized) return;
    _initialized = true;
    _promptExtra = TextEditingController(text: s.initialPromptExtra);
    _llmEndpoint = TextEditingController(text: s.llmEndpoint);
    _llmModel = TextEditingController(text: s.llmModel);
    _llmExtra = TextEditingController(text: s.llmPromptExtra);
  }

  Future<void> _addDictionaryEntry({DictionaryEntry? existing}) async {
    final spokenCtrl = TextEditingController(text: existing?.spoken ?? '');
    final replacementCtrl = TextEditingController(text: existing?.replacement ?? '');
    var kind = existing?.kind ?? 'phonetic';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(existing == null ? 'افزودن به واژه‌نامهٔ شخصی' : 'ویرایش واژه'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: spokenCtrl,
                decoration: const InputDecoration(
                  labelText: 'شکل شنیده‌شده (فارسی)',
                  hintText: 'مثلاً: گیت هاب',
                ),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: replacementCtrl,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(
                  labelText: 'جایگزین',
                  hintText: 'مثلاً: GitHub',
                ),
              ),
              const SizedBox(height: 9),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'phonetic', label: Text('قاعدهٔ آوایی')),
                  ButtonSegment(value: 'phrase', label: Text('عبارت دقیق')),
                ],
                selected: {kind},
                onSelectionChanged: (v) => setLocal(() => kind = v.first),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
            FilledButton(
              onPressed: () {
                if (spokenCtrl.text.trim().isEmpty || replacementCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      final entry = DictionaryEntry(
        id: existing?.id,
        spoken: spokenCtrl.text.trim(),
        replacement: replacementCtrl.text.trim(),
        kind: kind,
        enabled: true,
        isCustom: true,
      );
      await ref.read(dictionaryProvider.notifier).upsert(entry);
      if (mounted) showAppSnack(context, 'ذخیره شد');
    }
    spokenCtrl.dispose();
    replacementCtrl.dispose();
  }

  Future<void> _editVoiceCommand(String spoken, String replacement) async {
    final phraseCtrl = TextEditingController(text: spoken);
    final replCtrl = TextEditingController(text: replacement.replaceAll('\n', r'\n'));
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ویرایش فرمان صوتی'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: phraseCtrl,
              decoration: const InputDecoration(
                labelText: 'عبارت گفتاری',
                hintText: 'مثلاً: نقطه',
                isDense: true,
              ),
            ),
            const SizedBox(height: 9),
            TextField(
              controller: replCtrl,
              decoration: const InputDecoration(
                labelText: 'جایگزین (برای خط جدید \\n بنویسید)',
                hintText: '.',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            onPressed: () {
              if (phraseCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, true);
            },
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
    if (saved == true) {
      final phrase = phraseCtrl.text.trim();
      final rule = VoiceCommandProcessor.encodeRule(phrase, replCtrl.text);
      await ref.read(settingsProvider.notifier).update((s) {
        final next = [...s.voiceCommandRules];
        // Replace an existing rule for the same phrase (including edits that
        // rename a built-in phrase).
        next.removeWhere((r) {
          final i = r.indexOf('=>');
          return i > 0 && r.substring(0, i).trim() == phrase;
        });
        next.add(rule);
        return s.copyWith(voiceCommandRules: next);
      });
      if (mounted) showAppSnack(context, 'فرمان صوتی ذخیره شد');
    }
    phraseCtrl.dispose();
    replCtrl.dispose();
  }

  Future<void> _resetVoiceCommands() async {
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(voiceCommandRules: const []));
    if (mounted) showAppSnack(context, 'فهرست فرمان‌ها به حالت پیش‌فرض برگشت');
  }

  Future<void> _exportDictionary(List<DictionaryEntry> entries) async {
    if (_dictionaryBusy) return;
    setState(() => _dictionaryBusy = true);
    try {
      final custom = entries.where((e) => e.isCustom).toList();
      final content = custom
          .map((e) => '${e.spoken} => ${e.replacement} | ${e.kind} | ${e.enabled ? 1 : 0}')
          .join('\n')
          .trim();
      if (content.isEmpty) {
        showAppSnack(context, 'واژهٔ شخصی‌ای برای خروجی وجود ندارد');
        return;
      }
      String? savedPath;
      try {
        final now = DateTime.now();
        final stamp = ExportSaver.timestamp(now).substring(0, 13); // YYYYMMDD_HHMM
        savedPath = await ExportSaver.saveText(content, fileName: 'voiceaccept_dictionary_$stamp.txt');
      } catch (_) {}
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('خروجی ${custom.length} واژهٔ شخصی'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (savedPath != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SelectableText('ذخیره شد: $savedPath',
                        style: Theme.of(ctx).textTheme.bodySmall, textDirection: TextDirection.ltr),
                  ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Text(content, style: const TextStyle(fontSize: 12, height: 1.7)),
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
                if (mounted) showAppSnack(context, 'واژه‌ها کپی شدند');
              },
              child: const Text('کپی'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن')),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _dictionaryBusy = false);
    }
  }

  Future<void> _importDictionary() async {
    if (_dictionaryBusy) return;
    final file = await pickFileForImport(context, ref, kind: 'dictionary');
    if (file == null || !mounted) return;
    setState(() => _dictionaryBusy = true);
    try {
      final bytes = await File(file.path).readAsBytes();
      final raw = utf8.decode(bytes, allowMalformed: true);
      final name = file.name.trim().isNotEmpty ? file.name.trim() : p.basename(file.path);
      final parsed = DictionaryFileParser.parse(raw, fileName: name);
      if (parsed.rules.isEmpty) {
        if (mounted) {
          showAppSnack(
              context,
              'قاعده‌ای در فایل پیدا نشد (قالب پشتیبانی‌شده: هر خط spoken => replacement در .txt)',
              error: true);
        }
        return;
      }
      final source = await ref.read(dictionarySourcesProvider.notifier).importRules(
            name: name,
            path: file.path,
            byteSize: bytes.length,
            rules: parsed.rules,
          );
      if (!mounted) return;
      final skippedNote = parsed.noopSkipped > 0
          ? ' (${parsed.noopSkipped} قاعدهٔ بی‌اثر مثل «x => x» ذخیره نشد)'
          : '';
      showAppSnack(
        context,
        'فایل «${source.name}» با ${source.entryCount} قاعده پشت پرده ذخیره و روشن شد$skippedNote',
      );
    } catch (e) {
      if (mounted) showAppSnack(context, 'خواندن فایل ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _dictionaryBusy = false);
    }
  }

  Future<void> _deleteSource(DictionarySource source) async {
    final id = source.id;
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('حذف فایل «${source.name}»؟'),
        content: Text(
            'همهٔ ${source.entryCount} قاعدهٔ این فایل از حافظه پاک می‌شود. قواعد دستی و پک‌ها دست‌نخورده می‌مانند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            child: const Text('حذف فایل'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(dictionarySourcesProvider.notifier).remove(id);
    if (mounted) showAppSnack(context, 'فایل «${source.name}» حذف شد');
  }

  Future<void> _testLlm() async {
    if (_testingLlm) return;
    setState(() => _testingLlm = true);
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
          llmEndpoint: _llmEndpoint.text.trim(),
          llmModel: _llmModel.text.trim(),
          llmPromptExtra: _llmExtra.text.trim(),
        ));
    try {
      final ok = await ref.read(llmRefinerProvider).ping();
      if (mounted) {
        showAppSnack(context, ok ? 'اتصال به سرویس بازنویسی برقرار شد ✓' : 'سرویس بازنویسی پاسخ نداد؛ endpoint را بررسی کنید.',
            error: !ok);
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'اتصال ناموفق: $e', error: true);
    } finally {
      if (mounted) setState(() => _testingLlm = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    _initFromSettings(settings);
    final entries = ref.watch(dictionaryProvider);
    final sources = ref.watch(dictionarySourcesProvider);
    final pipeline = ref.watch(postPipelineProvider);
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final notifier = ref.read(settingsProvider.notifier);
    final mode = LanguageModeX.fromKey(settings.languageMode);
    final q = _searchController.text.trim();
    final customEntries = entries.where((e) => e.isCustom).toList();
    final filteredEntries = q.isEmpty
        ? customEntries
        : customEntries
            .where((e) => e.spoken.contains(q) || e.replacement.toLowerCase().contains(q.toLowerCase()))
            .toList();
    final filteredSources = q.isEmpty
        ? sources
        : sources.where((s) => s.name.toLowerCase().contains(q.toLowerCase())).toList();
    final filteredPacks = q.isEmpty
        ? glossaryPacks
        : glossaryPacks
            .where((pack) =>
                pack.titleFa.contains(q) ||
                pack.terms.any((t) => t.toLowerCase().contains(q.toLowerCase())))
            .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('واژه‌نامه و اصطلاحات')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 2, 14, 110),
        children: [
          TextField(
            key: const ValueKey('dictionary-search-field'),
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'جست‌وجو در واژگان و اصطلاحات…',
              prefixIcon: const AppIcon('search', size: 17),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'پاک کردن جست‌وجو',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                    ),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          SectionCard(
            icon: 'dictionary',
            title: 'فایل‌های واژه‌نامه',
            subtitle: 'فایل .txt / .csv / .json را یک‌بار انتخاب کنید؛ قواعد پشت پرده در پایگاه‌داده ذخیره می‌شوند و کلید خاموش/روشن هر فایل بی‌درنگ روی متن اثر می‌گذارد.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sources.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'هنوز فایل واژه‌نامه‌ای اضافه نشده است. فایل‌های بزرگ (چندین هزار خط) اینجا به‌صورت یک کارت جمع‌وجور نمایش داده می‌شوند، نه لیست کلمات.',
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, height: 1.6),
                    ),
                  )
                else
                  for (final s in filteredSources)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _DictionarySourceCard(
                        source: s,
                        onToggle: (v) => ref.read(dictionarySourcesProvider.notifier).toggle(s.id!, v),
                        onDelete: () => _deleteSource(s),
                      ),
                    ),
                if (sources.isNotEmpty && filteredSources.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('فایلی با این جست‌وجو پیدا نشد.',
                        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                  ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: TonalPillButton(
                        label: 'خروجی قواعد دستی',
                        icon: 'download',
                        expanded: true,
                        onPressed: _dictionaryBusy || customEntries.isEmpty
                            ? null
                            : () => _exportDictionary(entries),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TonalPillButton(
                        label: _dictionaryBusy ? 'در حال ذخیره…' : 'افزودن فایل واژه‌نامه',
                        icon: 'file_audio',
                        expanded: true,
                        onPressed: _dictionaryBusy ? null : _importDictionary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SectionCard(
            icon: 'sparkles',
            title: 'قواعد دستی',
            subtitle: customEntries.isEmpty
                ? 'هنوز قاعدهٔ تکی اضافه نکرده‌اید. این بخش برای چند واژهٔ انگشت‌شمار است؛ برای فایل‌های بزرگ از «فایل‌های واژه‌نامه» بالا استفاده کنید.'
                : '${customEntries.length} قاعدهٔ تکی دستی — پیش‌فرض جمع‌شده تا صفحه شلوغ نشود.',
            trailing: TonalPillButton(
              label: 'افزودن واژه',
              icon: 'sparkles',
              onPressed: () => _addDictionaryEntry(),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (customEntries.isNotEmpty)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TonalPillButton(
                      label: _manualExpanded || q.isNotEmpty
                          ? 'بستن فهرست دستی'
                          : 'نمایش ${customEntries.length} قاعدهٔ دستی',
                      icon: _manualExpanded ? 'reset' : 'dictionary',
                      onPressed: () => setState(() => _manualExpanded = !_manualExpanded),
                    ),
                  ),
                if (_manualExpanded || q.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  if (filteredEntries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text('قاعده‌ای با این جست‌وجو پیدا نشد.',
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                    )
                  else
                    for (final e in filteredEntries)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _WordPairCard(entry: e),
                      ),
                ],
              ],
            ),
          ),
          SectionCard(
            icon: 'mic',
            title: 'فرمان‌های صوتی نگارشی (اختیاری)',
            subtitle: 'پیش‌فرض خاموش است تا متن شلوغ نشود. با روشن کردن، گفتن «ویرگول»، «نقطه»، «سؤال»، «تعجب» و… به نشانهٔ نگارشی تبدیل می‌شود.',
            trailing: TonalPillButton(
              label: 'افزودن',
              icon: 'sparkles',
              onPressed: () => _editVoiceCommand('', ''),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('فعال بودن فرمان‌های صوتی', style: TextStyle(fontSize: 12.8)),
                  value: settings.voiceCommands,
                  onChanged: (v) => ref.read(settingsProvider.notifier).update((s) => s.copyWith(voiceCommands: v)),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final e in () {
                      final custom = VoiceCommandProcessor.parseRules(settings.voiceCommandRules);
                      final effective = <String, String>{
                        for (final c in VoiceCommandProcessor.builtInPersianCommands) c.key: c.value,
                        ...custom,
                      };
                      return effective.entries.toList();
                    }())
                      InputChip(
                        label: Text('${e.key} ← ${e.value.replaceAll('\n', '↵')}',
                            style: const TextStyle(fontSize: 11)),
                        onPressed: () => _editVoiceCommand(e.key, e.value),
                        onDeleted: settings.voiceCommandRules.any((r) => r.startsWith('${e.key}=>'))
                            ? () async {
                                await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
                                    voiceCommandRules: s.voiceCommandRules
                                        .where((r) => !r.startsWith('${e.key}=>'))
                                        .toList()));
                              }
                            : null,
                      ),
                  ],
                ),
                if (settings.voiceCommandRules.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TonalPillButton(label: 'بازنشانی به پیش‌فرض', icon: 'reset', onPressed: _resetVoiceCommands),
                    ),
                  ),
              ],
            ),
          ),
          SectionCard(
            icon: 'globe',
            title: 'حالت زبان',
            subtitle: mode.subtitleFa,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in LanguageMode.values)
                  ChoiceChip(
                    label: Text(m.labelFa),
                    selected: settings.languageMode == m.key,
                    onSelected: (_) => notifier.update((s) => s.copyWith(languageMode: m.key)),
                  ),
              ],
            ),
          ),
          SectionCard(
            icon: 'sparkles',
            title: 'پک‌های اصطلاحات فنی',
            subtitle: 'اصطلاحات انگلیسی پک‌های فعال در پرامپت اولیه و تصحیح آوایی شرکت می‌کنند.',
            child: Column(
              children: [
                if (filteredPacks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text('پکی با این جست‌وجو پیدا نشد.', style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
                  ),
                for (final pack in filteredPacks)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: settings.enabledPacks.contains(pack.id),
                    title: Text('${pack.emoji} ${pack.titleFa}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.8)),
                    subtitle: Text(
                      '${pack.entryCount} واژه — ${pack.terms.take(4).join('، ')}…',
                      style: const TextStyle(fontSize: 11),
                      textDirection: TextDirection.rtl,
                    ),
                    onChanged: (v) {
                      final next = [...settings.enabledPacks];
                      if (v) {
                        if (!next.contains(pack.id)) next.add(pack.id);
                      } else {
                        next.remove(pack.id);
                      }
                      notifier.update((s) => s.copyWith(enabledPacks: next));
                    },
                  ),
              ],
            ),
          ),
          SectionCard(
            icon: 'check',
            title: 'نرمال‌سازی و پاک‌سازی متن',
            subtitle: 'همهٔ این‌ها قطعی و آفلاین هستند و روی همین دستگاه اجرا می‌شوند.',
            child: Column(
              children: [
                _switch(theme, 'اصلاح نیم‌فاصله (ZWNJ)', '«می رود» ← «می‌رود» · «کتاب ها» ← «کتاب‌ها»',
                    settings.zwnjFixer, (v) => notifier.update((s) => s.copyWith(zwnjFixer: v))),
                _switch(theme, 'یکسان‌سازی حروف عربی', 'ي و ك عربی ← ی و ک فارسی',
                    settings.normalizeArabicChars, (v) => notifier.update((s) => s.copyWith(normalizeArabicChars: v))),
                _switch(theme, 'فاصله‌گذاری دوجهته (RTL/LTR)', 'فاصلهٔ درست بین فارسی و واژه‌های لاتین',
                    settings.bidiSpacing, (v) => notifier.update((s) => s.copyWith(bidiSpacing: v))),
                _switch(theme, 'حذف کلمات پرکننده', '«اممم»، «آآآ»، "um"، "uh"',
                    settings.fillerRemoval, (v) => notifier.update((s) => s.copyWith(fillerRemoval: v))),
                _switch(theme, 'فرمان‌های صوتی نگارشی', '«نقطه»، «ویرگول»، «خط جدید»، "new line"، "delete that"',
                    settings.voiceCommands, (v) => notifier.update((s) => s.copyWith(voiceCommands: v))),
                _switch(theme, 'گسترش میان‌برهای صوتی', 'مثلاً «ایمیل من» ← آدرس ایمیل شما',
                    settings.snippetExpansion, (v) => notifier.update((s) => s.copyWith(snippetExpansion: v))),
                _switch(theme, 'دیکشنری و تصحیح آوایی', 'اعمال واژه‌نامهٔ شخصی و پک‌های فنی',
                    settings.customDictionaryEnabled, (v) => notifier.update((s) => s.copyWith(customDictionaryEnabled: v))),
              ],
            ),
          ),
          SectionCard(
            icon: 'stream',
            title: 'پرامپت اولیهٔ Whisper (Layer 1)',
            subtitle: 'این متن به مدل داده می‌شود تا واژه‌های انگلیسی را لاتین بنویسد.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تزریق پرامپت اولیه فعال باشد', style: TextStyle(fontSize: 12.8)),
                  value: settings.initialPromptEnabled,
                  onChanged: (v) => notifier.update((s) => s.copyWith(initialPromptEnabled: v)),
                ),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    pipeline.config.buildInitialPrompt().isEmpty
                        ? '(پرامپت اولیه خاموش است)'
                        : pipeline.config.buildInitialPrompt(),
                    style: const TextStyle(fontSize: 11.5, height: 1.65),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _promptExtra,
                        decoration: const InputDecoration(
                          labelText: 'متن دلخواه انتهای پرامپت (اختیاری)',
                          hintText: 'مثلاً: نام‌های خاص: VoiceAccept, ParsGrand',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 7),
                    OutlinedButton(
                      onPressed: () {
                        notifier.update((s) => s.copyWith(initialPromptExtra: _promptExtra.text.trim()));
                        showAppSnack(context, 'پرامپت ذخیره شد');
                      },
                      child: const Text('ذخیره'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SectionCard(
            icon: 'sparkles',
            title: 'بازنویسی هوشمند با LLM محلی (اختیاری)',
            subtitle: 'Ollama / LM Studio سازگار با OpenAI — فقط اگر خودتان روشن کنید.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('بازنویسی هوشمند فعال باشد', style: TextStyle(fontSize: 12.8)),
                  subtitle: const Text('پس از رونویسی نهایی، متن با مدل محلی ویرایش می‌شود.', style: TextStyle(fontSize: 11)),
                  value: settings.llmEnabled,
                  onChanged: (v) => notifier.update((s) => s.copyWith(llmEnabled: v)),
                ),
                TextField(
                  controller: _llmEndpoint,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'آدرس سرویس (OpenAI-compatible)',
                    hintText: 'http://127.0.0.1:11434 یا http://192.168.1.10:1234/v1',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 7),
                TextField(
                  controller: _llmModel,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'نام مدل',
                    hintText: 'مثلاً: qwen2.5:1.5b یا lm Studio model id',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 7),
                DropdownButtonFormField<String>(
                  initialValue: settings.llmTone,
                  decoration: const InputDecoration(labelText: 'لحن بازنویسی', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'neutral', child: Text('معمولی')),
                    DropdownMenuItem(value: 'formal', child: Text('رسمی (ایمیل)')),
                    DropdownMenuItem(value: 'casual', child: Text('خودمانی (چت)')),
                    DropdownMenuItem(value: 'code', child: Text('محیط کدنویسی')),
                  ],
                  onChanged: (v) {
                    if (v != null) notifier.update((s) => s.copyWith(llmTone: v));
                  },
                ),
                const SizedBox(height: 7),
                TextField(
                  controller: _llmExtra,
                  decoration: const InputDecoration(
                    labelText: 'دستور اضافه به مدل (اختیاری)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _testingLlm ? null : _testLlm,
                        icon: _testingLlm
                            ? const SizedBox(
                                width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.wifi_tethering_rounded, size: 16),
                        label: const Text('ذخیره و تست اتصال'),
                      ),
                    ),
                  ],
                ),
                if (settings.llmEnabled && settings.llmModel.trim().isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Text('نام مدل را وارد کنید وگرنه بازنویسی با خطا روبه‌رو می‌شود.',
                        style: TextStyle(color: scheme.error, fontSize: 11.5)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _switch(ThemeData theme, String title, String subtitle, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(title, style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 11)),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Crisp word-pair card: spoken (wrong) form ← replacement, with enable
/// toggle, learned badge and delete button.
class _WordPairCard extends ConsumerWidget {
  final DictionaryEntry entry;

  const _WordPairCard({required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return BentoCard(
      shadow: false,
      radius: 14,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderColor: scheme.outlineVariant.withValues(alpha: 0.7),
      padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
      onTap: () => _edit(context, ref),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.spoken,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text('←', style: TextStyle(fontSize: 13, color: scheme.primary, fontWeight: FontWeight.w700)),
                    ),
                    Flexible(
                      child: Text(
                        entry.replacement,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: scheme.primary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(entry.kind == 'phonetic' ? 'قاعدهٔ آوایی' : 'عبارت دقیق',
                        style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant)),
                    if (entry.packId == 'learned') ...[
                      const SizedBox(width: 5),
                      const MiniTag('یادگرفته', AppAccent.teal, icon: 'sparkles'),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Switch(
            value: entry.enabled,
            onChanged: (v) => ref.read(dictionaryProvider.notifier).toggle(entry.id!, v),
          ),
          IconButton(
            tooltip: 'حذف',
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            color: scheme.error,
            onPressed: () => ref.read(dictionaryProvider.notifier).remove(entry.id!),
          ),
        ],
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    // Delegate to the screen's dialog by using a lightweight inline edit via
    // the same dialog pattern.
    final spokenCtrl = TextEditingController(text: entry.spoken);
    final replacementCtrl = TextEditingController(text: entry.replacement);
    var kind = entry.kind;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('ویرایش واژه'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: spokenCtrl,
                decoration: const InputDecoration(labelText: 'شکل شنیده‌شده (فارسی)'),
              ),
              const SizedBox(height: 9),
              TextField(
                controller: replacementCtrl,
                textDirection: TextDirection.ltr,
                decoration: const InputDecoration(labelText: 'جایگزین'),
              ),
              const SizedBox(height: 9),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'phonetic', label: Text('قاعدهٔ آوایی')),
                  ButtonSegment(value: 'phrase', label: Text('عبارت دقیق')),
                ],
                selected: {kind},
                onSelectionChanged: (v) => setLocal(() => kind = v.first),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
            FilledButton(
              onPressed: () {
                if (spokenCtrl.text.trim().isEmpty || replacementCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('ذخیره'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      await ref.read(dictionaryProvider.notifier).upsert(entry.copyWith(
            spoken: spokenCtrl.text.trim(),
            replacement: replacementCtrl.text.trim(),
            kind: kind,
          ));
      if (context.mounted) showAppSnack(context, 'ذخیره شد');
    }
    spokenCtrl.dispose();
    replacementCtrl.dispose();
  }
}

/// v2.1.1: compact card for one imported dictionary file. Shows the file name,
/// rule count and size, an instant on/off switch and a delete button — never
/// the tens of thousands of words inside the file.
class _DictionarySourceCard extends StatelessWidget {
  final DictionarySource source;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;

  const _DictionarySourceCard({
    required this.source,
    required this.onToggle,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BentoCard(
      shadow: false,
      radius: 14,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
      borderColor: scheme.outlineVariant.withValues(alpha: 0.7),
      padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
      child: Row(
        children: [
          Icon(
            source.enabled ? Icons.description_rounded : Icons.description_outlined,
            size: 19,
            color: source.enabled ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '${Fmt.persianDigits(source.entryCount.toString())} قاعده · ${Fmt.bytes(source.byteSize)}'
                  '${source.enabled ? '' : ' · خاموش (اعمال نمی‌شود)'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: source.enabled ? scheme.onSurfaceVariant : scheme.error,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: source.enabled,
            onChanged: onToggle,
          ),
          IconButton(
            tooltip: 'حذف فایل',
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            color: scheme.error,
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}
