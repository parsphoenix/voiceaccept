import 'dart:io';

import 'package:path/path.dart' as p;

typedef FileExistsFn = bool Function(String path);

/// Optional command-line tools that give the desktop build real capabilities
/// without bundling any native libraries into the Android APK:
///
/// - `ffmpeg`: decodes `.mp3/.ogg/.opus/.m4a/.flac/...` into 16 kHz mono PCM
///   for file transcription and doubles as a live microphone recorder fallback.
/// - `whisper-cli` / `whisper` (whisper.cpp): offline transcription against a
///   locally selected `.bin` / `.ggml` / Whisper `.gguf` model.
/// - `arecord` (ALSA, Linux): simple raw-PCM microphone capture.
///
/// Everything is optional: when a tool is missing, the app explains honestly
/// what to install (or to use Cloud STT / file WAV transcription instead).
class DesktopToolchain {
  final String? ffmpegPath;
  final String? whisperCliPath;
  final String? whisperPath;
  final String? arecordPath;

  const DesktopToolchain({
    this.ffmpegPath,
    this.whisperCliPath,
    this.whisperPath,
    this.arecordPath,
  });

  static const DesktopToolchain empty = DesktopToolchain();

  bool get hasFfmpeg => ffmpegPath != null;

  /// `whisper-cli` (new whisper.cpp) preferred, then legacy `whisper`.
  String? get whisperBinary => whisperCliPath ?? whisperPath;
  bool get hasWhisperCli => whisperBinary != null;

  bool get hasArecord => arecordPath != null;

  /// Discovers tools on the current process `PATH`.
  ///
  /// [pathEnv], [windows] and [exists] are injectable for tests.
  factory DesktopToolchain.detect({String? pathEnv, bool? windows, FileExistsFn? exists}) {
    final isWin = windows ?? Platform.isWindows;
    final env = pathEnv ?? Platform.environment['PATH'] ?? '';
    final check = exists ?? (String path) => File(path).existsSync();
    String? find(String name) => DesktopCliDetector.findInPath(
          name,
          pathEnv: env,
          windows: isWin,
          exists: check,
        );
    return DesktopToolchain(
      ffmpegPath: find('ffmpeg'),
      whisperCliPath: find('whisper-cli'),
      whisperPath: find('whisper'),
      arecordPath: isWin ? null : find('arecord'),
    );
  }

  /// Short Persian status lines used by the Settings desktop card.
  List<String> get statusLinesFa => [
        hasFfmpeg
            ? 'ffmpeg: یافت شد — رمزگشایی mp3/ogg/opus/m4a/flac و ضبط جایگزین فعال است'
            : 'ffmpeg: پیدا نشد — رمزگشایی فایل‌های غیر WAV و ضبط زنده ممکن نیست (نصب: apt install ffmpeg / winget install ffmpeg)',
        hasWhisperCli
            ? 'whisper.cpp CLI: یافت شد (${p.basename(whisperBinary!)}) — رونویسی آفلاین روی دسکتاپ فعال است'
            : 'whisper-cli / whisper: پیدا نشد — رونویسی آفلاین دسکتاپ فعال نیست؛ از مدل ابری استفاده کنید یا whisper.cpp را نصب کنید',
        if (Platform.isLinux)
          hasArecord
              ? 'arecord: یافت شد — ضبط زندهٔ میکروفن فعال است'
              : 'arecord: پیدا نشد — ضبط زنده روی لینوکس از طریق ffmpeg (PulseAudio/PipeWire) امتحان می‌شود (نصب: apt install alsa-utils)',
      ];
}

/// Searches `PATH` for an executable without spawning a shell.
class DesktopCliDetector {
  DesktopCliDetector._();

  static const List<String> _windowsExtensions = ['.exe', '.com', '.bat', '.cmd'];

  /// Returns the absolute path of [name] when it exists in [pathEnv], else
  /// `null`. Never throws.
  static String? findInPath(
    String name, {
    String? pathEnv,
    bool? windows,
    FileExistsFn? exists,
    String? pathSeparator,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final isWin = windows ?? Platform.isWindows;
    final check = exists ?? (String path) => File(path).existsSync();

    bool isExecutable(String path) {
      try {
        if (!check(path)) return false;
        if (isWin) return true;
        final mode = File(path).statSync().mode;
        return mode & 0x49 != 0; // any execute bit (0111)
      } catch (_) {
        return false;
      }
    }

    // Absolute or relative path given directly.
    if (p.isAbsolute(trimmed) || trimmed.contains('/') || trimmed.contains('\\')) {
      return isExecutable(trimmed) ? trimmed : null;
    }

    final env = pathEnv ?? Platform.environment['PATH'] ?? '';
    final sep = pathSeparator ?? (isWin ? ';' : ':');
    final hasExtension = isWin && p.extension(trimmed).isNotEmpty;
    final names = isWin && !hasExtension
        ? [for (final ext in _windowsExtensions) '$trimmed$ext']
        : [trimmed];

    for (final rawDir in env.split(sep)) {
      var dir = rawDir.trim();
      if (dir.isEmpty) continue;
      if (dir.length >= 2 && dir.startsWith('"') && dir.endsWith('"')) {
        dir = dir.substring(1, dir.length - 1);
      }
      for (final candidateName in names) {
        final candidate = p.join(dir, candidateName);
        if (isExecutable(candidate)) return candidate;
      }
    }
    return null;
  }
}
