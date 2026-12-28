import 'dart:io';

import '../system_integration/desktop_support.dart';
import '../system_integration/desktop_tools.dart';
import 'windows_native_mic.dart';

/// One selectable audio input device on desktop.
///
/// [id] is the persisted `desktopMicDeviceId` value and carries a small scheme
/// prefix so [DesktopMicRecorder] knows how to open it:
/// `pulse:<source>` / `alsa:hw:0,0` (Linux), `dshow:<friendly name>` (Windows),
/// `avf:<index>` (macOS).
class AudioInputDevice {
  final String id;
  final String name;
  final bool isDefault;

  const AudioInputDevice({
    required this.id,
    required this.name,
    this.isDefault = false,
  });

  @override
  bool operator ==(Object other) => other is AudioInputDevice && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);

  @override
  String toString() => 'AudioInputDevice($id, $name)';
}

/// Parses OS CLI output into [AudioInputDevice] lists. Pure functions, unit
/// tested; no process is spawned here.
class AudioInputDeviceParser {
  AudioInputDeviceParser._();

  /// Parses `pactl list short sources`:
  /// `1\talsa_input.pci-0000_00_1f.3.analog-stereo\tmodule-alsa-card.c\ts16le 2ch 48000Hz\tSUSPENDED`
  /// Monitor sources (`*.monitor`) are output loops, not microphones → skipped.
  static List<AudioInputDevice> parsePactlSources(String output) {
    final out = <AudioInputDevice>[];
    final seen = <String>{};
    for (final rawLine in output.replaceAll('\r', '\n').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 3) continue;
      final name = parts[1].trim();
      if (name.isEmpty) continue;
      final lower = name.toLowerCase();
      if (lower.endsWith('.monitor')) continue;
      if (name == 'auto_null') continue;
      if (!seen.add(name)) continue;
      final isDefault = lower == 'default' ||
          lower.contains('default') ||
          parts.last.toUpperCase() == 'RUNNING';
      out.add(AudioInputDevice(id: 'pulse:$name', name: _friendlyPulseName(name), isDefault: isDefault));
    }
    // Only one default: prefer the explicit 'default' source.
    if (out.where((d) => d.isDefault).length > 1) {
      final firstDefault = out.indexWhere((d) => d.id == 'pulse:default');
      for (var i = 0; i < out.length; i++) {
        if (i != (firstDefault >= 0 ? firstDefault : out.indexWhere((d) => d.isDefault))) {
          out[i] = AudioInputDevice(id: out[i].id, name: out[i].name, isDefault: false);
        }
      }
    }
    return out;
  }

  static String _friendlyPulseName(String name) {
    // alsa_input.pci-0000_00_1f.3.analog-stereo → Built-in / analog-stereo
    var n = name;
    if (n.startsWith('alsa_input.')) n = n.substring('alsa_input.'.length);
    if (n.startsWith('alsa_output.')) n = n.substring('alsa_output.'.length);
    if (n.startsWith('bluez_input.')) return 'Bluetooth • ${n.substring('bluez_input.'.length)}';
    if (n.startsWith('bluez_source.')) return 'Bluetooth • ${n.substring('bluez_source.'.length)}';
    return n;
  }

  /// Parses `arecord -l`:
  /// `card 0: PCH [HDA Intel PCH], device 0: ALC295 Analog [ALC295 Analog]`
  /// `  Subdevices: 1/1` …
  static List<AudioInputDevice> parseArecordList(String output) {
    final out = <AudioInputDevice>[];
    final re = RegExp(r'^card\s+(\d+):\s+([^\[]+)\[([^\]]+)\],\s+device\s+(\d+):\s+([^\[]+)\[([^\]]+)\]',
        multiLine: true, caseSensitive: false);
    var first = true;
    for (final m in re.allMatches(output)) {
      final card = m.group(1)!;
      final dev = m.group(4)!;
      final cardName = m.group(3)?.trim() ?? m.group(2)?.trim() ?? 'Card $card';
      final devName = m.group(6)?.trim() ?? m.group(5)?.trim() ?? 'Device $dev';
      out.add(AudioInputDevice(
        id: 'alsa:hw:$card,$dev',
        name: '$cardName — $devName',
        isDefault: first,
      ));
      first = false;
    }
    return out;
  }

  /// Parses `ffmpeg -list_devices true -f dshow -i dummy` stderr:
  /// `[dshow @ 0000]   "Microphone (Realtek Audio)" (audio)`.
  static List<AudioInputDevice> parseFfmpegDshow(String output) {
    final out = <AudioInputDevice>[];
    final seen = <String>{};
    final re = RegExp(r'"([^"]+)"\s*\(audio\)', caseSensitive: false);
    var first = true;
    for (final m in re.allMatches(output)) {
      final name = m.group(1)!.trim();
      if (name.isEmpty || !seen.add(name)) continue;
      out.add(AudioInputDevice(id: 'dshow:$name', name: name, isDefault: first));
      first = false;
    }
    return out;
  }

  /// v2.1.0: converts the native Windows `waveInGetDeviceCapsW` list into
  /// selectable devices: a synthetic `winmic:default` (WAVE_MAPPER) entry first,
  /// followed by each real recording device as `winmic:<index>`.
  static List<AudioInputDevice> parseWindowsNative(List<Map<String, Object?>> devices) {
    final out = <AudioInputDevice>[
      const AudioInputDevice(
          id: 'winmic:default', name: 'میکروفن پیش‌فرض ویندوز', isDefault: true),
    ];
    for (final map in devices) {
      final index = (map['index'] as num?)?.toInt();
      final name = (map['name'] ?? '').toString().trim();
      if (index == null || name.isEmpty) continue;
      final id = 'winmic:$index';
      if (out.any((d) => d.id == id)) continue;
      out.add(AudioInputDevice(id: id, name: name));
    }
    return out;
  }

  /// Parses Linux `pactl list short sources` and falls back to ALSA when
  /// nothing useful is reported.
  static List<AudioInputDevice> parseLinux({
    required String pactlOutput,
    required String arecordOutput,
  }) {
    final pulse = parsePactlSources(pactlOutput);
    final alsa = parseArecordList(arecordOutput);
    final out = <AudioInputDevice>[...pulse];
    for (final a in alsa) {
      if (!out.any((d) => d.name == a.name)) out.add(a);
    }
    if (out.isEmpty) return const [];
    // Guarantee exactly one default.
    var seenDefault = false;
    return [
      for (final d in out)
        () {
          final isDef = d.isDefault && !seenDefault;
          if (isDef) seenDefault = true;
          return AudioInputDevice(id: d.id, name: d.name, isDefault: isDef);
        }(),
    ];
  }
}

