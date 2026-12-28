import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../system_integration/app_paths.dart';
import '../update/app_version.dart';
import '../update/update_models.dart';
import '../update/update_service.dart';
import 'providers.dart';

/// Service + controller for the in-app updater (v2.0.1).
final updateServiceProvider = Provider<UpdateService>((ref) {
  final support = ref.watch(platformSupportProvider);
  return UpdateService(
    support: support,
    appDataDirProvider: () async {
      // Android: external files dir (FileProvider `documents` path) so the
      // system installer can read the APK through a content:// URI.
      // Desktop: the OS app-data directory (AppPaths.appDataDir).
      try {
        final path = await ref.read(platformBridgeProvider).getAppDocumentsDir();
        if (path != null && path.isNotEmpty) {
          final dir = Directory(path);
          if (!await dir.exists()) await dir.create(recursive: true);
          return dir;
        }
      } catch (_) {}
      return AppPaths.appDataDir();
    },
  );
});

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

class UpdateController extends Notifier<UpdateState> {
  UpdateService get _service => ref.read(updateServiceProvider);

  @override
  UpdateState build() => const UpdateState(currentVersion: AppVersion.version);

  static String _errorText(Object e) {
    if (e is UpdateException) {
      final detail = e.detail ?? '';
      return detail.isEmpty ? e.message : '${e.message} — $detail';
    }
    return '$e';
  }

  /// Loads the cached last check (if fresh) so Settings shows the last known
  /// version immediately, even offline.
  Future<void> loadCached() async {
    try {
      final cached = await _service.loadCached();
      if (cached != null && state.phase == UpdatePhase.idle) {
        state = cached;
      }
    } catch (_) {}
  }

  /// Checks GitHub Releases; never throws — the real error is stored in
  /// [UpdateState.error]. When [silent] is true (startup auto-check) a failure
  /// leaves the previous state untouched instead of showing a red error.
  Future<UpdateState> checkNow({bool silent = false}) async {
    if (state.isBusy) return state;
    state = state.copyWith(phase: UpdatePhase.checking, error: '', message: '');
    try {
      final result = await _service.check(currentVersion: AppVersion.version, previous: state);
      var next = result;
      // Keep an already verified download when it matches the same release.
      if (next.phase == UpdatePhase.available &&
          state.stagedPath != null &&
          state.release?.tagName == next.release?.tagName &&
          state.asset?.name == next.asset?.name) {
        next = next.copyWith(
          phase: UpdatePhase.ready,
          stagedPath: state.stagedPath,
          verifiedSha256: state.verifiedSha256,
          progress: 1.0,
        );
      }
      state = next;
      if (next.phase == UpdatePhase.available && ref.read(settingsProvider).updateAutoApply) {
        // Automatic update (the user asked for it): both the manual check and
        // the silent startup check download, verify and apply when enabled.
        await downloadAndApply();
      }
      return state;
    } catch (e) {
      if (silent) {
        state = state.copyWith(
          phase: state.release == null ? UpdatePhase.idle : state.phase,
          lastCheckedAt: state.lastCheckedAt,
        );
        return state;
      }
      state = state.copyWith(phase: UpdatePhase.failed, error: _errorText(e), message: '');
      return state;
    }
  }

  /// Downloads + verifies + applies the found update. Real errors are kept in
  /// [UpdateState.error] verbatim.
  Future<void> downloadAndApply() async {
    final release = state.release;
    if (release == null) return;
    final asset = state.asset ?? release.assetFor(_service.platformKey);
    if (asset == null) {
      state = state.copyWith(
        phase: UpdatePhase.failed,
        error: 'در ریلیز ${release.tagName} فایلی برای پلتفرم ${_service.platformKey} پیدا نشد.',
      );
      return;
    }
    state = state.copyWith(phase: UpdatePhase.downloading, asset: asset, progress: 0, error: '', message: '');
    try {
      final ready = await _service.downloadAndVerify(
        release,
        asset,
        previous: state,
        currentVersion: AppVersion.version,
        onProgress: (received, total) {
          state = state.copyWith(
            phase: UpdatePhase.downloading,
            asset: asset,
            downloadedBytes: received,
            totalBytes: total,
            progress: total > 0 ? (received / total).clamp(0.0, 1.0) : 0,
          );
        },
      );
      state = ready.copyWith(phase: UpdatePhase.applying);
      await _applyReady(ready);
    } catch (e) {
      state = state.copyWith(phase: UpdatePhase.failed, error: _errorText(e), message: '');
    }
  }

  /// Applies an already downloaded + verified update.
  Future<void> applyNow() async {
    if (state.phase != UpdatePhase.ready) return;
    final ready = state;
    state = state.copyWith(phase: UpdatePhase.applying, error: '');
    await _applyReady(ready);
  }

  Future<void> _applyReady(UpdateState ready) async {
    try {
      final outcome = await _service.apply(ready);
      state = state.copyWith(
        phase: outcome.ok ? UpdatePhase.applied : UpdatePhase.failed,
        message: outcome.message,
        error: outcome.ok ? '' : outcome.message,
      );
    } catch (e) {
      state = state.copyWith(phase: UpdatePhase.failed, error: _errorText(e), message: '');
    }
  }
}
