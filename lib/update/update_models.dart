import 'dart:convert';

import 'semver.dart';

class UpdateException implements Exception {
  final String message;
  final String? detail;

  const UpdateException(this.message, {this.detail});

  @override
  String toString() => detail == null || detail!.isEmpty ? message : '$message — $detail';
}

/// One downloadable file of a GitHub release.
class ReleaseAsset {
  final String name;
  final int sizeBytes;
  final String downloadUrl;

  const ReleaseAsset({required this.name, required this.sizeBytes, required this.downloadUrl});

  static ReleaseAsset? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = (json['name'] ?? '').toString();
    final url = (json['browser_download_url'] ?? '').toString();
    if (name.isEmpty || url.isEmpty) return null;
    final size = (json['size'] as num?)?.toInt() ?? 0;
    return ReleaseAsset(name: name, sizeBytes: size < 0 ? 0 : size, downloadUrl: url);
  }

  Map<String, Object?> toJson() => {
        'name': name,
        'size': sizeBytes,
        'browser_download_url': downloadUrl,
      };
}

/// Parsed GitHub release (`/releases/latest`).
class ReleaseInfo {
  final String tagName;
  final String name;
  final String notes;
  final DateTime? publishedAt;
  final List<ReleaseAsset> assets;

  const ReleaseInfo({
    required this.tagName,
    this.name = '',
    this.notes = '',
    this.publishedAt,
    this.assets = const [],
  });

  SemVer? get version => SemVer.parse(tagName);

  ReleaseAsset? get checksumsAsset {
    for (final a in assets) {
      if (a.name.toUpperCase() == 'SHA256SUMS.TXT' || a.name.toUpperCase() == 'SHA256SUMS') return a;
    }
    return null;
  }

  /// Picks the right asset for [platformKey] (`android` | `windows` | `linux`).
  ReleaseAsset? assetFor(String platformKey) => UpdateAssetSelector.select(assets, platformKey);

  static ReleaseInfo? fromJson(Map<String, Object?> json) {
    // GitHub's /releases/latest returns the release object itself; some cached
    // shapes wrap it in `release`, so accept both.
    final map = json['release'] is Map ? (json['release'] as Map).cast<String, Object?>() : json;
    final tag = (map['tag_name'] ?? '').toString().trim();
    if (tag.isEmpty) return null;
    final assets = <ReleaseAsset>[];
    final rawAssets = map['assets'];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        final asset = ReleaseAsset.fromJson(item);
        if (asset != null) assets.add(asset);
      }
    }
    DateTime? published;
    final rawDate = (map['published_at'] ?? '').toString();
    if (rawDate.isNotEmpty) published = DateTime.tryParse(rawDate);
    return ReleaseInfo(
      tagName: tag,
      name: (map['name'] ?? '').toString(),
      notes: (map['body'] ?? '').toString(),
      publishedAt: published,
      assets: assets,
    );
  }

  Map<String, Object?> toJson() => {
        'tag_name': tagName,
        'name': name,
        'body': notes,
        'published_at': publishedAt?.toUtc().toIso8601String(),
        'assets': [for (final a in assets) a.toJson()],
      };
}

/// Chooses the release asset for a platform, tolerating both naming schemes
/// already used in the repo:
///   - tagged:   `VoiceAccept-v2.0.1-windows-x64.zip`
///   - legacy:   `VoiceAccept-windows-x64.zip`, `VoiceAccept-release.apk`
///   - Android:  `VoiceAccept-v2.0.1-release.apk`, `VoiceAccept-v2.0.1.apk`
class UpdateAssetSelector {
  UpdateAssetSelector._();

