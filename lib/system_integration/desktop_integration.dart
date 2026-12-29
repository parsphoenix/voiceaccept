import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/env_compat.dart';

/// Parsed desktop global hotkey (`Ctrl+Shift+Space` style).
class HotkeySpec {
  final bool ctrl;
  final bool shift;
  final bool alt;
  final bool meta;
  final String key; // upper-case key name, e.g. SPACE, A, F9

  const HotkeySpec({
    this.ctrl = false,
    this.shift = false,
    this.alt = false,
    this.meta = false,
    required this.key,
  });

  @override
  String toString() {
    final parts = <String>[
      if (ctrl) 'Ctrl',
      if (shift) 'Shift',
      if (alt) 'Alt',
      if (meta) 'Win',
      _titleCase(key),
    ];
    return parts.join('+');
  }

  static String _titleCase(String s) {
    if (s.isEmpty) return s;
    if (s.length == 1) return s.toUpperCase();
    return s[0].toUpperCase() + s.substring(1).toLowerCase();
  }

  bool get hasModifier => ctrl || shift || alt || meta;

  /// F1–F12 keys may be used alone (`F9`), while letters/digits/space/Enter/Tab
  /// still need at least one modifier (Ctrl/Shift/Alt/Win).
  static bool isFunctionKey(String key) => RegExp(r'^F([1-9]|1[0-2])$').hasMatch(key.toUpperCase());

  /// Parses `Ctrl+Shift+Space` (or `F9`); returns null when invalid (needs
  /// ≥1 modifier or a function key, and a known key).
  static HotkeySpec? parse(String raw) {
    final tokens = raw
        .trim()
        .split('+')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return null;
    var ctrl = false, shift = false, alt = false, meta = false;
    String? key;
    for (final token in tokens) {
      final lower = token.toLowerCase();
      if (lower == 'ctrl' || lower == 'control' || lower == 'ctl') {
        ctrl = true;
      } else if (lower == 'shift') {
        shift = true;
      } else if (lower == 'alt' || lower == 'option') {
        alt = true;
      } else if (lower == 'win' || lower == 'super' || lower == 'meta' || lower == 'cmd') {
        meta = true;
      } else {
        if (key != null) return null; // two non-modifier keys
        final parsedKey = _normalizeKey(token);
        if (parsedKey == null) return null;
        key = parsedKey;
      }
    }
    if (key == null) return null;
    final spec = HotkeySpec(ctrl: ctrl, shift: shift, alt: alt, meta: meta, key: key);
    return (spec.hasModifier || isFunctionKey(key)) ? spec : null;
  }

  /// v2.1.0: maps a Flutter [LogicalKeyboardKey] pressed in the hotkey recorder
  /// to a hotkey key token (`Space`, `Enter`, `Tab`, `F9`, `A`, `1`), or null
  /// for keys that cannot be part of a global hotkey.
  static String? keyTokenFromLogical(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return 'SPACE';
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) return 'ENTER';
    if (key == LogicalKeyboardKey.tab) return 'TAB';
    final label = key.keyLabel.trim().toUpperCase();
    if (RegExp(r'^F([1-9]|1[0-2])$').hasMatch(label)) return label;
    if (RegExp(r'^[A-Z0-9]$').hasMatch(label)) return label;
    return null;
  }

  /// Builds a validated [HotkeySpec] from the modifiers/key captured by the
  /// recorder UI, or null when the combination is not a safe global hotkey.
  static HotkeySpec? fromRecorded({
    required bool ctrl,
    required bool shift,
    required bool alt,
    required bool meta,
    required String? keyName,
  }) {
    if (keyName == null || keyName.trim().isEmpty) return null;
    final normalized = _normalizeKey(keyName.trim());
    if (normalized == null) return null;
    final spec = HotkeySpec(ctrl: ctrl, shift: shift, alt: alt, meta: meta, key: normalized);
    return (spec.hasModifier || isFunctionKey(normalized)) ? spec : null;
  }

  static String? _normalizeKey(String token) {
    final upper = token.toUpperCase();
    if (upper == 'SPACEBAR' || upper == 'SPACE') return 'SPACE';
    if (upper == 'ENTER' || upper == 'RETURN') return 'ENTER';
    if (upper == 'TAB') return 'TAB';
    if (RegExp(r'^F([1-9]|1[0-2])$').hasMatch(upper)) return upper;
    if (RegExp(r'^[A-Z0-9]$').hasMatch(upper)) return upper;
    return null;
  }
}

