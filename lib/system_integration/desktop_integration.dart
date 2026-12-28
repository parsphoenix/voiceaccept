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

  /// Parses `Ctrl+Shift+Space`; returns null when invalid (needs ≥1 modifier
  /// and a known key).
  static HotkeySpec? parse(String raw) {
    final tokens = raw
        .trim()
        .split('+')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.length < 2) return null;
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
    return spec.hasModifier ? spec : null;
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

  static Stream<void> get onPillTap => _pillTaps.stream;
  static Stream<void> get onGlobalHotkey => _hotkeys.stream;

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

  static Future<bool> registerHotkey(String hotkey) async {
    ensureHandler();
    try {
      final ok = await channel.invokeMethod<bool>('registerHotkey', {'hotkey': hotkey});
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
