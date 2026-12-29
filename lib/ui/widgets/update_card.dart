import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../inference/desktop_engine_status.dart';
import '../../inference/desktop_native_engines.dart';
import '../../system_integration/desktop_support.dart';
import '../../update/app_version.dart';
import '../../update/update_models.dart';
import '../providers.dart';
import '../update_provider.dart';
import 'app_widgets.dart';
import 'waveform_view.dart';

/// v2.0.1 Settings card: in-app auto-update on Android, Windows and Linux.
///
/// Shows the running version, the latest GitHub release (tag, date, notes,
/// asset and download size), the update state machine (checking / downloading
/// with a real progress bar / verifying SHA-256 / ready / applied / failed with
/// the verbatim error), the «بررسی به‌روزرسانی» button, the startup auto-check
/// toggle and the auto download+apply toggle.
class UpdateCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const UpdateCard({super.key, this.trailing});

  @override
  ConsumerState<UpdateCard> createState() => _UpdateCardState();
}

class _UpdateCardState extends ConsumerState<UpdateCard> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (!mounted) return;
      ref.read(updateControllerProvider.notifier).loadCached();
    });
  }

  String _platformNote(DesktopPlatformSupport support) {
    if (support.isAndroid) {
      return 'اندروید: APK دانلود و با SHA-256 تأیید می‌شود و سپس صفحهٔ نصب خود اندروید باز می‌شود. '
          'اندروید همیشه پنجرهٔ «نصب/به‌روزرسانی» خودش را نشان می‌دهد و یک برنامهٔ sideload بدون root نمی‌تواند آن را دور بزند؛ '
          'با این حال دیگر نیازی به مرورگر و دانلود دستی نیست.';
    }
    if (support.isWindows) {
      return 'ویندوز: بستهٔ ZIP دانلود و با SHA-256 از SHA256SUMS.txt تأیید می‌شود، در پوشهٔ staging باز می‌شود و '
          'به‌روزرسان بومی voiceaccept_updater.exe (همراه برنامه، بدون PowerShell و بدون bat/cmd) پس از بسته‌شدن برنامه فایل‌ها را '
          'جایگزین و VoiceAccept را دوباره باز می‌کند.';
    }
    if (support.isLinux) {
      return 'لینوکس: بستهٔ tar.gz دانلود و با SHA-256 تأیید، در staging باز و پوشهٔ نصب جایگزین می‌شود؛ سپس نسخهٔ جدید اجرا و '
          'این پنجره بسته می‌شود. اگر پوشهٔ نصب قابل نوشتن نباشد، نسخهٔ جدید در ‎~/.local/share/VoiceAccept-bin نصب و پیام داده می‌شود.';
    }
    return 'به‌روزرسانی خودکار روی این پلتفرم پشتیبانی نمی‌شود.';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(updateControllerProvider.notifier);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final support = ref.watch(platformSupportProvider);
    final scheme = Theme.of(context).colorScheme;
    final release = state.release;
    final asset = state.asset ?? release?.assetFor(UpdateAssetSelector.platformKey(operatingSystem: support.key));
    final canCheck = !state.isBusy && (support.isAndroid || support.isDesktop);
    final canApply = state.phase == UpdatePhase.ready && !state.isBusy;

    return SectionCard(
      icon: 'download',
      title: 'به‌روزرسانی برنامه',
      subtitle: 'بررسی نسخهٔ جدید در GitHub و به‌روزرسانی خودکار در اندروید، ویندوز و لینوکس',
      trailing: widget.trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'نسخهٔ فعلی: ${AppVersion.displayFa}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
              MiniTag(
                state.phase == UpdatePhase.upToDate
                    ? 'به‌روز'
                    : state.phase == UpdatePhase.failed
                        ? 'خطا'
                        : state.phase == UpdatePhase.ready || state.phase == UpdatePhase.applied
                            ? 'آماده/انجام‌شده'
                            : state.phase == UpdatePhase.idle
                                ? 'بررسی‌نشده'
                                : 'در حال انجام',
                state.phase == UpdatePhase.failed
                    ? scheme.error
                    : state.phase == UpdatePhase.upToDate || state.phase == UpdatePhase.applied
                        ? const Color(0xFF16A34A)
                        : scheme.primary,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (release != null) ...[
            Text(
              'آخرین نسخهٔ موجود: ${release.tagName}'
              '${release.publishedAt != null ? ' · تاریخ انتشار: ${Fmt.persianDigits('${release.publishedAt!.toLocal().year}-${release.publishedAt!.toLocal().month.toString().padLeft(2, '0')}-${release.publishedAt!.toLocal().day.toString().padLeft(2, '0')}')}' : ''}',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6),
            ),
            if (asset != null)
              Text(
                'فایل مناسب این دستگاه: ${asset.name}'
                '${asset.sizeBytes > 0 ? ' · ${Fmt.bytes(asset.sizeBytes)}' : ''}',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6),
                textDirection: TextDirection.rtl,
              ),
            if (release.notes.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.14)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('توضیحات نسخهٔ ${release.tagName}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      release.notes.trim().length > 1200
                          ? '${release.notes.trim().substring(0, 1200)}…'
                          : release.notes.trim(),
                      style: const TextStyle(fontSize: 11, height: 1.65),
                    ),
                  ],
                ),
              ),
            ],
          ],
          const SizedBox(height: 8),
          Text(
            state.statusFa,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: state.phase == UpdatePhase.failed ? scheme.error : scheme.onSurface,
            ),
          ),
          if (state.phase == UpdatePhase.downloading) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: state.progress > 0 ? state.progress : null,
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 4),
            Text(
              '${Fmt.bytes(state.downloadedBytes)} از ${Fmt.bytes(state.totalBytes > 0 ? state.totalBytes : (asset?.sizeBytes ?? 0))}',
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
          if (state.verifiedSha256 != null && state.verifiedSha256!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'SHA-256 تأییدشده: ${state.verifiedSha256}',
              style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              textDirection: TextDirection.ltr,
            ),
          ],
          if (state.message.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(state.message, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, height: 1.6)),
          ],
          if (state.error.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.error.withValues(alpha: 0.4)),
              ),
              child: SelectableText(
                state.error,
                style: TextStyle(fontSize: 11.5, color: scheme.error, height: 1.6),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TonalPillButton(
                  label: state.phase == UpdatePhase.checking ? 'در حال بررسی…' : 'بررسی به‌روزرسانی',
                  icon: 'reset',
                  expanded: true,
                  onPressed: canCheck ? () => notifier.checkNow() : null,
                ),
              ),
              if (state.phase == UpdatePhase.available || state.phase == UpdatePhase.failed) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: GradientPillButton(
                    label: state.phase == UpdatePhase.failed && release != null ? 'تلاش دوباره' : 'دانلود و نصب',
                    icon: 'download',
                    expanded: true,
                    onPressed: state.isBusy || release == null ? null : () => notifier.downloadAndApply(),
                  ),
                ),
              ],
              if (canApply) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: GradientPillButton(
                    label: 'اجرای به‌روزرسانی',
                    icon: 'check',
                    expanded: true,
                    onPressed: () => notifier.applyNow(),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('بررسی خودکار به‌روزرسانی در شروع برنامه',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'پیش‌فرض خاموش است. با روشن کردن، در هر بار اجرا بی‌صدا و بدون معطلی GitHub Releases را بررسی می‌کند؛ اگر اینترنت نباشد پیامی نشان داده نمی‌شود.',
              style: TextStyle(fontSize: 11, height: 1.55),
            ),
            value: settings.updateCheckOnStartup,
            onChanged: (v) => settingsNotifier.update((s) => s.copyWith(updateCheckOnStartup: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('به‌روزرسانی خودکار (دانلود، تأیید و نصب)', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            subtitle: const Text(
              'پیش‌فرض خاموش است. روشن: به‌محض پیدا شدن نسخهٔ جدید، خودکار دانلود، با SHA256SUMS تأیید و نصب می‌شود. '
              'خاموش: فقط خبر می‌دهد و دکمهٔ «دانلود و نصب» را نشان می‌دهد.',
              style: TextStyle(fontSize: 11, height: 1.55),
            ),
            value: settings.updateAutoApply,
            onChanged: (v) => settingsNotifier.update((s) => s.copyWith(updateAutoApply: v)),
          ),
          const SizedBox(height: 4),
          Text(
            _platformNote(support),
            style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.65),
          ),
          const SizedBox(height: 4),
          Text(
            'منبع بررسی: ${AppVersion.latestReleaseApi} · صفحهٔ انتشارها: ${AppVersion.releasesPage}',
            style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
            textDirection: TextDirection.ltr,
          ),
        ],
      ),
    );
  }
}