/// Runs the OS device enumeration CLI tools and returns real input devices.
class AudioInputDeviceEnumerator {
  final DesktopPlatformSupport support;
  final DesktopToolchain toolchain;
  final Future<ProcessResult> Function(String executable, List<String> arguments)? runner;

  AudioInputDeviceEnumerator({
    DesktopPlatformSupport? support,
    DesktopToolchain? toolchain,
    this.runner,
  })  : support = support ?? DesktopPlatformSupport.current(),
        toolchain = toolchain ?? DesktopToolchain.detect();

  Future<ProcessResult> _run(String exe, List<String> args) async {
    final r = runner ?? (String e, List<String> a) => Process.run(e, a);
    try {
      return await r(exe, args);
    } catch (e) {
      return ProcessResult(-1, -1, '', '$e');
    }
  }

  Future<List<AudioInputDevice>> list() async {
    if (support.isLinux) {
      var pactlOut = '';
      var arecordOut = '';
      try {
        final res = await _run('pactl', ['list', 'short', 'sources']);
        if (res.exitCode == 0) pactlOut = res.stdout.toString();
      } catch (_) {}
      final arecord = toolchain.arecordPath;
      if (arecord != null || toolchain.hasArecord) {
        final res = await _run(arecord ?? 'arecord', ['-l']);
        if (res.exitCode == 0) arecordOut = res.stdout.toString();
      }
      return AudioInputDeviceParser.parseLinux(pactlOutput: pactlOut, arecordOutput: arecordOut);
    }
    if (support.isWindows) {
      // v2.1.0: native Win32 waveIn device list (no ffmpeg needed).
      if (runner == null && Platform.isWindows) {
        try {
          final native = await WindowsNativeMicDevices.list();
          if (native.isNotEmpty) {
            return AudioInputDeviceParser.parseWindowsNative(native);
          }
        } catch (_) {}
      }
      final ffmpeg = toolchain.ffmpegPath;
      if (ffmpeg == null) return const [];
      final res = await _run(ffmpeg, [
        '-hide_banner',
        '-list_devices',
        'true',
        '-f',
        'dshow',
        '-i',
        'dummy',
      ]);
      // ffmpeg prints the device list on stderr and exits non-zero for "dummy".
      return AudioInputDeviceParser.parseFfmpegDshow('${res.stderr}\n${res.stdout}');
    }
    if (support.isMacOS) {
      return const [AudioInputDevice(id: 'avf:0', name: 'System default microphone', isDefault: true)];
    }
    return const [];
  }
}
