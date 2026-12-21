import 'dart:io';

import 'package:flutter/services.dart';

import '../models/enums.dart';
import '../models/source_preference.dart';

class NativeMihonSourceInfo {
  const NativeMihonSourceInfo({
    required this.id,
    required this.name,
    required this.displayName,
    required this.lang,
    required this.baseUrl,
    required this.supportsLatest,
    required this.isNsfw,
    required this.isConfigurable,
    required this.pkgName,
    required this.version,
  });

  final String id;
  final String name;
  final String displayName;
  final String lang;
  final String baseUrl;
  final bool supportsLatest;
  final bool isNsfw;
  final bool isConfigurable;
  final String pkgName;
  final String version;

  factory NativeMihonSourceInfo.fromMap(Map<dynamic, dynamic> raw) {
    return NativeMihonSourceInfo(
      id: (raw['id'] ?? '').toString(),
      name: (raw['name'] ?? '').toString(),
      displayName: (raw['displayName'] ?? raw['name'] ?? '').toString(),
      lang: (raw['lang'] ?? 'en').toString().toLowerCase(),
      baseUrl: (raw['baseUrl'] ?? '').toString(),
      supportsLatest: raw['supportsLatest'] != false,
      isNsfw: raw['isNsfw'] == true,
      isConfigurable: raw['isConfigurable'] == true,
      pkgName: (raw['pkgName'] ?? '').toString(),
      version: (raw['version'] ?? '1.0').toString(),
    );
  }
}

/// Dart-side bridge to Lxvoid Aksara's on-device Android Mihon `.apk` extension
/// runtime (`com.lxvoid.aksara/mihon`). Allows Android users to install and run
/// Mihon / Keiyoushi / Yūzōnō / FelipeGFA extensions standalone with zero PC or
/// Suwayomi-Server required.
class NativeMihonBridgeService {
  NativeMihonBridgeService._();
  static final NativeMihonBridgeService instance = NativeMihonBridgeService._();

  static const MethodChannel _channel = MethodChannel('com.lxvoid.aksara/mihon');
  static const String _proxyMarker = '/mihon-proxy/';

  String? _proxyOrigin;
  String? _proxyBaseUrl;

  bool get isSupported => Platform.isAndroid;
  String? get proxyOrigin => _proxyOrigin;
  String? get proxyBaseUrl => _proxyBaseUrl;

  /// Boots the native loopback image proxy info and syncs DoH + User-Agent
  /// configuration on startup. Safe no-op on non-Android platforms and tests.
  Future<void> initialize({
    required DohProviderOption dohProvider,
    String customUserAgent = '',
  }) async {
    if (!isSupported) return;
    try {
      await syncNetworkConfig(
        dohProvider: dohProvider,
        customUserAgent: customUserAgent,
      );
      await refreshProxyInfo();
    } catch (_) {}
  }

  Future<void> refreshProxyInfo() async {
    if (!isSupported) return;
    final info = await _invoke<Map<dynamic, dynamic>>('getProxyInfo');
    if (info != null) {
      final origin = info['origin']?.toString() ?? '';
      final base = info['baseUrl']?.toString() ?? '';
      if (origin.isNotEmpty && !origin.endsWith(':0')) {
        _proxyOrigin = origin;
      }
      if (base.isNotEmpty && !base.contains(':0/')) {
        _proxyBaseUrl = base;
      }
    }
  }

