import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../core/utils/security_guard.dart';
import 'doh_service.dart';

/// Ultra-lightweight loopback-only (`127.0.0.1`) SOCKS5 forwarder that resolves
/// requested hostnames through [DohService] (Cloudflare / Google / Quad9 / AdGuard).
/// Used exclusively to give the local Suwayomi-Server JVM engine the exact same
/// DNS over HTTPS (DoH) protection configured in Lxvoid Aksara Settings.
class LocalDohSocks5Proxy {
  LocalDohSocks5Proxy._();
  static final LocalDohSocks5Proxy instance = LocalDohSocks5Proxy._();

  static const int _maxConcurrentClients = 128;
  static const int preferredPort = 4568;
  static const Duration _perIpConnectTimeout = Duration(seconds: 6);

  ServerSocket? _server;
  int _activeClients = 0;
  int get port => _server?.port ?? 0;
  bool get isRunning => _server != null;

  Future<int> ensureStarted() async {
    if (_server != null) return _server!.port;
    ServerSocket server;
    try {
      server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        preferredPort,
      );
    } on SocketException {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    }
    _server = server;
    server.listen(
      _handleClient,
      onError: (_) {},
      cancelOnError: false,
    );
    return server.port;
  }

  Future<void> stop() async {
    await _server?.close();
    _server = null;
  }

  Future<void> _handleClient(Socket client) async {
    if (_activeClients >= _maxConcurrentClients) {
      client.destroy();
      return;
    }
    _activeClients++;
    Socket? remote;
    try {
      client.setOption(SocketOption.tcpNoDelay, true);
      final reader = _SocketByteReader(client);

      // 1. SOCKS5 Greeting: VER(1) NMETHODS(1) METHODS(N)
      final ver = await reader.readByte();
      if (ver != 0x05) {
        client.destroy();
        return;
      }
      final nMethods = await reader.readByte();
      await reader.readExact(nMethods);

      // Reply: VER=5, METHOD=0x00 (No Auth — strictly bound to 127.0.0.1)
      client.add(const [0x05, 0x00]);
      await client.flush();

      // 2. SOCKS5 Request: VER(1) CMD(1) RSV(1) ATYP(1) DST.ADDR DST.PORT(2)
      final reqHead = await reader.readExact(4);
      if (reqHead[0] != 0x05 || reqHead[1] != 0x01) {
        // Only CONNECT (0x01) supported
        client.add(const [0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        await client.flush();
        client.destroy();
        return;
      }

      final atyp = reqHead[3];
      String? targetHost;
      InternetAddress? directAddr;

      if (atyp == 0x01) {
        // IPv4
        final ipBytes = await reader.readExact(4);
        directAddr = InternetAddress.fromRawAddress(Uint8List.fromList(ipBytes));
      } else if (atyp == 0x03) {
        // Domain name -> resolve via DoH!
        final hostLen = await reader.readByte();
        final hostBytes = await reader.readExact(hostLen);
        targetHost = String.fromCharCodes(hostBytes);
      } else if (atyp == 0x04) {
        // IPv6
        final ipBytes = await reader.readExact(16);
        directAddr = InternetAddress.fromRawAddress(Uint8List.fromList(ipBytes));
      } else {
        client.add(const [0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        await client.flush();
        client.destroy();
        return;
      }

      final portBytes = await reader.readExact(2);
      final targetPort = (portBytes[0] << 8) | portBytes[1];

      // 3. Resolve domain via DoH (or system DNS) with multi-IP fallback and
      // block ALL private/loopback/metadata IPs (stops SSRF & DNS rebinding!)
      final candidates = <InternetAddress>[];
      final seenIps = <String>{};

      void addCandidate(InternetAddress addr) {
        if (SecurityGuard.isRestrictedAddress(addr)) return;
        if (seenIps.add(addr.address)) {
          candidates.add(addr);
        }
      }

      if (directAddr != null) {
        addCandidate(directAddr);
      } else if (targetHost != null) {
        final lowerHost = targetHost.trim().toLowerCase();
        if (lowerHost == 'localhost' ||
            lowerHost.endsWith('.localhost') ||
            lowerHost.endsWith('.local') ||
            lowerHost.endsWith('.internal')) {
          client.add(const [0x05, 0x02, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
          await client.flush();
          client.destroy();
          return;
        }
        if (DohService.instance.shouldUseDohForHost(targetHost)) {
          final resolved = await DohService.instance.resolveHost(targetHost);
          for (final addr in resolved.take(4)) {
            addCandidate(addr);
          }
        }
        if (candidates.isEmpty) {
          try {
            final lookedUp = await InternetAddress.lookup(targetHost)
                .timeout(const Duration(seconds: 5));
            for (final addr in lookedUp.take(4)) {
              addCandidate(addr);
            }
          } catch (_) {}
        }
      }

      if (candidates.isEmpty) {
        // 0x02 = connection not allowed by ruleset
        client.add(const [0x05, 0x02, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        await client.flush();
        client.destroy();
        return;
      }

      for (final addr in candidates) {
        try {
          remote = await Socket.connect(
            addr,
            targetPort,
            timeout: _perIpConnectTimeout,
          );
          remote.setOption(SocketOption.tcpNoDelay, true);
          break;
        } catch (_) {
          remote = null;
        }
      }

      if (remote == null && targetHost != null) {
        // Fallback to system DNS only if all DoH-resolved IPs failed to connect
        try {
          final lookedUp = await InternetAddress.lookup(targetHost)
              .timeout(const Duration(seconds: 5));
          for (final addr in lookedUp.take(2)) {
            if (SecurityGuard.isRestrictedAddress(addr) ||
                !seenIps.add(addr.address)) {
              continue;
            }
            try {
              remote = await Socket.connect(
                addr,
                targetPort,
                timeout: _perIpConnectTimeout,
              );
              remote.setOption(SocketOption.tcpNoDelay, true);
              break;
            } catch (_) {
              remote = null;
            }
          }
        } catch (_) {}
      }

      if (remote == null) {
        client.add(const [0x05, 0x04, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
        await client.flush();
        client.destroy();
        return;
      }

      // 4. Reply Success
      client.add(const [0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
      await client.flush();

      // 5. Bidirectional transparent stream piping (preserves full end-to-end TLS)
      final remaining = reader.takeBufferedRemainder();
      if (remaining.isNotEmpty) {
        remote.add(remaining);
      }

      final remoteRef = remote;
      final c2r = reader.restStream.listen(
        (chunk) => remoteRef.add(chunk),
        onDone: () => remoteRef.close().catchError((_) {}),
        onError: (_) => remoteRef.destroy(),
        cancelOnError: true,
      );
      final r2c = remoteRef.listen(
        (chunk) => client.add(chunk),
        onDone: () => client.close().catchError((_) {}),
        onError: (_) => client.destroy(),
        cancelOnError: true,
      );

      await Future.wait([
        c2r.asFuture<void>().catchError((_) {}),
        r2c.asFuture<void>().catchError((_) {}),
      ]);
    } catch (_) {
      client.destroy();
      remote?.destroy();
    } finally {
      _activeClients = (_activeClients - 1).clamp(0, _maxConcurrentClients);
    }
  }
}

class _SocketByteReader {
  _SocketByteReader(Socket socket) {
    _sub = socket.listen(
      _onData,
      onDone: _onDone,
      onError: _onError,
      cancelOnError: true,
    );
  }

  late final StreamSubscription<Uint8List> _sub;
  final List<int> _buffer = [];
  int _offset = 0;
  bool _closed = false;
  bool _handedOff = false;

  final StreamController<Uint8List> _restController =
      StreamController<Uint8List>();
  Completer<void>? _waiter;

  Stream<Uint8List> get restStream => _restController.stream;

  static const int _maxHandshakeBufferBytes = 2048;

  void _onData(Uint8List chunk) {
    if (_handedOff) {
      if (!_restController.isClosed) _restController.add(chunk);
      return;
    }
    if (_buffer.length + chunk.length > _maxHandshakeBufferBytes) {
      _closed = true;
      _wake();
      _sub.cancel();
      return;
    }
    _buffer.addAll(chunk);
    _wake();
  }

  void _onDone() {
    _closed = true;
    _wake();
    if (!_restController.isClosed) _restController.close();
  }

  void _onError(Object err, StackTrace st) {
    _closed = true;
    _wake();
    if (!_restController.isClosed) {
      _restController.addError(err, st);
      _restController.close();
    }
  }

  void _wake() {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.complete();
    }
  }

  Future<int> readByte() async {
    final b = await readExact(1);
    return b[0];
  }

  Future<List<int>> readExact(int count) async {
    while (_buffer.length - _offset < count) {
      if (_closed) {
        throw const SocketException('Unexpected EOF during SOCKS5 handshake');
      }
      _waiter = Completer<void>();
      await _waiter!.future.timeout(const Duration(seconds: 10));
    }
    final slice = _buffer.sublist(_offset, _offset + count);
    _offset += count;
    if (_offset >= _buffer.length) {
      _buffer.clear();
      _offset = 0;
    }
    return slice;
  }

  Uint8List takeBufferedRemainder() {
    _handedOff = true;
    final rem = _offset < _buffer.length
        ? Uint8List.fromList(_buffer.sublist(_offset))
        : Uint8List(0);
    _buffer.clear();
    _offset = 0;
    if (_closed && !_restController.isClosed) {
      _restController.close();
    }
    // ignore: unnecessary_statements
    _sub;
    return rem;
  }
}
