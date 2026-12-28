import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio/audio_capture.dart';
import '../../audio/audio_input_devices.dart';
import '../../audio/desktop_mic_recorder.dart';
import '../../audio/wake_word.dart';
import '../../cloud/cloud_fallback.dart';
import '../../core/formatting.dart';
import '../../inference/desktop_model_policy.dart';
import '../../inference/desktop_native_engines.dart';
import '../../inference/inference_engine.dart';
import '../../post_processing/language_mode.dart';
import '../../storage/models.dart';
import '../../system_integration/desktop_autostart.dart';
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
            ? 'دستگاه ورودی پیدا نشد. روی ویندوز به ffmpeg نیازی نیست (ضبط بومی waveIn)؛ روی لینوکس pactl/arecord نصب باشد.'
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
      subtitle: 'فعال/غیرفعال کردن و انتخاب دستگاه ورودی صدای واقعی (ویندوز: waveIn بومی — لینوکس: arecord / pactl)',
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

/// v2.0.0 / v2.1.0 Settings card (desktop): global hotkey (auto recorder +
/// Push-to-Talk / Toggle), text injection policy + live/end timing, native
/// floating capsule (real RMS waveform + auto-hide seconds), wake word,
/// Windows startup and desktop shortcut creation.
class DesktopIntegrationCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const DesktopIntegrationCard({super.key, this.trailing});

  @override
  ConsumerState<DesktopIntegrationCard> createState() => _DesktopIntegrationCardState();
}

class _DesktopIntegrationCardState extends ConsumerState<DesktopIntegrationCard> {
  static final Set<LogicalKeyboardKey> _modifierKeys = {
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
  };