/// File-based IPC trigger so Wayland (and any desktop) users can bind any OS
/// shortcut to `voiceaccept --toggle-dictation`.
///
/// The second instance writes a token to [filePath] and exits; the primary
/// instance polls the file's modification time.
class ToggleTriggerFile {
  final File file;

  ToggleTriggerFile(this.file);

  Future<void> signal({String? token}) async {
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(token ?? DateTime.now().microsecondsSinceEpoch.toString(), flush: true);
    } catch (_) {}
  }

  Future<DateTime?> lastModified() async {
    try {
      if (!await file.exists()) return null;
      return (await file.stat()).modified;
    } catch (_) {
      return null;
    }
  }
}

/// Polls a [ToggleTriggerFile] and fires [onTrigger] whenever its mtime changes.
class ToggleTriggerWatcher {
  final ToggleTriggerFile trigger;
  final Duration interval;
  final void Function() onTrigger;

  Timer? _timer;
  DateTime? _lastSeen;

  ToggleTriggerWatcher({
    required this.trigger,
    required this.onTrigger,
    this.interval = const Duration(milliseconds: 500),
  });

  Future<void> start() async {
    _lastSeen = await trigger.lastModified();
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => checkNow());
  }

  /// Public for tests.
  Future<bool> checkNow() async {
    final modified = await trigger.lastModified();
    if (modified != null && (_lastSeen == null || modified.isAfter(_lastSeen!))) {
      _lastSeen = modified;
      onTrigger();
      return true;
    }
    if (modified != null) _lastSeen = modified;
    return false;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Native desktop bridge to the runner's MethodChannel
/// `com.parsgrand.voiceaccept/desktop` (Linux GTK runner / Windows Win32 runner).
///
/// - Native floating pill: `pillShow` / `pillHide` / `pillUpdate`
/// - Global hotkey: `registerHotkey` / `unregisterHotkey`
/// - Windows text injection: `injectText` (SendInput / clipboard paste)
/// - Windows shortcut (COM IShellLinkW — no PowerShell): `createShortcut` /
///   `removeShortcut`
/// - Incoming callbacks: `onPillTap`, `onGlobalHotkey`
class DesktopNativeBridge {
  static const MethodChannel channel = MethodChannel('com.parsgrand.voiceaccept/desktop');

  static bool _handlerInstalled = false;
  static final StreamController<void> _pillTaps = StreamController<void>.broadcast();
  static final StreamController<void> _hotkeys = StreamController<void>.broadcast();
  static final StreamController<void> _hotkeyUps = StreamController<void>.broadcast();
  static final StreamController<void> _trayToggles = StreamController<void>.broadcast();
  static final StreamController<String> _trayLanguages = StreamController<String>.broadcast();
  static final StreamController<void> _openSettings = StreamController<void>.broadcast();
  static final StreamController<void> _trayCopied = StreamController<void>.broadcast();

  static Stream<void> get onPillTap => _pillTaps.stream;
  static Stream<void> get onGlobalHotkey => _hotkeys.stream;
  static Stream<void> get onGlobalHotkeyUp => _hotkeyUps.stream;
  static Stream<void> get onTrayToggle => _trayToggles.stream;
  static Stream<String> get onTrayLanguage => _trayLanguages.stream;
  static Stream<void> get onOpenSettings => _openSettings.stream;
  static Stream<void> get onTrayCopied => _trayCopied.stream;

  static void ensureHandler() {
    if (_handlerInstalled) return;
    _handlerInstalled = true;
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onPillTap':
          _pillTaps.add(null);
          break;
        case 'onGlobalHotkey':
          _hotkeys.add(null);
          break;
        case 'onGlobalHotkeyUp':
          _hotkeyUps.add(null);
          break;
        case 'onTrayToggle':
          _trayToggles.add(null);
          break;
        case 'onTrayLanguage':
          _trayLanguages.add((call.arguments ?? 'auto').toString());
          break;
        case 'onOpenSettings':
          _openSettings.add(null);
          break;
        case 'onTrayCopied':
          _trayCopied.add(null);
          break;
      }
      return null;
    });
  }

  /// v2.0.3: asks the native runner to show, repaint and focus the main
  /// window. The Windows runner already shows the window immediately after
  /// `window.Create` (and again in `OnCreate`); this is a guaranteed third
  /// path from the first Flutter post-frame callback for hosts where the
  /// engine's native first-frame callback never fires. Returns `false` on
  /// platforms/hosts without a native `showWindow` handler.
  static Future<bool> showWindow() async {
    try {
      final ok = await channel.invokeMethod<bool>('showWindow');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> pillShow({double level = 0, String state = 'idle'}) async {
    ensureHandler();
    try {
      final ok = await channel.invokeMethod<bool>('pillShow', {'level': level, 'state': state});
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> pillUpdate({required double level, required String state}) async {
    ensureHandler();
    try {
      await channel.invokeMethod('pillUpdate', {
        'level': level.clamp(0.0, 1.0),
        'state': state,
      });
    } on MissingPluginException {
      // no native pill on this host
    } catch (_) {}
  }

  static Future<void> pillHide() async {
    try {
      await channel.invokeMethod('pillHide');
    } on MissingPluginException {
      // no native pill
    } catch (_) {}
  }

  static Future<bool> registerHotkey(String hotkey, {String mode = 'toggle'}) async {
    ensureHandler();
    try {
      final ok = await channel.invokeMethod<bool>('registerHotkey', {
        'hotkey': hotkey,
        'mode': mode,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> unregisterHotkey() async {
    try {
      await channel.invokeMethod('unregisterHotkey');
    } on MissingPluginException {
      // no native hotkey
    } catch (_) {}
  }

  /// v2.1.0: Windows native audio file decode through Windows Media Foundation.
  /// Returns `{ok, samples (Uint8List float32 LE), sampleRate, durationMs,
  /// decoder}` or `{ok: false, error}` when the bridge is unavailable/fails.
  static Future<Map<String, Object?>> decodeAudioNative(String path) async {
    try {
      final map = await channel.invokeMethod<Map>('decodeAudioFile', {'path': path});
      if (map == null) return {'ok': false, 'error': 'empty_result'};
      return map.cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'error': 'native_unavailable'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message ?? e.code};
    } catch (e) {
      return {'ok': false, 'error': '$e'};
    }
  }

  /// v2.1.0: Windows native file picker (GetOpenFileNameW with audio filter).
  static Future<Map<String, Object?>?> pickFileNative({String kind = 'audio'}) async {
    try {
      final map = await channel.invokeMethod<Map>('pickFile', {'kind': kind});
      if (map == null) return null;
      return map.cast<String, Object?>();
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// v2.1.0: native Windows microphone capture (waveIn).
  static Future<List<Map<String, Object?>>> micListDevices() async {
    try {
      final list = await channel.invokeMethod<List>('micListDevices');
      if (list == null) return const [];
      return [
        for (final item in list)
          if (item is Map) item.cast<String, Object?>(),
      ];
    } on MissingPluginException {
      return const [];
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> micStart({String deviceId = 'winmic:default', int sampleRate = 16000}) async {
    try {
      final ok = await channel.invokeMethod<bool>('micStart', {
        'device': deviceId,
        'sampleRate': sampleRate,
      });
      return ok ?? false;
    } on MissingPluginException {
      rethrow;
    } on PlatformException catch (e) {
      throw PlatformException(code: e.code, message: e.message ?? e.code, details: e.details);
    }
  }

  static Future<void> micStop() async {
    try {
      await channel.invokeMethod('micStop');
    } on MissingPluginException {
      // no native mic on this host
    } catch (_) {}
  }

  /// v2.1.1: native microphone diagnostics for the last `micStart` attempt
  /// (device count, error key, MMRESULT code/name). Empty on older runners.
  static Future<Map<String, Object?>> micDiagnostics() async {
    try {
      final map = await channel.invokeMethod<Map>('micDiagnostics');
      if (map == null) return const {};
      return map.cast<String, Object?>();
    } on MissingPluginException {
      return const {};
    } catch (_) {
      return const {};
    }
  }

  /// v2.1.0: Windows HKCU Run startup entry (`setStartup` / `getStartup`).
  static Future<Map<String, Object?>> setStartup(bool enabled) async {
    try {
      final map = await channel.invokeMethod<Map>('setStartup', {'enabled': enabled});
      return (map ?? const {}).cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'message': 'native_unavailable'};
    } catch (e) {
      return {'ok': false, 'message': '$e'};
    }
  }

  static Future<String> getStartup() async {
    try {
      final path = await channel.invokeMethod<String>('getStartup');
      return path ?? '';
    } on MissingPluginException {
      return '';
    } catch (_) {
      return '';
    }
  }

  /// v2.1.0: system tray icon state (`idle` | `recording`) + menu sync.
  static Future<void> setTrayState(String state) async {
    try {
      await channel.invokeMethod('setTrayState', {'state': state});
    } on MissingPluginException {
      // no tray on this host
    } catch (_) {}
  }

  static Future<void> setLastText(String text) async {
    try {
      await channel.invokeMethod('setLastText', {'text': text});
    } on MissingPluginException {
      // no tray on this host
    } catch (_) {}
  }

  /// [language] is the AppSettings `languageMode` value: `auto`, `codeSwitch`,
  /// `persian` or `english`; the native tray maps anything else to `auto`.
  static Future<void> setTrayLanguage(String language) async {
    try {
      await channel.invokeMethod('setTrayLanguage', {'language': language});
    } on MissingPluginException {
      // no tray on this host
    } catch (_) {}
  }

  static Future<Map<String, Object?>> createShortcut({
    required String executablePath,
    String? iconPath,
    bool includeDesktop = true,
    bool includeStartMenu = true,
  }) async {
    try {
      final map = await channel.invokeMethod<Map>('createShortcut', {
        'executablePath': executablePath,
        if (iconPath != null) 'iconPath': iconPath,
        'includeDesktop': includeDesktop,
        'includeStartMenu': includeStartMenu,
      });
      return (map ?? const {}).cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'message': 'پل بومی ویندوز در دسترس نیست'};
    } catch (e) {
      return {'ok': false, 'message': '$e'};
    }
  }

  static Future<Map<String, Object?>> removeShortcut({
    bool includeDesktop = true,
    bool includeStartMenu = true,
  }) async {
    try {
      final map = await channel.invokeMethod<Map>('removeShortcut', {
        'includeDesktop': includeDesktop,
        'includeStartMenu': includeStartMenu,
      });
      return (map ?? const {}).cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'message': 'پل بومی ویندوز در دسترس نیست'};
    } catch (e) {
      return {'ok': false, 'message': '$e'};
    }
  }

  /// Windows-only native text injection (Win32 SendInput unicode typing with
  /// clipboard + Ctrl+V fallback). Returns `{ok, method, message}`.
  static Future<Map<String, Object?>> injectTextNative(String text, {String mode = 'auto'}) async {
    try {
      final map = await channel.invokeMethod<Map>('injectText', {
        'text': text,
        'mode': mode,
      });
      return (map ?? const {}).cast<String, Object?>();
    } on MissingPluginException {
      return {'ok': false, 'method': 'none', 'message': 'native_unavailable'};
    } catch (e) {
      return {'ok': false, 'method': 'none', 'message': '$e'};
    }
  }
}

/// Default toggle trigger file location (OS app-data directory or temp).
Future<ToggleTriggerFile> defaultToggleTriggerFile() async {
  String base;
  if (Platform.isWindows) {
    base = EnvCompat.nonEmpty('APPDATA') ??
        EnvCompat.nonEmpty('TEMP') ??
        EnvCompat.nonEmpty('TMP') ??
        Directory.systemTemp.path;
  } else if (Platform.isMacOS) {
    final home = EnvCompat.nonEmpty('HOME');
    base = home != null ? p.join(home, 'Library', 'Application Support') : Directory.systemTemp.path;
  } else {
    final xdg = EnvCompat.nonEmpty('XDG_RUNTIME_DIR');
    base = xdg ?? EnvCompat.nonEmpty('HOME') ?? Directory.systemTemp.path;
  }
  return ToggleTriggerFile(File(p.join(base, 'voiceaccept_toggle.trigger')));
}

/// Formats a 0..1 RMS level for the native pill bar.
double pillLevelFromRms(double rms) {
  final normalized = rms <= 0 ? 0.0 : (rms * 18.0).clamp(0.0, 1.0);
  return normalized;
}


/// Pure mapping from the dictation state to the native pill state string
/// (v2.0.1, unit tested): `listening`, `paused`, `transcribing`, `done` or
/// `hidden`. `done` is shown briefly after a desktop-started dictation that
/// produced text so the user can tell recording → transcribing → done apart.
String desktopPillStateFor({
  required String status,
  bool paused = false,
  bool startedByDesktop = false,
  bool hasError = false,
  bool hasText = false,
}) {
  if (status == 'listening' || status == 'loadingModel') {
    return paused ? 'paused' : 'listening';
  }
  if (status == 'transcribing') return 'transcribing';
  if (status == 'idle' && startedByDesktop && hasText && !hasError) return 'done';
  return 'hidden';
}

/// v2.1.0: default capsule auto-hide duration in seconds (10 s) and clamping
/// helper shared by the settings screen and the desktop dictation link.
const int kDefaultDesktopPillAutoHideSeconds = 10;

int desktopPillAutoHideSecondsOrDefault(int? value) {
  if (value == null) return kDefaultDesktopPillAutoHideSeconds;
  return value.clamp(1, 300);
}

/// v2.1.0: incremental live typing helper for the «همزمان / زنده‌زنده» mode.
///
/// It only returns the newly appended suffix when [current] starts with
/// [previous], so provisional rewrites never duplicate text in the target app.
class LiveTextDelta {
  LiveTextDelta._();

  /// Appended delta between [previous] and [current], or an empty string when
  /// nothing safe can be appended (shorter text, or a rewrite of earlier words).
  static String deltaFor({required String previous, required String current}) {
    if (current.isEmpty) return '';
    if (previous.isEmpty) return current;
    if (current.length <= previous.length) return '';
    if (!current.startsWith(previous)) return '';
    return current.substring(previous.length);
  }

  /// Delta for the final committed transcript after live typing. Returns the
  /// still-missing suffix when [finalText] extends what was already typed; when
  /// nothing was typed live yet returns the whole final text.
  static String finalDelta({required String previous, required String finalText}) {
    final target = finalText.trim();
    if (target.isEmpty) return '';
    if (previous.trim().isEmpty) return target;
    if (target == previous.trim()) return '';
    if (target.startsWith(previous.trim())) {
      return target.substring(previous.trim().length).trim();
    }
    // The final transcript differs from the live provisional text (rewrite).
    // Appending a suffix that was never typed is safe only when the clean
    // prefix already matches; otherwise do not inject duplicate words.
    return '';
  }
}
