import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/env_compat.dart';

typedef FileExistsFn = bool Function(String path);

/// Optional command-line tools that give the desktop build real capabilities
/// without bundling any native libraries into the Android APK:
///
/// - `ffmpeg`: decodes `.mp3/.ogg/.opus/.m4a/.flac/.wma/.webm/...` into
///   16 kHz mono PCM for file transcription and doubles as a live microphone
///   recorder fallback. It is also bundled beside the executable by the
///   Windows/Linux release pipeline (`ffmpeg.exe` / `ffmpeg`).
/// - `ffprobe`: reads duration / format metadata for playback in History.
/// - `ffplay`: plays history audio (including mp3/m4a/ogg/opus/flac/webm) on
///   desktop; bundled together with ffmpeg.
/// - `whisper-cli` / `whisper` (whisper.cpp): offline transcription against a
///   locally selected `.bin` / `.ggml` / Whisper `.gguf` model.
/// - `arecord` (ALSA, Linux): simple raw-PCM microphone capture.
///
/// Everything is optional: when a tool is missing, the app explains honestly
/// what to install (or to use Cloud STT / file WAV transcription instead).
class DesktopToolchain {
  final String? ffmpegPath;
  final String? ffplayPath;
  final String? ffprobePath;
  final String? whisperCliPath;
  final String? whisperPath;
  final String? arecordPath;

  const DesktopToolchain({
    this.ffmpegPath,
    this.ffplayPath,
    this.ffprobePath,
    this.whisperCliPath,
    this.whisperPath,
    this.arecordPath,
  });

  static const DesktopToolchain empty = DesktopToolchain();

  bool get hasFfmpeg => ffmpegPath != null;
  bool get hasFfplay => ffplayPath != null;
  bool get hasFfprobe => ffprobePath != null;

  /// `whisper-cli` (new whisper.cpp) preferred, then legacy `whisper`.
  String? get whisperBinary => whisperCliPath ?? whisperPath;
  bool get hasWhisperCli => whisperBinary != null;

  bool get hasArecord => arecordPath != null;

  /// Directories searched before `PATH`: the bundled executable directory
  /// (`<exe dir>`), `<exe dir>/bin` and `<exe dir>/tools`, so the release ZIP
  /// (with a bundled `ffmpeg.exe` next to `voiceaccept.exe`) works on machines
  /// where the user never installed ffmpeg.
  static List<String> bundledToolDirectories({String? executablePath}) {
    final exe = executablePath ?? Platform.resolvedExecutable;
    final dir = p.dirname(exe);
    return <String>[
      dir,
      p.join(dir, 'bin'),
      p.join(dir, 'tools'),
      p.join(dir, '..', 'bin'),
    ];
  }

  /// Discovers tools on the current process `PATH`.
  ///
  /// [pathEnv], [windows], [exists] and [bundledDirectories] are injectable
  /// for tests. When [pathEnv] is explicitly passed, only that PATH is
  /// searched (historical test behaviour).
  factory DesktopToolchain.detect({
    String? pathEnv,
    bool? windows,
    FileExistsFn? exists,
    List<String>? bundledDirectories,
    String? executablePath,
  }) {
    final isWin = windows ?? Platform.isWindows;
    final env = pathEnv ?? EnvCompat.get('PATH', windows: isWin) ?? '';
    final check = exists ?? (String path) => File(path).existsSync();
    String? find(String name) {
      String? found = DesktopCliDetector.findInPath(
        name,
        pathEnv: env,
        windows: isWin,
        exists: check,
      );
      if (found != null) return found;
      final dirs = bundledDirectories ??
          (pathEnv == null ? bundledToolDirectories(executablePath: executablePath) : null);
      if (dirs != null) {
        for (final dir in dirs) {
          final direct = DesktopCliDetector.findInPath(
            name,
            pathEnv: dir,
            windows: isWin,
            exists: check,
            pathSeparator: isWin ? ';' : ':',
          );
          if (direct != null) return direct;
        }
      }
      return null;
    }

    return DesktopToolchain(
      ffmpegPath: find('ffmpeg'),
      ffplayPath: find('ffplay'),
      ffprobePath: find('ffprobe'),
      whisperCliPath: find('whisper-cli'),
      whisperPath: find('whisper'),
      arecordPath: isWin ? null : find('arecord'),
    );
  }

  /// Short Persian status lines used by the Settings desktop card.
  List<String> get statusLinesFa => [
        hasFfmpeg
            ? 'ffmpeg: یافت شد — رمزگشایی mp3/ogg/opus/m4a/flac/wma/webm و ضبط جایگزین فعال است'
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

    final env = pathEnv ?? EnvCompat.get('PATH', windows: isWin) ?? '';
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
