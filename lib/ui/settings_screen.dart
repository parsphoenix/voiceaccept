import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/mic_sensitivity.dart';
import '../core/formatting.dart';
import '../core/theme.dart';
import '../inference/mixed_asr_pipeline.dart';
import '../editor/export_saver.dart';
import '../storage/backup.dart';
import '../storage/models.dart';
import '../system_integration/desktop_ios_adapters.dart';
import 'desktop_file_picker.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/desktop_setup_cards.dart';
import 'widgets/update_card.dart';
import 'widgets/desktop_v2_cards.dart';
import 'widgets/waveform_view.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _token;
  late final TextEditingController _endpoint;
  late final TextEditingController _proxy;
  final TextEditingController _backupPassword = TextEditingController();
  bool _initialized = false;
  bool _testingNetwork = false;
  bool _overlayBusy = false;
  bool _backupBusy = false;

  /// v2.2.0: active Settings tab (0 عمومی، 1 مدل و موتور، 2 دستگاه و حباب،
  /// 3 حریم خصوصی، 4 درباره).
  int _activeTab = 0;

  @override
  void dispose() {
    if (_initialized) {
      _token.dispose();
      _endpoint.dispose();
      _proxy.dispose();
    }
    _backupPassword.dispose();
    super.dispose();
  }

  void _init(AppSettings s) {
    if (_initialized) return;
    _initialized = true;
    _token = TextEditingController(text: s.hfToken);
    _endpoint = TextEditingController(text: s.hfEndpoint);
    _proxy = TextEditingController(text: s.proxyUrl);
  }

  Future<void> _saveNetwork() async {
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(
          hfToken: _token.text.trim(),
          hfEndpoint: _endpoint.text.trim().isEmpty ? 'https://huggingface.co' : _endpoint.text.trim(),
          proxyUrl: _proxy.text.trim(),
        ));
    if (mounted) showAppSnack(context, 'تنظیمات شبکه ذخیره شد');
  }

  Future<void> _testNetwork() async {
    if (_testingNetwork) return;
    setState(() => _testingNetwork = true);
    await _saveNetwork();
    try {
      final client = ref.read(hfClientProvider);
      final list = await client.searchModels(limit: 1);
      if (mounted) {
        showAppSnack(context,
            list.isEmpty ? 'اتصال برقرار شد (نتیجه‌ای برنگشت)' : 'اتصال به هاگینگ فیس برقرار شد ✓ (${list.first.id})');
      }
    } catch (e) {
      if (mounted) showAppSnack(context, 'اتصال ناموفق: $e', error: true);
    } finally {
      if (mounted) setState(() => _testingNetwork = false);
    }
  }

  Future<void> _refreshStatus() async {
    await ref.read(deviceStatusProvider.notifier).refresh();
  }

  Future<void> _resetSection(SettingsSection section, String label) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('بازنشانی «$label»'),
        content: const Text(
            'تنظیمات این بخش به مقدار پیش‌فرض برگردد؟ مدل‌های نصب‌شده، تاریخچه و واژه‌های دیکشنری شما حذف نمی‌شوند.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بازنشانی')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(settingsProvider.notifier).resetSection(section);
    if (mounted) showAppSnack(context, 'بخش «$label» به پیش‌فرض بازگشت');
  }

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('بازنشانی همهٔ تنظیمات'),
        content: const Text(
            'همهٔ تنظیمات به پیش‌فرض برگردد؟ مدل‌های نصب‌شده، تاریخچه، میان‌برها و دیکشنری شخصی شما دست‌نخورده می‌مانند و فقط مدل انتخاب‌شده هم حفظ می‌شود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('بازنشانی همه')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(settingsProvider.notifier).resetAll();
    if (mounted) showAppSnack(context, 'همهٔ تنظیمات به پیش‌فرض بازگشت');
  }

  Future<void> _exportBackup() async {
    if (_backupBusy) return;
    final password = _backupPassword.text;
    if (password.length < 6) {
      showAppSnack(context, 'رمز پشتیبان باید حداقل ۶ نویسه باشد', error: true);
      return;
    }
    setState(() => _backupBusy = true);
    try {
      final data = await ref.read(backupRepositoryProvider).buildBackup();
      final bytes = await BackupCrypto.encryptBackup(data, password);
      String? savedPath;
      try {
        final stamp = ExportSaver.timestamp(DateTime.now());
        savedPath = await ExportSaver.saveBytes(
          bytes,
          fileName: 'voiceaccept_backup_$stamp.vab',
          subdir: 'backups',
        );
      } catch (_) {}
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('پشتیبان رمزگذاری‌شده آماده شد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('حجم فایل: ${Fmt.bytes(bytes.length)} · AES-256-GCM با کلید PBKDF2'),
              const SizedBox(height: 8),
              if (savedPath != null)
                SelectableText('ذخیره شد: $savedPath', style: const TextStyle(fontSize: 12), textDirection: TextDirection.ltr)
              else
                const Text('مسیر ذخیره در این دستگاه در دسترس نبود؛ فایل ساخته شد اما نوشته نشد.'),
              const SizedBox(height: 8),
              const Text('این فایل شامل تنظیمات، تاریخچه، دیکشنری شخصی و میان‌برهاست و بدون رمز شما قابل خواندن نیست.',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('باشه'))],
        ),
      );
    } catch (e) {
      if (mounted) showAppSnack(context, 'پشتیبان‌گیری ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _importBackup() async {
    if (_backupBusy) return;
    final password = _backupPassword.text;
    if (password.isEmpty) {
      showAppSnack(context, 'ابتدا رمز پشتیبان را در کادر بالا وارد کنید', error: true);
      return;
    }
    final file = await pickFileForImport(context, ref, kind: 'backup');
    if (file == null || !mounted) return;
    setState(() => _backupBusy = true);
    try {
      final bytes = await File(file.path).readAsBytes();
      final data = await BackupCrypto.decryptBackup(bytes, password);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('بازیابی پشتیبان'),
          content: Text(
              'فایل «${file.name}» باز شد و رمز آن درست است.\n'
              'این پشتیبان شامل ${data.history.length} رونویسی، ${data.dictionary.length} واژهٔ دیکشنری و ${data.snippets.length} میان‌بر است. '
              'تنظیمات جایگزین و موارد جدید به داده‌های فعلی اضافه می‌شوند (بدون حذف داده‌های موجود).'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('بازیابی')),
          ],
        ),
      );
      if (ok != true) return;
      final summary = await ref.read(backupRepositoryProvider).restoreBackup(data);
      await ref.read(settingsProvider.notifier).update((_) => data.settings.copyWith(tutorialDone: true));
      await ref.read(dictionaryProvider.notifier).load();
      await ref.read(snippetsProvider.notifier).load();
      await ref.read(historyProvider.notifier).load();
      await ref.read(modelsProvider.notifier).load();
      if (mounted) showAppSnack(context, summary.summaryFa);
    } on BackupException catch (e) {
      if (mounted) showAppSnack(context, e.message, error: true);
    } catch (e) {
      if (mounted) showAppSnack(context, 'بازیابی ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    _init(settings);
    final status = ref.watch(deviceStatusProvider);
    final support = ref.watch(platformSupportProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final bridge = ref.read(platformBridgeProvider);
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final engine = ref.watch(whisperEngineProvider);

    Widget resetButton(SettingsSection section, String label) => TonalPillButton(
          label: 'بازنشانی به پیش‌فرض',
          icon: 'reset',
          color: AppAccent.amber,
          onPressed: () => _resetSection(section, label),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('تنظیمات و یکپارچگی سیستم'),
        actions: [
          RoundedIconButton(
            icon: 'reset',
            tooltip: 'بروزرسانی وضعیت',
            box: 34,
            size: 17,
            onPressed: _refreshStatus,
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: Column(
        children: [
          _buildTabBar(context, scheme),
          Expanded(
            child: ListView(
              // Each tab gets its own scroll state; no PageStorageKey here so
              // ExpansionTile state inside a tab never collides with it.
              key: ValueKey<String>('settings-tab-$_activeTab'),
              padding: const EdgeInsets.fromLTRB(BentoSpace.page, 4, BentoSpace.page, 110),
              children: [
                if (_activeTab == 0) ...[
                  // عمومی: زبان، ظاهر و پس‌پردازش متن
          SectionCard(
            icon: 'globe',
            title: 'زبان و ظاهر (Language / Theme)',
            subtitle: 'حالت زبان، پوسته و قالب‌بندی نوشتار فارسی',
            trailing: resetButton(SettingsSection.languageAppearance, 'زبان و ظاهر'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('پوسته', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _ThemePreviewTile(
                      label: 'خودکار',
                      selected: settings.themeMode == 'system',
                      preview: _ThemePreviewMode.auto,
                      onTap: () => notifier.update((s) => s.copyWith(themeMode: 'system')),
                    ),
                    const SizedBox(width: 8),
                    _ThemePreviewTile(
                      label: 'روشن',
                      selected: settings.themeMode == 'light',
                      preview: _ThemePreviewMode.light,
                      onTap: () => notifier.update((s) => s.copyWith(themeMode: 'light')),
                    ),
                    const SizedBox(width: 8),
                    _ThemePreviewTile(
                      label: 'تاریک',
                      selected: settings.themeMode == 'dark',
                      preview: _ThemePreviewMode.dark,
                      onTap: () => notifier.update((s) => s.copyWith(themeMode: 'dark')),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('حالت زبان', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final key in const ['auto', 'codeSwitch', 'persian', 'english'])
                      ChoiceChip(
                        label: Text(switch (key) {
                          'auto' => 'تشخیص خودکار',
                          'codeSwitch' => 'فارسی + انگلیسی',
                          'persian' => 'فارسی خالص',
                          _ => 'انگلیسی خالص',
                        }),
                        selected: settings.languageMode == key,
                        onSelected: (_) => notifier.update((s) => s.copyWith(languageMode: key)),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('فارسی بگو، انگلیسی تحویل بگیر'),
                  subtitle: const Text(
                      'فقط با مدل ابری (OpenAI/Groq/Gemini/سفارشی با کلید): گفتار فارسی ضبط و متن انگلیسی تحویل داده می‌شود. بدون مدل ابری، پیام راهنما نشان داده می‌شود.'),
                  value: settings.translateToEnglish,
                  onChanged: (v) => notifier.update((s) => s.copyWith(translateToEnglish: v)),
                ),
              ],
            ),
          ),
          SectionCard(
            icon: 'sparkles',
            title: 'پس‌پردازش متن و دیکشنری',
            subtitle: 'اصلاح‌های قطعی متن و قوانین دیکشنری (واژه‌های شما در دیکشنری حذف نمی‌شوند)',
            trailing: resetButton(SettingsSection.postProcessing, 'پس‌پردازش و دیکشنری'),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('اصلاح نیم‌فاصله (ZWNJ)'),
                  value: settings.zwnjFixer,
                  onChanged: (v) => notifier.update((s) => s.copyWith(zwnjFixer: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('یکسان‌سازی حروف عربی'),
                  value: settings.normalizeArabicChars,
                  onChanged: (v) => notifier.update((s) => s.copyWith(normalizeArabicChars: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('فاصله‌گذاری دوجهته (RTL/LTR)'),
                  value: settings.bidiSpacing,
                  onChanged: (v) => notifier.update((s) => s.copyWith(bidiSpacing: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('حذف کلمات پرکننده'),
                  value: settings.fillerRemoval,
                  onChanged: (v) => notifier.update((s) => s.copyWith(fillerRemoval: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('فرمان‌های صوتی نگارشی (اختیاری)'),
                  subtitle: const Text('پیش‌فرض خاموش؛ فهرست قابل ویرایش در واژه‌نامه', style: TextStyle(fontSize: 11)),
                  value: settings.voiceCommands,
                  onChanged: (v) => notifier.update((s) => s.copyWith(voiceCommands: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('گسترش میان‌برهای صوتی'),
                  value: settings.snippetExpansion,
                  onChanged: (v) => notifier.update((s) => s.copyWith(snippetExpansion: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('دیکشنری و تصحیح آوایی'),
                  value: settings.customDictionaryEnabled,
                  onChanged: (v) => notifier.update((s) => s.copyWith(customDictionaryEnabled: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('قالب‌بندی هوشمند اعداد، ساعت و پول'),
                  subtitle: const Text(
                      '«دو میلیون و پانصد هزار تومان» به «۲٬۵۰۰٬۰۰۰ تومان» و «ساعت سه و نیم» به «ساعت ۳:۳۰» تبدیل می‌شود؛ متن عادی دست‌نخورده می‌ماند.'),
                  value: settings.smartFormatting,
                  onChanged: (v) => notifier.update((s) => s.copyWith(smartFormatting: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('بندبندی خودکار متن‌های بلند'),
                  subtitle: const Text(
                      'هر ۳ جمله (یا بعد از مکث طولانی) یک پاراگراف تازه ساخته می‌شود تا متن‌های طولانی خوانا باشند.'),
                  value: settings.autoParagraphing,
                  onChanged: (v) => notifier.update((s) => s.copyWith(autoParagraphing: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('تبدیل خودکار اصطلاحات انگلیسی/فنی به لاتین'),
                  subtitle: const Text(
                      'واژه‌های قطعی مثل «فلاتر»→Flutter، «گیت‌هاب»→GitHub، «وای‌فای»→Wi-Fi و «ای‌پی‌آی»→API در حالت فارسی+انگلیسی یا خودکار به لاتین برمی‌گردند؛ متن فارسی عادی دست‌نخورده می‌ماند. '
                      'در حالت فارسی خالص اجرا نمی‌شود. روی TinyASR آفلاین، تک‌واژه‌های نادر و چسبیدهٔ انگلیسی هنوز به Whisper (تشخیص خودکار) یا اصلاح آنلاین نیاز دارند.'),
                  value: settings.restoreEnglishTerms,
                  onChanged: (v) => notifier.update((s) => s.copyWith(restoreEnglishTerms: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('اصلاح نهایی دوزبانه با مدل آنلاین'),
                  subtitle: const Text(
                      'فقط با مدل ابری (چت) در حالت خودکار یا فارسی+انگلیسی: مدل آنلاین متن فارسی را کلمه‌به‌کلمه حفظ می‌کند و هر واژهٔ انگلیسیِ شنیده‌شده که به خط فارسی نوشته شده را به املاي لاتین برمی‌گرداند (مثلاً «فلاتر»→Flutter). بدون کلید ابری، پیام راهنما نشان داده می‌شود و متن تغییر نمی‌کند.'),
                  value: settings.bilingualCloudPolish,
                  onChanged: (v) => notifier.update((s) => s.copyWith(bilingualCloudPolish: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('پرامپت اولیهٔ Whisper'),
                  value: settings.initialPromptEnabled,
                  onChanged: (v) => notifier.update((s) => s.copyWith(initialPromptEnabled: v)),
                ),
              ],
            ),
          ),
                ] else if (_activeTab == 1) ...[
                  // مدل و موتور: دوزبانهٔ هوشمند، موتور/صدا و شبکه
                  _buildSmartMixedCard(settings, scheme, resetButton),
          SectionCard(
            icon: 'bolt',
            title: 'موتور و صدا (Audio / VAD / Engine)',
            subtitle: 'تنظیمات whisper.cpp و خط لولهٔ زنده',
            trailing: resetButton(SettingsSection.engineAudio, 'موتور و صدا'),
            child: Column(
              children: [
                _slider(theme, 'تعداد نخ‌های پردازش', '${settings.threads}',
                    settings.threads.toDouble(), 1, 8, 7, (v) => notifier.update((s) => s.copyWith(threads: v.round()))),
                _slider(theme, 'اندازهٔ پرتو جست‌وجو (Beam)', '${settings.beamSize}', settings.beamSize.toDouble(), 1, 5,
                    4, (v) => notifier.update((s) => s.copyWith(beamSize: v.round()))),
                _slider(theme, 'دمای دیکود', settings.temperature.toStringAsFixed(2), settings.temperature, 0, 1, 10,
                    (v) => notifier.update((s) => s.copyWith(temperature: double.parse(v.toStringAsFixed(2))))),
                _slider(theme, 'آستانهٔ انرژی VAD', settings.vadThreshold.toStringAsFixed(3), settings.vadThreshold,
                    0.005, 0.080, 15, (v) => notifier.update((s) => s.copyWith(vadThreshold: v))),
                _slider(theme, 'سکوت پایان گفتار (میلی‌ثانیه)', '${settings.vadSilenceMs}', settings.vadSilenceMs.toDouble(),
                    300, 2000, 17, (v) => notifier.update((s) => s.copyWith(vadSilenceMs: v.round()))),
                _slider(theme, 'گام به‌روزرسانی متن زنده (میلی‌ثانیه)', '${settings.streamingStepMs}',
                    settings.streamingStepMs.toDouble(), 300, 2000, 17,
                    (v) => notifier.update((s) => s.copyWith(streamingStepMs: v.round()))),
                _slider(theme, 'حداکثر پنجرهٔ بافر زنده (میلی‌ثانیه)', '${settings.streamingWindowMs}',
                    settings.streamingWindowMs.toDouble(), 2000, 15000, 26,
                    (v) => notifier.update((s) => s.copyWith(streamingWindowMs: v.round()))),
                Text(
                  'راهنمای سرعت: نخ‌ها = min(۴، هسته‌های گوشی). برای دیکتهٔ زنده Beam را روی ۱ (حریصانه) بگذارید؛ '
                  'در حالت استریمینگ همیشه حریصانه و تک‌بخش اجرا می‌شود و حافظهٔ مدل بین بخش‌ها دوباره بارگذاری نمی‌شود.',
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6),
                ),
                // v1.6.0: one explicit microphone-sensitivity slider (default
                // 1.0 = «استاندارد») replacing the old always-on 15 dB boost.
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 2),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('حساسیت میکروفون', style: TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700)),
                      ),
                      MiniTag(
                        '${MicSensitivity.labelFa(settings.micSensitivity)} · ${Fmt.persianDigits(settings.micSensitivity.toStringAsFixed(1))}×',
                        scheme.primary,
                        strong: true,
                      ),
                    ],
                  ),
                ),
                Slider(
                  value: settings.micSensitivity.clamp(MicSensitivity.min, MicSensitivity.max),
                  min: MicSensitivity.min,
                  max: MicSensitivity.max,
                  divisions: 18,
                  label: MicSensitivity.labelFa(settings.micSensitivity),
                  onChanged: (v) => notifier.update(
                      (s) => s.copyWith(micSensitivity: double.parse(v.toStringAsFixed(2)))),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('کم', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                      Text('استاندارد', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                      Text('زیاد', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                      Text('بسیار حساس', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in MicSensitivity.presets)
                      ChoiceChip(
                        label: Text(p.$1),
                        selected: (settings.micSensitivity - p.$2).abs() < 0.05,
                        onSelected: (_) =>
                            notifier.update((s) => s.copyWith(micSensitivity: p.$2)),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Text(
                    'پیش‌فرض «استاندارد» (۱.۰×) است: تقویت ملایم حداکثر ۶ دسی‌بل فقط روی صدای آرامِ بالاتر از نویز، با آستانهٔ عادی VAD تا صدای محیط باعث شروع اشتباه ضبط نشود. '
                    '«بسیار حساس» تا ۱۵ دسی‌بل تقویت و آستانهٔ VAD را کم می‌کند (برای صدای خیلی آروم در محیط ساکت).',
                    style: TextStyle(fontSize: 11.3, color: scheme.onSurfaceVariant, height: 1.6),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('کاهش نویز محیط شلوغ'),
                  subtitle: const Text(
                      'پیش از رونویسی، نویز ثابت محیط (کافه/خیابان/ماشین) با فیلتر بالاگذر و کم‌کردن طیفی ملایم کاهش می‌یابد. '
                      'این یک پردازش سیگنال سبک است، نه حذف صدای افراد دیگر؛ صدای اصلی ضبط دست‌نخورده می‌ماند.'),
                  value: settings.noiseReduction,
                  onChanged: (v) => notifier.update((s) => s.copyWith(noiseReduction: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('VAD فعال باشد'),
                  subtitle: const Text('در سکوت، مدل اجرا نمی‌شود و سکوت ابتدا/انتهای پنجرهٔ زنده پیش از استنتاج حذف می‌شود.'),
                  value: settings.vadEnabled,
                  onChanged: (v) => notifier.update((s) => s.copyWith(vadEnabled: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('پایان خودکار با سکوت (حالت ضبط زنده)'),
                  subtitle: const Text('در حالت استریمینگ، سکوت به‌جای توقف، بخش فعلی را تثبیت می‌کند و شنیدن ادامه می‌یابد.'),
                  value: settings.autoFinalizeOnSilence,
                  onChanged: (v) => notifier.update((s) => s.copyWith(autoFinalizeOnSilence: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('ذخیرهٔ فایل صوتی برای پخش در تاریخچه (سازگاری نسخهٔ قبل)'),
                  subtitle: const Text('در کارت «تاریخچه، ذخیرهٔ صدا و حریم خصوصی» پایین‌تر قابل تنظیم است؛ این کلید نسخهٔ قدیمی را هم‌زمان به‌روز می‌کند.'),
                  value: settings.keepAudio,
                  onChanged: (v) => notifier.update((s) => s.copyWith(keepAudio: v, saveHistoryAudio: v)),
                ),
              ],
            ),
          ),
          SectionCard(
            icon: 'download',
            title: 'شبکه، هاگینگ فیس و پروکسی (HF / Network)',
            subtitle: 'برای شبکه‌های محدود: توکن دسترسی، آینهٔ سفارشی و پروکسی HTTP/SOCKS5',
            trailing: resetButton(SettingsSection.network, 'شبکه و هاگینگ فیس'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _token,
                  textDirection: TextDirection.ltr,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'توکن دسترسی هاگینگ فیس (اختیاری)',
                    hintText: 'hf_…',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _endpoint,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'آدرس سرور / آینه (Mirror)',
                    hintText: 'https://huggingface.co',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _proxy,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'پروکسی (اختیاری)',
                    hintText: 'http://127.0.0.1:8080 یا socks5://127.0.0.1:1080',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TonalPillButton(
                        label: 'ذخیره',
                        icon: 'check',
                        expanded: true,
                        onPressed: _saveNetwork,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: GradientPillButton(
                        label: 'تست اتصال',
                        icon: 'globe',
                        height: 44,
                        loading: _testingNetwork,
                        onPressed: _testingNetwork ? null : _testNetwork,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
                ] else if (_activeTab == 2) ...[
                  // دستگاه و حباب: راه‌اندازی اندروید/دسکتاپ، حباب و پلتفرم‌ها
          if (support.isAndroid)
            SectionCard(
            icon: 'settings',
            title: 'راه‌اندازی اندروید',
            subtitle: status.deviceModel.isEmpty
                ? 'اطلاعات دستگاه در دسترس نیست'
                : '${status.deviceModel} · ${status.abi} · ${Fmt.persianDigits(status.cores.toString())} هسته · '
                    'رم کل ${Fmt.persianDigits(status.totalRamMb.toString())} مگابایت · '
                    '${Fmt.persianDigits(status.sdkInt.toString())} SDK',
            trailing: RoundedIconButton(
              icon: 'reset',
              tooltip: 'بروزرسانی',
              onPressed: _refreshStatus,
            ),
            child: Column(
              children: [
                _checkTile(
                  ok: status.microphoneGranted,
                  title: 'دسترسی میکروفون',
                  subtitle: 'برای ضبط صدا لازم است (RECORD_AUDIO)',
                  actions: [
                    if (!status.microphoneGranted)
                      FilledButton.tonal(
                        onPressed: () async {
                          await bridge.requestPermission('microphone');
                          await _refreshStatus();
                        },
                        child: const Text('اعطای دسترسی'),
                      )
                    else
                      const AppIcon('check', color: AppAccent.green, size: 22),
                  ],
                ),
                _checkTile(
                  ok: status.notificationsGranted,
                  title: 'اعلان‌ها',
                  subtitle: 'برای سرویس پیش‌زمینه و حباب شناور',
                  actions: [
                    if (!status.notificationsGranted)
                      FilledButton.tonal(
                        onPressed: () async {
                          await bridge.requestPermission('notifications');
                          await _refreshStatus();
                        },
                        child: const Text('اعطای دسترسی'),
                      )
                    else
                      const AppIcon('check', color: AppAccent.green, size: 22),
                  ],
                ),
                _checkTile(
                  ok: status.overlayGranted,
                  title: 'حباب شناور (نمایش روی سایر برنامه‌ها)',
                  subtitle: status.overlayRunning
                      ? 'حباب در حال اجراست — روی آن بزنید و صحبت کنید؛ متن در کلیپ‌بورد کپی می‌شود.'
                      : 'مجوز SYSTEM_ALERT_WINDOW برای حباب همیشه‌روی‌صفحه',
                  actions: [
                    if (!status.overlayGranted)
                      FilledButton.tonal(
                        onPressed: () => bridge.openSettings('overlay'),
                        child: const Text('باز کردن تنظیمات'),
                      )
                    else
                      FilledButton.tonal(
                        onPressed: _overlayBusy
                            ? null
                            : () async {
                                setState(() => _overlayBusy = true);
                                final ok = status.overlayRunning
                                    ? await bridge.stopOverlay()
                                    : await bridge.startOverlay();
                                await _refreshStatus();
                                if (mounted) {
                                  setState(() => _overlayBusy = false);
                                  if (!ok) {
                                    showAppSnack(context, 'تغییر وضعیت حباب ناموفق بود', error: true);
                                  }
                                }
                              },
                        child: Text(status.overlayRunning ? 'توقف حباب' : 'نمایش حباب'),
                      ),
                  ],
                ),
                _checkTile(
                  ok: status.imeSelected,
                  title: 'کیبورد صوتی VoiceAccept',
                  subtitle: status.imeSelected
                      ? 'کیبورد فعال است — در هر برنامه‌ای با آیکون کیبورد آن را انتخاب کنید.'
                      : status.imeEnabled
                          ? 'کیبورد در سیستم فعال است اما هنوز انتخاب نشده است.'
                          : 'برای دیکته در همهٔ برنامه‌ها، این کیبورد را فعال و انتخاب کنید.',
                  actions: [
                    if (!status.imeEnabled)
                      FilledButton.tonal(
                        onPressed: () => bridge.openSettings('ime'),
                        child: const Text('فعال‌سازی'),
                      ),
                    if (!status.imeSelected)
                      FilledButton.tonal(
                        onPressed: () => bridge.openSettings('imePicker'),
                        child: const Text('انتخاب کیبورد'),
                      ),
                    if (status.imeSelected) const AppIcon('check', color: AppAccent.green, size: 22),
                  ],
                ),
                _checkTile(
                  ok: status.batteryOptimizationIgnored,
                  title: 'معافیت از بهینه‌سازی باتری',
                  subtitle: 'تا سرویس دیکته در پس‌زمینه توسط سیستم بسته نشود.',
                  actions: [
                    if (!status.batteryOptimizationIgnored)
                      FilledButton.tonal(
                        onPressed: () => bridge.openSettings('battery'),
                        child: const Text('معاف کردن'),
                      )
                    else
                      const AppIcon('check', color: AppAccent.green, size: 22),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: TonalPillButton(
                        label: 'تنظیمات خود برنامه',
                        icon: 'settings',
                        expanded: true,
                        onPressed: () => bridge.openSettings('app'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TonalPillButton(
                        label: 'کاشی تنظیمات سریع',
                        icon: 'bolt',
                        expanded: true,
                        onPressed: () => bridge.openSettings('quickTile'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          )
          else
            const DesktopSetupCard(),
          if (support.isDesktop) ...[
            const DesktopMicCard(),
            DesktopIntegrationCard(
              trailing: resetButton(SettingsSection.desktop, 'دسکتاپ'),
            ),
            const DesktopEnginesCard(),
          ],
          if (support.isAndroid)
            SectionCard(
            icon: 'mic',
            title: 'حباب شناور و کیبورد',
            subtitle: 'حباب میکروفن همیشه روی صفحه (FloatingBubbleService)',
            trailing: resetButton(SettingsSection.bubble, 'حباب و کیبورد'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: scheme.primary.withValues(alpha: 0.15)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          AppIcon('check', color: AppAccent.green, size: 18),
                          SizedBox(width: 7),
                          Expanded(
                            child: Text('حباب همیشه روی صفحه فعال است',
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.8)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        status.overlayRunning
                            ? 'حباب میکروفن با FloatingBubbleService روی همهٔ برنامه‌ها نمایش داده می‌شود؛ '
                                'با دکمهٔ بستن روی حباب، کلید زیر یا کاشی Quick Settings آن را خاموش یا دوباره روشن کنید.'
                            : 'برای نمایش حباب میکروفن روی همهٔ برنامه‌ها، کلید زیر را روشن کنید '
                                '(یا از کاشی Quick Settings استفاده کنید).',
                        style: TextStyle(fontSize: 11.5, height: 1.65, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'نمایش خودکار حباب با باز شدن کیبورد (سرویس دسترس‌پذیری) در این نسخهٔ sideload غیرفعال شده '
                        'تا نصب روی Android 17 / HyperOS به خطای «App not installed» برنخورد. '
                        'دکمهٔ صدا هم به همین سرویس وابسته بود و در این نسخه غیرفعال است.',
                        style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.65),
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('نمایش حباب شناور روی صفحه', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    status.overlayGranted ? 'حباب روی همهٔ برنامه‌ها قابل نمایش است.' : 'ابتدا مجوز نمایش روی سایر برنامه‌ها را بدهید.',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: status.overlayRunning,
                  onChanged: _overlayBusy
                      ? null
                      : (v) async {
                          if (!status.overlayGranted) {
                            await bridge.openSettings('overlay');
                            return;
                          }
                          setState(() => _overlayBusy = true);
                          final ok = v ? await bridge.startOverlay() : await bridge.stopOverlay();
                          await _refreshStatus();
                          if (mounted) {
                            setState(() => _overlayBusy = false);
                            if (!ok) showAppSnack(context, 'تغییر وضعیت حباب ناموفق بود', error: true);
                          }
                        },
                ),
                const SizedBox(height: 4),
                Text(
                  'کیبورد VoiceAccept (بر پایهٔ چیدمان‌های FlorisBoard برای انگلیسی و فارسی + دکمهٔ میکروفن) مستقل از دسترس‌پذیری کار می‌کند و در هر برنامه‌ای متن را مستقیم تایپ می‌کند.',
                  style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
                ),
              ],
            ),
          )
          else
            const DesktopAndroidOnlyCard(),
          SectionCard(
            icon: 'keyboard',
            title: 'پلتفرم‌ها و دکمه‌های میان‌بر',
            subtitle: support.isAndroid
                ? 'جزئیات یکپارچگی ویندوز، لینوکس و iOS (اندروید در این نسخه پیاده‌سازی شده است).'
                : 'جزئیات یکپارچگی ویندوز، لینوکس و iOS — در نسخهٔ دسکتاپ، پلتفرم ${support.displayNameFa} فعال است و امکانات فقط‌اندرویدی در دسترس نیستند.',
            child: Column(
              children: [
                for (final spec in platformAdapterSpecs)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 10),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    title: Row(
                      children: [
                        Expanded(child: Text(spec.platform, style: const TextStyle(fontWeight: FontWeight.w700))),
                        if (spec.implementedInThisBuild)
                          const AppIcon('check', color: AppAccent.green, size: 18)
                        else
                          Text('آمادهٔ اتصال', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                    children: [
                      _specRow('تزریق متن', spec.injectionMethodFa),
                      _specRow('نمایشگر شناور', spec.hudMethodFa),
                      _specRow('میان‌بر سراسری', spec.hotkeyMethodFa),
                      const SizedBox(height: 6),
                      for (final step in spec.setupStepsFa)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('•  '),
                              Expanded(child: Text(step, style: const TextStyle(fontSize: 12.5))),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
                ] else if (_activeTab == 3) ...[
                  // حریم خصوصی و حافظه
          HistoryPrivacyCard(trailing: resetButton(SettingsSection.historyPrivacy, 'تاریخچه و حریم خصوصی')),
          SectionCard(
            icon: 'lock',
            title: 'حریم خصوصی',
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('ذخیرهٔ تاریخچهٔ رونویسی'),
                  subtitle: const Text('همه‌چیز روی همین دستگاه در SQLite ذخیره می‌شود؛ هیچ داده‌ای به سرور فرستاده نمی‌شود.'),
                  value: settings.saveHistory,
                  onChanged: (v) => notifier.update((s) => s.copyWith(saveHistory: v)),
                ),
              ],
            ),
          ),
          SectionCard(
            icon: 'lock',
            title: 'پشتیبان‌گیری رمزگذاری‌شده',
            subtitle: 'خروجی و بازیابی تنظیمات، تاریخچه، دیکشنری و میان‌برها با رمز شما (AES-256-GCM + PBKDF2)',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _backupPassword,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'رمز عبور پشتیبان (حداقل ۶ نویسه)',
                    prefixIcon: Icon(Icons.lock_outline_rounded),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TonalPillButton(
                        label: 'خروجی رمزگذاری‌شده',
                        icon: 'lock',
                        expanded: true,
                        onPressed: _backupBusy ? null : _exportBackup,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TonalPillButton(
                        label: 'بازیابی از پشتیبان',
                        icon: 'reset',
                        expanded: true,
                        onPressed: _backupBusy ? null : _importBackup,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'فایل پشتیبان با کلید مشتق‌شده از رمز شما رمزگذاری می‌شود و بدون رمز قابل خواندن نیست؛ '
                  'هیچ متن یا کلید API به‌صورت آشکار در فایل یا جای دیگری ذخیره نمی‌شود.',
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6),
                ),
              ],
            ),
          ),
                ] else ...[
                  // به‌روزرسانی و درباره
          // v2.0.1: in-app auto-update card on Android, Windows and Linux.
          if (support.isAndroid || support.isDesktop) const UpdateCard(),
          SectionCard(
            icon: 'check',
            title: 'درباره',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const AppLogo(size: 44, radius: 13, glow: true),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('VoiceAccept 2.2.1 — دیکتهٔ آفلاین و ابری فارسی/انگلیسی',
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.8)),
                          SizedBox(height: 3),
                          Text('نسخهٔ 2.2.1 (build 21) · whisper.cpp 1.9.6 · TinyASR + tinylid + دوزبانهٔ هوشمند (fa.tzf) · audio.cpp · Cloud · Desktop',
                              style: TextStyle(fontSize: 11)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
                Text(
                  support.isAndroid
                      ? 'موتورها: whisper.cpp (libvoicewhisper.so، GGML/GGUF)، TinyASR بومی (libvoicetinyasr.so، پک‌های ‎.tzf.gz) '
                          'و audio.cpp (libaudiocpp.so، GGUF خانوادهٔ TinyASR). همه برای arm64-v8a و armeabi-v7a. '
                          'رونویسی آفلاین کاملاً روی همین گوشی انجام می‌شود. اگر خودتان در مرکز مدل → آنلاین کلید یک ارائه‌دهنده (OpenAI/Groq/Deepgram/Gemini/سفارشی) را وارد کنید، صوت برای رونویسی، خلاصه یا ترجمه به همان سرویس ارسال می‌شود؛ کلید در Android Keystore رمزنگاری می‌شود.'
                      : 'نسخهٔ دسکتاپ (${support.displayNameFa}) — v2.2.1: پایگاه‌دادهٔ SQLite واقعی با sqflite_common_ffi، رونویسی ابری و رونویسی فایل، '
                          'خروجی‌های TXT/MD/SRT/DOCX/PDF در Downloads/VoiceAccept، ضبط بومی میکروفن ویندوز (waveIn بدون ffmpeg) و دیکود فایل با Media Foundation ویندوز، '
                          'دیالوگ بومی انتخاب فایل، ضبط زنده از طریق arecord/ffmpeg در لینوکس، رمزگشایی و پخش همهٔ فرمت‌ها با ffmpeg/ffplay سیستمی، '
                          'موتورهای بومی whisper.cpp (voicewhisper)، TinyASR (voicetinyasr) و audio.cpp (voiceaudiocpp) کنار فایل اجرایی، '
                          'کپسول شناور بومی با موج واقعی، هات‌کیف خودکار با Push-to-Talk/Toggle، ثبت خودکار میان‌بر، تایپ زنده/پایان در کادر فعال، بیدارباش صوتی اختیاری، آیکون سینی سیستم و اجرای خودکار، '
                          'به‌روزرسان داخلی. کیبورد IME، حباب اندرویدی و کاشی Quick Settings فقط در اندروید هستند. '
                          'کلید API ابری در فایل محلی cloud_keys.json با دسترسی محدود ‎(chmod 600) ذخیره می‌شود.',
                  style: const TextStyle(fontSize: 11.5, height: 1.6),
                ),
                const SizedBox(height: 6),
                const Text(
                  'یادداشت مجوز: کتابخانهٔ TinyASR و وزن‌های مدل‌های آن تحت GPL-3.0-or-later منتشر شده‌اند (Silero VAD: MIT)؛ '
                  'وزن‌های TinyASR جدا از APK و هنگام دانلود پک از هاگینگ فیس دریافت می‌شوند.',
                  style: TextStyle(fontSize: 10.8, height: 1.6),
                ),
                const SizedBox(height: 8),
                FutureBuilder<String>(
                  future: engine.fetchSystemInfo(),
                  builder: (ctx, snap) => Text(
                    snap.hasData && snap.data!.isNotEmpty ? snap.data! : 'موتورها: —',
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                    textDirection: support.isAndroid ? TextDirection.ltr : TextDirection.rtl,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          GradientPillButton(
            label: 'بازنشانی همهٔ تنظیمات',
            icon: 'reset',
            expanded: true,
            gradient: [scheme.error, AppAccent.peach],
            onPressed: _resetAll,
          ),
          const SizedBox(height: 6),
          Text(
            'مدل‌های نصب‌شده، تاریخچه، میان‌برها و واژه‌های دیکشنری با بازنشانی تنظیمات حذف نمی‌شوند.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // v2.2.0: compact tabbed Settings — 5 crisp tabs instead of one long list.
  // ---------------------------------------------------------------------------
  static const List<({String label, String icon})> _tabs = [
    (label: 'عمومی', icon: 'settings'),
    (label: 'مدل و موتور', icon: 'bolt'),
    (label: 'دستگاه و حباب', icon: 'mic'),
    (label: 'حریم خصوصی', icon: 'lock'),
    (label: 'درباره', icon: 'check'),
  ];

  Widget _buildTabBar(BuildContext context, ColorScheme scheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(BentoSpace.page, 6, BentoSpace.page, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < _tabs.length; i++)
            _tabPill(i, _tabs[i].label, _tabs[i].icon, scheme),
        ],
      ),
    );
  }

  Widget _tabPill(int index, String label, String icon, ColorScheme scheme) {
    final selected = _activeTab == index;
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.14) : scheme.surface,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant,
          width: selected ? 1.2 : 1,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => setState(() => _activeTab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 14, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// v2.2.0: Smart Mixed Persian + English (fa.tzf) control card.
  Widget _buildSmartMixedCard(
    AppSettings settings,
    ColorScheme scheme,
    Widget Function(SettingsSection section, String label) resetButton,
  ) {
    final models = ref.watch(modelsProvider);
    final selected = selectedModelOf(settings, models);
    final judgeReady = MixedAsrCompanion.appliesTo(selected);
    final companion = MixedAsrCompanion.findCompanion(models, judgeModelId: selected?.id);
    // v2.2.1: a stale Lombalo flag never disables Smart Mixed while the
    // fa.tzf judge pack is the selected model (see providers._lombaloActiveFor).
    final active = settings.smartMixedEnabled && judgeReady;
    return SectionCard(
      icon: 'sparkles',
      title: 'دوزبانهٔ هوشمند فارسی + انگلیسی (‎fa.tzf)',
      subtitle: 'خط لولهٔ ترکیبی به سبک Dictagram: قاضی خط ‎fa.tzf + تشخیص زبان tinylid + «گوش دوم» انگلیسی',
      trailing: resetButton(SettingsSection.engineAudio, 'مدل و موتور'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('حالت دوزبانهٔ هوشمند فعال باشد', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
                'با پک ‎fa.tzf (فارسی + انگلیسی ترکیبی) هر بخش از گفتار اول با tinylid و سپس با «قاضی خط» تعیین زبان می‌شود: '
                'فارسی در خط فارسی و واژه‌های انگلیسی در خط لاتین نوشته می‌شوند. شکاف‌های کوتاهِ یک جمله با مدل انگلیسی '
                '«گوش دوم» پر می‌شوند و بخش‌های جاافتادهٔ بلند دوباره خوانده می‌شوند.',
                style: TextStyle(fontSize: 11)),
            value: settings.smartMixedEnabled,
            onChanged: (v) => ref.read(settingsProvider.notifier).update((s) => s.copyWith(smartMixedEnabled: v)),
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              MiniTag(
                judgeReady ? 'پک قاضی: ‎fa.tzf ✓' : 'پک قاضی: ‎fa.tzf انتخاب نشده',
                judgeReady ? AppAccent.green : AppAccent.amber,
                icon: judgeReady ? 'check' : 'warning',
              ),
              MiniTag(
                companion != null
                    ? 'همراه انگلیسی: ${MixedAsrCompanion.packFileName(companion.path)} ✓'
                    : 'همراه انگلیسی: نصب نشده (‎en-ru-uk.tzf اختیاری)',
                companion != null ? AppAccent.green : AppAccent.sky,
                icon: companion != null ? 'check' : 'download',
              ),
              MiniTag(
                active ? 'وضعیت: فعال' : 'وضعیت: غیرفعال',
                active ? AppAccent.teal : scheme.onSurfaceVariant,
                strong: active,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '• مدل انتخاب‌شده: ${selected?.displayName ?? '—'}\n'
            '• حالت دوزبانهٔ هوشمند فقط با پک ‎fa.tzf (فارسی + انگلیسی ترکیبی) از TelegramMessenger/TinyASR اجرا می‌شود؛ '
            '‎fa.tzf فارسی را در خط فارسی و انگلیسی را لاتین می‌نویسد و به همین دلیل «قاضی خط» است.\n'
            '• پک همراه ‎en-ru-uk.tzf (یا ‎en-fa.tzf) اختیاری است و برای دقت بیشتر جمله‌های انگلیسی و آکسان فارسی '
            'به‌عنوان «گوش دوم» استفاده می‌شود. بدون آن هم حالت هوشمند کار می‌کند.\n'
            '• حالت «لومبالو دوزبانه» (کلید یک‌کلیکی استودیوی دیکته) جدا و مستقل است: مدل ‎en-fa لومبالو را با بایاس '
            'اصطلاحات انگلیسی به‌کار می‌برد. هر دو حالت در تنظیمات می‌مانند و انتخاب با شماست.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.65),
          ),
          const SizedBox(height: 6),
          Text(
            'پک‌های ‎fa.tzf و ‎en-ru-uk.tzf از «مرکز مدل» (بالای فهرست) با یک لمس دانلود می‌شوند.',
            style: TextStyle(fontSize: 10.8, color: scheme.primary, fontWeight: FontWeight.w600, height: 1.55),
          ),
        ],
      ),
    );
  }

  Widget _specRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 96,
              child: Text('$label:', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
            Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
          ],
        ),
      );

  Widget _checkTile({
    required bool ok,
    required String title,
    required String subtitle,
    required List<Widget> actions,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppIcon(ok ? 'check' : 'warning',
                    color: ok ? AppAccent.green : Theme.of(context).colorScheme.outline, size: 19),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                    Text(subtitle, style: const TextStyle(fontSize: 11, height: 1.5)),
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 28, top: 5),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 7,
                runSpacing: 5,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ),
        ],
      ),
    );
  }

  Widget _slider(ThemeData theme, String title, String value, double current, double min, double max,
      int divisions, ValueChanged<double> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: const TextStyle(fontSize: 12.2))),
              MiniTag(value, theme.colorScheme.primary, strong: true),
            ],
          ),
          Slider(
            value: current.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

enum _ThemePreviewMode { auto, light, dark }

/// Visual theme preview thumbnail (`خودکار` / `روشن` / `تاریک`) shown on the
/// Settings screen — a miniature Bento card so the user sees the palette
/// before choosing it.
class _ThemePreviewTile extends StatelessWidget {
  final String label;
  final bool selected;
  final _ThemePreviewMode preview;
  final VoidCallback onTap;

  const _ThemePreviewTile({
    required this.label,
    required this.selected,
    required this.preview,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: PressableScale(
        onTap: onTap,
        pressedScale: 0.97,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 78,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? scheme.primary : scheme.outlineVariant,
                  width: selected ? 1.8 : 1,
                ),
                boxShadow: selected
                    ? [BoxShadow(color: scheme.primary.withValues(alpha: 0.18), blurRadius: 10, offset: const Offset(0, 3))]
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12.4),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _previewBody(),
                    if (selected)
                      Positioned(
                        top: 5,
                        left: 5,
                        child: Container(
                          width: 17,
                          height: 17,
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.8), width: 1.2),
                          ),
                          child: const AppIcon('check', size: 10, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? scheme.primary : (isDark ? BentoColors.darkTextSecondary : BentoColors.lightTextSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewBody() {
    const blue = Color(0xFF0EA5E9);
    const green = Color(0xFF22C55E);
    Widget miniScreen({required Color bg, required Color card, required Color line, required Color border}) {
      return Container(
        color: bg,
        padding: const EdgeInsets.all(7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 16,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                gradient: const LinearGradient(colors: [blue, green]),
              ),
            ),
            const SizedBox(height: 5),
            Container(
              height: 22,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: border, width: 0.8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(width: 22, height: 2.5, decoration: BoxDecoration(color: line, borderRadius: BorderRadius.circular(2))),
                  const SizedBox(height: 2.5),
                  Container(width: 14, height: 2.5, decoration: BoxDecoration(color: line.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(2))),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: border, width: 0.8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: card,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: border, width: 0.8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final light = miniScreen(
      bg: BentoColors.lightCanvas,
      card: BentoColors.lightCard,
      line: const Color(0xFF475569),
      border: BentoColors.lightBorder,
    );
    final dark = miniScreen(
      bg: BentoColors.darkCanvas,
      card: BentoColors.darkCard,
      line: BentoColors.darkTextSecondary,
      border: BentoColors.darkBorder,
    );
    switch (preview) {
      case _ThemePreviewMode.light:
        return light;
      case _ThemePreviewMode.dark:
        return dark;
      case _ThemePreviewMode.auto:
        return Row(
          children: [
            Expanded(child: dark),
            Expanded(child: light),
          ],
        );
    }
  }
}