  static ReleaseAsset? select(List<ReleaseAsset> assets, String platformKey, {String? version}) {
    final candidates = assets.where((a) {
      final n = a.name.toLowerCase();
      return !n.endsWith('.txt') && !n.endsWith('.sha256') && !n.endsWith('.sig');
    }).toList();
    String? matchTagged(String platformSuffix) {
      if (version == null || version.isEmpty) return null;
      final wanted = 'voiceaccept-v$version-${platformSuffix.toLowerCase()}';
      for (final a in candidates) {
        if (a.name.toLowerCase() == wanted) return a.name;
      }
      return null;
    }

    ReleaseAsset? pickFirst(bool Function(String lower) test, {String? exact}) {
      if (exact != null) {
        for (final a in candidates) {
          if (a.name.toLowerCase() == exact.toLowerCase()) return a;
        }
      }
      // Prefer versioned names over legacy ones, then the largest (release
      // build is bigger than a debug/universal variant).
      final matches = candidates.where((a) => test(a.name.toLowerCase())).toList();
      if (matches.isEmpty) return null;
      matches.sort((a, b) {
        final av = a.name.toLowerCase().contains('-v') ? 0 : 1;
        final bv = b.name.toLowerCase().contains('-v') ? 0 : 1;
        if (av != bv) return av.compareTo(bv);
        return b.sizeBytes.compareTo(a.sizeBytes);
      });
      return matches.first;
    }

    switch (platformKey) {
      case 'windows':
        final exact = matchTagged('windows-x64.zip');
        return pickFirst((n) => n.endsWith('.zip') && n.contains('windows'), exact: exact);
      case 'linux':
        final exact = matchTagged('linux-x64.tar.gz');
        return pickFirst((n) => n.endsWith('.tar.gz') && n.contains('linux'), exact: exact);
      case 'android':
        final exact = matchTagged('release.apk');
        final legacy = pickFirst((n) => n.endsWith('.apk') && !n.contains('debug'), exact: exact);
        if (legacy != null) return legacy;
        final any = pickFirst((n) => n.endsWith('.apk'), exact: exact);
        return any;
      default:
        return null;
    }
  }

  static String platformKey({required String operatingSystem}) {
    if (operatingSystem == 'windows') return 'windows';
    if (operatingSystem == 'linux') return 'linux';
    if (operatingSystem == 'android') return 'android';
    return operatingSystem;
  }
}

/// Parsed `SHA256SUMS.txt` (GNU coreutils `sha256sum` format):
/// `0123…abcd  VoiceAccept-v2.0.1-windows-x64.zip` (two spaces or ` *`).
class ChecksumManifest {
  final Map<String, String> byName;

  const ChecksumManifest(this.byName);

  static final RegExp _line = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$');

  static ChecksumManifest? parse(String text) {
    final map = <String, String>{};
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final m = _line.firstMatch(line);
      if (m == null) continue;
      final hash = m.group(1)!.toLowerCase();
      var name = m.group(2)!.trim();
      // Some tools write `./name` or a full path — keep the basename.
      final slash = name.lastIndexOf('/');
      if (slash >= 0) name = name.substring(slash + 1);
      final backslash = name.lastIndexOf('\\');
      if (backslash >= 0) name = name.substring(backslash + 1);
      map[name.toLowerCase()] = hash;
    }
    if (map.isEmpty) return null;
    return ChecksumManifest(map);
  }

  String? hashFor(String assetName) {
    var name = assetName.trim();
    final slash = name.lastIndexOf('/');
    if (slash >= 0) name = name.substring(slash + 1);
    final backslash = name.lastIndexOf('\\');
    if (backslash >= 0) name = name.substring(backslash + 1);
    return byName[name.toLowerCase()];
  }
}

/// Checks a computed SHA-256 against the published checksum. Returns `true`
/// only on an exact (case-insensitive) 64-hex match; throws otherwise with an
/// honest message that includes both hashes (never a silent success).
class UpdateVerifier {
  UpdateVerifier._();

  static bool verifySha256({
    required String assetName,
    required String? expected,
    required String actual,
  }) {
    final actualNorm = actual.trim().toLowerCase();
    if (expected == null || expected.trim().isEmpty) {
      throw UpdateException(
        'فایل SHA256SUMS.txt ریلیز نام «$assetName» را ندارد؛ برای امنیت، به‌روزرسانی اعمال نشد.',
        detail: 'hash محاسبه‌شده: $actualNorm',
      );
    }
    final expectedNorm = expected.trim().toLowerCase();
    if (expectedNorm != actualNorm) {
      throw UpdateException(
        'SHA-256 فایل دانلودشده با SHA256SUMS.txt ریلیز مطابقت ندارد؛ فایل حذف شد و به‌روزرسانی اعمال نشد.',
        detail: 'انتظار: $expectedNorm — محاسبه‌شده: $actualNorm',
      );
    }
    return true;
  }
}

enum UpdatePhase {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,
  applying,
  applied,
  failed,
}

