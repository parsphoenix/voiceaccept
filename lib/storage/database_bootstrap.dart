import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../system_integration/app_paths.dart';
import '../system_integration/desktop_support.dart';

/// Switches sqflite to the pure-Dart FFI implementation on desktop
/// (Linux / Windows / macOS) where the Android/iOS `sqflite` plugin does not
/// exist. On Android the default native factory is left untouched.
///
/// Call once in `main()` before creating [AppDatabase].
void configureDatabaseForPlatform({DesktopPlatformSupport? support}) {
  final s = support ?? DesktopPlatformSupport.current();
  if (!s.isDesktop) return;
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
}

/// Configures the database factory and creates the app-data directory that
/// holds `voiceaccept.db` on desktop. No-op on Android.
Future<void> prepareDatabaseForPlatform({DesktopPlatformSupport? support}) async {
  final s = support ?? DesktopPlatformSupport.current();
  if (!s.isDesktop) return;
  configureDatabaseForPlatform(support: s);
  await AppPaths.appDataDir();
}
