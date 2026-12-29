import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/formatting.dart';
import '../core/theme.dart';
import '../hf_hub/curated_packs.dart';
import '../hf_hub/model_grouping.dart';
import '../post_processing/language_mode.dart';
import 'providers.dart';
import 'widgets/app_widgets.dart';
import 'widgets/desktop_frame.dart';
import 'widgets/waveform_view.dart';

/// Simple 3-step first-run onboarding in the Bento Glass style:
/// choose language → download a model → enable the keyboard. Can be skipped.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _page = 0;
  bool _downloading = false;
  String _downloadMessage = '';

  static const int _pageCount = 3;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await ref.read(settingsProvider.notifier).update((s) => s.copyWith(tutorialDone: true));
  }

  void _next() {
    if (_page >= _pageCount - 1) {
      _finish();
    } else {
      _pageController.nextPage(duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
    }
  }

  /// v2.2.0: onboarding recommends Telegram's official **Persian + English
  /// Mixed** pack `fa.tzf` (the judge pack of the Smart Mixed mode) as the
  /// primary download and use recommendation, with the optional English
  /// companion `en-ru-uk.tzf` offered right below it.
  CuratedPack _recommendedPack() {
    return curatedPacks.firstWhere(
      (p) => p.id == 'tinyasr-fa-tzf',
      orElse: () => curatedPacks.firstWhere((p) => p.section == 'tinyasr', orElse: () => curatedPacks.first),
    );
  }

  /// v2.2.0: optional English companion (`en-ru-uk.tzf`) for the second ear.
  CuratedPack? _companionPack() {
    for (final p in curatedPacks) {
      if (p.id == 'tinyasr-en-ru-uk-tzf') return p;
    }
    return null;
  }

  Future<void> _downloadRecommended(CuratedPack pack) async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _downloadMessage = 'در حال بررسی فایل‌های ${pack.repoId}…';
    });
    try {
      final s = ref.read(settingsProvider);
      final client = ref.read(hfClientProvider)
        ..endpoint = s.hfEndpoint
        ..token = s.hfToken
        ..proxyUrl = s.proxyUrl;
      final bundles = await client.fetchBundles(pack.repoId);
      ModelBundle? target;
      for (final b in bundles) {
        if (p.basename(b.primaryFile) == pack.fileName) {
          target = b;
          break;
        }
      }
      if (target == null) {
        for (final b in bundles) {
          if (b.files.any((f) => p.basename(f.path) == pack.fileName)) {
            target = b;
            break;
          }
        }
      }
      target ??= bundles.where((b) => b.supported).cast<ModelBundle?>().firstWhere((_) => true, orElse: () => null);
      if (target == null) {
        throw Exception('فایل مدل در مخزن پیدا نشد');
      }
      await ref.read(downloadsProvider.notifier).enqueue(repoId: pack.repoId, bundle: target, revision: 'main');
      if (mounted) {
        setState(() => _downloadMessage = 'دانلود آغاز شد — پیشرفتش را در «مرکز مدل» می‌بینید.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _downloadMessage = 'دانلود خودکار ممکن نشد ($e). بعداً از «مرکز مدل» امتحان کنید.');
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final status = ref.watch(deviceStatusProvider);
    final support = ref.watch(platformSupportProvider);
    final downloads = ref.watch(downloadsProvider);
    final scheme = Theme.of(context).colorScheme;
    final pack = _recommendedPack();
    final activeDownload = downloads.where((d) => !d.isTerminal).toList();

    return Scaffold(
      body: DesktopContentFrame(
        child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 14, 0),
              child: Row(
                children: [
                  const AppLogo(size: 30, radius: 9),
                  const SizedBox(width: 8),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('VoiceAccept', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, height: 1.2)),
                      Text('سیستم تایپ صوتی هوشمند', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, height: 1.3)),
                    ],
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _finish,
                    child: const Text('رد کردن'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pageController,
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  _step(
                    context,
                    stepIndex: 0,
                    title: '۱. زبان دیکته را انتخاب کنید',
                    subtitle: 'بیشتر فارسی حرف می‌زنید یا انگلیسی؟ بعداً هم می‌توانید از تنظیمات عوض کنید.',
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        for (final mode in LanguageMode.values)
                          ChoiceChip(
                            label: Text(mode.labelFa),
                            selected: settings.languageMode == mode.key,
                            onSelected: (_) =>
                                ref.read(settingsProvider.notifier).update((s) => s.copyWith(languageMode: mode.key)),
                          ),
                      ],
                    ),
                  ),
                  _step(
                    context,
                    stepIndex: 1,
                    title: '۲. مدل آفلاین «فارسی + انگلیسی ترکیبی» را دانلود کنید',
                    subtitle: 'پک رسمی ‎fa.tzf از TelegramMessenger/TinyASR پیشنهاد اول ماست: فارسی را فارسی و واژه‌های انگلیسی را '
                        'لاتین می‌نویسد، بسیار سریع روی CPU گوشی است و پایهٔ حالت «دوزبانهٔ هوشمند» است. '
                        'اگر جمله‌های انگلیسی هم زیاد دارید، پک همراه ‎en-ru-uk.tzf (اختیاری) دقت «گوش دوم» انگلیسی را بهتر می‌کند.',
                    child: Column(
                      children: [
                        BentoCard(
                          padding: const EdgeInsets.all(12),
                          color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                          shadow: false,
                          radius: 16,
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const AppIconInline('model'),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(pack.titleFa,
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.8)),
                                        const SizedBox(height: 2),
                                        Text(
                                            '${pack.repoId} · ${pack.fileName} · ~${Fmt.persianDigits(pack.approxSizeMb.round().toString())} MB',
                                            style: TextStyle(fontSize: 10.2, color: scheme.onSurfaceVariant),
                                            textDirection: TextDirection.ltr),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(pack.subtitleFa,
                                  style: TextStyle(fontSize: 10.6, color: scheme.onSurfaceVariant, height: 1.6)),
                              const SizedBox(height: 10),
                              GradientPillButton(
                                label: 'دریافت مدل پیشنهادی (‎fa.tzf)',
                                icon: 'download',
                                loading: _downloading,
                                expanded: true,
                                height: 42,
                                onPressed: _downloading ? null : () => _downloadRecommended(pack),
                              ),
                              if (_companionPack() != null) ...[
                                const SizedBox(height: 8),
                                TonalPillButton(
                                  label: 'دریافت پک همراه انگلیسی ‎en-ru-uk (اختیاری)',
                                  icon: 'download',
                                  expanded: true,
                                  onPressed: _downloading ? null : () => _downloadRecommended(_companionPack()!),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                    '‎en-ru-uk.tzf (~${Fmt.persianDigits(_companionPack()!.approxSizeMb.round().toString())} MB) '
                                    'برای دقت بیشتر جمله‌های انگلیسی و آکسان فارسی در حالت «دوزبانهٔ هوشمند» است؛ بدون آن هم ‎fa.tzf کار می‌کند.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.6)),
                              ],
                            ],
                          ),
                        ),
                        if (_downloadMessage.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(_downloadMessage,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 11.3, color: scheme.onSurfaceVariant, height: 1.6)),
                          ),
                        if (activeDownload.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: LinearProgressIndicator(
                                value: activeDownload.first.progress,
                                minHeight: 6,
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Text('اگر الان نمی‌خواهید، بعداً از تب «مدل‌ها» هر مدلی را انتخاب و دانلود کنید.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 11.2, color: scheme.onSurfaceVariant, height: 1.6)),
                      ],
                    ),
                  ),
                  if (support.isAndroid)
                    _step(
                    context,
                    stepIndex: 2,
                    title: '۳. کیبورد صوتی را فعال کنید',
                    subtitle: 'با فعال‌سازی کیبورد VoiceAccept در هر برنامه‌ای می‌توانید صحبت کنید و متن را تایپ کنید.',
                    child: Column(
                      children: [
                        GradientPillButton(
                          label: 'فعال‌سازی کیبورد',
                          icon: 'keyboard',
                          expanded: true,
                          height: 42,
                          onPressed: () => ref.read(platformBridgeProvider).openSettings('ime'),
                        ),
                        const SizedBox(height: 8),
                        TonalPillButton(
                          label: 'انتخاب کیبورد فعلی',
                          icon: 'check',
                          expanded: true,
                          onPressed: () => ref.read(platformBridgeProvider).openSettings('imePicker'),
                        ),
                        const SizedBox(height: 8),
                        TonalPillButton(
                          label: status.overlayRunning ? 'توقف حباب شناور' : 'نمایش حباب شناور روی صفحه',
                          icon: 'mic',
                          expanded: true,
                          onPressed: () async {
                            final bridge = ref.read(platformBridgeProvider);
                            if (!status.overlayGranted) {
                              await bridge.openSettings('overlay');
                            } else if (status.overlayRunning) {
                              await bridge.stopOverlay();
                            } else {
                              await bridge.startOverlay();
                            }
                            await ref.read(deviceStatusProvider.notifier).refresh();
                          },
                        ),
                        const SizedBox(height: 8),
                        Text(
                            'فعال‌سازی کیبورد و مجوز حباب در تنظیمات اندروید انجام می‌شود؛ بعداً هم از «تنظیمات» در دسترس است. '
                            'نمایش خودکار حباب با کیبورد (سرویس دسترس‌پذیری) در این نسخهٔ sideload غیرفعال است تا نصب روی Android 17 / HyperOS مسدود نشود.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.6)),
                      ],
                    ),
                  )
                  else
                    _step(
                      context,
                      stepIndex: 2,
                      title: '۳. آمادهٔ شروع روی دسکتاپ',
                      subtitle: 'کیبورد صوتی IME و حباب شناور فقط اندروید هستند؛ در دسکتاپ این‌طور رونویسی کنید:',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _desktopHint(
                              scheme, 'مدل ابری: مرکز مدل → آنلاین، کلید API (OpenAI / Groq / Deepgram / Gemini / سفارشی) را وارد و یک مدل گفتار‌به‌متن انتخاب کنید.'),
                          _desktopHint(
                              scheme, 'آفلاین: دستور whisper-cli از whisper.cpp را در PATH نصب کنید و یک مدل Whisper (‎.bin / ‎.ggml / ‎.gguf) از مرکز مدل دانلود کنید.'),
                          _desktopHint(
                              scheme, 'رونویسی فایل: در حالت «فایل» مسیر WAV را وارد کنید؛ mp3/ogg/opus/m4a/flac با نصب ffmpeg رونویسی می‌شوند.'),
                          _desktopHint(
                              scheme, 'خروجی‌های TXT/MD/SRT/DOCX/PDF در پوشهٔ Downloads/VoiceAccept ذخیره می‌شوند و مسیر دقیق نمایش داده می‌شود.'),
                          const SizedBox(height: 6),
                          Text(
                              'ضبط زندهٔ میکروفن روی لینوکس به arecord یا ffmpeg و روی ویندوز به ffmpeg نیاز دارد؛ بدون آن‌ها حالت «فایل» و مدل ابری کار می‌کنند.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.6)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
              child: Row(
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < _pageCount; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          width: i == _page ? 20 : 7,
                          height: 7,
                          decoration: BoxDecoration(
                            gradient: i == _page
                                ? LinearGradient(colors: AppTheme.brandGradient(Theme.of(context).brightness))
                                : null,
                            color: i == _page ? null : scheme.outlineVariant,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  if (_page > 0)
                    Flexible(
                      child: TextButton(
                        onPressed: () => _pageController.previousPage(
                            duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic),
                        child: const Text('قبلی', maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  const SizedBox(width: 6),
                  Flexible(
                    flex: 2,
                    child: GradientPillButton(
                      label: _page >= _pageCount - 1 ? 'شروع استفاده' : 'بعدی',
                      icon: _page >= _pageCount - 1 ? 'check' : null,
                      height: 42,
                      onPressed: _next,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _desktopHint(ColorScheme scheme, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 12, height: 1.65))),
          ],
        ),
      );

  Widget _step(
    BuildContext context, {
    required int stepIndex,
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const steps = [
      ('زبان دیکته', 'globe'),
      ('مدل آفلاین', 'model'),
      ('کیبورد و حباب', 'keyboard'),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        children: [
          const SizedBox(height: 2),
          // Squircle logo halo
          Container(
            width: 92,
            height: 92,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                colors: [
                  AppTheme.accentSky.withValues(alpha: isDark ? 0.26 : 0.18),
                  AppTheme.accentGreen.withValues(alpha: isDark ? 0.20 : 0.16),
                ],
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
              ),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.16)),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.accentSky.withValues(alpha: isDark ? 0.22 : 0.16),
                  blurRadius: 26,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const AppLogo(size: 62, radius: 20, glow: true),
          ),
          const SizedBox(height: 10),
          const Text('به VoiceAccept خوش آمدید',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700, height: 1.4)),
          const SizedBox(height: 3),
          Text('راه‌اندازی سریع در ۳ مرحله آسان',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.8, color: scheme.onSurfaceVariant, height: 1.6)),
          const SizedBox(height: 10),
          // Compact 3-step checklist chips
          Row(
            children: [
              for (var i = 0; i < steps.length; i++) ...[
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    decoration: BoxDecoration(
                      color: i == stepIndex ? scheme.primary.withValues(alpha: 0.10) : scheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: i == stepIndex ? scheme.primary.withValues(alpha: 0.35) : scheme.outlineVariant,
                      ),
                    ),
                    child: Column(
                      children: [
                        AppIcon(
                          i < stepIndex ? 'check' : steps[i].$2,
                          size: 15,
                          color: i < stepIndex
                              ? AppAccent.green
                              : (i == stepIndex ? scheme.primary : scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          steps[i].$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 9.8,
                            fontWeight: FontWeight.w600,
                            color: i == stepIndex ? scheme.onSurface : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (i < steps.length - 1) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: 12),
          BentoCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppIconInline(steps[stepIndex].$2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700, fontSize: 14)),
                          const SizedBox(height: 3),
                          Text(subtitle,
                              style: TextStyle(fontSize: 11.8, color: scheme.onSurfaceVariant, height: 1.7)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                child,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
