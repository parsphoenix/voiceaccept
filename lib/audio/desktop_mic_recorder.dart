import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import 'audio_capture.dart';

/// Converts raw 16-bit signed little-endian mono PCM bytes into 50 ms
/// [AudioCapturePacket]s (800 samples at 16 kHz) — identical packet size and
/// RMS definition to the Android `AudioCaptureHandler`.
class Pcm16Packetizer {
  final int sampleRate;
  final int chunkSamples;

  final BytesBuilder _pending = BytesBuilder(copy: false);
  int _sequence = 0;

  Pcm16Packetizer({this.sampleRate = 16000, int? chunkSamples})
      : chunkSamples = chunkSamples ?? (sampleRate ~/ 20); // 50 ms

  int get sequence => _sequence;

  /// Feeds [bytes] and returns every complete packet produced. A trailing odd
  /// byte is kept for the next call. A final partial chunk smaller than
  /// [chunkSamples] stays buffered until [flush] is called.
  List<AudioCapturePacket> add(List<int> bytes) {
    if (bytes.isEmpty) return const [];
    _pending.add(bytes);
    final all = _pending.takeBytes();
    final completeBytes = all.length - (all.length % 2);
    final usableSamples = completeBytes ~/ 2;
    final packetCount = usableSamples ~/ chunkSamples;
    final out = <AudioCapturePacket>[];
    final data = ByteData.sublistView(all, 0, completeBytes);
    for (var p = 0; p < packetCount; p++) {
      final baseSample = p * chunkSamples;
      final samples = Float32List(chunkSamples);
      var sumSq = 0.0;
      for (var i = 0; i < chunkSamples; i++) {
        final v = data.getInt16((baseSample + i) * 2, Endian.little) / 32768.0;
        samples[i] = v;
        sumSq += v * v;
      }
      _sequence++;
      out.add(AudioCapturePacket(
        samples: samples,
        rms: math.sqrt(sumSq / chunkSamples),
        sequence: _sequence,
      ));
    }
    final consumedBytes = packetCount * chunkSamples * 2;
    if (consumedBytes < all.length) {
      _pending.add(all.sublist(consumedBytes));
    }
    return out;
  }

  /// Emits whatever partial chunk is left (used on stop so the tail of the
  /// recording is not lost). Returns null when nothing is buffered.
  AudioCapturePacket? flush() {
    final all = _pending.takeBytes();
    final completeBytes = all.length - (all.length % 2);
    final usableSamples = completeBytes ~/ 2;
    if (usableSamples == 0) return null;
    final data = ByteData.sublistView(all, 0, completeBytes);
    final samples = Float32List(usableSamples);
    var sumSq = 0.0;
    for (var i = 0; i < usableSamples; i++) {
      final v = data.getInt16(i * 2, Endian.little) / 32768.0;
      samples[i] = v;
      sumSq += v * v;
    }
    _sequence++;
    return AudioCapturePacket(
      samples: samples,
      rms: math.sqrt(sumSq / usableSamples),
      sequence: _sequence,
    );
  }
}

class DesktopMicCommand {
  final String executable;
  final List<String> arguments;

  const DesktopMicCommand(this.executable, this.arguments);
}

/// Live microphone capture on desktop using an external CLI recorder:
///
/// - Linux: `arecord -q -t raw -f S16_LE -c 1 -r 16000 -` (ALSA) when
///   installed, otherwise `ffmpeg -f pulse -i default … -f s16le -`
///   (works with PulseAudio and PipeWire's pulse compatibility).
/// - Windows: `ffmpeg -f dshow -i audio="<first audio input>" … -f s16le -`;
///   the device name is discovered with `ffmpeg -list_devices true -f dshow`.
/// - macOS: `ffmpeg -f avfoundation -i :0 … -f s16le -` (best effort).
///
/// When neither tool is installed, [start] throws an [AudioCaptureException]
/// with an honest Persian explanation — the app never crashes.
class DesktopMicRecorder {
  final DesktopPlatformSupport support;
  final DesktopToolchain toolchain;
  final Future<Process> Function(String executable, List<String> arguments)? processLauncher;
  final String? windowsDeviceOverride;

  /// v2.0.0: selected microphone device id (`desktopMicDeviceId`), e.g.
  /// `pulse:alsa_input…`, `alsa:hw:0,0`, `dshow:Microphone (…)`, `avf:0`.
  final String? deviceId;

  /// v2.0.0: master switch (`desktopMicEnabled`). When false, [start] fails
  /// with a clear Persian message instead of opening the device.
  final bool enabled;

  final StreamController<AudioCapturePacket> _packets =
      StreamController<AudioCapturePacket>.broadcast();
  Pcm16Packetizer? _packetizer;
  StreamSubscription<List<int>>? _stdoutSub;
  StreamSubscription<List<int>>? _stderrSub;
  Process? _process;
  bool _running = false;

