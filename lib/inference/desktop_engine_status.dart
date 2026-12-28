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
  }) async {
    final libs = libraries ?? DesktopEngineLibraries.detect(
      executablePath: executablePath,
      platformOverride: platformOverride,
      exists: exists,
    );
    final check = probe ?? _defaultProbe;
    final entries = <DesktopEngineEntry>[];

    void evaluate(String id, String titleFa, String? path) {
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
      EngineProbeResult result;
      try {
        result = check(id, path);
      } catch (e) {
        result = EngineProbeResult.failed('$e');
      }
      entries.add(DesktopEngineEntry(
        id: id,
        titleFa: titleFa,
        path: path,
        filePresent: true,
        loaded: result.ok,
        detail: result.detail,
      ));
    }

    evaluate('whisper', 'whisper.cpp (FFI)', libs.whisperLib);
    evaluate('tinyasr', 'TinyASR (FFI)', libs.tinyAsrLib);
    evaluate('audiocpp', 'audio.cpp (FFI)', libs.audioCppLib);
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
Future<DesktopEngineSelfCheckResult?> safeDesktopEngineSelfCheck() async {
  try {
    if (!DesktopPlatformSupport.current().isDesktop) return null;
    return await DesktopEngineSelfCheck.run();
  } catch (_) {
    return null;
  }
}

/// Throws a clear Persian error when TinyASR is requested without its library.
Never throwEngineMissing(String engineFa) {
  throw AppException('موتور $engineFa در این ساخت دسکتاپ بسته‌بندی نشده است.');
}