  late final TextEditingController _wakeController;
  bool _busy = false;
  bool _startupBusy = false;
  String _status = '';
  String _hotkeyHint = '';
  bool? _shortcutInstalled;
  bool _listeningHotkey = false;
  late double _autoHideSeconds;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _wakeController = TextEditingController(text: settings.wakeWordPhrase);
    _autoHideSeconds = desktopPillAutoHideSecondsOrDefault(settings.desktopPillAutoHideSeconds).toDouble();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _checkShortcut();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _wakeController.dispose();
    super.dispose();
  }

  Future<void> _checkShortcut() async {
    try {
      final installed = await DesktopShortcutManager().isInstalled();
      if (mounted) setState(() => _shortcutInstalled = installed);
    } catch (_) {}
  }

  // ---- Hotkey recorder (v2.1.0) ------------------------------------------

  void _beginHotkeyCapture() {
    setState(() {
      _listeningHotkey = true;
      _hotkeyHint = '';
    });
  }

  void _stopHotkeyCapture({String message = ''}) {
    if (!mounted) return;
    setState(() {
      _listeningHotkey = false;
      _hotkeyHint = message;
    });
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!_listeningHotkey) return false;
    if (event is! KeyDownEvent) return true;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _stopHotkeyCapture(message: 'ثبت میان‌بر لغو شد.');
      return true;
    }
    if (_modifierKeys.contains(key)) return true; // wait for the main key
    final kb = HardwareKeyboard.instance;
    final token = HotkeySpec.keyTokenFromLogical(key);
    final spec = HotkeySpec.fromRecorded(
      ctrl: kb.isControlPressed,
      shift: kb.isShiftPressed,
      alt: kb.isAltPressed,
      meta: kb.isMetaPressed,
      keyName: token,
    );
    if (spec == null) {
      setState(() => _hotkeyHint =
          'این ترکیب معتبر نیست؛ حداقل یک مودیفایر (Ctrl/Alt/Shift/Win) یا کلید F1 تا F12 فشار دهید.');
      return true;
    }
    unawaited(_applyRecordedHotkey(spec));
    return true;
  }

  Future<void> _applyRecordedHotkey(HotkeySpec spec) async {
    final normalized = spec.toString();
    _stopHotkeyCapture(message: 'میان‌بر $normalized ثبت شد و همان لحظه فعال است.');
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(desktopHotkey: normalized));
    if (!mounted) return;
    showAppSnack(context, 'میان‌بر $normalized ثبت شد');
    await _registerHotkey(showFeedback: false);
  }

  Future<void> _registerHotkey({bool showFeedback = true}) async {
    final s = ref.read(settingsProvider);
    if (!s.desktopHotkeyEnabled) {
      await DesktopNativeBridge.unregisterHotkey();
      if (showFeedback && mounted) showAppSnack(context, 'هات‌کیف سراسری خاموش است.');
      return;
    }
    final ok = await DesktopNativeBridge.registerHotkey(s.desktopHotkey, mode: s.desktopHotkeyMode);
    if (mounted) {
      setState(() => _status = ok
          ? 'هات‌کیف سراسری ${s.desktopHotkey} ثبت شد'
              '${s.desktopHotkeyMode == 'pushToTalk' ? ' (Push-to-Talk: نگه دارید و صحبت کنید)' : ' (Toggle)'}.'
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

  Future<void> _setHotkeyMode(String mode) async {
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(desktopHotkeyMode: mode));
    await _registerHotkey(showFeedback: false);
  }

  // ---- Wake word + startup ------------------------------------------------

  Future<void> _saveWakePhrase() async {
    final raw = _wakeController.text.trim();
    if (raw.isEmpty) {
      showAppSnack(context, 'عبارت بیدارباش را وارد کنید (مثلاً voice accept یا ویس اکسپت)', error: true);
      return;
    }
    _wakeController.text = raw;
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(wakeWordPhrase: raw));
    if (mounted) showAppSnack(context, 'عبارت بیدارباش ذخیره شد: $raw');
  }

  Future<void> _setStartup(bool enabled) async {
    setState(() => _startupBusy = true);
    final support = ref.read(platformSupportProvider);
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(desktopStartWithWindows: enabled));
    final ok = await DesktopAutostart(support: support).setEnabled(enabled);
    if (!mounted) return;
    setState(() => _startupBusy = false);
    if (ok) {
      showAppSnack(
        context,
        enabled
            ? (support.isWindows ? 'اجرای خودکار با ویندوز فعال شد (HKCU Run)' : 'اجرای خودکار در ورود به سیستم فعال شد')
            : 'اجرای خودکار با ویندوز خاموش شد',
      );
    } else {
      await ref.read(settingsProvider.notifier).update((s) => s.copyWith(desktopStartWithWindows: !enabled));
      if (mounted) showAppSnack(context, 'تغییر اجرای خودکار ناموفق بود', error: true);
    }
  }

  // ---- Shortcut -----------------------------------------------------------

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

  bool _hasLocalWakeModel(AppSettings settings, List<InstalledModel> models, DesktopPlatformSupport support) {
    final model = selectedModelOf(settings, models);
    if (model == null) return false;
    if (CloudFallback.isCloudModel(model)) return false;
    if (!model.supported) return false;
    return DesktopModelPolicy.rejectionFa(model, support, libraries: DesktopEngineLibraries.detect()) == null;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final support = ref.watch(platformSupportProvider);
    final models = ref.watch(modelsProvider);
    final mode = TextInjectionModeX.fromKey(settings.textInjectionMode);
    final pushToTalk = settings.desktopHotkeyMode == 'pushToTalk';
    final typingLive = settings.desktopTypingMode == 'live';
    final wakeModelReady = _hasLocalWakeModel(settings, models, support);

    return SectionCard(
      icon: 'bolt',
      title: 'یکپارچگی دسکتاپ (هات‌کیف، تزریق متن، کپسول، بیدارباش)',
      subtitle: 'دیکته از هر برنامه‌ای با هات‌کیف سراسری، کپسول شناور با موج واقعی و تزریق متن در فیلد فعال',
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
          Text('میان‌بر سراسری (ثبت خودکار با فشار دادن کلیدها)',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          InkWell(
            onTap: _beginHotkeyCapture,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: _listeningHotkey
                    ? scheme.primary.withValues(alpha: 0.12)
                    : scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                border: Border.all(
                  color: _listeningHotkey ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.6),
                  width: _listeningHotkey ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.keyboard_alt_outlined, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _listeningHotkey
                          ? 'کلیدها را فشار دهید… (مثلاً Ctrl+Shift+Space یا F9) — Esc برای لغو'
                          : settings.desktopHotkey,
                      textDirection: _listeningHotkey ? TextDirection.rtl : TextDirection.ltr,
                      textAlign: _listeningHotkey ? TextAlign.right : TextAlign.left,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: _listeningHotkey ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(_listeningHotkey ? 'در حال شنیدن…' : 'برای ثبت کلیک کنید',
                      style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            _hotkeyHint.isNotEmpty
                ? _hotkeyHint
                : 'روی کادر بزنید و ترکیب موردنظر را فشار دهید؛ خودکار ذخیره و بدون ری‌استارت روی ویندوز فعال می‌شود.',
            style: TextStyle(
              fontSize: 11,
              height: 1.6,
              color: _hotkeyHint.isNotEmpty && _hotkeyHint.contains('معتبر نیست') ? scheme.error : scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Text('نحوهٔ فعال‌شدن با میان‌بر', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('Toggle (یک بار شروع، بار دوم توقف)'),
                selected: !pushToTalk,
                onSelected: (_) => _setHotkeyMode('toggle'),
              ),
              ChoiceChip(
                label: const Text('Push-to-Talk (نگه داشتن کلید)'),
                selected: pushToTalk,
                onSelected: (_) => _setHotkeyMode('pushToTalk'),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            pushToTalk
                ? 'کلید میان‌بر را نگه دارید و صحبت کنید؛ با رها کردن کلید ضبط متوقف و متن درج می‌شود. '
                    'تشخیص رها شدن کلید با RegisterHotKey + GetAsyncKeyState است (بدون هوک سنگین کیبورد).'
                : 'یک بار کلید میان‌بر را بزنید تا ضبط شروع شود و بار دوم برای توقف.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.6),
          ),
          const Divider(height: 22),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('کپسول شناور بومی (Pill) هنگام ضبط', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'نوار باریک همیشه‌روی‌تصویر و بدون گرفتن فوکوس؛ موج زنده از RMS واقعی میکروفن، نقطهٔ ضربان‌دار، کلیک برای شروع/توقف و کشیدن برای جابه‌جایی.',
              style: TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.desktopPillEnabled,
            onChanged: (v) => notifier.update((s) => s.copyWith(desktopPillEnabled: v)),
          ),
          const SizedBox(height: 4),
          Text(
            'بسته‌شدن خودکار کپسول پس از توقف ضبط: ${Fmt.persianDigits('${_autoHideSeconds.round()}')} ثانیه',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          Slider(
            min: 1,
            max: 120,
            divisions: 119,
            value: _autoHideSeconds.clamp(1, 120).toDouble(),
            label: '${_autoHideSeconds.round()} ثانیه',
            onChanged: (v) => setState(() => _autoHideSeconds = v),
            onChangeEnd: (v) async {
              final seconds = v.round().clamp(1, 120);
              setState(() => _autoHideSeconds = seconds.toDouble());
              await notifier.update((s) => s.copyWith(desktopPillAutoHideSeconds: seconds));
            },
          ),
          const SizedBox(height: 2),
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
          const SizedBox(height: 10),
          Text('زمان درج متن در کادر فعال', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('در پایان ضبط'),
                selected: !typingLive,
                onSelected: (_) => notifier.update((s) => s.copyWith(desktopTypingMode: 'end')),
              ),
              ChoiceChip(
                label: const Text('همزمان (زنده‌زنده)'),
                selected: typingLive,
                onSelected: (_) => notifier.update((s) => s.copyWith(desktopTypingMode: 'live')),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            typingLive
                ? 'تکه‌های متن همان‌طور که در حالت استریمینگ آماده می‌شوند، کلمه‌به‌کلمه در کادر فعال تایپ می‌شوند؛ در حالت «زنده» متن کامل پس از پایان ضبط درج می‌شود.'
                : 'پس از توقف ضبط و اتمام رونویسی، متن کامل یک‌جا در کادر فعال درج می‌شود.',
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, height: 1.6),
          ),
          const Divider(height: 22),
          Text('بیدارباش صوتی (Wake Word)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('گوش‌دادن مداوم و شروع ضبط با کلمهٔ بیدارباش', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'پیش‌فرض: خاموش. وقتی روشن باشد، میکروفن با VAD گوش می‌دهد و تا شنیده‌شدن عبارت بیدارباش، ضبط و دیکته را خودکار شروع می‌کند.',
              style: TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.wakeWordEnabled,
            onChanged: (v) => notifier.update((s) => s.copyWith(wakeWordEnabled: v)),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _wakeController,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'عبارت بیدارباش (مثلاً voice accept یا ویس اکسپت)',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _saveWakePhrase(),
                ),
              ),
              const SizedBox(width: 8),
              TonalPillButton(label: 'ذخیره', icon: 'check', onPressed: _saveWakePhrase),
            ],
          ),
          const SizedBox(height: 6),
          if (settings.wakeWordEnabled && !wakeModelReady)
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppAccent.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppAccent.amber.withValues(alpha: 0.5)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppIcon('warning', color: AppAccent.amber, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'برای فعال‌بودن بیدارباش باید یک مدل محلی (Whisper ‎.bin/‎.ggml/‎.gguf یا TinyASR) نصب و انتخاب شده باشد؛ در حال حاضر مدل محلی آماده‌ای انتخاب نشده است. تا انتخاب مدل، بیدارباش غیرفعال می‌ماند.',
                      style: TextStyle(fontSize: 11, height: 1.65, color: scheme.onSurface),
                    ),
                  ),
                ],
              ),
            )
          else
            Text(
              'عبارت فعلی: «${settings.wakeWordPhrase}» — برای عبارت پیش‌فرض، «ویس اکسپت» هم به‌صورت خودکار پذیرفته می‌شود. '
              'تشخیص با VAD و پنجرهٔ کوتاه روی موتور محلی فعال انجام می‌شود و به مدل محلی نیاز دارد.',
              style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
            ),
          const Divider(height: 22),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('اجرای خودکار هنگام شروع ویندوز', style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600)),
            subtitle: Text(
              support.isWindows
                  ? 'ثبت در HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run (بدون نیاز به دسترسی admin/UAC). پیش‌فرض: خاموش.'
                  : 'فایل XDG autostart در ~/.config/autostart/voiceaccept.desktop ساخته می‌شود. پیش‌فرض: خاموش.',
              style: const TextStyle(fontSize: 11, height: 1.6),
            ),
            value: settings.desktopStartWithWindows,
            onChanged: _startupBusy ? null : _setStartup,
          ),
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
            'روی ویندوز ضبط میکروفن (waveIn)، دیکود فایل (Media Foundation)، انتخاب فایل بومی، آیکون سینی با منوی راست‌کلیک و تزریق متن همگی بومی و بدون PowerShell/ffmpeg هستند؛ '
            'ffmpeg فقط برای فرمت‌های غیرپشتیبانی‌شده به‌عنوان fallback اختیاری به کار می‌رود.',
            style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }
}