  DesktopMicRecorder({
    DesktopPlatformSupport? support,
    DesktopToolchain? toolchain,
    this.processLauncher,
    this.windowsDeviceOverride,
    this.deviceId,
    this.enabled = true,
  })  : support = support ?? DesktopPlatformSupport.current(),
        toolchain = toolchain ?? DesktopToolchain.detect();

  bool get isRunning => _running;
  Stream<AudioCapturePacket> get packets => _packets.stream;

  /// Argument list for the raw s16le microphone stream (exposed for tests).
  static List<String> ffmpegCaptureArgs({
    required String inputFormat,
    String? inputDevice,
    int sampleRate = 16000,
  }) =>
      [
        '-hide_banner',
        '-loglevel',
        'error',
        '-f',
        inputFormat,
        if (inputFormat == 'dshow' && inputDevice != null && !inputDevice.startsWith('audio='))
          ...['-i', 'audio=$inputDevice']
        else if (inputDevice != null)
          ...['-i', inputDevice]
        else
          ...['-i', 'default'],
        '-ac',
        '1',
        '-ar',
        '$sampleRate',
        '-f',
        's16le',
        '-',
      ];

  /// Resolves the recorder command, or throws a clear Persian error.
  Future<DesktopMicCommand> resolveCommand({int sampleRate = 16000}) async {
    if (!enabled) {
      throw AudioCaptureException(
        'میکروفن دسکتاپ در تنظیمات غیرفعال شده است؛ برای فعال‌سازی به تنظیمات ← دسکتاپ بروید.',
      );
    }
    final selected = deviceId?.trim() ?? '';
    if (support.isLinux) {
      final arecord = toolchain.arecordPath;
      final ffmpeg = toolchain.ffmpegPath;
      if (selected.isNotEmpty) {
        if (selected.startsWith('pulse:')) {
          final source = selected.substring('pulse:'.length).trim();
          if (ffmpeg != null && source.isNotEmpty) {
            return DesktopMicCommand(
              ffmpeg,
              ffmpegCaptureArgs(inputFormat: 'pulse', inputDevice: source, sampleRate: sampleRate),
            );
          }
        } else if (selected.startsWith('alsa:')) {
          final dev = selected.substring('alsa:'.length).trim();
          if (arecord != null && dev.isNotEmpty) {
            return DesktopMicCommand(arecord, [
              '-q',
              '-D',
              dev,
              '-t',
              'raw',
              '-f',
              'S16_LE',
              '-c',
              '1',
              '-r',
              '$sampleRate',
              '-',
            ]);
          }
          if (ffmpeg != null && dev.isNotEmpty) {
            return DesktopMicCommand(
              ffmpeg,
              ffmpegCaptureArgs(inputFormat: 'alsa', inputDevice: dev, sampleRate: sampleRate),
            );
          }
        } else if (arecord != null) {
          // Raw ALSA device name typed by the user (e.g. hw:1,0 or plughw:0).
          return DesktopMicCommand(arecord, [
            '-q',
            '-D',
            selected,
            '-t',
            'raw',
            '-f',
            'S16_LE',
            '-c',
            '1',
            '-r',
            '$sampleRate',
            '-',
          ]);
        }
      }
      if (arecord != null) {
        return DesktopMicCommand(arecord, [
          '-q',
          '-t',
          'raw',
          '-f',
          'S16_LE',
          '-c',
          '1',
          '-r',
          '$sampleRate',
          '-',
        ]);
      }
      if (ffmpeg != null) {
        return DesktopMicCommand(
          ffmpeg,
          ffmpegCaptureArgs(inputFormat: 'pulse', sampleRate: sampleRate),
        );
      }
      throw AudioCaptureException(
        'ضبط زندهٔ میکروفن روی لینوکس به arecord (بستهٔ alsa-utils) یا ffmpeg نیاز دارد؛ '
        'یکی را نصب کنید (مثلاً sudo apt install alsa-utils) یا از حالت «فایل» استفاده کنید.',
      );
    }
    if (support.isWindows) {
      final ffmpeg = toolchain.ffmpegPath;
      if (ffmpeg == null) {
        throw AudioCaptureException(
          'ضبط زندهٔ میکروفن روی ویندوز به ffmpeg نیاز دارد؛ آن را نصب کنید '
          '(مثلاً winget install Gyan.FFmpeg) یا از حالت «فایل» یا مدل ابری استفاده کنید.',
        );
      }
      String? device;
      if (selected.startsWith('dshow:')) {
        device = selected.substring('dshow:'.length).trim();
      } else if (selected.isNotEmpty) {
        device = selected;
      }
      device ??= windowsDeviceOverride ??
          await WindowsAudioDeviceProbe.firstAudioInput(ffmpeg, launcher: processLauncher);
      if (device == null || device.isEmpty) {
        throw AudioCaptureException(
          'هیچ دستگاه ورودی صدایی در ویندوز پیدا نشد؛ در تنظیمات ویندوز یک میکروفن متصل و فعال کنید.',
        );
      }
      return DesktopMicCommand(
        ffmpeg,
        ffmpegCaptureArgs(inputFormat: 'dshow', inputDevice: 'audio=$device', sampleRate: sampleRate),
      );
    }
    if (support.isMacOS) {
      final ffmpeg = toolchain.ffmpegPath;
      if (ffmpeg == null) {
        throw AudioCaptureException(
          'ضبط زندهٔ میکروفن روی مک به ffmpeg نیاز دارد (brew install ffmpeg) یا از حالت «فایل» استفاده کنید.',
        );
      }
      final avfDevice = selected.startsWith('avf:') ? selected.substring('avf:'.length) : (selected.isEmpty ? ':0' : selected);
      return DesktopMicCommand(
        ffmpeg,
        ffmpegCaptureArgs(inputFormat: 'avfoundation', inputDevice: avfDevice, sampleRate: sampleRate),
      );
    }
    throw AudioCaptureException('ضبط زندهٔ میکروفن فقط روی اندروید، لینوکس، ویندوز و مک فعال است.');
  }

