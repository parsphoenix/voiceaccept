/// Tiny semantic-version parser/comparator for GitHub release tags.
///
/// Handles: `v2.0.1`, `2.0.1`, `2.0.1+15`, `2.0.1-rc.1`, `V2.00.2`.
/// Build metadata (`+15`) is ignored for ordering, per SemVer 2.0.0 — so a
/// locally built `2.0.1+15` is NOT considered older than the release tag
/// `v2.0.1` (the release asset is matched by the same version number), and
/// `v2.0.2` is newer than `2.0.1+15`.
class SemVer implements Comparable<SemVer> {
  final int major;
  final int minor;
  final int patch;

  /// Pre-release identifiers (e.g. `rc.1`); empty for a final release.
  final List<String> prerelease;

  /// Numeric build metadata after `+` (e.g. `15` in `2.0.1+15`), if numeric.
  final int? build;

  const SemVer(this.major, this.minor, this.patch, {this.prerelease = const [], this.build});

  bool get isPrerelease => prerelease.isNotEmpty;

  static SemVer? parse(String? raw) {
    if (raw == null) return null;
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('v') || text.startsWith('V')) text = text.substring(1);
    int? build;
    final plus = text.indexOf('+');
    if (plus >= 0) {
      final buildPart = text.substring(plus + 1);
      build = int.tryParse(buildPart);
      text = text.substring(0, plus);
    }
    var prerelease = <String>[];
    final dash = text.indexOf('-');
    if (dash >= 0) {
      final pre = text.substring(dash + 1);
      prerelease = pre.split('.').where((p) => p.isNotEmpty).toList();
      text = text.substring(0, dash);
    }
    final parts = text.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      if (part.isEmpty || !RegExp(r'^\d+$').hasMatch(part)) return null;
      numbers.add(int.parse(part));
    }
    while (numbers.length < 3) {
      numbers.add(0);
    }
    return SemVer(numbers[0], numbers[1], numbers[2], prerelease: prerelease, build: build);
  }

  @override
  int compareTo(SemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // A final release is newer than any pre-release of the same version.
    if (prerelease.isEmpty && other.prerelease.isNotEmpty) return 1;
    if (prerelease.isNotEmpty && other.prerelease.isEmpty) return -1;
    final len = prerelease.length < other.prerelease.length ? prerelease.length : other.prerelease.length;
    for (var i = 0; i < len; i++) {
      final a = prerelease[i];
      final b = other.prerelease[i];
      final an = int.tryParse(a);
      final bn = int.tryParse(b);
      int cmp;
      if (an != null && bn != null) {
        cmp = an.compareTo(bn);
      } else if (an != null) {
        cmp = -1; // numeric identifiers have lower precedence than alphanumeric
      } else if (bn != null) {
        cmp = 1;
      } else {
        cmp = a.compareTo(b);
      }
      if (cmp != 0) return cmp;
    }
    return prerelease.length.compareTo(other.prerelease.length);
  }

  bool isNewerThan(SemVer other) => compareTo(other) > 0;

  @override
  String toString() {
    final b = StringBuffer('$major.$minor.$patch');
    if (prerelease.isNotEmpty) b.write('-${prerelease.join('.')}');
    if (build != null) b.write('+$build');
    return b.toString();
  }

  @override
  bool operator ==(Object other) =>
      other is SemVer && major == other.major && minor == other.minor && patch == other.patch &&
      prerelease.join('.') == other.prerelease.join('.') && build == other.build;

  @override
  int get hashCode => Object.hash(major, minor, patch, prerelease.join('.'), build);
}

/// Version comparison helpers used by the updater (unit tested).
class VersionComparator {
  VersionComparator._();

  /// True when [latestTag] (e.g. `v2.0.2`) is strictly newer than [current]
  /// (e.g. `2.0.1+15`). Unparseable input is treated as "no update" (never
  /// offers a bogus update).
  static bool isUpdateAvailable({required String current, required String? latestTag}) {
    final cur = SemVer.parse(current);
    final latest = SemVer.parse(latestTag);
    if (cur == null || latest == null) return false;
    return latest.isNewerThan(cur);
  }
}