/// v2.0.1 Settings card (desktop): real self-check of the bundled engine
/// libraries (whisper.cpp / TinyASR / audio.cpp) — opens each DLL/SO, resolves
/// the symbols and prints version/system info, so the user can SEE that
/// TinyASR is really active (or the exact load error when it is not).
class DesktopEnginesCard extends ConsumerStatefulWidget {
  final Widget? trailing;
  const DesktopEnginesCard({super.key, this.trailing});

  @override
  ConsumerState<DesktopEnginesCard> createState() => _DesktopEnginesCardState();
}

class _DesktopEnginesCardState extends ConsumerState<DesktopEnginesCard> {
  DesktopEngineSelfCheckResult? _result;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_run);
  }

  Future<void> _run() async {
    if (_running) return;
    setState(() => _running = true);
    try {
      final libraries = DesktopEngineLibraries.detect();
      final res = await DesktopEngineSelfCheck.run(libraries: libraries);
      if (mounted) setState(() => _result = res);
    } catch (_) {
      if (mounted) setState(() => _result = null);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final result = _result;
    return SectionCard(
      icon: 'bolt',
      title: 'موتورهای آفلاین دسکتاپ (خودآزمایی واقعی)',
      subtitle: 'بارگذاری واقعی کتابخانه‌های whisper.cpp / TinyASR / audio.cpp کنار فایل اجرایی و بررسی نمادها',
      trailing: widget.trailing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (result == null)
            Text(
              _running ? 'در حال بررسی موتورها…' : 'نتیجه‌ای موجود نیست.',
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            )
          else ...[
            for (final e in result.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppIcon(
                      e.active ? 'check' : 'warning',
                      color: e.active ? const Color(0xFF16A34A) : scheme.error,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${e.titleFa}: ${e.filePresent ? (e.loaded ? 'فعال' : 'بارگذاری نشد') : 'بسته‌بندی نشده'}',
                            style: const TextStyle(fontSize: 12.2, fontWeight: FontWeight.w700),
                          ),
                          if (e.path != null)
                            Text(e.path!, style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant), textDirection: TextDirection.ltr),
                          if (e.detail.isNotEmpty)
                            Text(e.detail, style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.5)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            Text(
              result.summaryFa,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 6),
          TonalPillButton(
            label: _running ? 'در حال بررسی…' : 'بررسی دوبارهٔ موتورها',
            icon: 'reset',
            expanded: true,
            onPressed: _running ? null : _run,
          ),
          const SizedBox(height: 6),
          Text(
            'اگر TinyASR «بسته‌بندی نشده» یا «بارگذاری نشد» است، یعنی نسخهٔ نصب‌شده بستهٔ v2.0.1 کامل را ندارد؛ '
            'بستهٔ جدید را از صفحهٔ انتشارها نصب کنید. مدل‌های TinyASR (‎.tzf/‎.tzf.gz و GGUF) با موتور فعال بدون نیاز به هیچ ابزار جانبی اجرا می‌شوند.',
            style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }
}
