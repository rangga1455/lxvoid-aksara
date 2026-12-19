import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Centralized security guards for network SSRF prevention, filesystem boundary
/// enforcement, URI scheme allowlisting, and cryptographic PIN hashing.
class SecurityGuard {
  static const int _pbkdf2Iterations = 60000;
  static const int _pbkdf2KeyLength = 32;
  static const String _pbkdf2Prefix = 'pbkdf2_v2';

  static final Set<String> _windowsReservedNames = {
    'con',
    'prn',
    'aux',
    'nul',
    'com1',
    'com2',
    'com3',
    'com4',
    'com5',
    'com6',
    'com7',
    'com8',
    'com9',
    'lpt1',
    'lpt2',
    'lpt3',
    'lpt4',
    'lpt5',
    'lpt6',
    'lpt7',
    'lpt8',
    'lpt9',
  };

  // ==================== 1. SSRF / NETWORK GUARD ====================

  /// Returns `true` if [addr] belongs to loopback, private RFC1918, link-local
  /// (including cloud metadata 169.254.169.254), CGNAT, multicast, or unspecified space.
  static bool isRestrictedAddress(InternetAddress addr) {
    if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return true;
    final raw = addr.rawAddress;

    if (addr.type == InternetAddressType.IPv4 && raw.length == 4) {
      return _isRestrictedIpv4Bytes(raw[0], raw[1], raw[2], raw[3]);
    }

    if (addr.type == InternetAddressType.IPv6 && raw.length == 16) {
      // Unspecified ::
      final allZero = raw.every((b) => b == 0);
      if (allZero) return true;

      // Loopback ::1
      var isLoopback6 = true;
      for (var i = 0; i < 15; i++) {
        if (raw[i] != 0) {
          isLoopback6 = false;
          break;
        }
      }
      if (isLoopback6 && raw[15] == 1) return true;

      // Unique Local Address fc00::/7
      if ((raw[0] & 0xFE) == 0xFC) return true;

      // Link-local fe80::/10
      if (raw[0] == 0xFE && (raw[1] & 0xC0) == 0x80) return true;

      // IPv4-mapped IPv6 ::ffff:a.b.c.d
      var isV4Mapped = true;
      for (var i = 0; i < 10; i++) {
        if (raw[i] != 0) {
          isV4Mapped = false;
          break;
        }
      }
      if (isV4Mapped && raw[10] == 0xFF && raw[11] == 0xFF) {
        return _isRestrictedIpv4Bytes(raw[12], raw[13], raw[14], raw[15]);
      }
    }

    return false;
  }

  static bool _isRestrictedIpv4Bytes(int a, int b, int c, int d) {
    if (a == 0) return true; // 0.0.0.0/8 ("this" network)
    if (a == 10) return true; // 10.0.0.0/8 private
    if (a == 127) return true; // 127.0.0.0/8 loopback
    if (a == 169 && b == 254) return true; // 169.254.0.0/16 link-local & cloud metadata
    if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12 private
    if (a == 192 && b == 168) return true; // 192.168.0.0/16 private
    if (a == 100 && b >= 64 && b <= 127) return true; // 100.64.0.0/10 CGNAT
    if (a == 192 && b == 0 && (c == 0 || c == 2)) return true; // IETF / TEST-NET-1
    if (a >= 224) return true; // Multicast & reserved
    return false;
  }