/// v2.0.0 / v2.1.0: desktop (Linux/Windows) end-to-end dictation bridge.
///
/// Listens for the global hotkey (Toggle or Push-to-Talk) / pill tap / tray
/// menu / `--toggle-dictation` trigger file / optional wake word, shows and
/// updates the native floating capsule from live RMS, types the transcript into
/// the active field (at the end or live, configurable), keeps the tray icon
/// state/language in sync, and re-arms wake listening after each session.
class DesktopDictationLink extends ConsumerStatefulWidget {
  final Widget child;
  const DesktopDictationLink({super.key, required this.child});

  @override
  ConsumerState<DesktopDictationLink> createState() => _DesktopDictationLinkState();
}

class _DesktopDictationLinkState extends ConsumerState<DesktopDictationLink> {
  StreamSubscription<void>? _tapSub;
  StreamSubscription<void>? _hotkeySub;
  StreamSubscription<void>? _hotkeyUpSub;
  StreamSubscription<void>? _trayToggleSub;
  StreamSubscription<void>? _openSettingsSub;
  StreamSubscription<String>? _trayLanguageSub;
  ToggleTriggerWatcher? _watcher;
  Timer? _hidePillTimer;
  Timer? _wakeRestartTimer;
  bool _startedByDesktop = false;
  DictationStatus _lastStatus = DictationStatus.idle;
  int _lastPillUpdateMs = 0;
  bool _desktop = false;
  String _injectedText = '';
  bool _injectingLive = false;
  bool _pttHeld = false;

