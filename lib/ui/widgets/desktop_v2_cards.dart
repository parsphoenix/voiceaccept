import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/audio_input_devices.dart';
import '../../core/formatting.dart';
import '../../system_integration/desktop_integration.dart';
import '../../system_integration/desktop_shortcut_manager.dart';
import '../../system_integration/desktop_support.dart';
import '../../system_integration/desktop_text_injector.dart';
import '../providers.dart';
import 'app_widgets.dart';
import 'waveform_view.dart';

/// v2.0.0 Settings card: audio retention, separate audio deletion and
/// AES-256-GCM encryption at rest (all platforms: Android + Linux + Windows).
class HistoryPrivacyCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const HistoryPrivacyCard({super.key, this.trailing});

  @override
  ConsumerState<HistoryPrivacyCard> createState() => _HistoryPrivacyCardState();
}

class _HistoryPrivacyCardState extends ConsumerState<HistoryPrivacyCard> {
  late final TextEditingController _daysController;
  bool _running = false;
  String _lastResult = '';

  @override
  void initState() {
    super.initState();
    _daysController = TextEditingController(text: Fmt.persianDigits('${ref.read(settingsProvider).retentionDays}'));
  }

  @override
  void dispose() {
    _daysController.dispose();
    super.dispose();
  }

  Future<void> _applyCustomDays() async {
    var raw = _daysController.text.trim();
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < 10; i++) {
      raw = raw.replaceAll(fa[i], '$i');
    }
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed < 1) {
      showAppSnack(context, 'عدد روز باید حداقل ۱ باشد', error: true);
      return;
    }
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(retentionDays: parsed.clamp(1, 3650)));
    if (mounted) showAppSnack(context, 'مدت نگه‌داری روی ${Fmt.persianDigits('$parsed')} روز تنظیم شد');
  }

  Future<void> _runCleanupNow() async {
    setState(() => _running = true);
    try {
      final s = ref.read(settingsProvider);
      final service = ref.read(historyRetentionProvider);
      final result = await service.run(
        enabled: true,
        retentionDays: s.retentionDays,
        retentionTarget: s.retentionTarget,
        retentionSkipPinned: s.retentionSkipPinned,
      );
      if (mounted) setState(() => _lastResult = result.summaryFa);
      await ref.read(historyProvider.notifier).refresh();
      if (mounted) showAppSnack(context, result.summaryFa);
    } catch (e) {
      if (mounted) showAppSnack(context, 'پاک‌سازی ناموفق بود: $e', error: true);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final targetAll = settings.retentionTarget == 'all';
    const presets = [7, 14, 30, 60, 90];

    return SectionCard(
      icon: 'lock',
      title: 'تاریخچه، ذخیرهٔ صدا و حریم خصوصی',
      subtitle: 'ذخیره یا حذف فایل صوتی، رمزنگاری AES‑256‑GCM و پاک‌سازی خودکار قدیمی‌ها',
      trailing: widget.trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('ذخیرهٔ فایل صوتی در تاریخچه', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'اگر خاموش باشد، ضبط‌ها مثل قبل رونویسی می‌شوند اما هیچ فایل صوتی‌ای در تاریخچه ذخیره نمی‌شود (audio_path خالی می‌ماند).',
              style: TextStyle(fontSize: 11),
            ),
            value: settings.saveHistoryAudio,
            onChanged: (v) => notifier.update((s) => s.copyWith(saveHistoryAudio: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('رمزنگاری فایل‌های صوتی (AES‑256‑GCM)', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: Text(
              'فایل‌های جدید با هدر VAAU1 و پسوند ‎.vaenc رمزنگاری می‌شوند؛ کلید ۲۵۶ بیتی در '
              '${DesktopPlatformSupport.current().isAndroid ? 'Android Keystore' : 'فایل محلی با مجوز chmod 600'} نگهداری می‌شود. '
              'فایل‌های WAV قدیمی بدون تغییر خوانده می‌شوند.',
              style: const TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.encryptHistoryAudio,
            onChanged: (v) => notifier.update((s) => s.copyWith(encryptHistoryAudio: v)),
          ),
          const Divider(height: 22),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('حذف خودکار قدیمی‌تر از…', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'در هر بار اجرای برنامه (بدون معطلی) یادداشت‌های قدیمی‌تر را طبق تنظیم زیر پاک می‌کند.',
              style: TextStyle(fontSize: 11),
            ),
            value: settings.retentionEnabled,
            onChanged: (v) => notifier.update((s) => s.copyWith(retentionEnabled: v)),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final d in presets)
                ChoiceChip(
                  label: Text('${Fmt.persianDigits('$d')} روز'),
                  selected: settings.retentionDays == d,
                  onSelected: (_) => notifier.update((s) => s.copyWith(retentionDays: d)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _daysController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'روز دلخواه (≥ ۱)',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _applyCustomDays(),
                ),
              ),
              const SizedBox(width: 8),
              TonalPillButton(label: 'اعمال', icon: 'check', onPressed: _applyCustomDays),
            ],
          ),
          const SizedBox(height: 10),
          Text('هدف پاک‌سازی', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('فقط فایل‌های صوتی (امن)'),
                selected: !targetAll,
                onSelected: (_) => notifier.update((s) => s.copyWith(retentionTarget: 'audio')),
              ),
              ChoiceChip(
                label: Text('صدا و متن کامل', style: TextStyle(color: targetAll ? scheme.error : null)),
                selected: targetAll,
                onSelected: (_) => notifier.update((s) => s.copyWith(retentionTarget: 'all')),
              ),
            ],
          ),
          if (targetAll) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.error.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: scheme.error, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'هشدار: با گزینهٔ «صدا و متن کامل» رونویسی‌ها و متن‌های قدیمی‌تر برای همیشه حذف می‌شوند و قابل بازگشت نیستند!',
                      style: TextStyle(fontSize: 11.5, height: 1.65, color: scheme.error, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('یادداشت‌های سنجاق‌شده حذف نشوند', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            subtitle: const Text('یادداشت‌هایی که سنجاق (pinned) شده‌اند از پاک‌سازی خودکار کنار گذاشته می‌شوند.', style: TextStyle(fontSize: 11)),
            value: settings.retentionSkipPinned,
            onChanged: (v) => notifier.update((s) => s.copyWith(retentionSkipPinned: v)),
          ),
          const SizedBox(height: 4),
          GradientPillButton(
            label: _running ? 'در حال پاک‌سازی…' : 'اجرای پاک‌سازی همین الان',
            icon: 'trash',
            expanded: true,
            loading: _running,
            onPressed: _running ? null : _runCleanupNow,
          ),
          if (_lastResult.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_lastResult, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6)),
          ],
          const SizedBox(height: 4),
          Text(
            'برای حذف فقط فایل صوتی یک یادداشت (با نگه‌داشتن متن)، در «تاریخچه» روی منوی ⋮ همان کارت '
            'یا داخل جزئیات یادداشت گزینهٔ «حذف فایل صوتی (نگه‌داشتن متن)» را بزنید.',
            style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// v2.0.0 Settings card (desktop): microphone enable/disable + live device list.
class DesktopMicCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const DesktopMicCard({super.key, this.trailing});

  @override
  ConsumerState<DesktopMicCard> createState() => _DesktopMicCardState();
}

