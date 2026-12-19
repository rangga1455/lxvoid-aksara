import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/security_guard.dart';
import '../models/enums.dart';
import '../models/source_preference.dart';
import 'doh_service.dart';
import 'local_doh_socks5_proxy.dart';

class SuwayomiExtensionInfo {
  const SuwayomiExtensionInfo({
    required this.pkgName,
    required this.name,
    required this.lang,
    required this.versionName,
    required this.iconUrl,
    required this.isInstalled,
    required this.hasUpdate,
    required this.isNsfw,
    required this.storeIndexUrl,
  });

  final String pkgName;
  final String name;
  final String lang;
  final String versionName;
  final String iconUrl;
  final bool isInstalled;
  final bool hasUpdate;
  final bool isNsfw;
  final String storeIndexUrl;
}

class SuwayomiSourceInfo {
  const SuwayomiSourceInfo({
    required this.id,
    required this.name,
    required this.displayName,
    required this.lang,
    required this.iconUrl,
    required this.supportsLatest,
    required this.pkgName,
    this.isNsfw = false,
  });

  final String id;
  final String name;
  final String displayName;
  final String lang;
  final String iconUrl;
  final bool supportsLatest;
  final String pkgName;
  final bool isNsfw;
}

/// Manages local auto-start (Windows) or remote LAN connection (Android/Windows)
/// to Suwayomi-Server so Mihon / Yuzono (`index.pb`) & Keiyoushi extensions work
/// seamlessly inside Lxvoid Aksara.
class SuwayomiBridgeService {
  SuwayomiBridgeService._();
  static final SuwayomiBridgeService instance = SuwayomiBridgeService._();

