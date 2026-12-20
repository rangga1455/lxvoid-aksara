import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:sqflite/sqflite.dart';

import '../core/constants.dart';
import '../core/database/app_database.dart';
import '../core/l10n/app_language.dart';
import '../core/utils/language_catalog.dart';
import '../core/utils/security_guard.dart';
import '../models/extension_models.dart';
import '../services/http_service.dart';
import '../services/native_mihon_bridge_service.dart';
import '../services/suwayomi_bridge_service.dart';

class RepoFetchResult {
  const RepoFetchResult({
    required this.repo,
    required this.extensions,
    this.error,
  });

  final ExtensionRepo repo;
  final List<ExtensionManifest> extensions;
  final String? error;
}

class ExtensionManager {
  ExtensionManager({
    AppDatabase? db,
    Dio? dio,
    SuwayomiBridgeService? suwayomi,
    NativeMihonBridgeService? nativeMihon,
  })  : _db = db ?? AppDatabase.instance,
        _dio = dio ?? HttpService.instance.dio,
        _suwayomi = suwayomi ?? SuwayomiBridgeService.instance,
        _nativeMihon = nativeMihon ?? NativeMihonBridgeService.instance;

  final AppDatabase _db;
  final Dio _dio;
  final SuwayomiBridgeService _suwayomi;
  final NativeMihonBridgeService _nativeMihon;

  /// On Android, runs Mihon `.apk` extensions directly on-device via the native
  /// Kotlin loader whenever the user has NOT pointed Suwayomi to an external
  /// remote server (i.e. default localhost URL).
  bool get _useNativeAndroidMihon {
    if (!_nativeMihon.isSupported) return false;
    final url = _suwayomi.serverUrl.trim().toLowerCase();
    return url.isEmpty ||
        url.contains('127.0.0.1') ||
        url.contains('localhost');
  }

  static const int _maxExtensionPackageBytes = 50 * 1024 * 1024; // 50 MB

  static String _unwrapRepoDeepLink(String rawInput) {
    var cleaned = rawInput
        .trim()
        .replaceAll(RegExp(r'[\r\n]+'), '')
        .replaceAll(RegExp(r'''^["'<]+|["'>]+$'''), '')
        .trim();
    for (var i = 0; i < 2; i++) {
      final uri = Uri.tryParse(cleaned);
      if (uri == null || !uri.hasScheme) break;
      final scheme = uri.scheme.toLowerCase();
      if (scheme == 'http' ||
          scheme == 'https' ||
          scheme == 'asset' ||
          scheme == 'file') {
        break;
      }
      final embedded = uri.queryParameters['url']?.trim();
      if (embedded == null || embedded.isEmpty) break;
      cleaned = embedded;
    }
    return cleaned;
  }

