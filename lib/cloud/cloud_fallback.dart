import '../storage/models.dart';

/// Pure helpers for automatic cloud → offline fallback (v1.4.0), extracted so
/// the rule is unit-testable without platform channels.
class CloudFallback {
  CloudFallback._();

  static bool isCloudModel(InstalledModel? m) =>
      m != null && (m.runtime == 'cloud' || m.path.startsWith('cloud://'));

  /// Chooses the offline model to use when a cloud request fails: the last
  /// explicitly selected/used offline model when still installed, otherwise
  /// the first supported local model.
  static InstalledModel? selectOffline(
    List<InstalledModel> models, {
    String? lastOfflineModelId,
  }) {
    final offline = models.where((m) => !isCloudModel(m) && m.supported).toList();
    if (offline.isEmpty) return null;
    for (final m in offline) {
      if (m.id == lastOfflineModelId) return m;
    }
    return offline.first;
  }

  static String noticeFor({
    required String failedCloudName,
    required String reason,
    required String fallbackName,
  }) =>
      'اتصال به سرویس ابری «$failedCloudName» ناموفق بود ($reason). '
      'ضبط از دست نرفت و رونویسی به‌صورت خودکار با موتور آفلاین «$fallbackName» ادامه پیدا می‌کند.';
}
