import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import '../system_integration/startup_log.dart';
import 'audio_capture.dart';
import 'windows_native_mic.dart';

/// Converts raw 16-bit signed little-endian mono PCM bytes into 50 ms
/// [AudioCapturePacket]s (800 samples at 16 kHz) — identical packet size and
/// RMS definition to the Android `AudioCaptureHandler`.
///
/// v2.0.1: [add] is total — it never throws on empty, odd or malformed input
/// (the CLI recorder stdout can deliver a truncated/garbled chunk when the
/// process is killed mid-write). Any unexpected error drops the pending
/// buffer and returns an empty list instead of crashing the isolate.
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
    try {
      _pending.add(bytes);
      final all = _pending.takeBytes();
      if (all.isEmpty) return const [];
      final completeBytes = all.length - (all.length % 2);
      final usableSamples = completeBytes ~/ 2;
      final packetCount = usableSamples ~/ chunkSamples;
      final out = <AudioCapturePacket>[];
      if (packetCount > 0) {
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
      } else {
        _pending.add(all);
      }
      return out;
    } catch (_) {
      // Malformed / partial buffer: drop it and keep the stream alive.
      try {
        _pending.clear();
      } catch (_) {}
      return const [];
    }
  }

  /// Emits whatever partial chunk is left (used on stop so the tail of the
  /// recording is not lost). Returns null when nothing is buffered.
  AudioCapturePacket? flush() {
    try {
      final all = _pending.takeBytes();
      if (all.isEmpty) return null;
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
    } catch (_) {
      try {
        _pending.clear();
      } catch (_) {}
      return null;
    }
  }

  void reset() {
    try {
      _pending.clear();
    } catch (_) {}
    _sequence = 0;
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
/// - Windows: `ffmpeg -nostdin -f dshow -i audio="<first audio input>" … -f s16le -`;
///   the device name is discovered with `ffmpeg -list_devices true -f dshow`.
/// - macOS: `ffmpeg -f avfoundation -i :0 … -f s16le -` (best effort).
///
/// v2.0.1 crash hardening: every failure of the recorder process (exit code,
/// stream error, garbage stdout, missing device, start/stop races) is turned
/// into a single [AudioCaptureException] event on [packets] and an honest
/// Persian message — the app never lets an unhandled asynchronous error escape
/// and never touches a process handle from a previous run.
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
  bool _disposed = false;

  /// v2.1.0: native Windows `waveIn` recorder (no ffmpeg needed).
  WindowsNativeMicRecorder? _native;
  StreamSubscription<AudioCapturePacket>? _nativeSub;

  /// Monotonic run id: an exit callback from a previous (stopped) process
  /// must never mutate the state of a newer recording session.
  int _runId = 0;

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
  bool get isDisposed => _disposed;
  Stream<AudioCapturePacket> get packets => _packets.stream;

  /// Argument list for the raw s16le microphone stream (exposed for tests).
  ///
  /// `-nostdin` is essential: without it ffmpeg reads the (never-closed) stdin
  /// pipe and can stop or misbehave on Windows.
  static List<String> ffmpegCaptureArgs({
    required String inputFormat,
    String? inputDevice,
    int sampleRate = 16000,
  }) =>
      [
        '-hide_banner',
        '-nostdin',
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
      if (selected.startsWith('winmic:')) {
        throw AudioCaptureException(
          'پل میکروفن بومی ویندوز در این نسخه در دسترس نیست؛ میکروفن دیگری انتخاب کنید یا برنامه را دوباره باز کنید.',
        );
      }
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

  void _emitPacket(AudioCapturePacket packet) {
    if (_disposed || _packets.isClosed) return;
    try {
      _packets.add(packet);
    } catch (_) {}
  }

  void _emitError(Object error) {
    if (_disposed || _packets.isClosed) return;
    try {
      _packets.addError(error is AudioCaptureException ? error : AudioCaptureException('$error'));
    } catch (_) {}
  }

  Future<void> start({int sampleRate = 16000}) async {
    if (_disposed) {
      throw AudioCaptureException('ضبط‌کنندهٔ میکروفن بسته شده است؛ برنامه را دوباره باز کنید.');
    }
    if (_running) return;
    if (!enabled) {
      throw AudioCaptureException(
        'میکروفن دسکتاپ در تنظیمات غیرفعال شده است؛ برای فعال‌سازی به تنظیمات ← دسکتاپ بروید.',
      );
    }

    // v2.1.0 / v2.1.1: on Windows live capture is native (Win32 waveIn) — no
    // ffmpeg required. The default device (`winmic:default` / empty) and every
    // `winmic:<index>` device use the native bridge exclusively: when it fails
    // the real, specific error (no device / access denied / busy) is reported
    // and logged to startup.log — never a misleading "ffmpeg is required"
    // message. ffmpeg (dshow) is only used when the user explicitly selected a
    // `dshow:...` device.
    if (support.isWindows && Platform.isWindows && processLauncher == null) {
      final selected = deviceId?.trim() ?? '';
      if (selected.isEmpty || selected.startsWith('winmic:')) {
        final native = WindowsNativeMicRecorder(
          sampleRate: sampleRate,
          deviceId: selected.isEmpty ? 'winmic:default' : selected,
        );
        try {
          await native.start();
        } catch (e) {
          final message = e is AudioCaptureException ? e.message : '$e';
          StartupLog.log('mic: Windows native capture failed: $message');
          throw AudioCaptureException(message);
        }
        if (_disposed) {
          await native.dispose();
          return;
        }
        final nativeRunId = ++_runId;
        _native = native;
        _running = true;
        _packetizer = null;
        _nativeSub = native.packets.listen(
          _emitPacket,
          onError: (Object error) {
            if (nativeRunId == _runId && _running) _handleNativeFailure(nativeRunId, error);
          },
          cancelOnError: false,
        );
        return;
      }
    }

    final DesktopMicCommand command;
    try {
      command = await resolveCommand(sampleRate: sampleRate);
    } on AudioCaptureException {
      rethrow;
    } catch (e) {
      throw AudioCaptureException('آماده‌سازی ضبط‌کنندهٔ میکروفن ناموفق بود: $e');
    }
    if (_running) return; // re-entrant start while resolving the device
    final launcher = processLauncher ?? (exe, args) => Process.start(exe, args);
    Process process;
    try {
      process = await launcher(command.executable, command.arguments);
    } catch (e) {
      throw AudioCaptureException('اجرای ضبط‌کنندهٔ میکروفن ناموفق بود: $e');
    }
    if (_disposed) {
      try {
        process.kill();
      } catch (_) {}
      return;
    }
    final runId = ++_runId;
    _process = process;
    _running = true;
    _packetizer = Pcm16Packetizer(sampleRate: sampleRate);
    // ffmpeg must never block on stdin (the pipe stays open in Dart).
    try {
      process.stdin.close().catchError((_) {});
    } catch (_) {}

    final stderrTail = <int>[];
    try {
      _stdoutSub = process.stdout.listen(
        (bytes) {
          if (runId != _runId || _disposed) return;
          final packetizer = _packetizer;
          if (packetizer == null) return;
          final packets = packetizer.add(bytes);
          for (final packet in packets) {
            _emitPacket(packet);
          }
        },
        onError: (Object error) {
          // A broken pipe must never become an unhandled async error.
          if (runId == _runId) _handleProcessFailure(runId, -1, 'stream error: $error', stderrTail);
        },
        cancelOnError: false,
      );
      _stderrSub = process.stderr.listen(
        (bytes) {
          if (runId != _runId) return;
          stderrTail.addAll(bytes);
          if (stderrTail.length > 4096) {
            stderrTail.removeRange(0, stderrTail.length - 4096);
          }
        },
        onError: (Object _) {},
        cancelOnError: false,
      );
    } catch (e) {
      _running = false;
      _process = null;
      _packetizer = null;
      try {
        process.kill();
      } catch (_) {}
      throw AudioCaptureException('اتصال به خروجی ضبط‌کنندهٔ میکروفن ناموفق بود: $e');
    }

    unawaited(_watchExit(process, runId, stderrTail));
  }

  Future<void> _watchExit(Process process, int runId, List<int> stderrTail) async {
    int code;
    try {
      code = await process.exitCode;
    } catch (e) {
      if (runId == _runId) _handleProcessFailure(runId, -1, 'exit error: $e', stderrTail);
      return;
    }
    if (runId != _runId) return; // stale process from an earlier session
    if (!_running) return;
    _handleProcessFailure(runId, code, null, stderrTail);
  }

  /// Called when the CLI recorder exits unexpectedly or its pipe breaks.
  /// Updates state once per run and emits exactly one error event.
  void _handleProcessFailure(int runId, int code, String? detail, List<int> stderrTail) {
    if (runId != _runId || !_running) return;
    _running = false;
    final proc = _process;
    _process = null;
    _packetizer = null;
    if (proc != null) {
      try {
        proc.kill();
      } catch (_) {}
    }
    final tail = detail ?? String.fromCharCodes(stderrTail).trim();
    final lines = tail
        .replaceAll('\r', '\n')
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map((l) => l.trim())
        .toList()
        .reversed
        .take(3)
        .toList()
        .reversed
        .join(' | ');
    final short = lines.length > 220 ? lines.substring(lines.length - 220) : lines;
    final codeText = code >= 0 ? 'کد $code' : 'قطع جریان';
    _emitError(AudioCaptureException(
      'ضبط‌کنندهٔ میکروفن متوقف شد ($codeText)${short.isEmpty ? '' : ': $short'}',
    ));
    unawaited(_cancelSubscriptions());
  }

  void _handleNativeFailure(int runId, Object error) {
    if (runId != _runId || !_running) return;
    _running = false;
    final native = _native;
    _native = null;
    final sub = _nativeSub;
    _nativeSub = null;
    unawaited(sub?.cancel());
    if (native != null) unawaited(native.dispose().then((_) {}, onError: (_) {}));
    _emitError(AudioCaptureException(
        error is AudioCaptureException ? error.message : 'جریان میکروفن ویندوز قطع شد: $error'));
  }

  Future<void> _cancelSubscriptions() async {
    final out = _stdoutSub;
    final err = _stderrSub;
    _stdoutSub = null;
    _stderrSub = null;
    try {
      await out?.cancel();
    } catch (_) {}
    try {
      await err?.cancel();
    } catch (_) {}
  }

  Future<void> stop() async {
    _runId++;
    final native = _native;
    final nativeSub = _nativeSub;
    _native = null;
    _nativeSub = null;
    if (!_running && _process == null && native == null) return;
    _running = false;
    if (native != null) {
      try {
        await nativeSub?.cancel();
      } catch (_) {}
      try {
        await native.dispose();
      } catch (_) {}
    }
    final process = _process;
    _process = null;
    final tail = _packetizer?.flush();
    if (tail != null) _emitPacket(tail);
    _packetizer = null;
    await _cancelSubscriptions();
    if (process != null) {
      try {
        process.kill();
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

  /// Stops the recorder and closes [packets]. Safe to call more than once.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    try {
      if (!_packets.isClosed) await _packets.close();
    } catch (_) {}
  }
}

/// Asks ffmpeg for DirectShow audio input devices on Windows and returns the
/// name of the first one.
class WindowsAudioDeviceProbe {
  WindowsAudioDeviceProbe._();

  /// Parses ffmpeg's list_devices output, e.g.
  /// `[dshow @ 0000]   "Microphone (Realtek Audio)" (audio)`.
  static String? parseFirstAudioDevice(String output) {
    if (output.isEmpty) return null;
    try {
      // ffmpeg prints the friendly device name followed by (audio); the
      // `Alternative name "..."` lines describe the same device and are ignored.
      final re = RegExp(r'"([^"]+)"\s*\(audio\)', caseSensitive: false);
      final match = re.firstMatch(output);
      final name = match?.group(1)?.trim();
      return (name == null || name.isEmpty) ? null : name;
    } catch (_) {
      return null;
    }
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
        '-nostdin',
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
    StreamSubscription<List<int>>? errSub;
    StreamSubscription<List<int>>? outSub;
    try {
      try {
        process.stdin.close().catchError((_) {});
      } catch (_) {}
      errSub = process.stderr.listen(
        (d) => chunks.add(d),
        onError: (Object _) {},
        cancelOnError: false,
      );
      outSub = process.stdout.listen(
        (d) => chunks.add(d),
        onError: (Object _) {},
        cancelOnError: false,
      );
      try {
        await process.exitCode.timeout(const Duration(seconds: 6));
      } catch (_) {
        try {
          process.kill();
        } catch (_) {}
      }
      await errSub.cancel();
      await outSub.cancel();
      final text = String.fromCharCodes(chunks.expand((e) => e));
      return parseFirstAudioDevice(text);
    } catch (_) {
      try {
        await errSub?.cancel();
      } catch (_) {}
      try {
        await outSub?.cancel();
      } catch (_) {}
      return null;
    }
  }
}