  // Wake word (v2.1.0)
  DesktopMicRecorder? _wakeRecorder;
  StreamSubscription<AudioCapturePacket>? _wakeSub;
  WakeWordSegmenter? _wakeSegmenter;
  bool _wakeListening = false;
  bool _wakeStarting = false;
  bool _wakeProcessing = false;

  bool get _isTest => Platform.environment['FLUTTER_TEST'] == 'true';

  @override
  void initState() {
    super.initState();
    _desktop = ref.read(platformSupportProvider).isDesktop;
    if (_desktop) {
      DesktopNativeBridge.ensureHandler();
      _tapSub = DesktopNativeBridge.onPillTap.listen((_) => _toggleFromUi());
      _hotkeySub = DesktopNativeBridge.onGlobalHotkey.listen((_) => _onHotkeyDown());
      _hotkeyUpSub = DesktopNativeBridge.onGlobalHotkeyUp.listen((_) => _onHotkeyUp());
      _trayToggleSub = DesktopNativeBridge.onTrayToggle.listen((_) => _toggleFromUi());
      _trayLanguageSub = DesktopNativeBridge.onTrayLanguage.listen(_onTrayLanguage);
      _openSettingsSub = DesktopNativeBridge.onOpenSettings.listen((_) {
        ref.read(shellTabProvider.notifier).set(4);
      });
      _startTriggerWatcher();
      final s = ref.read(settingsProvider);
      if (s.desktopHotkeyEnabled) {
        DesktopNativeBridge.registerHotkey(s.desktopHotkey, mode: s.desktopHotkeyMode);
      }
      DesktopNativeBridge.setTrayLanguage(s.languageMode);
      Future.microtask(() {
        if (mounted) _syncWakeWord();
      });
    }
  }