  Future<void> start({int sampleRate = 16000}) async {
    if (_running) return;
    final command = await resolveCommand(sampleRate: sampleRate);
    final launcher = processLauncher ?? (exe, args) => Process.start(exe, args);
    Process process;
    try {
      process = await launcher(command.executable, command.arguments);
    } catch (e) {
      throw AudioCaptureException('اجرای ضبط‌کنندهٔ میکروفن ناموفق بود: $e');
    }
    _process = process;
    _running = true;
    _packetizer = Pcm16Packetizer(sampleRate: sampleRate);
    final stderrTail = <int>[];
    _stdoutSub = process.stdout.listen((bytes) {
      final packetizer = _packetizer;
      if (packetizer == null) return;
      for (final packet in packetizer.add(bytes)) {
        if (!_packets.isClosed) _packets.add(packet);
      }
    });
    _stderrSub = process.stderr.listen((bytes) {
      stderrTail.addAll(bytes);
      if (stderrTail.length > 4096) {
        stderrTail.removeRange(0, stderrTail.length - 4096);
      }
    });
    unawaited(process.exitCode.then((code) {
      if (!_running) return;
      // The recorder exited on its own (device busy, no Pulse server, …).
      _running = false;
      _process = null;
      final tail = String.fromCharCodes(stderrTail).trim();
      if (!_packets.isClosed) {
        _packets.addError(AudioCaptureException(
          'ضبط‌کنندهٔ میکروفن متوقف شد (کد $code)${tail.isEmpty ? '' : ': ${_shortTail(tail)}'}',
        ));
      }
    }));
  }

  Future<void> stop() async {
    if (!_running && _process == null) return;
    _running = false;
    final process = _process;
    _process = null;
    final tail = _packetizer?.flush();
    if (tail != null && !_packets.isClosed) _packets.add(tail);
    _packetizer = null;
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    if (process != null) {
      try {
        process.kill(ProcessSignal.sigterm);
      } catch (_) {}
      try {
        await process.exitCode.timeout(const Duration(seconds: 2));
      } catch (_) {
        try {
          process.kill(ProcessSignal.sigkill);
        } catch (_) {}
      }
    }
  }

  Future<void> dispose() async {
    await stop();
    await _packets.close();
  }

  static String _shortTail(String s) {
    final line = s.replaceAll('\r', '\n').split('\n').where((l) => l.trim().isNotEmpty).join(' | ');
    return line.length > 220 ? line.substring(line.length - 220) : line;
  }
}

/// Asks ffmpeg for DirectShow audio input devices on Windows and returns the
/// name of the first one.
class WindowsAudioDeviceProbe {
  WindowsAudioDeviceProbe._();

  /// Parses ffmpeg's list_devices output, e.g.
  /// `[dshow @ 0000]   "Microphone (Realtek Audio)" (audio)`.
  static String? parseFirstAudioDevice(String output) {
    final re = RegExp(r'"([^"]+)"\s*\(audio\)', caseSensitive: false);
    final match = re.firstMatch(output);
    final name = match?.group(1)?.trim();
    return (name == null || name.isEmpty) ? null : name;
  }

  static Future<String?> firstAudioInput(
    String ffmpegPath, {
    Future<Process> Function(String executable, List<String> arguments)? launcher,
  }) async {
    Process process;
    try {
      final start = launcher ?? (exe, args) => Process.start(exe, args);
      process = await start(ffmpegPath, [
        '-hide_banner',
        '-list_devices',
        'true',
        '-f',
        'dshow',
        '-i',
        'dummy',
      ]);
    } catch (_) {
      return null;
    }
    final chunks = <List<int>>[];
    final sub = process.stderr.listen((d) => chunks.add(d));
    try {
      await process.exitCode.timeout(const Duration(seconds: 6));
    } catch (_) {
      try {
        process.kill();
      } catch (_) {}
    }
    await sub.cancel();
    return parseFirstAudioDevice(String.fromCharCodes(chunks.expand((e) => e)));
  }
}
