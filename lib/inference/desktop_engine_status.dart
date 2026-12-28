import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../core/app_exception.dart';
import '../system_integration/desktop_support.dart';
import 'desktop_native_engines.dart';

/// Outcome of probing one desktop engine library.
class EngineProbeResult {
  final bool ok;
  final String detail;

  const EngineProbeResult.ok(this.detail) : ok = true;
  const EngineProbeResult.failed(this.detail) : ok = false;
}

typedef EngineProbe = EngineProbeResult Function(String id, String path);

/// One row of the desktop engine self-check (shown in Settings/About).
class DesktopEngineEntry {
  final String id; // whisper | tinyasr | audiocpp
  final String titleFa;
  final String? path;
  final bool filePresent;
  final bool loaded;
  final String detail;

  const DesktopEngineEntry({
    required this.id,
    required this.titleFa,
    required this.path,
    required this.filePresent,
    required this.loaded,
    required this.detail,
  });

  bool get active => filePresent && loaded;
}

class DesktopEngineSelfCheckResult {
  final List<DesktopEngineEntry> entries;
  final DateTime checkedAt;

  const DesktopEngineSelfCheckResult({required this.entries, required this.checkedAt});

  DesktopEngineEntry entry(String id) =>
      entries.firstWhere((e) => e.id == id, orElse: () => DesktopEngineEntry(
            id: id,
            titleFa: id,
            path: null,
            filePresent: false,
            loaded: false,
            detail: 'بررسی نشده',
          ));

  bool get whisperActive => entry('whisper').active;
  bool get tinyAsrActive => entry('tinyasr').active;
  bool get audioCppActive => entry('audiocpp').active;

  List<String> get logLines => [
        for (final e in entries)
          'engine ${e.id}: ${e.filePresent ? (e.loaded ? 'LOADED' : 'LOAD FAILED') : 'MISSING'}'
              '${e.path != null ? ' (${e.path})' : ''}${e.detail.isEmpty ? '' : ' — ${e.detail}'}',
      ];

  String get summaryFa => [
        'whisper.cpp: ${whisperActive ? 'فعال' : 'غیرفعال'}',
        'TinyASR: ${tinyAsrActive ? 'فعال' : 'غیرفعال'}',
        'audio.cpp: ${audioCppActive ? 'فعال' : 'غیرفعال'}',
      ].join(' · ');
}

typedef _FnString = Pointer<Utf8> Function();
typedef _FnStringDart = Pointer<Utf8> Function();
typedef _FnVersionInt = Int32 Function();
typedef _FnVersionIntDart = int Function();
typedef _FnVersionString = Pointer<Utf8> Function();
typedef _FnVersionStringDart = Pointer<Utf8> Function();

/// v2.0.1 desktop engine self-check.
///
/// v2.0.0 only checked that the library *file* existed; the released Windows
/// ZIP in fact lacked `voicewhisper.dll` and `voicetinyasr.dll` (their CI
/// builds failed silently) and the app fell back without telling anyone. This
/// check opens each library with `DynamicLibrary.open`, resolves the symbols
/// the app actually calls, and asks the library for its version / system info,
/// so the user can SEE in Settings → About whether TinyASR (or whisper.cpp /
/// audio.cpp) is really active, with the real error text when it is not.
class DesktopEngineSelfCheck {
  DesktopEngineSelfCheck._();

  static Future<DesktopEngineSelfCheckResult> run({
    DesktopEngineLibraries? libraries,
    String? executablePath,
    String? platformOverride,
    FileExistsCheck? exists,
    EngineProbe? probe,
    void Function(String message)? onLog,
  }) async {
    // v2.0.2: yield to the event loop FIRST. In v2.0.1 this method had no
    // await before the native probes, so calling it ran DynamicLibrary.open +
    // va_*_version/system_info synchronously on the caller's isolate task. If
    // the caller awaited it before the first Flutter frame (v2.0.1 main.dart
    // did, before runApp), a slow/hanging/crashing native library could block
    // or kill the app before the Windows runner ever called Show().
    await Future<void>.delayed(Duration.zero);
    final libs = libraries ?? DesktopEngineLibraries.detect(
      executablePath: executablePath,
      platformOverride: platformOverride,
      exists: exists,
    );
    final check = probe ?? _defaultProbe;
    final entries = <DesktopEngineEntry>[];

    Future<void> evaluate(String id, String titleFa, String? path) async {
      if (path == null) {
        entries.add(DesktopEngineEntry(
          id: id,
          titleFa: titleFa,
          path: null,
          filePresent: false,
          loaded: false,
          detail: 'کتابخانه در کنار فایل اجرایی پیدا نشد',
        ));
        return;
      }
      // One engine per event-loop turn: even if a DLL/SO load takes seconds,
      // the UI isolate keeps processing frames in between.
      await Future<void>.delayed(Duration.zero);
      // v2.0.3: log BEFORE opening the library, so if DynamicLibrary.open
      // crashes natively (e.g. illegal instruction on an old CPU) startup.log
      // names the exact engine and path that was being probed.
      onLog?.call('self-check: probing $id at $path');
      EngineProbeResult result;
      try {
        result = check(id, path);
      } catch (e) {
        result = EngineProbeResult.failed('$e');
      }
      onLog?.call(
        'self-check: $id -> ${result.ok ? 'LOADED' : 'FAILED'}'
        '${result.detail.isEmpty ? '' : ' — ${_short(result.detail)}'}',
      );
      entries.add(DesktopEngineEntry(
        id: id,
        titleFa: titleFa,
        path: path,
        filePresent: true,
        loaded: result.ok,
        detail: result.detail,
      ));
    }

    await evaluate('whisper', 'whisper.cpp (FFI)', libs.whisperLib);
    await evaluate('tinyasr', 'TinyASR (FFI)', libs.tinyAsrLib);
    await evaluate('audiocpp', 'audio.cpp (FFI)', libs.audioCppLib);
    return DesktopEngineSelfCheckResult(entries: entries, checkedAt: DateTime.now());
  }

