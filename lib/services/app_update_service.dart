import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants.dart';
import '../core/l10n/app_language.dart';
import 'app_update_platform_service.dart';
import 'http_service.dart';

class AppReleaseAsset {
  const AppReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
}

class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.changelog,
    required this.htmlUrl,
    required this.publishedAt,
    required this.assets,
    this.preferredApk,
  });

  final String tagName;
  final String version;
  final String name;
  final String changelog;
  final String htmlUrl;
  final String publishedAt;
  final List<AppReleaseAsset> assets;
  final AppReleaseAsset? preferredApk;
}

enum AppUpdateCheckStatus {
  updateAvailable,
  upToDate,
  noPublicReleaseYet,
  error,
}

class AppUpdateCheckResult {
  const AppUpdateCheckResult({
    required this.status,
    required this.currentVersion,
    this.release,
    this.errorMessage = '',
  });

  final AppUpdateCheckStatus status;
  final String currentVersion;
  final AppReleaseInfo? release;
  final String errorMessage;
}

/// Checks GitHub Releases for newer stable versions of Lxvoid Aksara, picks the
/// right split APK for the device's CPU ABI, and downloads it into the cache
/// directory ready for Android's `FileProvider` package installer.
class AppUpdateService {
  AppUpdateService({
    Dio? dio,
    AppUpdatePlatformService? platform,
    String? repoSlug,
    this.latestReleaseUrlOverride,
    this.tempDirectoryProvider,
  })  : _dio = dio ?? HttpService.instance.dio,
        _platform = platform ?? AppUpdatePlatformService.instance,
        _repoSlug = repoSlug ?? AppConstants.githubUpdateRepo;

  static final AppUpdateService instance = AppUpdateService();

  final Dio _dio;
  final AppUpdatePlatformService _platform;
  final String _repoSlug;
  final String? latestReleaseUrlOverride;
  final Future<Directory> Function()? tempDirectoryProvider;

