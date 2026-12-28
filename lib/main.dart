import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'inference/desktop_engine_status.dart';
import 'storage/database.dart';
import 'storage/database_bootstrap.dart';
import 'storage/history_audio_store.dart';
import 'storage/history_retention.dart';
import 'storage/models.dart';
import 'storage/repositories.dart';
import 'system_integration/desktop_integration.dart';
import 'system_integration/desktop_support.dart';
import 'system_integration/startup_log.dart';
import 'ui/app_shell.dart';
import 'ui/providers.dart';

Future<void> main() async {
  // v2.0.2: best-effort startup log (never throws) — first thing on every run.
  // Windows: %APPDATA%\VoiceAccept\startup.log · Linux: ~/.local/share/VoiceAccept/startup.log
  StartupLog.beginRun();
  StartupLog.log('main() start');
  WidgetsFlutterBinding.ensureInitialized();
  StartupLog.log('WidgetsFlutterBinding initialized');

  // Desktop (Linux/Windows/macOS): activate sqflite_common_ffi and create the
  // OS app-data directory. Android keeps the native sqflite plugin untouched.
  StartupLog.log('prepareDatabaseForPlatform: begin');
  try {
    await prepareDatabaseForPlatform().timeout(const Duration(seconds: 5));
    StartupLog.log('prepareDatabaseForPlatform: done');
  } catch (e, st) {
    StartupLog.logError('prepareDatabaseForPlatform failed', e, st);
  }

  final db = AppDatabase();
  final repo = SettingsRepository(db);
  AppSettings settings = const AppSettings();
  StartupLog.log('repo.load: begin');
  try {
    // First launch (no saved settings yet): show the simple 3-step onboarding.
    // Bounded by a timeout so a hung SQLite open can never leave the app
    // without a window (the runner shows the window on the first frame only).
    settings = await (() async {
      final saved = await repo.hasSaved();
      final loaded = await repo.load();
      return saved ? loaded : const AppSettings().copyWith(tutorialDone: false);
    })()
        .timeout(const Duration(seconds: 8));
    StartupLog.log('repo.load: done (tutorialDone=${settings.tutorialDone})');
  } catch (e, st) {
    StartupLog.logError('repo.load failed; using default settings', e, st);
    settings = const AppSettings();
  }

  // v2.0.0: time-based history retention runs non-blocking on every startup
  // (only when enabled; safe default target = audio files only).
  if (settings.retentionEnabled) {
    StartupLog.log('history retention: scheduled');
    unawaited(
      HistoryRetentionService(
        repo: TranscriptionRepository(db),
        audioStore: HistoryAudioStore(),
      )
          .run(
            enabled: settings.retentionEnabled,
            retentionDays: settings.retentionDays,
            retentionTarget: settings.retentionTarget,
            retentionSkipPinned: settings.retentionSkipPinned,
          )
          .catchError((Object e, StackTrace st) {
        StartupLog.logError('history retention failed', e, st);
        return RetentionRunResult.nothing;
      }),
    );
  }

  StartupLog.log('runApp: calling');
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(settings),
      ],
      child: const VoiceAcceptApp(),
    ),
  );
  StartupLog.log('runApp: returned');

  // v2.0.2: never touch native engine libraries before the first frame.
  // v2.0.3: the Windows runner now shows the window IMMEDIATELY (in OnCreate
  // and right after window.Create, plus via the `showWindow` channel call
  // below) instead of waiting for the engine's first-frame callback, which
  // never fired on the user's Windows 10 laptop.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    StartupLog.log('first frame rendered (post-frame callback)');
    if (DesktopPlatformSupport.current().isDesktop) {
      unawaited(DesktopNativeBridge.showWindow().then((visible) {
        StartupLog.log('showWindow (native channel): ${visible ? 'visible' : 'not handled'}');
      }));
    }
  });
  scheduleDesktopEngineSelfCheckAfterFirstFrame(
    addPostFrameCallback: (cb) => WidgetsBinding.instance.addPostFrameCallback(cb),
    selfCheck: () => safeDesktopEngineSelfCheck(onLog: StartupLog.log),
    // v2.0.3: 1.5 s safety delay so the window is fully on screen before any
    // native engine DLL/SO is opened (and startup.log names the exact probe).
    delay: const Duration(milliseconds: 1500),
    onResult: (result) {
      if (result == null) {
        StartupLog.log('desktop engine self-check: skipped (not desktop)');
        return;
      }
      for (final line in result.logLines) {
        StartupLog.log('self-check: $line');
        debugPrint('[VoiceAccept] $line');
      }
      StartupLog.log('desktop engine self-check: ${result.summaryFa}');
    },
    onError: (e, st) {
      StartupLog.logError('desktop engine self-check failed', e, st);
    },
  );
}
