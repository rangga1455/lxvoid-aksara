import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/enums.dart';

class _DnsCacheEntry {
  const _DnsCacheEntry(this.addresses, this.expiresAt);
  final List<InternetAddress> addresses;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Cross-platform DNS over HTTPS (DoH) resolver for Android & Windows.
/// Uses RFC 8484 JSON DoH endpoints with TTL caching and single-flight dedup.
class DohService {
  DohService._();
  static final DohService instance = DohService._();

  static const Duration negativeCacheTtl = Duration(seconds: 45);
  static const int _maxCacheEntries = 512;

  DohProviderOption _provider = DohProviderOption.cloudflare;
  DohProviderOption get provider => _provider;

  String? _lastWorkingEndpoint;
  HttpClient Function()? _rawClientFactory;
  final Map<String, _DnsCacheEntry> _cache = {};
  final Map<String, Future<List<InternetAddress>>> _inFlight = {};

  /// Optional override used strictly in unit tests to simulate DoH responses
  /// without performing live network requests.
  @visibleForTesting
  Future<List<InternetAddress>> Function(
    String host,
    DohProviderOption option,
  )? debugResolverOverride;

  static const Set<String> _dohHosts = {
    '1.1.1.1',
    '1.0.0.1',
    'cloudflare-dns.com',
    '8.8.8.8',
    '8.8.4.4',
    'dns.google',
    '9.9.9.9',
    'dns.quad9.net',
    '94.140.14.14',
    'dns.adguard-dns.com',
  };

  void setProvider(DohProviderOption next) {
    if (_provider != next) {
      _provider = next;
      _lastWorkingEndpoint = null;
      _cache.clear();
    }
  }

  void clearCache() {
    _cache.clear();
  }

  bool shouldUseDohForHost(String host) {
    if (_provider == DohProviderOption.none) return false;
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty || lower == 'localhost' || lower.endsWith('.local')) {
      return false;
    }
    if (InternetAddress.tryParse(lower) != null) return false;
    if (_dohHosts.contains(lower)) return false;
    return true;
  }

  Future<List<InternetAddress>> resolveHost(String host) {
    final lower = host.trim().toLowerCase();
    final cached = _cache[lower];
    if (cached != null && !cached.isExpired) {
      return Future.value(cached.addresses);
    }

    return _inFlight.putIfAbsent(lower, () async {
      try {
        final override = debugResolverOverride;
        final _DnsCacheEntry result;
        if (override != null) {
          final resolved = await override(lower, _provider);
          result = resolved.isNotEmpty
              ? _DnsCacheEntry(
                  resolved,
                  DateTime.now().add(const Duration(seconds: 300)),
                )
              : _DnsCacheEntry(
                  const [],
                  DateTime.now().add(negativeCacheTtl),
                );
        } else {
          result = await _queryProvider(lower, _provider);
        }

        _putCache(
          lower,
          result.addresses.isNotEmpty
              ? result
              : _DnsCacheEntry(
                  const [],
                  DateTime.now().add(negativeCacheTtl),
                ),
        );
        return result.addresses;
      } catch (_) {
        _putCache(
          lower,
          _DnsCacheEntry(const [], DateTime.now().add(negativeCacheTtl)),
        );
        return const [];
      } finally {
        _inFlight.remove(lower);
      }
    });
  }

  void _putCache(String host, _DnsCacheEntry entry) {
    if (_cache.length >= _maxCacheEntries) {
      _cache.removeWhere((_, v) => v.isExpired);
      if (_cache.length >= _maxCacheEntries && _cache.isNotEmpty) {
        _cache.remove(_cache.keys.first);
      }
    }
    _cache[host] = entry;
  }

  Future<_DnsCacheEntry> _queryProvider(
    String host,
    DohProviderOption option,
  ) async {
    // Try the user's selected provider first (IP-literal endpoints have no SNI
    // to block), then automatically fail over to other healthy DoH providers
    // so Indonesian ISPs that block 1.1.1.1 still work without Android Private DNS.
    final orderedProviders = <DohProviderOption>[
      option,
      for (final p in const [
        DohProviderOption.cloudflare,
        DohProviderOption.google,
        DohProviderOption.quad9,
        DohProviderOption.adguard,
      ])
        if (p != option) p,
    ];

    final endpoints = <String>[];
    final sticky = _lastWorkingEndpoint;
    if (sticky != null && sticky.isNotEmpty) {
      endpoints.add(sticky);
    }
    for (final p in orderedProviders) {
      if (p.primaryEndpoint.isNotEmpty &&
          !endpoints.contains(p.primaryEndpoint)) {
        endpoints.add(p.primaryEndpoint);
      }
      if (p.fallbackEndpoint.isNotEmpty &&
          !endpoints.contains(p.fallbackEndpoint)) {
        endpoints.add(p.fallbackEndpoint);
      }
    }

    for (final base in endpoints) {
      try {
        final uri = Uri.parse(base).replace(
          queryParameters: {
            'name': host,
            'type': 'A',
          },
        );
        final entry = await _fetchDnsJson(uri);
        if (entry != null && entry.addresses.isNotEmpty) {
          _lastWorkingEndpoint = base;
          return entry;
        }
      } catch (_) {
        // Try next DoH endpoint
      }
    }
    return _DnsCacheEntry(const [], DateTime.now());
  }

