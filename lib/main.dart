import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'storage/database.dart';
import 'storage/database_bootstrap.dart';
import 'storage/history_audio_store.dart';
import 'storage/history_retention.dart';
import 'storage/models.dart';
import 'storage/repositories.dart';
import 'ui/app_shell.dart';
import 'ui/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Desktop (Linux/Windows/macOS): activate sqflite_common_ffi and create the
  // OS app-data directory. Android keeps the native sqflite plugin untouched.
  await prepareDatabaseForPlatform();
  final db = AppDatabase();
  final repo = SettingsRepository(db);
  AppSettings settings;
  try {
    final saved = await repo.hasSaved();
    final loaded = await repo.load();
    // First launch (no saved settings yet): show the simple 3-step onboarding.
    settings = saved ? loaded : const AppSettings().copyWith(tutorialDone: false);
  } catch (_) {
    settings = const AppSettings();
  }
  // v2.0.0: time-based history retention runs non-blocking on every startup
  // (only when enabled; safe default target = audio files only).
  if (settings.retentionEnabled) {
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
          .catchError((_) => RetentionRunResult.nothing),
    );
  }
  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        initialSettingsProvider.overrideWithValue(settings),
      ],
      child: const VoiceAcceptApp(),
    ),
  );
}