  /// Normalizes a version tag like `v1.2.3+4` -> `1.2.3`.
  static String normalizeVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) {
      s = s.substring(1);
    }
    final plusIdx = s.indexOf('+');
    if (plusIdx >= 0) s = s.substring(0, plusIdx);
    return s.trim();
  }

  /// Returns true if [remote] is strictly newer than [current] using semantic
  /// version comparison (major.minor.patch, with pre-release < stable).
  static bool isNewerVersion(String remote, String current) {
    final r = _parseSemver(remote);
    final c = _parseSemver(current);
    if (r == null || c == null) return false;

    for (var i = 0; i < 3; i++) {
      if (r.parts[i] != c.parts[i]) {
        return r.parts[i] > c.parts[i];
      }
    }
    // Same major.minor.patch: stable > prerelease
    if (c.isPrerelease && !r.isPrerelease) return true;
    if (!c.isPrerelease && r.isPrerelease) return false;
    if (r.isPrerelease && c.isPrerelease) {
      return r.prerelease.compareTo(c.prerelease) > 0;
    }
    return false;
  }

  static _ParsedSemver? _parseSemver(String raw) {
    final cleaned = normalizeVersion(raw);
    if (cleaned.isEmpty) return null;
    final dashIdx = cleaned.indexOf('-');
    final core = dashIdx >= 0 ? cleaned.substring(0, dashIdx) : cleaned;
    final pre = dashIdx >= 0 ? cleaned.substring(dashIdx + 1) : '';
    final segs = core.split('.');
    if (segs.isEmpty) return null;

    final nums = <int>[0, 0, 0];
    for (var i = 0; i < 3 && i < segs.length; i++) {
      final parsed = int.tryParse(segs[i]);
      if (parsed == null || parsed < 0) return null;
      nums[i] = parsed;
    }
    return _ParsedSemver(nums, pre);
  }

  /// Picks the best `.apk` release asset matching the device's [supportedAbis]
  /// priority list (e.g. `['arm64-v8a', 'armeabi-v7a']`), falling back to a
  /// universal `.apk` when no ABI-specific split matches.
  static AppReleaseAsset? pickBestApkAsset(
    List<AppReleaseAsset> assets,
    List<String> supportedAbis,
  ) {
    final apks = assets
        .where((a) => a.name.toLowerCase().endsWith('.apk'))
        .toList();
    if (apks.isEmpty) return null;

    for (final abi in supportedAbis) {
      final normAbi = abi.toLowerCase();
      for (final apk in apks) {
        if (apk.name.toLowerCase().contains(normAbi)) {
          return apk;
        }
      }
    }

    // Prefer universal APK (not tagged with another specific ABI)
    const knownAbis = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];
    for (final apk in apks) {
      final lower = apk.name.toLowerCase();
      if (lower.contains('universal') ||
          !knownAbis.any((abi) => lower.contains(abi))) {
        return apk;
      }
    }
    return apks.first;
  }

  Future<AppUpdateCheckResult> checkForUpdate() async {
    final appInfo = await _platform.getAppInfo();
    final currentVersion = normalizeVersion(appInfo.versionName);

    final url = latestReleaseUrlOverride ??
        'https://api.github.com/repos/$_repoSlug/releases/latest';
    try {
      final resp = await _dio.get<dynamic>(
        url,
        options: Options(
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
          },
          receiveTimeout: const Duration(seconds: 15),
          sendTimeout: const Duration(seconds: 15),
          validateStatus: (status) => status != null && status < 500,
        ),
      );

      if (resp.statusCode == 404) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.noPublicReleaseYet,
          currentVersion: currentVersion,
        );
      }

      if (resp.statusCode != 200 || resp.data is! Map) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.error,
          currentVersion: currentVersion,
          errorMessage: tr(
            'Server rilis mengembalikan HTTP ${resp.statusCode}.',
            'Release server returned HTTP ${resp.statusCode}.',
          ),
        );
      }

      final data = (resp.data as Map).cast<String, dynamic>();
      final tagName = (data['tag_name'] ?? '').toString().trim();
      final remoteVersion = normalizeVersion(tagName);
      if (remoteVersion.isEmpty) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.noPublicReleaseYet,
          currentVersion: currentVersion,
        );
      }

      final rawAssets = (data['assets'] as List?) ?? const [];
      final assets = <AppReleaseAsset>[];
      for (final raw in rawAssets) {
        if (raw is! Map) continue;
        final m = raw.cast<String, dynamic>();
        final name = (m['name'] ?? '').toString().trim();
        final dl = (m['browser_download_url'] ?? '').toString().trim();
        if (name.isEmpty || dl.isEmpty) continue;
        assets.add(
          AppReleaseAsset(
            name: name,
            downloadUrl: dl,
            sizeBytes: (m['size'] as num?)?.toInt() ?? 0,
          ),
        );
      }

      final release = AppReleaseInfo(
        tagName: tagName,
        version: remoteVersion,
        name: (data['name'] ?? tagName).toString().trim(),
        changelog: (data['body'] ?? '').toString().trim(),
        htmlUrl: (data['html_url'] ??
                'https://github.com/$_repoSlug/releases')
            .toString()
            .trim(),
        publishedAt: (data['published_at'] ?? '').toString().trim(),
        assets: assets,
        preferredApk: pickBestApkAsset(assets, appInfo.supportedAbis),
      );

      if (isNewerVersion(remoteVersion, currentVersion)) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.updateAvailable,
          currentVersion: currentVersion,
          release: release,
        );
      }

      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.upToDate,
        currentVersion: currentVersion,
        release: release,
      );
    } catch (e) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        currentVersion: currentVersion,
        errorMessage: e.toString(),
      );
    }
  }

  /// Downloads [asset] into `<temp>/updates/<fileName>` with live progress.
  Future<File> downloadApk(
    AppReleaseAsset asset, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final tempDir = tempDirectoryProvider != null
        ? await tempDirectoryProvider!()
        : await getTemporaryDirectory();
    final updatesDir = Directory(p.join(tempDir.path, 'updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    // Clean stale APK downloads so cache does not grow across versions.
    await for (final entity in updatesDir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }

    final safeName = asset.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final targetPath = p.join(updatesDir.path, safeName);
    final partPath = '$targetPath.part';

    await _dio.download(
      asset.downloadUrl,
      partPath,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        final effectiveTotal = total > 0 ? total : asset.sizeBytes;
        onProgress(received, effectiveTotal);
      },
      options: Options(
        receiveTimeout: const Duration(minutes: 5),
        followRedirects: true,
      ),
    );

    final partFile = File(partPath);
    if (!await partFile.exists() || await partFile.length() <= 0) {
      throw StateError(
        tr('File APK yang diunduh kosong.', 'Downloaded APK file is empty.'),
      );
    }

    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    return partFile.rename(targetPath);
  }
}

class _ParsedSemver {
  const _ParsedSemver(this.parts, this.prerelease);

  final List<int> parts;
  final String prerelease;

  bool get isPrerelease => prerelease.isNotEmpty;
}