class _DesktopMicCardState extends ConsumerState<DesktopMicCard> {
  List<AudioInputDevice> _devices = const [];
  bool _loading = false;
  String _note = '';

  Future<void> _discover() async {
    setState(() {
      _loading = true;
      _note = '';
    });
    try {
      final list = await AudioInputDeviceEnumerator().list();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _note = list.isEmpty
            ? 'دستگاه ورودی پیدا نشد. روی لینوکس pactl/arecord و روی ویندوز ffmpeg نصب باشد.'
            : '${Fmt.persianDigits('${list.length}')} میکروفن پیدا شد.';
      });
    } catch (e) {
      if (mounted) setState(() => _note = 'خطا در جست‌وجوی میکروفن‌ها: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final selectedId = settings.desktopMicDeviceId;

    return SectionCard(
      icon: 'mic',
      title: 'میکروفن دسکتاپ',
      subtitle: 'فعال/غیرفعال کردن و انتخاب دستگاه ورودی صدای واقعی (arecord / pactl / dshow)',
      trailing: widget.trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('میکروفن دسکتاپ فعال باشد', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text('با خاموش بودن این کلید، شروع ضبط زنده با پیام روشن متوقف می‌شود.', style: TextStyle(fontSize: 11)),
            value: settings.desktopMicEnabled,
            onChanged: (v) => notifier.update((s) => s.copyWith(desktopMicEnabled: v)),
          ),
          Text(
            selectedId == null ? 'دستگاه انتخاب‌شده: پیش‌فرض سیستم' : 'دستگاه انتخاب‌شده: $selectedId',
            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          TonalPillButton(
            label: _loading ? 'در حال جست‌وجو…' : 'جست‌وجوی میکروفن‌ها',
            icon: 'search',
            expanded: true,
            onPressed: _loading ? null : _discover,
          ),
          if (_note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(_note, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
          ],
          if (_devices.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('پیش‌فرض سیستم'),
                  selected: selectedId == null,
                  onSelected: (_) => notifier.update((s) => s.copyWith(clearDesktopMicDevice: true)),
                ),
                for (final d in _devices)
                  ChoiceChip(
                    label: Text(d.name.length > 34 ? '${d.name.substring(0, 34)}…' : d.name),
                    selected: selectedId == d.id,
                    onSelected: (_) => notifier.update((s) => s.copyWith(desktopMicDeviceId: d.id)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in _devices)
                  Tooltip(
                    message: d.id,
                    child: MiniTag(d.isDefault ? '${d.name} · پیش‌فرض' : d.name, scheme.primary),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// v2.0.0 Settings card (desktop): global hotkey, text injection policy,
/// native floating pill and desktop shortcut creation.
class DesktopIntegrationCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const DesktopIntegrationCard({super.key, this.trailing});

  @override
  ConsumerState<DesktopIntegrationCard> createState() => _DesktopIntegrationCardState();
}

class _DesktopIntegrationCardState extends ConsumerState<DesktopIntegrationCard> {
  late final TextEditingController _hotkeyController;
  bool _busy = false;
  String _status = '';
  bool? _shortcutInstalled;

  @override
  void initState() {
    super.initState();
    _hotkeyController = TextEditingController(text: ref.read(settingsProvider).desktopHotkey);
    _checkShortcut();
  }

  @override
  void dispose() {
    _hotkeyController.dispose();
    super.dispose();
  }

  Future<void> _checkShortcut() async {
    try {
      final installed = await DesktopShortcutManager().isInstalled();
      if (mounted) setState(() => _shortcutInstalled = installed);
    } catch (_) {}
  }

  Future<void> _saveHotkey() async {
    final raw = _hotkeyController.text.trim();
    final parsed = HotkeySpec.parse(raw);
    if (parsed == null) {
      showAppSnack(context, 'کلید میان‌بر معتبر نیست؛ نمونه: Ctrl+Shift+Space', error: true);
      return;
    }
    final normalized = parsed.toString();
    _hotkeyController.text = normalized;
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(desktopHotkey: normalized));
    await _registerHotkey(showFeedback: true);
  }

  Future<void> _registerHotkey({bool showFeedback = true}) async {
    final s = ref.read(settingsProvider);
    if (!s.desktopHotkeyEnabled) {
      await DesktopNativeBridge.unregisterHotkey();
      if (showFeedback && mounted) showAppSnack(context, 'هات‌کیف سراسری خاموش است.');
      return;
    }
    final ok = await DesktopNativeBridge.registerHotkey(s.desktopHotkey);
    if (mounted) {
      setState(() => _status = ok
          ? 'هات‌کیف سراسری ${s.desktopHotkey} ثبت شد.'
          : 'ثبت هات‌کیف سراسری در این محیط انجام نشد (مثلاً Wayland). '
              'یک میان‌بر در تنظیمات سیستم به دستور «voiceaccept --toggle-dictation» بدهید.');
      if (showFeedback) {
        showAppSnack(
          context,
          ok ? 'هات‌کیف ${s.desktopHotkey} ثبت شد' : 'ثبت هات‌کیف ناموفق بود؛ از --toggle-dictation استفاده کنید',
          error: !ok,
        );
      }
    }
  }

  Future<void> _createShortcut() async {
    setState(() => _busy = true);
    try {
      final res = await DesktopShortcutManager().create();
      if (mounted) {
        setState(() {
          _shortcutInstalled = res.ok ? true : _shortcutInstalled;
          _status = res.path != null && res.path!.isNotEmpty
              ? '${res.message}\nمسیر میان‌بر: ${res.path}'
              : res.message;
        });
        showAppSnack(context, res.message, error: !res.ok);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeShortcut() async {
    setState(() => _busy = true);
    try {
      final res = await DesktopShortcutManager().remove();
      if (mounted) {
        setState(() {
          if (res.ok) _shortcutInstalled = false;
          _status = res.message;
        });
        showAppSnack(context, res.message, error: !res.ok);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final mode = TextInjectionModeX.fromKey(settings.textInjectionMode);

    return SectionCard(
      icon: 'bolt',
      title: 'یکپارچگی دسکتاپ (هات‌کیف، تزریق متن، میان‌بر)',
      subtitle: 'دیکته از هر برنامه‌ای با هات‌کیف سراسری و حباب شناور؛ تزریق متن در فیلد فعال',
      trailing: widget.trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('هات‌کیف سراسری فعال باشد', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: Text(
              'پیش‌فرض: Ctrl+Shift+Space · روی Wayland می‌توانید در تنظیمات سیستم میان‌بری به '
              '«voiceaccept --toggle-dictation» بدهید.',
              style: const TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.desktopHotkeyEnabled,
            onChanged: (v) async {
              await notifier.update((s) => s.copyWith(desktopHotkeyEnabled: v));
              await _registerHotkey(showFeedback: true);
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _hotkeyController,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'کلید میان‌بر (مثلاً Ctrl+Shift+Space)',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _saveHotkey(),
                ),
              ),
              const SizedBox(width: 8),
              TonalPillButton(label: 'ثبت', icon: 'check', onPressed: _saveHotkey),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('حباب شناور بومی (Pill) هنگام ضبط', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'نوار باریک همیشه‌روی‌تصویر و بدون گرفتن فوکوس؛ موج زندهٔ صدا، نقطهٔ ضربان‌دار، کلیک برای شروع/توقف و کشیدن برای جابه‌جایی.',
              style: TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.desktopPillEnabled,
            onChanged: (v) => notifier.update((s) => s.copyWith(desktopPillEnabled: v)),
          ),
          const SizedBox(height: 6),
          Text('روش تزریق متن', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in TextInjectionMode.values)
                ChoiceChip(
                  label: Text(m.labelFa),
                  selected: mode == m,
                  onSelected: (_) => notifier.update((s) => s.copyWith(textInjectionMode: m.key)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(mode.subtitleFa, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.6)),
          const Divider(height: 22),
          Text('میان‌بر دسکتاپ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          if (_shortcutInstalled == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: MiniTag('میان‌بر ساخته شده است', scheme.primary, strong: true),
            ),
          Row(
            children: [
              Expanded(
                child: TonalPillButton(
                  label: 'ساخت میان‌بر دسکتاپ',
                  icon: 'download',
                  expanded: true,
                  onPressed: _busy ? null : _createShortcut,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TonalPillButton(
                  label: 'حذف میان‌بر دسکتاپ',
                  icon: 'trash',
                  expanded: true,
                  color: scheme.error,
                  onPressed: _busy ? null : _removeShortcut,
                ),
              ),
            ],
          ),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(_status, style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.6)),
          ],
          const SizedBox(height: 6),
          Text(
            'روی ویندوز میان‌بر با Win32 COM (IShellLinkW) ساخته می‌شود و هیچ PowerShell یا اسکریپتی اجرا نمی‌شود. '
            'روی لینوکس فایل ‎~/.local/share/applications/voiceaccept.desktop ساخته می‌شود.',
            style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// v2.0.0: desktop (Linux/Windows) end-to-end dictation bridge.
///
/// Listens for the global hotkey / pill tap / `--toggle-dictation` trigger file,
/// shows and updates the native floating pill from live RMS, and injects the
/// finished transcript into the focused app using the selected policy.
class DesktopDictationLink extends ConsumerStatefulWidget {
  final Widget child;
  const DesktopDictationLink({super.key, required this.child});

  @override
  ConsumerState<DesktopDictationLink> createState() => _DesktopDictationLinkState();
}

class _DesktopDictationLinkState extends ConsumerState<DesktopDictationLink> {
  StreamSubscription<void>? _tapSub;
  StreamSubscription<void>? _hotkeySub;
  ToggleTriggerWatcher? _watcher;
  Timer? _hidePillTimer;
  bool _startedByDesktop = false;
  DictationStatus _lastStatus = DictationStatus.idle;
  int _lastPillUpdateMs = 0;
  bool _desktop = false;

  @override
  void initState() {
    super.initState();
    _desktop = ref.read(platformSupportProvider).isDesktop;
    if (_desktop) {
      DesktopNativeBridge.ensureHandler();
      _tapSub = DesktopNativeBridge.onPillTap.listen((_) => _toggle());
      _hotkeySub = DesktopNativeBridge.onGlobalHotkey.listen((_) => _toggle());
      _startTriggerWatcher();
      final s = ref.read(settingsProvider);
      if (s.desktopHotkeyEnabled) {
        DesktopNativeBridge.registerHotkey(s.desktopHotkey);
      }
    }
  }

  Future<void> _startTriggerWatcher() async {
    // Automated widget tests have no real desktop session; skip the polling
    // timer so flutter_test never reports a pending timer.
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    try {
      final trigger = await defaultToggleTriggerFile();
      final watcher = ToggleTriggerWatcher(trigger: trigger, onTrigger: _toggle);
      _watcher = watcher;
      await watcher.start();
    } catch (_) {}
  }

  Future<void> _toggle() async {
    if (!_desktop) return;
    final state = ref.read(dictationProvider);
    final notifier = ref.read(dictationProvider.notifier);
    if (state.status == DictationStatus.listening) {
      await notifier.stop();
      _startedByDesktop = false;
      return;
    }
    if (state.isBusy) return;
    _startedByDesktop = true;
    // v2.0.1: show the native pill immediately when the hotkey/pill is pressed
    // so recording feedback is instant (even while the model is loading). If
    // the start fails the state becomes idle and the pill hides again.
    _hidePillTimer?.cancel();
    if (ref.read(settingsProvider).desktopPillEnabled) {
      unawaited(DesktopNativeBridge.pillShow(level: 0, state: 'listening'));
    }
    final mode = ref.read(studioModeProvider);
    if (mode == StudioMode.streaming) {
      await notifier.startStreaming();
    } else {
      await notifier.start();
    }
  }

  Future<void> _handleState(DictationState state) async {
    if (!_desktop) return;
    final settings = ref.read(settingsProvider);
    final statusChanged = state.status != _lastStatus;
    _lastStatus = state.status;
    if (statusChanged) {
      final pillState = desktopPillStateFor(
        status: state.status.name,
        paused: state.paused,
        startedByDesktop: _startedByDesktop,
        hasError: state.error.isNotEmpty,
        hasText: state.confirmedText.trim().isNotEmpty,
      );
      if (pillState == 'listening' || pillState == 'paused') {
        if (settings.desktopPillEnabled) {
          await DesktopNativeBridge.pillShow(level: state.rms, state: pillState);
        }
      } else if (pillState == 'transcribing') {
        await DesktopNativeBridge.pillUpdate(level: 0, state: 'transcribing');
      } else if (pillState == 'done') {
        // handled after text injection below
      } else {
        await DesktopNativeBridge.pillHide();
      }
    }
    if (state.status == DictationStatus.listening) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastPillUpdateMs >= 33) {
        _lastPillUpdateMs = now;
        await DesktopNativeBridge.pillUpdate(
          level: pillLevelFromRms(state.rms),
          state: state.paused ? 'paused' : 'listening',
        );
      }
    }
    if (statusChanged &&
        state.status == DictationStatus.idle &&
        _startedByDesktop) {
      _startedByDesktop = false;
      final text = state.confirmedText.trim();
      if (text.isNotEmpty && state.error.isEmpty) {
        final mode = TextInjectionModeX.fromKey(settings.textInjectionMode);
        try {
          await DesktopTextInjector().inject(text, mode: mode);
        } catch (_) {}
        if (settings.desktopPillEnabled) {
          // v2.0.1: brief «done» state on the pill before hiding, so the user
          // can tell recording → transcribing → done apart.
          await DesktopNativeBridge.pillShow(level: 0, state: 'done');
          _hidePillTimer?.cancel();
          _hidePillTimer = Timer(const Duration(milliseconds: 750), () {
            if (mounted) unawaited(DesktopNativeBridge.pillHide());
          });
        }
      } else {
        _hidePillTimer?.cancel();
        await DesktopNativeBridge.pillHide();
      }
    }
  }

  @override
  void dispose() {
    _hidePillTimer?.cancel();
    _tapSub?.cancel();
    _hotkeySub?.cancel();
    _watcher?.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_desktop) {
      ref.listen<DictationState>(dictationProvider, (_, next) {
        _handleState(next);
      });
    }
    return widget.child;
  }
}