  Future<void> _startTriggerWatcher() async {
    if (_isTest) return;
    try {
      final trigger = await defaultToggleTriggerFile();
      final watcher = ToggleTriggerWatcher(trigger: trigger, onTrigger: _toggleFromUi);
      _watcher = watcher;
      await watcher.start();
    } catch (_) {}
  }

  void _onTrayLanguage(String raw) {
    final mode = switch (raw) {
      'persian' => 'persian',
      'english' => 'english',
      _ => 'auto',
    };
    unawaited(ref.read(settingsProvider.notifier).update((s) => s.copyWith(languageMode: mode)));
  }

  Future<void> _toggleFromUi() async {
    if (!_desktop) return;
    final state = ref.read(dictationProvider);
    if (state.status == DictationStatus.listening) {
      await ref.read(dictationProvider.notifier).stop();
      return;
    }
    if (state.isBusy) return;
    await _startDesktopDictation();
  }

  Future<void> _onHotkeyDown() async {
    if (!_desktop) return;
    final settings = ref.read(settingsProvider);
    if (settings.desktopHotkeyMode == 'pushToTalk') {
      _pttHeld = true;
      final state = ref.read(dictationProvider);
      if (state.status == DictationStatus.listening || state.isBusy) return;
      await _startDesktopDictation();
      if (mounted &&
          !_pttHeld &&
          ref.read(dictationProvider).status == DictationStatus.listening) {
        await ref.read(dictationProvider.notifier).stop();
      }
      return;
    }
    await _toggleFromUi();
  }