  static const String defaultLocalUrl = 'http://127.0.0.1:4567';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 45),
    ),
  );

  String _serverUrl = defaultLocalUrl;
  String get serverUrl => _serverUrl;

  Process? _localProcess;
  Future<void>? _startingFuture;
  bool _isRunning = false;
  bool get isRunning => _isRunning;

  void setServerUrl(String url) {
    final trimmed = url.trim().replaceAll(RegExp(r'/+$'), '');
    _serverUrl = trimmed.isEmpty ? defaultLocalUrl : trimmed;
  }

  String resolveUrl(String pathOrUrl) {
    final trimmed = pathOrUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      return '$_serverUrl$trimmed';
    }
    return '$_serverUrl/$trimmed';
  }

  Future<bool> ping() async {
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '$_serverUrl/api/graphql',
        data: {'query': '{ aboutServer { name version } }'},
        options: Options(
          contentType: Headers.jsonContentType,
          sendTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 3),
        ),
      );
      final ok = resp.data?['data']?['aboutServer'] != null;
      _isRunning = ok;
      return ok;
    } catch (_) {
      _isRunning = false;
      return false;
    }
  }

  /// Ensures Suwayomi-Server is reachable. On Windows + localhost, silently boots
  /// the bundled `engine/suwayomi-server.jar` automatically if not already running,
  /// and routes its outbound connections through our local DoH SOCKS5 bridge.
  Future<void> ensureRunning() async {
    final isLocalTarget = _serverUrl.contains('127.0.0.1') ||
        _serverUrl.contains('localhost');

    if (Platform.isWindows && isLocalTarget) {
      await _syncLocalDohProxyIfNeeded();
    }

    if (await ping()) {
      if (Platform.isWindows && isLocalTarget) {
        await _applySocksProxySettingsToRunningServer();
      }
      return;
    }

    if (!Platform.isWindows || !isLocalTarget) {
      throw Exception(
        'Suwayomi Engine di $_serverUrl tidak terjangkau. '
        'Pastikan PC/Server Suwayomi aktif atau atur URL di Pengaturan → Lanjutan.',
      );
    }

    _startingFuture ??= _startLocalWindowsServer().whenComplete(() {
      _startingFuture = null;
    });
    await _startingFuture;
  }

  bool _socksConfiguredOnServer = false;

  Future<int?> _syncLocalDohProxyIfNeeded() async {
    if (DohService.instance.provider == DohProviderOption.none) {
      return null;
    }
    return LocalDohSocks5Proxy.instance.ensureStarted();
  }

  /// Syncs the active Lxvoid Aksara DoH setting to an already-running local Suwayomi instance.
  Future<void> syncDohSettings() async {
    final isLocalTarget = _serverUrl.contains('127.0.0.1') ||
        _serverUrl.contains('localhost');
    if (!Platform.isWindows || !isLocalTarget) return;
    _socksConfiguredOnServer = false;
    await _syncLocalDohProxyIfNeeded();
    if (await ping()) {
      await _applySocksProxySettingsToRunningServer();
    }
  }

  Future<void> _applySocksProxySettingsToRunningServer() async {
    if (_socksConfiguredOnServer) return;
    final useDoh = DohService.instance.provider != DohProviderOption.none;
    int? proxyPort;
    if (useDoh) {
      proxyPort = await LocalDohSocks5Proxy.instance.ensureStarted();
    }
    try {
      await _dio.post<Map<String, dynamic>>(
        '$_serverUrl/api/graphql',
        data: {
          'query': r'''
            mutation SetSocks($enabled: Boolean!, $host: String!, $port: String!) {
              setSettings(input: { settings: {
                socksProxyEnabled: $enabled,
                socksProxyVersion: 5,
                socksProxyHost: $host,
                socksProxyPort: $port
              } }) {
                settings { socksProxyEnabled socksProxyPort }
              }
            }
          ''',
          'variables': {
            'enabled': useDoh,
            'host': '127.0.0.1',
            'port': useDoh ? '$proxyPort' : '',
          },
        },
        options: Options(contentType: Headers.jsonContentType),
      );
      _socksConfiguredOnServer = true;
    } catch (_) {}
  }

  Future<void> _startLocalWindowsServer() async {
    final jarFile = await _locateServerJar();
    if (jarFile == null) {
      throw Exception(
        'File runtime engine/suwayomi-server.jar tidak ditemukan. '
        'Letakkan suwayomi-server.jar di folder engine sebelah aplikasi.',
      );
    }

    final dataDir = Directory(p.join(jarFile.parent.path, 'data'));
    if (!await dataDir.exists()) {
      await dataDir.create(recursive: true);
    }

    final uri = Uri.tryParse(_serverUrl);
    final port = uri?.hasPort == true ? uri!.port : 4567;
    final useDoh = DohService.instance.provider != DohProviderOption.none;
    final socksPort = useDoh
        ? await LocalDohSocks5Proxy.instance.ensureStarted()
        : 0;

    try {
      _localProcess = await Process.start(
        'java',
        [
          '-Xmx512m',
          '-XX:+UseSerialGC',
          '-Dsuwayomi.tachidesk.config.server.rootDir=${dataDir.path}',
          '-Dsuwayomi.tachidesk.config.server.ip=127.0.0.1',
          '-Dsuwayomi.tachidesk.config.server.port=$port',
          '-Dsuwayomi.tachidesk.config.server.initialOpenInBrowserEnabled=false',
          '-Dsuwayomi.tachidesk.config.server.systemTrayEnabled=false',
          '-Dsuwayomi.tachidesk.config.server.webUIEnabled=false',
          '-Dsuwayomi.tachidesk.config.server.kcefEnabled=false',
          '-Dsuwayomi.tachidesk.config.server.socksProxyEnabled=$useDoh',
          '-Dsuwayomi.tachidesk.config.server.socksProxyVersion=5',
          '-Dsuwayomi.tachidesk.config.server.socksProxyHost=127.0.0.1',
          '-Dsuwayomi.tachidesk.config.server.socksProxyPort=${useDoh ? socksPort : ''}',
          '-jar',
          jarFile.path,
        ],
        runInShell: false,
      );
      // Drain stdout/stderr asynchronously so buffers never block the JVM
      _localProcess!.stdout.drain<void>().ignore();
      _localProcess!.stderr.drain<void>().ignore();
    } catch (e) {
      throw Exception(
        'Gagal menjalankan Java untuk Mihon/Suwayomi Engine: $e. '
        'Pastikan Java (JRE/JDK) sudah terpasang di Windows.',
      );
    }

    for (var i = 0; i < 35; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (await ping()) {
        await _applySocksProxySettingsToRunningServer();
        return;
      }
    }

    throw Exception(
      'Mihon/Suwayomi Engine terlalu lama merespons di $_serverUrl.',
    );
  }

  Future<File?> _locateServerJar() async {
    final candidates = <String>[];

    // 1. Next to executable (portable release)
    final exeDir = p.dirname(Platform.resolvedExecutable);
    candidates.add(p.join(exeDir, 'engine', 'suwayomi-server.jar'));

    // 2. Walk up from executable (handles build/windows/x64/runner/Release -> project root)
    var current = Directory(exeDir);
    for (var i = 0; i < 6; i++) {
      candidates.add(p.join(current.path, 'engine', 'suwayomi-server.jar'));
      final parent = current.parent;
      if (parent.path == current.path) break;
      current = parent;
    }

    // 3. Current working directory
    candidates.add(p.join(Directory.current.path, 'engine', 'suwayomi-server.jar'));

    // 4. App support dir
    try {
      final support = await getApplicationSupportDirectory();
      candidates.add(p.join(support.path, 'engine', 'suwayomi-server.jar'));
    } catch (_) {}

    for (final path in candidates) {
      final f = File(path);
      if (await f.exists()) return f;
    }
    return null;
  }

  Future<void> stopLocalServer() async {
    _localProcess?.kill();
    _localProcess = null;
    _isRunning = false;
    _socksConfiguredOnServer = false;
    await LocalDohSocks5Proxy.instance.stop();
  }

  // ==================== GRAPHQL OPERATIONS ====================

  Future<Map<String, dynamic>> graphql(
    String query, {
    Map<String, dynamic>? variables,
  }) async {
    await ensureRunning();
    final resp = await _dio.post<Map<String, dynamic>>(
      '$_serverUrl/api/graphql',
      data: {
        'query': query,
        'variables': ?variables,
      },
      options: Options(contentType: Headers.jsonContentType),
    );
    final body = resp.data ?? const {};
    final errors = body['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final msg = first is Map ? first['message'] : first.toString();
      throw Exception('Suwayomi GraphQL error: $msg');
    }
    return (body['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<String?> addExtensionStore(String indexUrl) async {
    final data = await graphql(
      r'''
      mutation AddStore($url: String!) {
        addExtensionStore(input: { indexUrl: $url }) {
          extensionStore {
            indexUrl
            name
          }
        }
      }
      ''',
      variables: {'url': indexUrl.trim()},
    );
    final store = data['addExtensionStore']?['extensionStore'];
    if (store is Map) {
      return store['name']?.toString();
    }
    return null;
  }

  Future<void> removeExtensionStore(String indexUrl) async {
    try {
      if (!await ping()) return;
      await graphql(
        r'''
        mutation RemoveStore($url: String!) {
          removeExtensionStore(input: { indexUrl: $url }) {
            extensionStore {
              indexUrl
            }
          }
        }
        ''',
        variables: {'url': indexUrl.trim()},
      );
    } catch (_) {}
  }

  Future<List<SuwayomiExtensionInfo>> fetchExtensions() async {
    final data = await graphql(r'''
      mutation {
        fetchExtensions(input: {}) {
          extensions {
            pkgName
            name
            lang
            versionName
            iconUrl
            isInstalled
            hasUpdate
            contentWarning
            storeIndexUrl
          }
        }
      }
    ''');
    final rawList = (data['fetchExtensions']?['extensions'] as List?) ?? const [];
    return rawList.whereType<Map>().map((raw) {
      final m = raw.cast<String, dynamic>();
      final warning = (m['contentWarning'] ?? '').toString().toUpperCase();
      final isNsfw = warning.contains('NSFW') || warning.contains('ADULT');
      return SuwayomiExtensionInfo(
        pkgName: (m['pkgName'] ?? '').toString(),
        name: (m['name'] ?? 'Extension').toString(),
        lang: (m['lang'] ?? 'all').toString().toLowerCase(),
        versionName: (m['versionName'] ?? '1.0').toString(),
        iconUrl: resolveUrl((m['iconUrl'] ?? '').toString()),
        isInstalled: m['isInstalled'] == true,
        hasUpdate: m['hasUpdate'] == true,
        isNsfw: isNsfw,
        storeIndexUrl: (m['storeIndexUrl'] ?? '').toString(),
      );
    }).toList();
  }

  Future<List<SuwayomiSourceInfo>> installExtension(String pkgName) async {
    await graphql(
      r'''
      mutation InstallExt($pkg: String!) {
        updateExtension(input: { id: $pkg, patch: { install: true } }) {
          extension {
            pkgName
            isInstalled
          }
        }
      }
      ''',
      variables: {'pkg': pkgName},
    );
    final allSources = await listSources();
    return allSources.where((s) => s.pkgName == pkgName).toList();
  }

  /// Installs a specific `.jar` (preferred for Mihon v2 on JVM) or `.apk` file
  /// directly via Suwayomi's GraphQL multipart `installExternalExtension`
  /// mutation, guaranteeing the exact repo build chosen by the user is installed
  /// even when multiple repos share the same `pkgName`.
  Future<List<SuwayomiSourceInfo>> installExternalExtensionFile({
    required Uint8List fileBytes,
    required String fileName,
    required String expectedPkgName,
  }) async {
    await ensureRunning();

    final safeBase = SecurityGuard.sanitizePathSegment(fileName);
    final lowerName = safeBase.toLowerCase();
    final finalName = (lowerName.endsWith('.jar') || lowerName.endsWith('.apk'))
        ? safeBase
        : '$safeBase.jar';

    final operations = jsonEncode({
      'query': r'''
        mutation InstallExtFile($file: Upload!) {
          installExternalExtension(input: { extensionFile: $file }) {
            extension {
              pkgName
              name
              isInstalled
              versionName
            }
          }
        }
      ''',
      'variables': {'file': null},
    });

    final formData = FormData.fromMap({
      'operations': operations,
      'map': '{"0":["variables.file"]}',
      '0': MultipartFile.fromBytes(
        fileBytes,
        filename: finalName,
      ),
    });

    final resp = await _dio.post<Map<String, dynamic>>(
      '$_serverUrl/api/graphql',
      data: formData,
      options: Options(
        receiveTimeout: const Duration(seconds: 60),
      ),
    );

    final body = resp.data ?? const {};
    final errors = body['errors'];
    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      final msg = first is Map ? first['message'] : first.toString();
      throw Exception('Suwayomi GraphQL error: $msg');
    }

    final extData = body['data']?['installExternalExtension']?['extension'];
    final installedPkg = (extData is Map && extData['pkgName'] != null)
        ? extData['pkgName'].toString()
        : expectedPkgName;

    final allSources = await listSources();
    return allSources
        .where((s) => s.pkgName == installedPkg || s.pkgName == expectedPkgName)
        .toList();
  }

  Future<void> updateExtension(String pkgName) async {
    await graphql(
      r'''
      mutation UpdateExt($pkg: String!) {
        updateExtension(input: { id: $pkg, patch: { update: true } }) {
          extension {
            pkgName
          }
        }
      }
      ''',
      variables: {'pkg': pkgName},
    );
  }

  Future<void> uninstallExtension(String pkgName) async {
    try {
      await graphql(
        r'''
        mutation UninstallExt($pkg: String!) {
          updateExtension(input: { id: $pkg, patch: { uninstall: true } }) {
            extension {
              pkgName
            }
          }
        }
        ''',
        variables: {'pkg': pkgName},
      );
    } catch (_) {}
  }

  Future<List<SuwayomiSourceInfo>> listSources() async {
    final data = await graphql(r'''
      query {
        sources {
          nodes {
            id
            name
            displayName
            lang
            iconUrl
            supportsLatest
            contentWarning
            extension {
              pkgName
            }
          }
        }
      }
    ''');
    final nodes = (data['sources']?['nodes'] as List?) ?? const [];
    return nodes.whereType<Map>().map((raw) {
      final m = raw.cast<String, dynamic>();
      final ext = m['extension'];
      final pkg = ext is Map ? (ext['pkgName'] ?? '').toString() : '';
      final cw = (m['contentWarning'] ?? '').toString().toUpperCase();
      return SuwayomiSourceInfo(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? 'Source').toString(),
        displayName: (m['displayName'] ?? m['name'] ?? 'Source').toString(),
        lang: (m['lang'] ?? 'all').toString().toLowerCase(),
        iconUrl: resolveUrl((m['iconUrl'] ?? '').toString()),
        supportsLatest: m['supportsLatest'] != false,
        pkgName: pkg,
        isNsfw: cw.contains('NSFW') || cw.contains('ADULT'),
      );
    }).toList();
  }

  // ==================== PER-SOURCE PREFERENCES ====================

  /// Reads a Mihon source's `ConfigurableSource` preferences (mirror/domain,
  /// image quality, ...). Returns an empty list for non-configurable sources.
  Future<List<SourcePreference>> fetchSourcePreferences(String sourceId) async {
    final data = await graphql(
      '''
      query SourcePreferences(\$id: LongString!) {
        source(id: \$id) {
          id
          isConfigurable
          preferences {
            ${SourcePreference.graphqlSelection}
          }
        }
      }
      ''',
      variables: {'id': sourceId},
    );
    final source = data['source'];
    if (source is! Map) return const [];
    return SourcePreference.parseList(source['preferences']);
  }

  /// Persists one preference change via `updateSourcePreference` and returns
  /// the refreshed preference list (other preferences may depend on it).
  Future<List<SourcePreference>> updateSourcePreference({
    required String sourceId,
    required SourcePreference preference,
    required Object value,
  }) async {
    final data = await graphql(
      '''
      mutation UpdateSourcePreference(\$input: UpdateSourcePreferenceInput!) {
        updateSourcePreference(input: \$input) {
          preferences {
            ${SourcePreference.graphqlSelection}
          }
        }
      }
      ''',
      variables: {
        'input': {
          'source': sourceId,
          'change': preference.changeFor(value),
        },
      },
    );
    final payload = data['updateSourcePreference'];
    if (payload is! Map) return fetchSourcePreferences(sourceId);
    return SourcePreference.parseList(payload['preferences']);
  }
}
