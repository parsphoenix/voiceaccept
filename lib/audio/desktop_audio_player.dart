import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../system_integration/desktop_tools.dart';
import 'desktop_audio_decoder.dart';

/// Plays an audio file on desktop (Windows / Linux / macOS) by spawning
/// `ffplay` — the tiny SDL player that ships with every ffmpeg build we bundle
/// (`ffmpeg.exe`, `ffplay.exe`, `ffprobe.exe` beside the executable).
///
/// Supported inputs are whatever the bundled ffmpeg/ffplay supports: wav, mp3,
/// m4a/aac, ogg/opus, flac, wma, webm and video containers with an audio track.
/// Duration comes from `ffprobe` when present, else from the WAV header, else
/// the supplied [fallbackDurationMs].
///
/// Every failure returns `-1` / `false` honestly — no process is ever left
/// tracked after it exits, and stream errors are swallowed (never unhandled).
class DesktopAudioPlayer {
  final DesktopToolchain toolchain;
  final Future<Process> Function(String executable, List<String> arguments)? launcher;
  final Future<int> Function(String executable, List<String> arguments)? probeRunner;

  Process? _process;
  String? _path;
  int _durationMs = 0;
  int _basePositionMs = 0;
  Stopwatch? _watch;
  bool _disposed = false;

  DesktopAudioPlayer({
    DesktopToolchain? toolchain,
    this.launcher,
    this.probeRunner,
  }) : toolchain = toolchain ?? DesktopToolchain.detect();

  bool get isPlaying => _process != null;
  String? get currentPath => _path;

  /// `ffplay` arguments for [path] starting at [startMs].
  static List<String> ffplayArgs(String path, {int startMs = 0}) => [
        '-hide_banner',
        '-nodisp',
        '-autoexit',
        '-loglevel',
        'error',
        '-nostdin',
        if (startMs > 0) ...['-ss', (startMs / 1000).toStringAsFixed(3)],
        path,
      ];

  /// Starts playing [path] and returns its duration in milliseconds, or `-1`
  /// when playback could not start (ffplay missing, file missing, …).
  Future<int> play(String path, {int startMs = 0, int fallbackDurationMs = 0}) async {
    if (_disposed) return -1;
    await stop();
    final ffplay = toolchain.ffplayPath;
    if (ffplay == null) return -1;
    final file = File(path);
    if (!await file.exists()) return -1;

    var duration = await _probeDuration(path);
    if (duration <= 0) duration = DesktopAudioFormat.wavDurationMs(await _readHead(path)) ?? 0;
    if (duration <= 0) duration = fallbackDurationMs;
    if (duration <= 0) return -1;
    if (startMs < 0) startMs = 0;
    if (startMs >= duration) startMs = 0;

    Process process;
    try {
      final start = launcher ?? (exe, args) => Process.start(exe, args);
      process = await start(ffplay, ffplayArgs(path, startMs: startMs));
    } catch (_) {
      return -1;
    }
    if (_disposed) {
      try {
        process.kill();
      } catch (_) {}
      return -1;
    }
    try {
      process.stdin.close().catchError((_) {});
    } catch (_) {}
    // Drain both pipes with error handlers so ffplay can never block on a
    // full pipe and a closed stream can never surface as an unhandled error.
    try {
      process.stdout.listen((_) {}, onError: (Object _) {}, cancelOnError: false);
      process.stderr.listen((_) {}, onError: (Object _) {}, cancelOnError: false);
    } catch (_) {}
    _process = process;
    _path = path;
    _durationMs = duration;
    _basePositionMs = startMs;
    _watch = Stopwatch()..start();
    unawaited(process.exitCode.then((_) {
      if (identical(_process, process)) {
        _process = null;
        _watch?.stop();
      }
    }, onError: (Object _) {
      if (identical(_process, process)) {
        _process = null;
        _watch?.stop();
      }
    }));
    return duration;
  }

  int get positionMs {
    if (_process == null) return -1;
    final pos = _basePositionMs + (_watch?.elapsedMilliseconds ?? 0);
    return _durationMs > 0 && pos > _durationMs ? _durationMs : pos;
  }

  int get durationMs => _durationMs;

  /// Restarts playback at [positionMs] (waveform scrubbing / karaoke jump).
  Future<int> seek(int positionMs) async {
    final path = _path;
    if (path == null) return -1;
    return play(path, startMs: positionMs < 0 ? 0 : positionMs);
  }

  Future<void> stop() async {
    final process = _process;
    _process = null;
    _watch?.stop();
    _watch = null;
    if (process == null) return;
    try {
      process.kill();
    } catch (_) {}
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
  }

  Future<int> _probeDuration(String path) async {
    final probe = toolchain.ffprobePath;
    if (probe == null) return -1;
    if (probeRunner != null) {
      try {
        return await probeRunner!(probe, ffprobeDurationArgs(path));
      } catch (_) {
        return -1;
      }
    }
    try {
      final res = await Process.run(
        probe,
        ffprobeDurationArgs(path),
        stdoutEncoding: const SystemEncoding(),
        stderrEncoding: const SystemEncoding(),
      ).timeout(const Duration(seconds: 5));
      if (res.exitCode != 0) return -1;
      return parseFfprobeDurationSeconds('${res.stdout}');
    } catch (_) {
      return -1;
    }
  }

  static const List<String> _ffprobeArgsPrefix = [
    '-v',
    'error',
    '-show_entries',
    'format=duration',
    '-of',
    'default=noprint_wrappers=1:nokey=1',
  ];

  static List<String> ffprobeDurationArgs(String path) => [..._ffprobeArgsPrefix, path];

  /// Parses ffprobe's `format=duration` seconds (e.g. `12.345000`) → ms.
  static int parseFfprobeDurationSeconds(String stdout) {
    final trimmed = stdout.trim();
    if (trimmed.isEmpty) return -1;
    final firstLine = trimmed.split('\n').first.trim();
    final seconds = double.tryParse(firstLine);
    if (seconds == null || seconds.isNaN || seconds <= 0) return -1;
    return (seconds * 1000).round();
  }

  Future<Uint8List> _readHead(String path) async {
    RandomAccessFile? raf;
    try {
      raf = await File(path).open();
      final length = await raf.length();
      final size = length < 65536 ? length : 65536;
      return await raf.read(size);
    } catch (_) {
      return Uint8List(0);
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }
}