  Future<void> _onHotkeyUp() async {
    _pttHeld = false;
    if (!_desktop) return;
    if (ref.read(settingsProvider).desktopHotkeyMode != 'pushToTalk') return;
    if (ref.read(dictationProvider).status == DictationStatus.listening) {
      await ref.read(dictationProvider.notifier).stop();
    }
  }

  Future<void> _startDesktopDictation() async {
    if (!_desktop) return;
    final state = ref.read(dictationProvider);
    if (state.status == DictationStatus.listening || state.isBusy) return;
    await _stopWakeListening();
    if (_isTest) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final latest = ref.read(dictationProvider);
    if (!mounted || latest.status == DictationStatus.listening || latest.isBusy) return;
    _startedByDesktop = true;
    _injectedText = '';
    _hidePillTimer?.cancel();
    if (ref.read(settingsProvider).desktopPillEnabled) {
      unawaited(DesktopNativeBridge.pillShow(level: 0, state: 'listening'));
    }
    final mode = ref.read(studioModeProvider);
    final notifier = ref.read(dictationProvider.notifier);
    if (mode == StudioMode.streaming) {
      await notifier.startStreaming();
    } else {
      await notifier.start();
    }
  }

  // ---- Wake word (v2.1.0) -------------------------------------------------

  InstalledModel? _selectedWakeModel() {
    final settings = ref.read(settingsProvider);
    final model = selectedModelOf(settings, ref.read(modelsProvider));
    if (model == null) return null;
    if (CloudFallback.isCloudModel(model)) return null;
    if (!model.supported) return null;
    final support = ref.read(platformSupportProvider);
    if (!support.isDesktop) return null;
    final rejection =
        DesktopModelPolicy.rejectionFa(model, support, libraries: DesktopEngineLibraries.detect());
    if (rejection != null) return null;
    return model;
  }

  void _syncWakeWord() {
    if (!_desktop || _isTest) return;
    final settings = ref.read(settingsProvider);
    final state = ref.read(dictationProvider);
    final shouldListen = settings.wakeWordEnabled &&
        settings.desktopMicEnabled &&
        _selectedWakeModel() != null &&
        state.status == DictationStatus.idle &&
        !state.batchRunning &&
        !state.isBusy;
    if (shouldListen && !_wakeListening && !_wakeStarting) {
      unawaited(_startWakeListening());
    } else if (!shouldListen && (_wakeListening || _wakeStarting)) {
      unawaited(_stopWakeListening());
    }
  }