/// State of the in-app updater (shown in the Settings «به‌روزرسانی» card).
class UpdateState {
  final UpdatePhase phase;
  final String currentVersion;
  final ReleaseInfo? release;
  final ReleaseAsset? asset;
  final double progress; // 0..1 while downloading
  final int downloadedBytes;
  final int totalBytes;
  final String? verifiedSha256;
  final String? stagedPath;
  final String message;
  final String error;
  final DateTime? lastCheckedAt;
  final bool fromCache;

  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.currentVersion = '',
    this.release,
    this.asset,
    this.progress = 0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.verifiedSha256,
    this.stagedPath,
    this.message = '',
    this.error = '',
    this.lastCheckedAt,
    this.fromCache = false,
  });

  bool get isBusy =>
      phase == UpdatePhase.checking ||
      phase == UpdatePhase.downloading ||
      phase == UpdatePhase.verifying ||
      phase == UpdatePhase.applying;

  bool get hasUpdate => release != null && (phase == UpdatePhase.available || phase == UpdatePhase.ready);

  String get latestTag => release?.tagName ?? '';

  UpdateState copyWith({
    UpdatePhase? phase,
    String? currentVersion,
    ReleaseInfo? release,
    bool clearRelease = false,
    ReleaseAsset? asset,
    bool clearAsset = false,
    double? progress,
    int? downloadedBytes,
    int? totalBytes,
    String? verifiedSha256,
    bool clearVerifiedSha256 = false,
    String? stagedPath,
    bool clearStagedPath = false,
    String? message,
    String? error,
    DateTime? lastCheckedAt,
    bool? fromCache,
  }) =>
      UpdateState(
        phase: phase ?? this.phase,
        currentVersion: currentVersion ?? this.currentVersion,
        release: clearRelease ? null : (release ?? this.release),
        asset: clearAsset ? null : (asset ?? this.asset),
        progress: progress ?? this.progress,
        downloadedBytes: downloadedBytes ?? this.downloadedBytes,
        totalBytes: totalBytes ?? this.totalBytes,
        verifiedSha256: clearVerifiedSha256 ? null : (verifiedSha256 ?? this.verifiedSha256),
        stagedPath: clearStagedPath ? null : (stagedPath ?? this.stagedPath),
        message: message ?? this.message,
        error: error ?? this.error,
        lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
        fromCache: fromCache ?? this.fromCache,
      );

  /// Persian status label for the Settings card.
  String get statusFa {
    switch (phase) {
      case UpdatePhase.idle:
        return 'هنوز بررسی نشده';
      case UpdatePhase.checking:
        return 'در حال بررسی نسخهٔ جدید…';
      case UpdatePhase.upToDate:
        return 'برنامه به‌روز است';
      case UpdatePhase.available:
        return 'نسخهٔ جدید ${release?.tagName ?? ''} موجود است';
      case UpdatePhase.downloading:
        return 'در حال دانلود ${(progress * 100).clamp(0, 100).toStringAsFixed(0)}٪';
      case UpdatePhase.verifying:
        return 'در حال بررسی SHA-256…';
      case UpdatePhase.ready:
        return 'دانلود شد و تأیید شد؛ آمادهٔ نصب';
      case UpdatePhase.applying:
        return 'در حال اعمال به‌روزرسانی…';
      case UpdatePhase.applied:
        return 'به‌روزرسانی اعمال شد';
      case UpdatePhase.failed:
        return 'ناموفق';
    }
  }

  Map<String, Object?> toJson() => {
        'phase': phase.name,
        'currentVersion': currentVersion,
        'release': release?.toJson(),
        'asset': asset?.toJson(),
        'message': message,
        'error': error,
        'lastCheckedAt': lastCheckedAt?.toUtc().toIso8601String(),
      };
}

/// Parses cached check JSON; returns null when invalid.
UpdateState? updateStateFromCache(String text) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map) return null;
    final map = decoded.cast<String, Object?>();
    final releaseMap = map['release'];
    final release = releaseMap is Map ? ReleaseInfo.fromJson(releaseMap.cast<String, Object?>()) : null;
    if (release == null) return null;
    final phaseName = (map['phase'] ?? '').toString();
    final phase = UpdatePhase.values.firstWhere((p) => p.name == phaseName, orElse: () => UpdatePhase.idle);
    DateTime? checked;
    final rawChecked = map['lastCheckedAt']?.toString() ?? '';
    if (rawChecked.isNotEmpty) checked = DateTime.tryParse(rawChecked);
    return UpdateState(
      phase: phase,
      currentVersion: (map['currentVersion'] ?? '').toString(),
      release: release,
      message: (map['message'] ?? '').toString(),
      lastCheckedAt: checked,
      fromCache: true,
    );
  } catch (_) {
    return null;
  }
}