  Future<_DnsCacheEntry?> _fetchDnsJson(Uri uri) async {
    final client = _rawClientFactory != null ? _rawClientFactory!() : HttpClient();
    client.connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('Accept', 'application/dns-json');
      final res = await req.close().timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;

      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;

      final answers = decoded['Answer'];
      if (answers is! List) return null;

      final addresses = <InternetAddress>[];
      int minTtl = 300;
      for (final ans in answers) {
        if (ans is! Map) continue;
        final type = (ans['type'] as num?)?.toInt();
        // Type 1 = A (IPv4), Type 28 = AAAA (IPv6)
        if (type != 1 && type != 28) continue;
        final data = ans['data']?.toString().trim() ?? '';
        final parsed = InternetAddress.tryParse(data);
        if (parsed != null) {
          addresses.add(parsed);
          final ttl = (ans['TTL'] as num?)?.toInt();
          if (ttl != null && ttl > 0 && ttl < minTtl) {
            minTtl = ttl;
          }
        }
      }

      if (addresses.isEmpty) return null;
      final clampedTtl = minTtl.clamp(60, 600);
      return _DnsCacheEntry(
        addresses,
        DateTime.now().add(Duration(seconds: clampedTtl)),
      );
    } finally {
      client.close(force: true);
    }
  }
}

/// Global HttpOverrides wiring DohService into dart:io HttpClient so Dio,
/// CachedNetworkImage, and standard HTTP requests all benefit from DoH
/// while preserving strict TLS SNI and X.509 certificate verification.
class DohHttpOverrides extends HttpOverrides {
  DohHttpOverrides() {
    DohService.instance._rawClientFactory = () => super.createHttpClient(null);
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) {
      return _connectWithDoh(uri, proxyHost, proxyPort, context);
    };
    return client;
  }

  Future<ConnectionTask<Socket>> _connectWithDoh(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
    SecurityContext? context,
  ) async {
    if (proxyHost != null) {
      return Socket.startConnect(proxyHost, proxyPort ?? 80);
    }

    final isSecure = uri.isScheme('https');
    final port = uri.hasPort && uri.port != 0 ? uri.port : (isSecure ? 443 : 80);
    final host = uri.host;

    if (DohService.instance.shouldUseDohForHost(host)) {
      final addresses = await DohService.instance.resolveHost(host);
      if (addresses.isNotEmpty) {
        return _connectResolvedAddresses(
          addresses: addresses,
          originalHost: host,
          port: port,
          isSecure: isSecure,
          context: context,
        );
      }
    }

    if (isSecure) {
      return SecureSocket.startConnect(host, port, context: context);
    }
    return Socket.startConnect(host, port);
  }

  Future<ConnectionTask<Socket>> _connectResolvedAddresses({
    required List<InternetAddress> addresses,
    required String originalHost,
    required int port,
    required bool isSecure,
    required SecurityContext? context,
  }) async {
    var cancelled = false;
    ConnectionTask<Socket>? activeTask;

    Future<Socket> connectWithFallback() async {
      Object? lastError;
      StackTrace? lastStack;

      for (final address in addresses.take(4)) {
        if (cancelled) {
          throw const SocketException('Koneksi dibatalkan');
        }
        Socket? rawSocket;
        try {
          final rawTask = await Socket.startConnect(address, port);
          activeTask = rawTask;
          if (cancelled) {
            rawTask.cancel();
            throw const SocketException('Koneksi dibatalkan');
          }
          rawSocket = await rawTask.socket.timeout(const Duration(seconds: 8));
          if (!isSecure) {
            return rawSocket;
          }
          return await SecureSocket.secure(
            rawSocket,
            host: originalHost,
            context: context,
          ).timeout(const Duration(seconds: 10));
        } catch (e, st) {
          rawSocket?.destroy();
          lastError = e;
          lastStack = st;
        }
      }

      if (cancelled) {
        throw const SocketException('Koneksi dibatalkan');
      }

      // Final fallback to system DNS if all DoH-resolved IPs failed to connect
      try {
        if (isSecure) {
          return await SecureSocket.connect(
            originalHost,
            port,
            context: context,
            timeout: const Duration(seconds: 8),
          );
        }
        return await Socket.connect(
          originalHost,
          port,
          timeout: const Duration(seconds: 8),
        );
      } catch (_) {
        if (lastError != null && lastStack != null) {
          Error.throwWithStackTrace(lastError, lastStack);
        }
        rethrow;
      }
    }

    return ConnectionTask.fromSocket<Socket>(
      connectWithFallback(),
      () {
        cancelled = true;
        activeTask?.cancel();
      },
    );
  }
}