  Future<void> syncNetworkConfig({
    required DohProviderOption dohProvider,
    String customUserAgent = '',
  }) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('syncNetworkConfig', {
        'dohProvider': dohProvider.code,
        'userAgent': customUserAgent.trim(),
      });
    } catch (_) {}
  }

  /// Rewrites any previously persisted loopback proxy URL
  /// (`http://127.0.0.1:<oldPort>/mihon-proxy/<oldToken>/<rest>`) to the active
  /// session's port & token so Library / History / Updates covers survive app
  /// restarts seamlessly.
  String normalizeProxyUrl(String url) {
    final currentBase = _proxyBaseUrl;
    if (currentBase == null || currentBase.isEmpty) return url;
    final rest = _extractProxyRest(url);
    if (rest == null) return url;
    return '$currentBase/$rest';
  }

  /// Returns a stable cache key independent of ephemeral loopback port &
  /// session token so disk-cached covers hit cleanly across restarts.
  String? stableCacheKeyForProxyUrl(String url) {
    final rest = _extractProxyRest(url);
    if (rest == null) return null;
    return 'mihon_proxy:$rest';
  }

  static String? _extractProxyRest(String url) {
    if (!url.startsWith('http://127.0.0.1:')) return null;
    final markerIdx = url.indexOf(_proxyMarker);
    if (markerIdx < 0) return null;
    final afterMarker = markerIdx + _proxyMarker.length;
    final slashAfterToken = url.indexOf('/', afterMarker);
    if (slashAfterToken < 0 || slashAfterToken + 1 >= url.length) return null;
    return url.substring(slashAfterToken + 1);
  }

  Future<List<NativeMihonSourceInfo>> installExtensionApk({
    required String pkgName,
    required Uint8List apkBytes,
  }) async {
    await refreshProxyInfo();
    final raw = await _invoke<List<dynamic>>('installExtension', {
      'pkgName': pkgName,
      'apkBytes': apkBytes,
    });
    if (raw == null) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(NativeMihonSourceInfo.fromMap)
        .toList();
  }

  Future<void> uninstallExtension(String pkgName) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('uninstallExtension', {
        'pkgName': pkgName,
      });
    } catch (_) {}
  }

  Future<List<NativeMihonSourceInfo>> listLoadedSources() async {
    if (!isSupported) return const [];
    final raw = await _invoke<List<dynamic>>('listLoadedSources');
    if (raw == null) return const [];
    return raw
        .whereType<Map<dynamic, dynamic>>()
        .map(NativeMihonSourceInfo.fromMap)
        .toList();
  }

  Future<Map<String, dynamic>> fetchPopular(String sourceId, int page) async {
    await _ensureProxyReady();
    final raw = await _invoke<Map<dynamic, dynamic>>('fetchPopular', {
      'sourceId': sourceId,
      'page': page,
    });
    return _castStringMap(raw);
  }

  Future<Map<String, dynamic>> fetchLatest(String sourceId, int page) async {
    await _ensureProxyReady();
    final raw = await _invoke<Map<dynamic, dynamic>>('fetchLatest', {
      'sourceId': sourceId,
      'page': page,
    });
    return _castStringMap(raw);
  }

  Future<Map<String, dynamic>> search(
    String sourceId,
    String query,
    int page, {
    List<Map<String, dynamic>>? filters,
  }) async {
    await _ensureProxyReady();
    final raw = await _invoke<Map<dynamic, dynamic>>('search', {
      'sourceId': sourceId,
      'query': query,
      'page': page,
      if (filters != null && filters.isNotEmpty) 'filters': filters,
    });
    return _castStringMap(raw);
  }

  Future<List<dynamic>> getFilters(
    String sourceId, {
    bool forceRefresh = false,
  }) async {
    final raw = await _invoke<List<dynamic>>('getFilters', {
      'sourceId': sourceId,
      if (forceRefresh) 'forceRefresh': true,
    });
    return raw ?? const [];
  }

  Future<Map<String, dynamic>> fetchMangaDetails(
    String sourceId, {
    required String mangaUrl,
    required String title,
    String? thumbnailUrl,
    bool forceRefresh = false,
  }) async {
    await _ensureProxyReady();
    final raw = await _invoke<Map<dynamic, dynamic>>('fetchMangaDetails', {
      'sourceId': sourceId,
      'mangaUrl': mangaUrl,
      'title': title,
      'thumbnailUrl': thumbnailUrl ?? '',
      if (forceRefresh) 'forceRefresh': true,
    });
    return _castStringMap(raw);
  }

  Future<List<dynamic>> fetchChapters(
    String sourceId, {
    required String mangaUrl,
    required String title,
    bool forceRefresh = false,
  }) async {
    final raw = await _invoke<List<dynamic>>('fetchChapters', {
      'sourceId': sourceId,
      'mangaUrl': mangaUrl,
      'title': title,
      if (forceRefresh) 'forceRefresh': true,
    });
    return raw ?? const [];
  }

  Future<List<dynamic>> fetchChapterPages(
    String sourceId, {
    required String chapterUrl,
    required String chapterName,
    bool forceRefresh = false,
  }) async {
    await _ensureProxyReady();
    final raw = await _invoke<List<dynamic>>('fetchChapterPages', {
      'sourceId': sourceId,
      'chapterUrl': chapterUrl,
      'chapterName': chapterName,
      if (forceRefresh) 'forceRefresh': true,
    });
    return raw ?? const [];
  }

  Future<void> clearHttpCache({String? sourceId}) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('clearHttpCache', {
        if (sourceId != null && sourceId.isNotEmpty) 'sourceId': sourceId,
      });
    } catch (_) {}
  }

  Future<String> getMangaWebUrl(
    String sourceId, {
    required String mangaUrl,
    String title = '',
  }) async {
    if (!isSupported) return '';
    try {
      final raw = await _channel.invokeMethod<String>('getMangaWebUrl', {
        'sourceId': sourceId,
        'mangaUrl': mangaUrl,
        'title': title,
      });
      return raw?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<String> getChapterWebUrl(
    String sourceId, {
    required String chapterUrl,
    String chapterName = '',
  }) async {
    if (!isSupported) return '';
    try {
      final raw = await _channel.invokeMethod<String>('getChapterWebUrl', {
        'sourceId': sourceId,
        'chapterUrl': chapterUrl,
        'chapterName': chapterName,
      });
      return raw?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<List<SourcePreference>> fetchSourcePreferences(String sourceId) async {
    final raw = await _invoke<List<dynamic>>('getSourcePreferences', {
      'sourceId': sourceId,
    });
    return SourcePreference.parseList(raw);
  }

  Future<List<SourcePreference>> updateSourcePreference({
    required String sourceId,
    required SourcePreference preference,
    required Object value,
  }) async {
    final normalizedValue = value is Set<String> ? value.toList() : value;
    final raw = await _invoke<List<dynamic>>('updateSourcePreference', {
      'sourceId': sourceId,
      'position': preference.position,
      'key': preference.key,
      'value': normalizedValue,
    });
    return SourcePreference.parseList(raw);
  }

  Future<void> _ensureProxyReady() async {
    if (_proxyBaseUrl == null || _proxyBaseUrl!.isEmpty) {
      await refreshProxyInfo();
    }
  }

  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    if (!isSupported) {
      throw Exception(
        'Loader Mihon native hanya tersedia di Android. Gunakan Suwayomi di Windows.',
      );
    }
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      final msg = (e.message ?? '').trim();
      throw Exception(msg.isNotEmpty ? msg : 'Gagal menjalankan ekstensi Mihon (${e.code})');
    } on MissingPluginException {
      throw Exception(
        'Runtime ekstensi Mihon native belum aktif di perangkat ini.',
      );
    }
  }

  Map<String, dynamic> _castStringMap(Map<dynamic, dynamic>? raw) {
    if (raw == null) return const {};
    return raw.map((k, v) => MapEntry(k.toString(), v));
  }
}