  static EngineProbeResult _defaultProbe(String id, String path) {
    try {
      final lib = DynamicLibrary.open(path);
      if (id == 'whisper') {
        lib.lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>(
          'va_whisper_init',
        );
        lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>,
                Pointer<Utf8>, Int32, Int32, Float, Int32, Int32),
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, Pointer<Utf8>, int, int,
                double, int, int)>('va_whisper_transcribe_json');
        lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('va_whisper_free');
        var info = '';
        try {
          final fn = lib.lookupFunction<_FnString, _FnStringDart>('va_whisper_system_info');
          final ptr = fn();
          if (ptr != nullptr) info = ptr.toDartString();
        } catch (_) {}
        return EngineProbeResult.ok(info.isEmpty ? 'بارگذاری شد' : 'بارگذاری شد — ${_short(info)}');
      }
      if (id == 'tinyasr') {
        lib.lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, int)>('va_tinyasr_init');
        lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Int32),
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, int)>(
          'va_tinyasr_transcribe_json',
        );
        lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('va_tinyasr_free');
        var version = '';
        try {
          final fn = lib.lookupFunction<_FnVersionInt, _FnVersionIntDart>('va_tinyasr_version');
          version = fn().toString();
        } catch (_) {}
        return EngineProbeResult.ok(version.isEmpty ? 'بارگذاری شد' : 'بارگذاری شد — نسخهٔ API $version');
      }
      if (id == 'audiocpp') {
        lib.lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Int32), Pointer<Void> Function(Pointer<Utf8>, int)>(
          'va_audiocpp_init',
        );
        lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Int32, Pointer<Utf8>, Int32),
            Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int, Pointer<Utf8>, int)>(
          'va_audiocpp_transcribe_json',
        );
        lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('va_audiocpp_free');
        var version = '';
        try {
          final fn = lib.lookupFunction<_FnVersionString, _FnVersionStringDart>('va_audiocpp_version');
          final ptr = fn();
          if (ptr != nullptr) version = ptr.toDartString();
        } catch (_) {}
        return EngineProbeResult.ok(version.isEmpty ? 'بارگذاری شد' : 'بارگذاری شد — نسخهٔ $version');
      }
      return const EngineProbeResult.failed('موتور ناشناس');
    } catch (e) {
      return EngineProbeResult.failed('$e');
    }
  }

  static String _short(String s) {
    final line = s.replaceAll('\n', ' ').trim();
    return line.length > 160 ? '${line.substring(0, 160)}…' : line;
  }
}

/// Human-readable list for the About dialog on desktop.
String describeDesktopEngineSelfCheck(DesktopEngineSelfCheckResult result) {
  final buf = StringBuffer();
  for (final e in result.entries) {
    buf.writeln('${e.active ? '✅' : '⚠️'} ${e.titleFa}: '
        '${e.filePresent ? (e.loaded ? 'فعال' : 'بارگذاری نشد') : 'بسته‌بندی نشده'}'
        '${e.detail.isEmpty ? '' : ' — ${e.detail}'}');
  }
  return buf.toString().trim();
}

/// Small guard used by startup code so self-check failures never crash the app.
Future<DesktopEngineSelfCheckResult?> safeDesktopEngineSelfCheck({
  void Function(String message)? onLog,
}) async {
  try {
    if (!DesktopPlatformSupport.current().isDesktop) return null;
    // v2.0.2: never start probing in the same task as the caller.
    await Future<void>.delayed(Duration.zero);
    return await DesktopEngineSelfCheck.run(onLog: onLog);
  } catch (_) {
    return null;
  }
}

/// v2.0.2: Schedules the desktop engine self-check strictly AFTER the first
/// Flutter frame (plus a short delay), never before `runApp()`.
///
/// The Windows runner only calls `Show()` on the first frame callback, so any
/// synchronous work before that frame keeps the window hidden. In v2.0.1 main()
/// started the native probe before `runApp()` (and the async function body ran
/// synchronously up to its first await — there was none), which is the likely
/// cause of the user's «loading cursor for 2–3 s, then no window» report.
///
/// v2.0.3: the runner now shows the window immediately (no longer waiting for
/// the frame callback) and main.dart uses a 1.5 s safety delay so the window
/// is fully on screen before any native library is opened.
void scheduleDesktopEngineSelfCheckAfterFirstFrame({
  required void Function(void Function(Duration duration) callback) addPostFrameCallback,
  required Future<DesktopEngineSelfCheckResult?> Function() selfCheck,
  required void Function(DesktopEngineSelfCheckResult? result) onResult,
  void Function(Object error, StackTrace stack)? onError,
  Duration delay = const Duration(milliseconds: 300),
}) {
  addPostFrameCallback((duration) {
    Future<void>.delayed(delay, () async {
      try {
        final result = await selfCheck();
        onResult(result);
      } catch (e, st) {
        onError?.call(e, st);
      }
    });
  });
}

/// Throws a clear Persian error when TinyASR is requested without its library.
Never throwEngineMissing(String engineFa) {
  throw AppException('موتور $engineFa در این ساخت دسکتاپ بسته‌بندی نشده است.');
}