  Future<void> _startWakeListening() async {
    if (_wakeListening || _wakeStarting || _isTest) return;
    _wakeStarting = true;
    try {
      final settings = ref.read(settingsProvider);
      final recorder = DesktopMicRecorder(
        deviceId: settings.desktopMicDeviceId,
        enabled: settings.desktopMicEnabled,
      );
      _wakeSegmenter = WakeWordSegmenter(
        threshold: settings.vadThreshold,
        silenceMs: math.min(settings.vadSilenceMs, 600),
        sensitivity: settings.micSensitivity,
      );
      await recorder.start(sampleRate: 16000);
      if (!mounted) {
        await recorder.dispose();
        return;
      }
      _wakeRecorder = recorder;
      _wakeListening = true;
      _wakeSub = recorder.packets.listen(
        (packet) {
          if (!_wakeListening || _wakeProcessing) return;
          final segment = _wakeSegmenter?.add(packet.samples);
          if (segment != null && segment.isNotEmpty) {
            unawaited(_processWakeSegment(segment));
          }
        },
        onError: (Object e) {
          unawaited(_stopWakeListening());
        },
        cancelOnError: false,
      );
    } catch (_) {
      await _stopWakeListening();
      // Mic busy or model loading: try again shortly.
      _wakeRestartTimer?.cancel();
      _wakeRestartTimer = Timer(const Duration(seconds: 8), () {
        if (mounted) _syncWakeWord();
      });
    } finally {
      _wakeStarting = false;
    }
  }

  Future<void> _stopWakeListening() async {
    final recorder = _wakeRecorder;
    final sub = _wakeSub;
    _wakeRecorder = null;
    _wakeSub = null;
    _wakeListening = false;
    _wakeSegmenter?.reset();
    _wakeSegmenter = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    if (recorder != null) {
      try {
        await recorder.dispose();
      } catch (_) {}
    }
  }

  Future<void> _processWakeSegment(Float32List samples) async {
    if (_wakeProcessing || !_desktop) return;
    final model = _selectedWakeModel();
    if (model == null) return;
    _wakeProcessing = true;
    try {
      final settings = ref.read(settingsProvider);
      final engine = ref.read(whisperEngineProvider);
      final cores = ref.read(deviceStatusProvider).cores;
      final threads = cores > 0 ? math.min(4, cores) : 4;
      final config = EngineConfig(threads: threads, beamSize: 1, temperature: 0.0, live: true);
      if (!engine.isLoaded || engine.loadedModelId != model.id) {
        await engine.load(model, config: config);
      }
      final lang = LanguageModeX.fromKey(settings.languageMode).whisperLanguage;
      final result = await engine.transcribe(
        samples,
        language: lang,
        initialPrompt: settings.wakeWordPhrase,
        config: config,
      );
      if (WakeWordMatcher.matches(result.text, settings.wakeWordPhrase)) {
        await _stopWakeListening();
        await _startDesktopDictation();
      }
    } catch (_) {
      // Transient inference/mic error: keep listening and try the next segment.
    } finally {
      _wakeProcessing = false;
    }
  }

