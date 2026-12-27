import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../system_integration/desktop_tools.dart';
import '../providers.dart';
import 'app_widgets.dart';
import 'waveform_view.dart';

/// Settings card shown on Linux / Windows / macOS instead of the Android
/// permission wizard: an honest capability checklist (real Desktop features +
/// optional CLI tools) plus data-folder path.
class DesktopSetupCard extends ConsumerWidget {
  const DesktopSetupCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final support = ref.watch(platformSupportProvider);
    final scheme = Theme.of(context).colorScheme;
    final tc = DesktopToolchain.detect();

    return SectionCard(
      icon: 'settings',
      title: 'راه‌اندازی دسکتاپ (${support.displayNameFa})',
      subtitle: 'نسخهٔ دسکتاپ با پایگاه‌دادهٔ SQLite واقعی، رونویسی ابری و فایل و خروجی‌ها کار می‌کند؛ '
          'کیبورد IME، حباب شناور، کاشی Quick Settings و سرویس Accessibility فقط اندروید هستند.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _DesktopCheckRow(
            ok: tc.hasWhisperCli,
            title: 'رونویسی آفلاین · whisper.cpp CLI',
            subtitle: tc.hasWhisperCli
                ? 'یافت شد: ${tc.whisperBinary}'
                : 'whisper-cli یا whisper روی PATH پیدا نشد — نصب کنید یا از مدل ابری (مرکز مدل → آنلاین) استفاده کنید.',
          ),
          _DesktopCheckRow(
            ok: tc.hasFfmpeg,
            title: 'رمزگشایی فایل صوتی · ffmpeg',
            subtitle: tc.hasFfmpeg
                ? 'یافت شد: ${tc.ffmpegPath} — mp3/ogg/opus/m4a/flac فعال است (WAV بدون آن هم کار می‌کند).'
                : 'ffmpeg نصب نیست — فقط WAV قابل رونویسی است (Linux: apt install ffmpeg · Windows: winget install ffmpeg).',
          ),
          if (support.isLinux)
            _DesktopCheckRow(
              ok: tc.hasArecord || tc.hasFfmpeg,
              title: 'ضبط زندهٔ میکروفن · arecord / ffmpeg',
              subtitle: tc.hasArecord
                  ? 'arecord یافت شد: ${tc.arecordPath} — ضبط زنده از ALSA فعال است.'
                  : tc.hasFfmpeg
                      ? 'arecord نصب نیست؛ ضبط زنده از طریق ffmpeg و PulseAudio/PipeWire امتحان می‌شود (نصب آسان‌تر: apt install alsa-utils).'
                      : 'arecord و ffmpeg نصب نیستند — ضبط زنده فعال نیست؛ از حالت «فایل» استفاده کنید.',
            )
          else if (support.isWindows)
            _DesktopCheckRow(
              ok: tc.hasFfmpeg,
              title: 'ضبط زندهٔ میکروفن · ffmpeg (dshow)',
              subtitle: tc.hasFfmpeg
                  ? 'ffmpeg یافت شد — دستگاه ورودی صوتی پیش‌فرض ویندوز خودکار پیدا می‌شود.'
                  : 'ffmpeg نصب نیست — ضبط زنده فعال نیست (winget install Gyan.FFmpeg)؛ از حالت «فایل» استفاده کنید.',
            )
          else
            _DesktopCheckRow(
              ok: tc.hasFfmpeg,
              title: 'ضبط زندهٔ میکروفن · ffmpeg (avfoundation)',
              subtitle: tc.hasFfmpeg
                  ? 'ffmpeg یافت شد — ورودی صوتی پیش‌فرض مک استفاده می‌شود.'
                  : 'ffmpeg نصب نیست (brew install ffmpeg) — ضبط زنده فعال نیست؛ از حالت «فایل» استفاده کنید.',
            ),
          _DesktopCheckRow(
            ok: true,
            title: 'خروجی‌ها و پشتیبان',
            subtitle: 'TXT، MD، SRT، DOCX و PDF و پشتیبان ‎.vab در پوشهٔ Downloads/VoiceAccept '
                '(یا Documents/VoiceAccept) ذخیره می‌شوند و مسیر دقیق در دیالوگ خروجی نمایش داده می‌شود. '
                'پخش صوتی ضبط‌های قدیمی در تاریخچه فعلاً فقط روی اندروید است.',
          ),
          _DesktopCheckRow(
            ok: true,
            title: 'ذخیرهٔ کلید API ابری',
            subtitle: 'Keystore فقط روی اندروید است؛ در دسکتاپ کلید در فایل محلی cloud_keys.json داخل پوشهٔ دادهٔ '
                'برنامه با دسترسی محدود ‎(chmod 600) روی لینوکس/مک ذخیره می‌شود و در settings یا لاگ نوشته نمی‌شود.',
          ),
          const SizedBox(height: 4),
          FutureBuilder<String?>(
            future: ref.read(platformBridgeProvider).getAppDocumentsDir(),
            builder: (ctx, snap) {
              final path = snap.data ?? '';
              if (path.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('پوشهٔ داده و مدل‌ها: $path',
                    style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant, height: 1.6),
                    textDirection: TextDirection.ltr),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Desktop replacement for the Android-only «حباب شناور و کیبورد» card: a
/// crisp «فقط اندروید» badge instead of switches/toggles that would do nothing.
class DesktopAndroidOnlyCard extends StatelessWidget {
  const DesktopAndroidOnlyCard({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SectionCard(
      icon: 'mic',
      title: 'حباب شناور و کیبورد',
      subtitle: 'قابلیت‌های اختصاصی اندروید — در نسخهٔ دسکتاپ در دسترس نیستند',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppAccent.amber.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppAccent.amber.withValues(alpha: 0.25)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    MiniTag('فقط اندروید', AppAccent.amber, strong: true),
                    SizedBox(width: 7),
                    Expanded(
                      child: Text('این بخش روی دسکتاپ غیرفعال است',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.6)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'کیبورد صوتی VoiceAccept (IME بر پایهٔ FlorisBoard)، حباب شناور روی صفحه '
                  '(FloatingBubbleService)، کاشی تنظیمات سریع (Quick Settings) و سرویس دسترس‌پذیری '
                  'فقط در اپ اندروید وجود دارند و در نسخهٔ دسکتاپ نمایش داده نمی‌شوند. '
                  'در دسکتاپ متن را در استودیو یا با رونویسی فایل صوتی بسازید و با دکمهٔ «کپی» بردارید.',
                  style: TextStyle(fontSize: 11.5, height: 1.7, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Text(
                  'نمایش خودکار حباب با باز شدن کیبورد (سرویس دسترس‌پذیری) در نسخهٔ sideload اندروید هم غیرفعال است '
                  'تا نصب روی Android 17 / HyperOS به خطای «App not installed» برنخورد.',
                  style: TextStyle(fontSize: 10.8, color: scheme.onSurfaceVariant, height: 1.65),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopCheckRow extends StatelessWidget {
  final bool ok;
  final String title;
  final String subtitle;

  const _DesktopCheckRow({required this.ok, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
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
                Text(subtitle, style: const TextStyle(fontSize: 11, height: 1.55)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