  /// Validates that an untrusted extension URL uses `http`/`https` and does not
  /// target loopback, localhost, link-local, or private network addresses.
  /// Handles decimal/hex/octal IP obfuscations too.
  static Uri validateExternalExtensionUrl(
    String rawUrl, {
    String? allowExactOrigin,
  }) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const FormatException('URL ekstensi tidak valid');
    }

    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw SecurityException('Skema URL "$scheme" diblokir demi keamanan');
    }

    // Explicitly permitted origin (e.g., trusted Suwayomi server for its own proxy URLs)
    if (allowExactOrigin != null && allowExactOrigin.isNotEmpty) {
      final allowed = Uri.tryParse(allowExactOrigin);
      if (allowed != null &&
          allowed.scheme.toLowerCase() == scheme &&
          allowed.host.toLowerCase() == uri.host.toLowerCase() &&
          allowed.port == uri.port) {
        return uri;
      }
    }

    final host = uri.host.trim().toLowerCase();
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      throw SecurityException('Akses ke host lokal "$host" diblokir');
    }

    // Direct IPv4 / IPv6 check
    final parsedIp = InternetAddress.tryParse(host);
    if (parsedIp != null && isRestrictedAddress(parsedIp)) {
      throw SecurityException('Akses ke alamat IP privat/lokal "$host" diblokir');
    }

    // Catch decimal / hex / octal / shorthand IPv4 SSRF bypasses (e.g., 2130706433, 0x7f000001, 0177.0.0.1, 127.1)
    final obfuscated = _tryParseObfuscatedIpv4(host);
    if (obfuscated != null && isRestrictedAddress(obfuscated)) {
      throw SecurityException('Akses ke alamat IP tersembunyi "$host" diblokir');
    }

    return uri;
  }

  static InternetAddress? _tryParseObfuscatedIpv4(String host) {
    final parts = host.split('.');
    if (parts.isEmpty || parts.length > 4) return null;

    int? parsePart(String part) {
      if (part.isEmpty) return null;
      if (part.startsWith('0x') || part.startsWith('0X')) {
        return int.tryParse(part.substring(2), radix: 16);
      }
      if (part.length > 1 && part.startsWith('0')) {
        if (!RegExp(r'^[0-7]+$').hasMatch(part)) return null;
        return int.tryParse(part, radix: 8);
      }
      if (!RegExp(r'^\d+$').hasMatch(part)) return null;
      return int.tryParse(part, radix: 10);
    }

    final vals = <int>[];
    for (final part in parts) {
      final v = parsePart(part);
      if (v == null || v < 0) return null;
      vals.add(v);
    }

    int ipv4Int;
    if (vals.length == 1) {
      if (vals[0] > 0xFFFFFFFF) return null;
      ipv4Int = vals[0];
    } else if (vals.length == 2) {
      if (vals[0] > 0xFF || vals[1] > 0xFFFFFF) return null;
      ipv4Int = (vals[0] << 24) | vals[1];
    } else if (vals.length == 3) {
      if (vals[0] > 0xFF || vals[1] > 0xFF || vals[2] > 0xFFFF) return null;
      ipv4Int = (vals[0] << 24) | (vals[1] << 16) | vals[2];
    } else {
      if (vals.any((v) => v > 0xFF)) return null;
      ipv4Int = (vals[0] << 24) | (vals[1] << 16) | (vals[2] << 8) | vals[3];
    }

    return InternetAddress.fromRawAddress(
      Uint8List.fromList([
        (ipv4Int >> 24) & 0xFF,
        (ipv4Int >> 16) & 0xFF,
        (ipv4Int >> 8) & 0xFF,
        ipv4Int & 0xFF,
      ]),
    );
  }

  /// Ensures a URI passed to `launchUrl` is strictly `http` or `https` so a
  /// malicious extension cannot invoke `file://`, `ms-msdt:`, or local binaries.
  static Uri? safeLaunchableHttpUri(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    return uri;
  }

  // ==================== 2. PATH TRAVERSAL & BOUNDARY GUARD ====================

  /// Sanitizes a single path segment so it can NEVER traverse directories (`..`, `.`)
  /// or hit reserved Windows device names (`CON`, `NUL`, `AUX`, etc.).
  static String sanitizePathSegment(String input) {
    var cleaned = input
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    // Strip leading/trailing dots and spaces (Windows strips trailing dots silently)
    cleaned = cleaned.replaceAll(RegExp(r'^[\.\s]+|[\.\s]+$'), '');

    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'item';
    }

    final baseWithoutExt = cleaned.split('.').first.toLowerCase();
    if (_windowsReservedNames.contains(baseWithoutExt)) {
      cleaned = '_$cleaned';
    }

    return cleaned.length > 80 ? cleaned.substring(0, 80).trimRight() : cleaned;
  }

  /// Returns `true` ONLY if [candidatePath] resolves strictly inside [rootPath]
  /// (and is NOT equal to [rootPath] itself), preventing directory-escape writes
  /// and recursive deletion of parent directories.
  static bool isStrictlyInsideDirectory(String candidatePath, String rootPath) {
    if (candidatePath.trim().isEmpty || rootPath.trim().isEmpty) return false;
    final normRoot = p.canonicalize(rootPath);
    final normCandidate = p.canonicalize(candidatePath);
    if (p.equals(normRoot, normCandidate)) return false;
    return p.isWithin(normRoot, normCandidate);
  }

  // ==================== 3. CRYPTOGRAPHIC PIN HASHING ====================

  /// Computes a salted PBKDF2-HMAC-SHA256 digest (60,000 iterations) for local
  /// App Lock PIN verification.
  static String hashPinSecure(String pin, {Uint8List? salt}) {
    final usedSalt = salt ?? _generateRandomBytes(16);
    final derived = _pbkdf2HmacSha256(
      utf8.encode(pin),
      usedSalt,
      _pbkdf2Iterations,
      _pbkdf2KeyLength,
    );
    return '$_pbkdf2Prefix\$${base64Url.encode(usedSalt)}\$${base64Url.encode(derived)}';
  }

  /// Verifies a PIN against either PBKDF2-v2 or legacy v1 hashes using
  /// constant-time comparison.
  static bool verifyPin(
    String pin,
    String storedHash, {
    required String Function(String) legacyHashFn,
  }) {
    if (storedHash.isEmpty) return false;
    if (storedHash.startsWith('$_pbkdf2Prefix\$')) {
      final parts = storedHash.split('\$');
      if (parts.length != 3) return false;
      try {
        final salt = base64Url.decode(parts[1]);
        final expected = base64Url.decode(parts[2]);
        final actual = _pbkdf2HmacSha256(
          utf8.encode(pin),
          salt,
          _pbkdf2Iterations,
          expected.length,
        );
        return _constantTimeEquals(actual, expected);
      } catch (_) {
        return false;
      }
    }
    // Legacy v1 compatibility (caller should upgrade hash on successful unlock)
    final legacyActual = utf8.encode(legacyHashFn(pin));
    final legacyExpected = utf8.encode(storedHash);
    return _constantTimeEquals(legacyActual, legacyExpected);
  }

  static bool isLegacyPinHash(String storedHash) {
    return storedHash.isNotEmpty && !storedHash.startsWith('$_pbkdf2Prefix\$');
  }

  static Uint8List _generateRandomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  static Uint8List _pbkdf2HmacSha256(
    List<int> password,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    final hmac = Hmac(sha256, password);
    const hashLen = 32;
    final numBlocks = (keyLength + hashLen - 1) ~/ hashLen;
    final out = Uint8List(numBlocks * hashLen);

    for (var block = 1; block <= numBlocks; block++) {
      final blockInput = Uint8List(salt.length + 4);
      blockInput.setAll(0, salt);
      blockInput[salt.length] = (block >> 24) & 0xFF;
      blockInput[salt.length + 1] = (block >> 16) & 0xFF;
      blockInput[salt.length + 2] = (block >> 8) & 0xFF;
      blockInput[salt.length + 3] = block & 0xFF;

      var u = Uint8List.fromList(hmac.convert(blockInput).bytes);
      final t = Uint8List.fromList(u);

      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }
      out.setAll((block - 1) * hashLen, t);
    }

    return Uint8List.sublistView(out, 0, keyLength);
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

class SecurityException implements Exception {
  const SecurityException(this.message);
  final String message;

  @override
  String toString() => 'SecurityException: $message';
}