  void _scheduleWakeSync() {
    if (_isTest) return;
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (mounted) _syncWakeWord();
    }));
  }

  // ---- Dictation state -> pill / tray / typing ----------------------------

  Future<void> _handleState(DictationState state) async {
    if (!_desktop) return;
    final settings = ref.read(settingsProvider);
    final statusChanged = state.status != _lastStatus;
    _lastStatus = state.status;
    if (statusChanged && state.status != DictationStatus.idle) {
      // Any dictation start (in-app mic button too) must release the wake-word
      // microphone so the recording session can open it exclusively.
      _wakeRestartTimer?.cancel();
      if (_wakeListening || _wakeStarting) unawaited(_stopWakeListening());
    }
    if (statusChanged) {
      unawaited(DesktopNativeBridge.setTrayState(
          state.status == DictationStatus.listening ? 'recording' : 'idle'));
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
      } else if (pillState == 'hidden') {
        await DesktopNativeBridge.pillHide();
        _hidePillTimer?.cancel();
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
      // v2.1.0: live typing (word/piece by piece) while speaking.
      if (_startedByDesktop &&
          settings.desktopTypingMode == 'live' &&
          !_injectingLive &&
          !state.paused) {
        final current = state.displayText;
        final delta = LiveTextDelta.deltaFor(previous: _injectedText, current: current);
        if (delta.trim().isNotEmpty) {
          _injectingLive = true;
          _injectedText = current;
          try {
            final mode = TextInjectionModeX.fromKey(settings.textInjectionMode);
            await DesktopTextInjector().inject(delta, mode: mode);
          } catch (_) {
          } finally {
            _injectingLive = false;
          }
        }
      }
    }
    if (statusChanged && state.status == DictationStatus.idle) {
      final wasDesktopSession = _startedByDesktop;
      final finishedText = state.confirmedText.trim();
      if (finishedText.isNotEmpty && state.error.isEmpty) {
        // Keep the tray menu's «کپی آخرین متن» in sync for every dictation
        // (desktop-started or started from the in-app mic button).
        unawaited(DesktopNativeBridge.setLastText(finishedText));
      }
      if (wasDesktopSession) {
        final text = finishedText;
        final live = settings.desktopTypingMode == 'live';
        if (text.isNotEmpty && state.error.isEmpty) {
          final toInject = live
              ? LiveTextDelta.finalDelta(previous: _injectedText, finalText: text)
              : text;
          if (toInject.trim().isNotEmpty) {
            final mode = TextInjectionModeX.fromKey(settings.textInjectionMode);
            try {
              await DesktopTextInjector().inject(toInject, mode: mode);
            } catch (_) {}
          }
          if (settings.desktopPillEnabled) {
            await DesktopNativeBridge.pillShow(level: 0, state: 'done');
            _hidePillTimer?.cancel();
            final seconds = desktopPillAutoHideSecondsOrDefault(settings.desktopPillAutoHideSeconds);
            _hidePillTimer = Timer(Duration(seconds: seconds), () {
              if (mounted) unawaited(DesktopNativeBridge.pillHide());
            });
          }
        } else {
          _hidePillTimer?.cancel();
          await DesktopNativeBridge.pillHide();
        }
        _startedByDesktop = false;
        _injectedText = '';
      }
      _scheduleWakeSync();
    }
  }

  @override
  void dispose() {
    _hidePillTimer?.cancel();
    _wakeRestartTimer?.cancel();
    _tapSub?.cancel();
    _hotkeySub?.cancel();
    _hotkeyUpSub?.cancel();
    _trayToggleSub?.cancel();
    _trayLanguageSub?.cancel();
    _openSettingsSub?.cancel();
    _watcher?.stop();
    final wakeRecorder = _wakeRecorder;
    _wakeRecorder = null;
    _wakeListening = false;
    unawaited(_wakeSub?.cancel());
    _wakeSub = null;
    if (wakeRecorder != null) unawaited(wakeRecorder.dispose().then((_) {}, onError: (_) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_desktop) {
      ref.listen<DictationState>(dictationProvider, (_, next) {
        unawaited(_handleState(next));
      });
      ref.listen<AppSettings>(settingsProvider, (prev, next) {
        if (prev?.desktopHotkey != next.desktopHotkey ||
            prev?.desktopHotkeyMode != next.desktopHotkeyMode ||
            prev?.desktopHotkeyEnabled != next.desktopHotkeyEnabled) {
          if (next.desktopHotkeyEnabled) {
            unawaited(DesktopNativeBridge.registerHotkey(next.desktopHotkey, mode: next.desktopHotkeyMode));
          } else {
            unawaited(DesktopNativeBridge.unregisterHotkey());
          }
        }
        if (prev?.languageMode != next.languageMode) {
          unawaited(DesktopNativeBridge.setTrayLanguage(next.languageMode));
        }
        if (prev?.wakeWordEnabled != next.wakeWordEnabled ||
            prev?.wakeWordPhrase != next.wakeWordPhrase ||
            prev?.desktopMicDeviceId != next.desktopMicDeviceId ||
            prev?.desktopMicEnabled != next.desktopMicEnabled) {
          _scheduleWakeSync();
        }
      });
      ref.listen<List<InstalledModel>>(modelsProvider, (_, _) {
        _scheduleWakeSync();
      });
    }
    return widget.child;
  }
}
