/// Single source of truth for the running app version in Dart.
///
/// Must match `pubspec.yaml` (`version: 2.2.1+21`) — a unit test asserts that.
class AppVersion {
  AppVersion._();

  static const String version = '2.2.1';
  static const int build = 21;
  static const String full = '$version+$build';
  static const String displayFa = '$version (build $build)';

  static const String githubOwner = 'parsphoenix';
  static const String githubRepo = 'voiceaccept';
  static const String latestReleaseApi =
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest';
  static const String releasesPage = 'https://github.com/$githubOwner/$githubRepo/releases';
  static const String userAgent = 'VoiceAccept/$version ($githubOwner/$githubRepo)';
}