  static Uri _normalizeGitHubRawUri(Uri uri) {
    final cleanedQuery = Map<String, String>.from(uri.queryParameters);
    final rawParam = cleanedQuery['raw']?.toLowerCase();
    if (rawParam == 'true' || rawParam == '1') {
      cleanedQuery.remove('raw');
    }
    final nextQuery = cleanedQuery.isEmpty ? null : cleanedQuery;

    if (uri.host.toLowerCase() == 'github.com' &&
        uri.pathSegments.length >= 4 &&
        (uri.pathSegments[2] == 'raw' || uri.pathSegments[2] == 'blob')) {
      final segs = [
        uri.pathSegments[0],
        uri.pathSegments[1],
        ...uri.pathSegments.sublist(3),
      ];
      return Uri(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: segs,
        queryParameters: nextQuery,
      );
    }

    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      queryParameters: nextQuery,
    );
  }

  /// Validates and canonicalizes a user-entered repository URL.
  ///
  /// Supports:
  /// - Deep links copied from Keiyoushi / Mihon / Tachiyomi websites
  ///   (`mihon://extension-store?url=...`, `tachiyomi://add-repo?url=...`)
  /// - GitHub `/raw/` and `/blob/` URLs (converted to `raw.githubusercontent.com`)
  /// - Bare host URLs without `https://`
  /// Throws a [FormatException] or [SecurityException] on invalid/blocked input.
  static String normalizeRepoUrl(String rawInput) {
    var candidate = _unwrapRepoDeepLink(rawInput);
    if (candidate.isEmpty) {
      throw FormatException(
        tr(
          'URL repositori tidak boleh kosong.',
          'Repository URL cannot be empty.',
        ),
      );
    }
    if (RegExp(r'\s').hasMatch(candidate)) {
      throw FormatException(
        tr(
          'URL repositori tidak valid (mengandung spasi).',
          'Invalid repository URL (contains spaces).',
        ),
      );
    }
    if (!candidate.contains('://') &&
        RegExp(r'^[A-Za-z0-9.-]+\.[A-Za-z]{2,}(/|$)').hasMatch(candidate)) {
      candidate = 'https://$candidate';
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw FormatException(
        tr(
          'Format URL tidak valid. Gunakan tautan https://… (index.pb / index.json).',
          'Invalid URL format. Use an https://… link (index.pb / index.json).',
        ),
      );
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw FormatException(
        tr(
          'URL repositori harus diawali https:// atau tautan mihon:// / tachiyomi://.',
          'Repository URL must start with https:// or a mihon:// / tachiyomi:// link.',
        ),
      );
    }

    final normalized = _normalizeGitHubRawUri(uri).toString();
    SecurityGuard.validateExternalExtensionUrl(normalized);
    return normalized;
  }

  static bool isMihonRepoUrl(String url) {
    final unwrapped = _unwrapRepoDeepLink(url);
    final uri = Uri.tryParse(unwrapped);
    final lowerPath = (uri?.path ?? unwrapped).trim().toLowerCase();
    return lowerPath.endsWith('.pb') ||
        lowerPath.endsWith('index.min.json') ||
        lowerPath.endsWith('/repo.json') ||
        lowerPath == 'repo.json';
  }

  /// Normalizes GitHub `github.com/<owner>/<repo>/(raw|blob)/<branch>/<path>`
  /// URLs to `raw.githubusercontent.com/<owner>/<repo>/<branch>/<path>`, and
  /// derives the sibling `index.json` URL for Mihon v2 `.pb` / `repo.json`
  /// repositories so each repo can be read directly in full without Suwayomi's
  /// cross-repo deduplication.
  static String? deriveSiblingMihonIndexJsonUrl(String repoUrl) {
    final unwrapped = _unwrapRepoDeepLink(repoUrl);
    final uri = Uri.tryParse(unwrapped);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      return null;
    }

    final normalized = _normalizeGitHubRawUri(uri);
    final lowerPath = normalized.path.toLowerCase();
    if (lowerPath.endsWith('.pb')) {
      final newPath =
          '${normalized.path.substring(0, normalized.path.length - 3)}.json';
      return normalized.replace(path: newPath).toString();
    }
    if (lowerPath.endsWith('/repo.json') || lowerPath == 'repo.json') {
      final newPath =
          '${normalized.path.substring(0, normalized.path.length - 'repo.json'.length)}index.json';
      return normalized.replace(path: newPath).toString();
    }
    if (lowerPath.endsWith('.json')) {
      return normalized.toString();
    }
    return null;
  }

  static String? _deriveIndexJsonFallbackForMinJson(String jsonUrl) {
    final uri = Uri.tryParse(jsonUrl);
    if (uri == null) return null;
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.endsWith('/index.min.json') ||
        lowerPath == 'index.min.json') {
      final prefix =
          uri.path.substring(0, uri.path.length - 'index.min.json'.length);
      return uri.replace(path: '${prefix}index.json').toString();
    }
    return null;
  }

  static bool _isOutdatedAppStub(List<ExtensionManifest> extensions) {
    if (extensions.length != 1) return false;
    final name = extensions.first.name.trim().toLowerCase();
    return name == 'outdated app' || name.contains('outdated app');
  }

  static String _repoScopeKey(String repoUrl) {
    var hash = 0x811c9dc5;
    for (final unit in repoUrl.trim().toLowerCase().codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// Extracts language code for a Mihon extension from its `packageName`
  /// (`eu.kanade.tachiyomi.extension.<lang>.<name>`) or its `sources` list.
  static String extractMihonExtensionLang(String pkgName, dynamic rawSources) {
    final parts = pkgName.trim().split('.');
    if (parts.length >= 5 && parts[3].toLowerCase() == 'extension') {
      final seg = parts[4].trim().toLowerCase();
      if (seg.isNotEmpty) return seg;
    }
    if (rawSources is List && rawSources.isNotEmpty) {
      final langs = <String>{};
      for (final item in rawSources) {
        if (item is Map) {
          final l = (item['language'] ?? item['lang'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          if (l.isNotEmpty) langs.add(l);
        }
      }
      if (langs.length == 1) return langs.first;
      if (langs.length > 1) return 'all';
    }
    return 'all';
  }

  /// Parses either Mihon v2 JSON (`extensionList.extensions`) or legacy
  /// Tachiyomi/Mihon v1 JSON (`index.min.json` list of `{name, pkg, apk, ...}`)
  /// into per-repo scoped [ExtensionManifest] entries without deduplicating
  /// across different repositories.
  static ({String? repoName, List<ExtensionManifest> extensions})?
      parseMihonCatalogJson(
    dynamic decoded, {
    required String repoUrl,
    String serverBaseUrl = SuwayomiBridgeService.defaultLocalUrl,
  }) {
    final scopeKey = _repoScopeKey(repoUrl);

    // Format 1: Mihon v2 repo index.json ({ name, extensionList: { extensions: [...] } })
    if (decoded is Map && decoded['extensionList'] is Map) {
      final extListObj = decoded['extensionList'] as Map;
      final rawExts = extListObj['extensions'];
      if (rawExts is! List) return null;

      final repoName = decoded['name']?.toString().trim();
      final manifests = <ExtensionManifest>[];

      for (final item in rawExts) {
        if (item is! Map) continue;
        final m = item.cast<String, dynamic>();
        final pkgName = (m['packageName'] ?? '').toString().trim();
        if (pkgName.isEmpty) continue;

        final name = (m['name'] ?? '').toString().trim();
        final versionName = (m['versionName'] ?? '1.0').toString().trim();
        final resources = m['resources'] is Map
            ? (m['resources'] as Map).cast<String, dynamic>()
            : const <String, dynamic>{};
        final jarUrl = (resources['jarUrl'] ?? '').toString().trim();
        final apkUrl = (resources['apkUrl'] ?? '').toString().trim();
        final iconUrl = (resources['iconUrl'] ?? '').toString().trim();
        final cw = (m['contentWarning'] ?? '').toString().toUpperCase();
        final isNsfw = cw.contains('NSFW') || cw.contains('ADULT');
        final lang = extractMihonExtensionLang(pkgName, m['sources']);

        manifests.add(
          ExtensionManifest(
            id: 'suwayomi.pkg.$scopeKey.$pkgName',
            name: name.isNotEmpty ? name : pkgName,
            version: versionName.isNotEmpty ? versionName : '1.0',
            lang: lang,
            engine: 'suwayomi_pkg',
            baseUrl: serverBaseUrl,
            iconUrl: iconUrl,
            nsfw: isNsfw,
            description: 'Mihon Extension ($pkgName)',
            config: {
              'pkgName': pkgName,
              'storeIndexUrl': repoUrl,
              if (jarUrl.isNotEmpty) 'jarUrl': jarUrl,
              if (apkUrl.isNotEmpty) 'apkUrl': apkUrl,
            },
            repoUrl: repoUrl,
          ),
        );
      }

      return (
        repoName: (repoName != null && repoName.isNotEmpty) ? repoName : null,
        extensions: manifests,
      );
    }

    // Format 2: Legacy Mihon / Tachiyomi v1 index.min.json ([{ name, pkg, apk, lang, version, nsfw }])
    if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      final first = decoded.first as Map;
      if (first['apk'] != null && first['pkg'] != null) {
        final rawBaseUri = Uri.tryParse(_unwrapRepoDeepLink(repoUrl));
        final baseUri = (rawBaseUri != null &&
                (rawBaseUri.scheme == 'http' || rawBaseUri.scheme == 'https'))
            ? _normalizeGitHubRawUri(rawBaseUri)
            : rawBaseUri;
        final manifests = <ExtensionManifest>[];

        for (final item in decoded) {
          if (item is! Map) continue;
          final m = item.cast<String, dynamic>();
          final pkgName = (m['pkg'] ?? '').toString().trim();
          final apkFile = (m['apk'] ?? '').toString().trim();
          if (pkgName.isEmpty) continue;

          var name = (m['name'] ?? '').toString().trim();
          if (name.startsWith('Tachiyomi: ')) {
            name = name.substring('Tachiyomi: '.length).trim();
          }
          final versionName = (m['version'] ?? '1.0').toString().trim();
          final lang = (m['lang'] ?? '')
                  .toString()
                  .trim()
                  .toLowerCase()
                  .isNotEmpty
              ? (m['lang'] ?? '').toString().trim().toLowerCase()
              : extractMihonExtensionLang(pkgName, m['sources']);
          final isNsfw = m['nsfw'] == 1 ||
              m['nsfw'] == true ||
              m['nsfw']?.toString() == '1';

          String apkUrl = '';
          String iconUrl = '';
          if (baseUri != null &&
              (baseUri.scheme == 'http' || baseUri.scheme == 'https')) {
            if (apkFile.isNotEmpty) {
              apkUrl = baseUri.resolve('apk/$apkFile').toString();
            }
            iconUrl = baseUri.resolve('icon/$pkgName.png').toString();
          }

          manifests.add(
            ExtensionManifest(
              id: 'suwayomi.pkg.$scopeKey.$pkgName',
              name: name.isNotEmpty ? name : pkgName,
              version: versionName.isNotEmpty ? versionName : '1.0',
              lang: lang,
              engine: 'suwayomi_pkg',
              baseUrl: serverBaseUrl,
              iconUrl: iconUrl,
              nsfw: isNsfw,
              description: 'Mihon Extension ($pkgName)',
              config: {
                'pkgName': pkgName,
                'storeIndexUrl': repoUrl,
                if (apkUrl.isNotEmpty) 'apkUrl': apkUrl,
              },
              repoUrl: repoUrl,
            ),
          );
        }

        return (repoName: null, extensions: manifests);
      }
    }

    return null;
  }

  /// Pre-installs the bundled sample MangaDex extension once on first launch
  /// so users can immediately test Browse, Search, Library, Reader, & Downloads.
  Future<void> ensureDefaultSeeded() async {
    final rawDb = await _db.database;
    final seededRows = await rawDb.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['default_ext_seeded'],
      limit: 1,
    );
    if (seededRows.isNotEmpty) return;

    final installed = await _db.getInstalledExtensions();
    if (installed.isEmpty) {
      try {
        final manifests = await fetchManifestsFromUrl(
          AppConstants.bundledSampleRepoUrl,
        );
        final primary = manifests.where((m) => m.id == 'org.mangadex.multi');
        if (primary.isNotEmpty) {
          await installExtension(primary.first);
        }
      } catch (_) {}
    }

    await rawDb.insert(
      'app_settings',
      {'key': 'default_ext_seeded', 'value': '1'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<RepoFetchResult>> fetchAllRepos() async {
    final repos = await _db.getExtensionRepos();
    final suwayomiFallbackRepos = <ExtensionRepo>[];

    // Fetch all repos concurrently. For Mihon v2 (.pb) and legacy (.min.json)
    // repos, read each repo's own JSON index directly first so every repo keeps
    // 100% of its extensions without Suwayomi's cross-repo pkgName deduplication.
    final initialResults = await Future.wait<RepoFetchResult?>(
      repos.map((repo) async {
        try {
          if (isMihonRepoUrl(repo.url)) {
            final direct = await _tryFetchMihonCatalogDirectly(repo);
            if (direct.result != null) return direct.result;
            final unwrappedPath = (Uri.tryParse(_unwrapRepoDeepLink(repo.url))?.path ??
                    repo.url)
                .toLowerCase();
            final isPbUrl = unwrappedPath.endsWith('.pb');
            if (!_useNativeAndroidMihon && isPbUrl) {
              suwayomiFallbackRepos.add(repo);
              return null;
            }
            if (direct.missingSiblingIndex) {
              return RepoFetchResult(
                repo: repo,
                extensions: const [],
                error: tr(
                  'Repo ini hanya menyediakan index.pb biner tanpa file index.json pendamping. '
                  'Gunakan URL repo Mihon v2 yang menyediakan index.json.',
                  'This repo only provides a binary index.pb without a companion index.json. '
                  'Use a Mihon v2 repo that includes index.json.',
                ),
              );
            }
            if (direct.error != null) {
              return RepoFetchResult(
                repo: repo,
                extensions: const [],
                error: direct.error.toString().replaceFirst('Exception: ', ''),
              );
            }
            return RepoFetchResult(
              repo: repo,
              extensions: const [],
              error: tr(
                'Katalog ekstensi dari repositori ini kosong atau formatnya tidak dikenali.',
                'This repository catalog is empty or uses an unsupported format.',
              ),
            );
          }

          final unwrapped = _unwrapRepoDeepLink(repo.url);
          final parsedUri = Uri.tryParse(unwrapped);
          final fetchUrl = (parsedUri != null &&
                  (parsedUri.scheme == 'http' || parsedUri.scheme == 'https'))
              ? _normalizeGitHubRawUri(parsedUri).toString()
              : unwrapped;

          final payload = await _loadRawJson(fetchUrl);
          final directMihon = parseMihonCatalogJson(
            payload,
            repoUrl: repo.url,
            serverBaseUrl: _suwayomi.serverUrl,
          );
          if (directMihon != null) {
            final resolvedName = _pickBetterRepoName(
              repo,
              directMihon.repoName ?? _inferRepoName(repo),
            );
            await _db.markRepoFetched(repo.url, name: resolvedName);
            return RepoFetchResult(
              repo: repo.copyWith(name: resolvedName),
              extensions: directMihon.extensions,
            );
          }

          final parsed = _parseRepoPayload(payload, repoUrl: repo.url);
          final payloadName = (payload is Map && payload['name'] != null)
              ? payload['name'].toString()
              : null;
          final resolvedName =
              _pickBetterRepoName(repo, payloadName ?? _inferRepoName(repo));
          await _db.markRepoFetched(repo.url, name: resolvedName);
          return RepoFetchResult(
            repo: repo.copyWith(name: resolvedName),
            extensions: parsed,
          );
        } catch (e) {
          return RepoFetchResult(
            repo: repo,
            extensions: const [],
            error: e.toString().replaceFirst('Exception: ', ''),
          );
        }
      }),
    );

    // Fallback to Suwayomi-Server ONLY for .pb repos on desktop / external Suwayomi
    // that did not publish a sibling index.json.
    final fallbackByUrl = <String, RepoFetchResult>{};
    if (suwayomiFallbackRepos.isNotEmpty) {
      final mihonStoreNames = <String, String?>{};
      final mihonErrors = <String, String>{};

      for (final repo in suwayomiFallbackRepos) {
        try {
          mihonStoreNames[repo.url] = await _suwayomi.addExtensionStore(repo.url);
        } catch (e) {
          mihonErrors[repo.url] = e.toString().replaceFirst('Exception: ', '');
        }
      }

      List<SuwayomiExtensionInfo>? suwayomiExtsCache;
      if (mihonErrors.length < suwayomiFallbackRepos.length) {
        try {
          suwayomiExtsCache = await _suwayomi.fetchExtensions();
        } catch (e) {
          final msg = e.toString().replaceFirst('Exception: ', '');
          for (final r in suwayomiFallbackRepos) {
            mihonErrors.putIfAbsent(r.url, () => msg);
          }
        }
      }

      for (final repo in suwayomiFallbackRepos) {
        if (mihonErrors.containsKey(repo.url)) {
          fallbackByUrl[repo.url] = RepoFetchResult(
            repo: repo,
            extensions: const [],
            error: mihonErrors[repo.url],
          );
          continue;
        }

        final storeName = mihonStoreNames[repo.url] ?? _inferRepoName(repo);
        final allExts = suwayomiExtsCache ?? const <SuwayomiExtensionInfo>[];
        final matching = allExts
            .where((e) => _matchesSuwayomiStore(e.storeIndexUrl, repo.url))
            .toList();
        final sourceList =
            matching.isNotEmpty || suwayomiFallbackRepos.length > 1
                ? matching
                : allExts;
        final scopeKey = _repoScopeKey(repo.url);

        final manifests = sourceList
            .map(
              (ext) => ExtensionManifest(
                id: 'suwayomi.pkg.$scopeKey.${ext.pkgName}',
                name: ext.name,
                version: ext.versionName,
                lang: ext.lang,
                engine: 'suwayomi_pkg',
                baseUrl: _suwayomi.serverUrl,
                iconUrl: ext.iconUrl,
                nsfw: ext.isNsfw,
                description: 'Mihon Extension (${ext.pkgName})',
                config: {
                  'pkgName': ext.pkgName,
                  'storeIndexUrl': ext.storeIndexUrl,
                },
                repoUrl: repo.url,
              ),
            )
            .toList();

        final resolvedName = _pickBetterRepoName(repo, storeName);
        await _db.markRepoFetched(repo.url, name: resolvedName);
        fallbackByUrl[repo.url] = RepoFetchResult(
          repo: repo.copyWith(name: resolvedName),
          extensions: manifests,
        );
      }
    }

    final results = <RepoFetchResult>[];
    for (var i = 0; i < repos.length; i++) {
      final direct = initialResults[i];
      if (direct != null) {
        results.add(direct);
      } else {
        final fb = fallbackByUrl[repos[i].url];
        if (fb != null) results.add(fb);
      }
    }
    return results;
  }

  Future<({RepoFetchResult? result, Object? error, bool missingSiblingIndex})>
      _tryFetchMihonCatalogDirectly(
    ExtensionRepo repo,
  ) async {
    final jsonUrl = deriveSiblingMihonIndexJsonUrl(repo.url);
    if (jsonUrl == null) {
      return (
        result: null,
        error: FormatException(
          tr(
            'URL repositori tidak valid.',
            'Invalid repository URL.',
          ),
        ),
        missingSiblingIndex: false,
      );
    }

    final unwrapped = _unwrapRepoDeepLink(repo.url);
    final isPbUrl =
        (Uri.tryParse(unwrapped)?.path ?? unwrapped).toLowerCase().endsWith('.pb');
    final fallbackIndexUrl = _deriveIndexJsonFallbackForMinJson(jsonUrl);
    final candidates = <String>[
      jsonUrl,
      if (fallbackIndexUrl != null && fallbackIndexUrl != jsonUrl)
        fallbackIndexUrl,
    ];

    RepoFetchResult? stubResult;
    Object? lastError;
    var missingSiblingIndex = false;

    for (var i = 0; i < candidates.length; i++) {
      final candidateUrl = candidates[i];
      try {
        final payload = await _loadRawJson(candidateUrl);
        final parsed = parseMihonCatalogJson(
          payload,
          repoUrl: repo.url,
          serverBaseUrl: _suwayomi.serverUrl,
        );
        if (parsed == null || parsed.extensions.isEmpty) continue;

        final resolvedName = _pickBetterRepoName(
          repo,
          parsed.repoName ?? _inferRepoName(repo),
        );
        final fetchResult = RepoFetchResult(
          repo: repo.copyWith(name: resolvedName),
          extensions: parsed.extensions,
        );

        // Many Mihon repos (Keiyoushi, FelipeGFA, Yūzōnō) replaced index.min.json
        // with a 1-entry "Outdated App" stub while serving the full v2 catalog at
        // sibling index.json — prefer the full catalog whenever available.
        if (_isOutdatedAppStub(parsed.extensions) &&
            i + 1 < candidates.length) {
          stubResult = fetchResult;
          continue;
        }

        await _db.markRepoFetched(repo.url, name: resolvedName);
        return (
          result: fetchResult,
          error: null,
          missingSiblingIndex: false,
        );
      } catch (e) {
        lastError = e;
        if (isPbUrl &&
            e is DioException &&
            e.response?.statusCode == 404) {
          missingSiblingIndex = true;
        }
      }
    }

    if (stubResult != null) {
      await _db.markRepoFetched(repo.url, name: stubResult.repo.name);
      return (result: stubResult, error: null, missingSiblingIndex: false);
    }

    return (
      result: null,
      error: lastError,
      missingSiblingIndex: missingSiblingIndex,
    );
  }

  bool _matchesSuwayomiStore(String storeIndexUrl, String repoUrl) {
    final s = storeIndexUrl.trim().toLowerCase();
    final r = repoUrl.trim().toLowerCase();
    if (s.isEmpty) return false;
    if (s == r) return true;
    final su = Uri.tryParse(s);
    final ru = Uri.tryParse(r);
    if (su != null && ru != null && su.path.isNotEmpty && ru.path.isNotEmpty) {
      if (su.path == ru.path) return true;
      // Handle cuong-tran/manga-repo redirect to yuzono/manga-repo
      final rSegs = ru.pathSegments;
      final sSegs = su.pathSegments;
      if (rSegs.length >= 2 && sSegs.length >= 2 && rSegs[1] == sSegs[1]) {
        return true;
      }
    }
    return false;
  }

  String _pickBetterRepoName(ExtensionRepo repo, String? candidate) {
    final cur = repo.name.trim();
    final cand = (candidate ?? '').trim();
    if (cur.isEmpty || cur.toLowerCase() == 'custom repo' || cur.toLowerCase() == 'repo') {
      return cand.isNotEmpty ? cand : (cur.isNotEmpty ? cur : 'Custom Repo');
    }
    // Always adopt official store name for builtin or when store returned real name
    if (cand.isNotEmpty && repo.isBuiltin) return cand;
    return cur;
  }

  String? _inferRepoName(ExtensionRepo repo) {
    final uri = Uri.tryParse(repo.url.trim());
    if (uri == null) return null;
    if (uri.host.contains('github') && uri.pathSegments.length >= 2) {
      return '${uri.pathSegments[0]}/${uri.pathSegments[1]}';
    }
    return uri.host.isNotEmpty ? uri.host : null;
  }

  Future<List<ExtensionManifest>> fetchManifestsFromUrl(String url) async {
    if (isMihonRepoUrl(url)) {
      final jsonUrl = deriveSiblingMihonIndexJsonUrl(url);
      if (jsonUrl != null) {
        final fallback = _deriveIndexJsonFallbackForMinJson(jsonUrl);
        final candidates = <String>[
          jsonUrl,
          if (fallback != null && fallback != jsonUrl) fallback,
        ];
        List<ExtensionManifest>? stubExts;
        for (var i = 0; i < candidates.length; i++) {
          try {
            final payload = await _loadRawJson(candidates[i]);
            final parsed = parseMihonCatalogJson(
              payload,
              repoUrl: url,
              serverBaseUrl: _suwayomi.serverUrl,
            );
            if (parsed != null && parsed.extensions.isNotEmpty) {
              if (_isOutdatedAppStub(parsed.extensions) &&
                  i + 1 < candidates.length) {
                stubExts = parsed.extensions;
                continue;
              }
              return parsed.extensions;
            }
          } catch (_) {}
        }
        if (stubExts != null) return stubExts;
      }

      await _suwayomi.addExtensionStore(url);
      final exts = await _suwayomi.fetchExtensions();
      final scopeKey = _repoScopeKey(url);
      return exts
          .map(
            (ext) => ExtensionManifest(
              id: 'suwayomi.pkg.$scopeKey.${ext.pkgName}',
              name: ext.name,
              version: ext.versionName,
              lang: ext.lang,
              engine: 'suwayomi_pkg',
              baseUrl: _suwayomi.serverUrl,
              iconUrl: ext.iconUrl,
              nsfw: ext.isNsfw,
              description: 'Mihon Extension (${ext.pkgName})',
              config: {
                'pkgName': ext.pkgName,
                'storeIndexUrl': ext.storeIndexUrl,
              },
              repoUrl: url,
            ),
          )
          .toList();
    }
    final payload = await _loadRawJson(url);
    final mihon = parseMihonCatalogJson(
      payload,
      repoUrl: url,
      serverBaseUrl: _suwayomi.serverUrl,
    );
    if (mihon != null) return mihon.extensions;
    return _parseRepoPayload(payload, repoUrl: url);
  }

  Future<dynamic> _loadRawJson(String url) async {
    final trimmed = url.trim();
    if (trimmed.startsWith('asset://')) {
      final assetPath = trimmed.substring('asset://'.length);
      final raw = await rootBundle.loadString(assetPath);
      return jsonDecode(raw);
    }

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      SecurityGuard.validateExternalExtensionUrl(trimmed);
      final resp = await _dio.get<dynamic>(
        trimmed,
        options: Options(responseType: ResponseType.plain),
      );
      final raw = resp.data?.toString() ?? '{}';
      try {
        return jsonDecode(raw);
      } on FormatException {
        throw Exception(
          'Format file repo tidak valid (bukan JSON). Pastikan URL mengarah ke file raw index.json atau index.pb.',
        );
      }
    }

    final filePath = trimmed.startsWith('file://')
        ? Uri.parse(trimmed).toFilePath()
        : trimmed;
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('File repo JSON tidak ditemukan', filePath);
    }
    return jsonDecode(await file.readAsString());
  }

  List<ExtensionManifest> _parseRepoPayload(
    dynamic decoded, {
    required String repoUrl,
  }) {
    final list = <ExtensionManifest>[];
    if (decoded is List) {
      for (final item in decoded) {
        if (item is! Map) continue;
        final m = _parseSingleEntry(
          item.cast<String, dynamic>(),
          repoUrl: repoUrl,
        );
        if (m != null && m.id.isNotEmpty) list.add(m);
      }
    } else if (decoded is Map) {
      final map = decoded.cast<String, dynamic>();
      if (map['extensions'] is List) {
        for (final item in (map['extensions'] as List)) {
          if (item is Map) {
            final m = _parseSingleEntry(
              item.cast<String, dynamic>(),
              repoUrl: repoUrl,
            );
            if (m != null && m.id.isNotEmpty) list.add(m);
          }
        }
      } else if (map['id'] != null) {
        final m = _parseSingleEntry(map, repoUrl: repoUrl);
        if (m != null && m.id.isNotEmpty) list.add(m);
      }
    }
    return list;
  }

  ExtensionManifest? _parseSingleEntry(
    Map<String, dynamic> map, {
    required String repoUrl,
  }) {
    if (map['engine'] != null && map['engine'].toString().trim().isNotEmpty) {
      return ExtensionManifest.fromJson(map, repoUrl: repoUrl);
    }

    final sourceCodeLang = (map['sourceCodeLanguage'] as num?)?.toInt();
    final rawSourceCodeUrl = (map['sourceCodeUrl'] ?? '').toString().trim();
    final pkgPath = (map['pkgPath'] ?? '').toString().trim();
    final isJs = sourceCodeLang == 1 ||
        rawSourceCodeUrl.toLowerCase().endsWith('.js') ||
        pkgPath.toLowerCase().endsWith('.js');
    if (!isJs) return null;

    final itemType = (map['itemType'] as num?)?.toInt();
    final isManga = map['isManga'];
    if (itemType != null && itemType != 0) return null;
    if (isManga == false) return null;

    String resolvedJsUrl = rawSourceCodeUrl;
    if (resolvedJsUrl.isEmpty && pkgPath.isNotEmpty && repoUrl.startsWith('http')) {
      try {
        final base = Uri.parse(repoUrl);
        final prefix =
            pkgPath.startsWith('javascript/') ? pkgPath : 'javascript/$pkgPath';
        resolvedJsUrl = base.resolve(prefix).toString();
      } catch (_) {}
    }
    if (resolvedJsUrl.isEmpty) return null;

    final rawId = map['id']?.toString().trim() ?? '';
    final name = (map['name'] ?? 'JS Source').toString().trim();
    final lang = _extractLang(map);
    final extId = rawId.isNotEmpty
        ? 'mangayomi.$rawId'
        : 'mangayomi.${lang}_${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';

    return ExtensionManifest(
      id: extId,
      name: name,
      version: (map['version'] ?? '1.0.0').toString().trim(),
      lang: lang,
      engine: 'mangayomi_js',
      baseUrl: (map['baseUrl'] ?? '').toString().trim(),
      iconUrl: (map['iconUrl'] ?? '').toString().trim(),
      nsfw: map['isNsfw'] == true || map['nsfw'] == true,
      description: (map['notes']?.toString().trim().isNotEmpty ?? false)
          ? map['notes'].toString().trim()
          : 'Mangayomi JS Extension (${(map['baseUrl'] ?? '').toString().trim()})',
      config: {
        'sourceCodeUrl': resolvedJsUrl,
        'apiUrl': (map['apiUrl'] ?? '').toString().trim(),
        'sourceMeta': map,
      },
      repoUrl: repoUrl,
    );
  }

  String _extractLang(Map<String, dynamic> map) {
    final single = map['lang']?.toString().trim().toLowerCase() ?? '';
    if (single.isNotEmpty) return single;
    if (map['langs'] is List && (map['langs'] as List).isNotEmpty) {
      return (map['langs'] as List).first.toString().trim().toLowerCase();
    }
    return 'en';
  }

  Future<int> importFromFileContent(
    String rawContent, {
    String fileName = 'local.json',
    String sourceLabel = 'local-import',
  }) async {
    final trimmed = rawContent.trim();
    if (fileName.toLowerCase().endsWith('.js') ||
        trimmed.contains('class DefaultExtension') ||
        trimmed.contains('mangayomiSources')) {
      final manifest = _parseLocalJsScript(trimmed, fileName: fileName);
      await installExtension(manifest);
      return 1;
    }

    final decoded = jsonDecode(trimmed);
    final manifests = _parseRepoPayload(decoded, repoUrl: sourceLabel);
    for (final m in manifests) {
      await installExtension(m);
    }
    return manifests.length;
  }

  Future<int> importFromJsonString(
    String rawJson, {
    String sourceLabel = 'local-import',
  }) {
    return importFromFileContent(rawJson, sourceLabel: sourceLabel);
  }

  ExtensionManifest _parseLocalJsScript(String script, {required String fileName}) {
    Map<String, dynamic> meta = {};
    final match = RegExp(
      r'mangayomiSources\s*=\s*\[\s*(\{[\s\S]*?\})\s*,?\s*\]',
    ).firstMatch(script);
    if (match != null) {
      final candidate = match
          .group(1)!
          .replaceAll(RegExp(r',\s*\}'), '}')
          .replaceAll(RegExp(r',\s*\]'), ']');
      try {
        final parsed = jsonDecode(candidate);
        if (parsed is Map) {
          meta = parsed.cast<String, dynamic>();
        }
      } catch (_) {}
    }

    final fallbackName =
        fileName.replaceAll(RegExp(r'\.js$', caseSensitive: false), '');
    final name = (meta['name'] ?? fallbackName).toString().trim();
    final lang = _extractLang(meta);
    final rawId = meta['id']?.toString().trim() ?? '';
    final extId = rawId.isNotEmpty
        ? 'mangayomi.$rawId'
        : 'mangayomi.local.${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';

    return ExtensionManifest(
      id: extId,
      name: name,
      version: (meta['version'] ?? '1.0.0').toString().trim(),
      lang: lang,
      engine: 'mangayomi_js',
      baseUrl: (meta['baseUrl'] ?? '').toString().trim(),
      iconUrl: (meta['iconUrl'] ?? '').toString().trim(),
      nsfw: meta['isNsfw'] == true,
      description: 'Ekstensi JS lokal ($fileName)',
      config: {
        'script': script,
        'sourceMeta': meta,
      },
      repoUrl: 'local-js',
    );
  }

  Future<void> installExtension(ExtensionManifest manifest) async {
    // 1. Mihon package install (Native Android PathClassLoader OR Windows/LAN Suwayomi)
    if (manifest.engine.toLowerCase() == 'suwayomi_pkg') {
      final pkgName = (manifest.config['pkgName'] ?? '').toString().trim();
      if (pkgName.isEmpty) {
        throw Exception('Package name ekstensi tidak valid');
      }

      if (_useNativeAndroidMihon) {
        await _installMihonNativeAndroid(manifest, pkgName);
        return;
      }

      final jarUrl = (manifest.config['jarUrl'] ?? '').toString().trim();
      final apkUrl = (manifest.config['apkUrl'] ?? '').toString().trim();
      List<SuwayomiSourceInfo> installedSources = const [];
      Object? lastError;

      // Strategy A (Preferred): Download the exact .jar built by the selected
      // repo directly via Flutter's DoH-enabled HTTP client and install via
      // Suwayomi's `installExternalExtension`. This bypasses Suwayomi's
      // cross-repo pkgName deduplication so FelipeGFA / Keiyoushi / Yūzōnō
      // extensions always install from the exact repo chosen by the user.
      if (jarUrl.isNotEmpty) {
        try {
          installedSources = await _downloadAndInstallSuwayomiPackage(
            packageUrl: jarUrl,
            pkgName: pkgName,
            fallbackExt: '.jar',
          );
        } catch (e) {
          lastError = e;
        }
      }

      // Strategy B: Fall back to Suwayomi store install (for legacy repos or
      // repos without jarUrl).
      if (installedSources.isEmpty) {
        try {
          if (manifest.repoUrl.startsWith('http://') ||
              manifest.repoUrl.startsWith('https://')) {
            await _suwayomi.addExtensionStore(manifest.repoUrl);
            await _suwayomi.fetchExtensions();
          }
          installedSources = await _suwayomi.installExtension(pkgName);
        } catch (e) {
          lastError = e;
        }
      }

      // Strategy C: Last-resort direct .apk upload if both above failed.
      if (installedSources.isEmpty && apkUrl.isNotEmpty) {
        try {
          installedSources = await _downloadAndInstallSuwayomiPackage(
            packageUrl: apkUrl,
            pkgName: pkgName,
            fallbackExt: '.apk',
          );
        } catch (e) {
          lastError = e;
        }
      }

      if (installedSources.isEmpty) {
        if (lastError != null) {
          throw Exception(
            'Gagal memasang ${manifest.name}: ${lastError.toString().replaceFirst('Exception: ', '')}',
          );
        }
        throw Exception(
          'Ekstensi ${manifest.name} terpasang di Suwayomi, namun tidak ditemukan source yang aktif.',
        );
      }

      // Remove any previous source entries for the same pkgName (for example
      // when switching an extension from Yūzōnō to FelipeGFA) so the Installed
      // section cleanly reflects the newly chosen repository.
      final existingInstalled = await _db.getInstalledExtensions();
      for (final prev in existingInstalled) {
        if (prev.engine == 'suwayomi_source' &&
            prev.manifest.config['pkgName'] == pkgName) {
          await _db.uninstallExtension(prev.id);
        }
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final settings = await _db.loadSettings();
      final preferredLangs = settings.enabledExtensionLanguages;

      // For multi-language packages with many languages (e.g. Hitomi with 30+ langs),
      // auto-enable only languages matching the user's filter (or ID/EN/ALL) so the
      // Sources tab isn't flooded immediately. All languages remain toggleable anytime.
      final enabledFlags = <bool>[];
      if (installedSources.length > 5) {
        for (final src in installedSources) {
          final match = preferredLangs.isNotEmpty
              ? LanguageCatalog.matches(src.lang, preferredLangs)
              : const {'all', 'id', 'en'}
                  .contains(LanguageCatalog.normalize(src.lang));
          enabledFlags.add(match);
        }
        if (!enabledFlags.any((e) => e)) {
          enabledFlags[0] = true;
        }
      } else {
        for (var i = 0; i < installedSources.length; i++) {
          enabledFlags.add(true);
        }
      }

      for (var i = 0; i < installedSources.length; i++) {
        final src = installedSources[i];
        final sourceManifest = ExtensionManifest(
          id: 'suwayomi.src.${src.id}',
          name: installedSources.length > 1
              ? '${src.name} (${src.lang.toUpperCase()})'
              : src.name,
          version: manifest.version,
          lang: src.lang,
          engine: 'suwayomi_source',
          baseUrl: _suwayomi.serverUrl,
          iconUrl: src.iconUrl.isNotEmpty ? src.iconUrl : manifest.iconUrl,
          nsfw: src.isNsfw || manifest.nsfw,
          description: 'Mihon Source ($pkgName)',
          config: {
            'suwayomiSourceId': src.id,
            'pkgName': pkgName,
            'pkgDisplayName': manifest.name,
            'supportsLatest': src.supportsLatest,
          },
          repoUrl: manifest.repoUrl,
        );
        await _db.upsertInstalledExtension(
          InstalledExtension(
            manifest: sourceManifest,
            isEnabled: enabledFlags[i],
            installedAt: now,
            repoUrl: manifest.repoUrl,
          ),
        );
      }
      return;
    }

    var finalManifest = manifest;

    // 2. Mangayomi JS extension install
    if (manifest.engine.toLowerCase() == 'mangayomi_js') {
      final existingScript = (manifest.config['script'] ?? '').toString().trim();
      if (existingScript.isEmpty) {
        final codeUrl =
            (manifest.config['sourceCodeUrl'] ?? '').toString().trim();
        if (codeUrl.isEmpty) {
          throw Exception('URL script JS tidak ditemukan untuk ${manifest.name}');
        }
        final resp = await _dio.get<String>(
          codeUrl,
          options: Options(responseType: ResponseType.plain),
        );
        final scriptBody = resp.data ?? '';
        if (scriptBody.trim().isEmpty) {
          throw Exception('File script JS kosong dari $codeUrl');
        }
        finalManifest = ExtensionManifest(
          id: manifest.id,
          name: manifest.name,
          version: manifest.version,
          lang: manifest.lang,
          engine: manifest.engine,
          baseUrl: manifest.baseUrl,
          iconUrl: manifest.iconUrl,
          nsfw: manifest.nsfw,
          description: manifest.description,
          config: {
            ...manifest.config,
            'script': scriptBody,
          },
          repoUrl: manifest.repoUrl,
        );
      }
    }

    final installed = InstalledExtension(
      manifest: finalManifest,
      isEnabled: true,
      installedAt: DateTime.now().millisecondsSinceEpoch,
      repoUrl: finalManifest.repoUrl,
    );
    await _db.upsertInstalledExtension(installed);
  }

  Future<List<SuwayomiSourceInfo>> _downloadAndInstallSuwayomiPackage({
    required String packageUrl,
    required String pkgName,
    required String fallbackExt,
  }) async {
    final uri = SecurityGuard.validateExternalExtensionUrl(packageUrl);
    final resp = await _dio.get<List<int>>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.bytes,
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    final bytes = resp.data;
    if (bytes == null || bytes.isEmpty) {
      throw Exception('File paket ekstensi kosong dari $packageUrl');
    }
    if (bytes.length > _maxExtensionPackageBytes) {
      throw Exception('Ukuran file paket ekstensi melebihi batas 50 MB');
    }
    final rawFileName =
        uri.pathSegments.isNotEmpty && uri.pathSegments.last.trim().isNotEmpty
            ? uri.pathSegments.last.trim()
            : '$pkgName$fallbackExt';
    return _suwayomi.installExternalExtensionFile(
      fileBytes: Uint8List.fromList(bytes),
      fileName: rawFileName,
      expectedPkgName: pkgName,
    );
  }

  Future<void> _installMihonNativeAndroid(
    ExtensionManifest manifest,
    String pkgName,
  ) async {
    var apkUrl = (manifest.config['apkUrl'] ?? '').toString().trim();
    if (apkUrl.isEmpty) {
      final jarUrl = (manifest.config['jarUrl'] ?? '').toString().trim();
      if (jarUrl.toLowerCase().endsWith('.jar')) {
        apkUrl = '${jarUrl.substring(0, jarUrl.length - 4)}.apk';
      }
    }
    if (apkUrl.isEmpty) {
      throw Exception(
        'URL file APK Android tidak tersedia untuk ${manifest.name} di repo ini.',
      );
    }

    final uri = SecurityGuard.validateExternalExtensionUrl(apkUrl);
    final resp = await _dio.get<List<int>>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.bytes,
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    final bytes = resp.data;
    if (bytes == null || bytes.isEmpty) {
      throw Exception('File APK ekstensi kosong dari $apkUrl');
    }
    if (bytes.length > _maxExtensionPackageBytes) {
      throw Exception('Ukuran file APK ekstensi melebihi batas 50 MB');
    }

    final loadedSources = await _nativeMihon.installExtensionApk(
      pkgName: pkgName,
      apkBytes: Uint8List.fromList(bytes),
    );
    if (loadedSources.isEmpty) {
      throw Exception(
        'Ekstensi ${manifest.name} terpasang, namun tidak ditemukan source yang aktif.',
      );
    }

    final existingInstalled = await _db.getInstalledExtensions();
    for (final prev in existingInstalled) {
      if ((prev.engine == 'native_mihon' ||
              prev.engine == 'suwayomi_source') &&
          prev.manifest.config['pkgName'] == pkgName) {
        await _db.uninstallExtension(prev.id);
      }
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final settings = await _db.loadSettings();
    final preferredLangs = settings.enabledExtensionLanguages;

    final enabledFlags = <bool>[];
    if (loadedSources.length > 5) {
      for (final src in loadedSources) {
        final match = preferredLangs.isNotEmpty
            ? LanguageCatalog.matches(src.lang, preferredLangs)
            : const {'all', 'id', 'en'}
                .contains(LanguageCatalog.normalize(src.lang));
        enabledFlags.add(match);
      }
      if (!enabledFlags.any((e) => e)) {
        enabledFlags[0] = true;
      }
    } else {
      for (var i = 0; i < loadedSources.length; i++) {
        enabledFlags.add(true);
      }
    }

    for (var i = 0; i < loadedSources.length; i++) {
      final src = loadedSources[i];
      final sourceManifest = ExtensionManifest(
        id: 'mihon.src.${src.id}',
        name: loadedSources.length > 1
            ? '${src.name} (${src.lang.toUpperCase()})'
            : src.name,
        version: manifest.version.isNotEmpty ? manifest.version : src.version,
        lang: src.lang,
        engine: 'native_mihon',
        baseUrl: src.baseUrl,
        iconUrl: manifest.iconUrl,
        nsfw: src.isNsfw || manifest.nsfw,
        description: 'Mihon Native Android ($pkgName)',
        config: {
          'nativeSourceId': src.id,
          'pkgName': pkgName,
          'pkgDisplayName': manifest.name,
          'supportsLatest': src.supportsLatest,
          'isConfigurable': src.isConfigurable,
        },
        repoUrl: manifest.repoUrl,
      );
      await _db.upsertInstalledExtension(
        InstalledExtension(
          manifest: sourceManifest,
          isEnabled: enabledFlags[i],
          installedAt: now,
          repoUrl: manifest.repoUrl,
        ),
      );
    }
  }

  Future<void> uninstallExtension(String id) async {
    final all = await _db.getInstalledExtensions();
    final target = all.where((e) => e.id == id).firstOrNull;
    if (target != null &&
        (target.engine == 'suwayomi_source' ||
            target.engine == 'native_mihon')) {
      final pkgName = (target.manifest.config['pkgName'] ?? '').toString();
      if (pkgName.isNotEmpty) {
        final samePkg = all
            .where((e) =>
                (e.engine == 'suwayomi_source' ||
                    e.engine == 'native_mihon') &&
                e.manifest.config['pkgName'] == pkgName)
            .toList();
        for (final ext in samePkg) {
          await _db.uninstallExtension(ext.id);
        }
        if (target.engine == 'native_mihon') {
          await _nativeMihon.uninstallExtension(pkgName);
        } else {
          await _suwayomi.uninstallExtension(pkgName);
        }
        return;
      }
    }
    await _db.uninstallExtension(id);
  }

  Future<void> setExtensionEnabled(String id, bool enabled) async {
    await _db.setExtensionEnabled(id, enabled);
  }

  Future<void> setMultipleExtensionsEnabled(Map<String, bool> states) async {
    for (final entry in states.entries) {
      await _db.setExtensionEnabled(entry.key, entry.value);
    }
  }

  Future<void> addRepo(String name, String url) async {
    final normalizedUrl = normalizeRepoUrl(url);
    await _db.addExtensionRepo(name, normalizedUrl);
  }

  Future<void> deleteRepo(int repoId) async {
    final repos = await _db.getExtensionRepos();
    final target = repos.where((r) => r.id == repoId).firstOrNull;
    await _db.deleteExtensionRepo(repoId);
    if (target != null &&
        isMihonRepoUrl(target.url) &&
        !_useNativeAndroidMihon) {
      await _suwayomi.removeExtensionStore(target.url);
    }
  }
}
