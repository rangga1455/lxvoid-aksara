import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Human-friendly error description in Indonesian paired with the original
/// technical error string for optional inspection.
class FriendlyErrorInfo {
  const FriendlyErrorInfo({
    required this.title,
    required this.message,
    required this.technicalDetail,
    required this.icon,
  });

  final String title;
  final String message;
  final String technicalDetail;
  final IconData icon;
}

/// Maps raw technical exceptions (`DioException`, `SocketException`,
/// `TimeoutException`, HTTP 4xx/5xx, Suwayomi errors, etc.) into clear
/// Indonesian copy while preserving the original details for troubleshooting.
class FriendlyError {
  FriendlyError._();

  static FriendlyErrorInfo describe(Object error) {
    final raw = error.toString().trim();
    final lower = raw.toLowerCase();

    // 1. Source / Extension inactive or missing
    if (lower.contains('extension untuk komik ini sedang tidak aktif') ||
        lower.contains('source tidak tersedia') ||
        lower.contains('runtime js') ||
        lower.contains('ekstensi tidak aktif')) {
      return FriendlyErrorInfo(
        title: 'Extension tidak aktif',
        message:
            'Aktifkan atau pasang ulang extension sumber ini di tab Browse → Extensions.',
        technicalDetail: raw,
        icon: Icons.extension_off_outlined,
      );
    }

    // 2. Suwayomi Engine unreachable (must precede generic SocketException)
    if (lower.contains('suwayomi engine') ||
        lower.contains('suwayomi-server.jar') ||
        lower.contains('127.0.0.1:4567') ||
        lower.contains('localhost:4567') ||
        (lower.contains('suwayomi') && lower.contains('connection refused'))) {
      return FriendlyErrorInfo(
        title: 'Suwayomi Engine tidak terjangkau',
        message:
            'Pastikan server Suwayomi aktif atau periksa URL-nya di Pengaturan → Lanjutan.',
        technicalDetail: raw,
        icon: Icons.dns_outlined,
      );
    }

    // 3. Timeout errors
    if (error is TimeoutException ||
        (error is DioException &&
            (error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.sendTimeout)) ||
        lower.contains('timeoutexception') ||
        lower.contains('timed out') ||
        lower.contains('connection timeout') ||
        lower.contains('receive timeout')) {
      return FriendlyErrorInfo(
        title: 'Koneksi waktu habis',
        message:
            'Server terlalu lama merespons. Periksa koneksi lalu coba lagi.',
        technicalDetail: raw,
        icon: Icons.timer_off_outlined,
      );
    }

    // 4. HTTP 4xx / 5xx status codes
    final statusCode = _extractHttpStatus(error, raw);
    if (statusCode != null) {
      if (statusCode == 403 || statusCode == 503 || lower.contains('cloudflare')) {
        return FriendlyErrorInfo(
          title: 'Akses dibatasi server',
          message:
              'Situs sumber menolak akses (HTTP $statusCode) atau dilindungi Cloudflare.',
          technicalDetail: raw,
          icon: Icons.shield_outlined,
        );
      }
      if (statusCode == 404) {
        return FriendlyErrorInfo(
          title: 'Konten tidak ditemukan',
          message:
              'Halaman atau chapter mungkin telah dipindahkan atau dihapus (HTTP 404).',
          technicalDetail: raw,
          icon: Icons.search_off_rounded,
        );
      }
      if (statusCode == 429) {
        return FriendlyErrorInfo(
          title: 'Terlalu banyak permintaan',
          message:
              'Server sedang membatasi permintaan sementara (HTTP 429). Tunggu sebentar lalu coba lagi.',
          technicalDetail: raw,
          icon: Icons.hourglass_top_rounded,
        );
      }
      if (statusCode >= 500 && statusCode <= 599) {
        return FriendlyErrorInfo(
          title: 'Server sumber bermasalah',
          message:
              'Situs sumber sedang mengalami gangguan (HTTP $statusCode). Coba lagi nanti.',
          technicalDetail: raw,
          icon: Icons.cloud_off_rounded,
        );
      }
      if (statusCode >= 400 && statusCode <= 499) {
        return FriendlyErrorInfo(
          title: 'Permintaan ditolak server',
          message:
              'Server sumber mengembalikan error HTTP $statusCode. Coba muat ulang.',
          technicalDetail: raw,
          icon: Icons.error_outline_rounded,
        );
      }
    }

    if (lower.contains('cloudflare')) {
      return FriendlyErrorInfo(
        title: 'Terhalang Cloudflare',
        message:
            'Situs sumber sedang mengaktifkan proteksi Cloudflare. Coba lagi beberapa saat lagi.',
        technicalDetail: raw,
        icon: Icons.shield_outlined,
      );
    }

    // 5. Offline / DNS / TLS / Connection failure
    if (error is SocketException ||
        error is HandshakeException ||
        (error is DioException &&
            error.type == DioExceptionType.connectionError) ||
        lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('handshakeexception') ||
        lower.contains('certificate_verify_failed')) {
      return FriendlyErrorInfo(
        title: 'Tidak ada koneksi',
        message:
            'Tidak dapat terhubung ke server. Periksa internet atau pengaturan DoH lalu coba lagi.',
        technicalDetail: raw,
        icon: Icons.wifi_off_rounded,
      );
    }

    // 6. Generic fallback
    return FriendlyErrorInfo(
      title: 'Terjadi kesalahan',
      message: 'Gagal memuat data. Coba lagi atau lihat detail teknisnya.',
      technicalDetail: raw.isEmpty ? 'Error tidak diketahui' : raw,
      icon: Icons.error_outline_rounded,
    );
  }

  /// Short single-line summary suited for SnackBars.
  static String shortMessage(Object error) {
    final info = describe(error);
    return '${info.title}. ${info.message}';
  }

  static int? _extractHttpStatus(Object error, String raw) {
    if (error is DioException && error.response?.statusCode != null) {
      return error.response!.statusCode;
    }
    final match = RegExp(
      r'(?:http|status(?:\s*code)?)\s*[:=]?\s*([45]\d{2})\b',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match != null) {
      return int.tryParse(match.group(1)!);
    }
    return null;
  }

  static Future<void> showDetailDialog(
    BuildContext context, {
    required String title,
    required String technicalDetail,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 300),
          child: SingleChildScrollView(
            child: SelectableText(
              technicalDetail,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.35,
                  ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Salin'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: technicalDetail));
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(content: Text('Detail error disalin')),
              );
            },
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }
}
