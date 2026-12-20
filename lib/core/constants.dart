class AppConstants {
  static const String appName = 'Lxvoid Aksara';
  static const String appVersion = '1.2.1';
  static const String appLogoAsset = 'assets/branding/lxvoid_aksara_logo.png';

  /// GitHub `owner/repo` queried for stable APK updates via GitHub Releases API.
  /// Remains dormant (graceful 404 handling) until the repo is published.
  static const String githubUpdateRepo = 'rangga1455/lxvoid-aksara';

  static const String localSourceId = 'builtin.local';
  static const String bundledSampleRepoUrl =
      'asset://assets/extensions/official_sample_repo.json';
  static const String defaultUserAgent =
      'LxvoidAksara/1.0 (Flutter Cross-Platform Manga Reader; +https://github.com/lxvoid)';
  static const int defaultImageCacheMb = 80;
  static const int minImageCacheMb = 40;
  static const int maxImageCacheMb = 250;
}
