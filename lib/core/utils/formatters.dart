import 'package:intl/intl.dart';

import '../../models/enums.dart';
import 'security_guard.dart';
import '../l10n/app_language.dart';

class Formatters {
  static DateFormatOption activeDateFormat = DateFormatOption.relative;

  static String relativeTime(int millis) {
    if (millis <= 0) return '-';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);

    switch (activeDateFormat) {
      case DateFormatOption.dmy:
        return DateFormat('dd/MM/yyyy').format(dt);
      case DateFormatOption.ymd:
        return DateFormat('yyyy-MM-dd').format(dt);
      case DateFormatOption.pretty:
        return DateFormat('dd MMM yyyy').format(dt);
      case DateFormatOption.relative:
        final diff = DateTime.now().difference(dt);
        if (diff.inMinutes < 1) return tr('Baru saja', 'Just now');
        if (diff.inHours < 1) return tr('${diff.inMinutes} mnt lalu', '${diff.inMinutes} min ago');
        if (diff.inDays < 1) return tr('${diff.inHours} jam lalu', '${diff.inHours} h ago');
        if (diff.inDays == 1) return tr('Kemarin', 'Yesterday');
        if (diff.inDays < 7) return tr('${diff.inDays} hari lalu', '${diff.inDays} days ago');
        return DateFormat('dd MMM yyyy').format(dt);
    }
  }

  static String dateGroupHeader(int millis) {
    if (millis <= 0) return tr('Tanggal Tidak Diketahui', 'Unknown date');
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(target).inDays;

    if (diffDays == 0) return tr('Hari Ini', 'Today');
    if (diffDays == 1) return tr('Kemarin', 'Yesterday');
    if (diffDays < 7) return tr('$diffDays Hari Lalu', '$diffDays days ago');
    return DateFormat('dd MMMM yyyy').format(dt);
  }

  static String chapterNumber(double num) {
    if (num < 0) return '';
    if (num == num.roundToDouble()) {
      return num.toInt().toString();
    }
    return num.toString();
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var size = bytes.toDouble();
    var unitIdx = 0;
    while (size >= 1024 && unitIdx < units.length - 1) {
      size /= 1024;
      unitIdx++;
    }
    return '${size.toStringAsFixed(unitIdx == 0 ? 0 : 1)} ${units[unitIdx]}';
  }

  static String sanitizePathSegment(String input) {
    return SecurityGuard.sanitizePathSegment(input);
  }

  /// Salted PBKDF2-HMAC-SHA256 hash for local App Lock PIN storage.
  static String hashPin(String pin) {
    return SecurityGuard.hashPinSecure(pin);
  }

  /// Legacy v1 hash kept solely to verify & seamlessly upgrade older PINs.
  static String legacyHashPinV1(String pin) {
    final input = 'komiflow_pin_v1::$pin';
    var h1 = 0x811c9dc5;
    var h2 = 0x1000193;
    for (final unit in input.codeUnits) {
      h1 ^= unit;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 ^= (unit * 31);
      h2 = (h2 * 0x27d4eb2d) & 0xFFFFFFFF;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  static bool verifyPin(String pin, String storedHash) {
    return SecurityGuard.verifyPin(
      pin,
      storedHash,
      legacyHashFn: legacyHashPinV1,
    );
  }
}
