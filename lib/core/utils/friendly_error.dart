import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/app_language.dart';

/// Human-friendly error description in Indonesian paired with the original
/// technical error string for optional inspection.
class FriendlyErrorInfo {
  const FriendlyErrorInfo({
    required this.title,
    required this.message,
    required this.technicalDetail,
    required this.icon,
    this.isCloudflareOrBlocked = false,
  });

  final String title;
  final String message;
  final String technicalDetail;
  final IconData icon;
  final bool isCloudflareOrBlocked;
}

/// Maps raw technical exceptions (`DioException`, `SocketException`,
/// `TimeoutException`, HTTP 4xx/5xx, Suwayomi errors, etc.) into clear
/// Indonesian copy while preserving the original details for troubleshooting.
class FriendlyError {
  FriendlyError._();

  static FriendlyErrorInfo describe(Object error) {
    final raw = error.toString().trim();
    final lower = raw.toLowerCase();

    // 0. Login / Authentication required on source site
    if (lower.contains('login_required') ||
        lower.contains('mewajibkan login') ||
        lower.contains('mengalihkan ke halaman login') ||
        lower.contains('login terlebih dahulu')) {
      return FriendlyErrorInfo(
        title: tr('Perlu login di situs sumber', 'Login required on source site'),
        message: tr(
          'Situs sumber mewajibkan login untuk membuka komik atau chapter ini. Masuk lewat WebView lalu muat ulang.',
          'The source site requires logging in to view this comic or chapter. Sign in via WebView and reload.',
        ),
        technicalDetail: raw,
        icon: Icons.lock_person_outlined,
        isCloudflareOrBlocked: true,
      );
    }

    if (lower.contains('cloudflare_challenge')) {
      return FriendlyErrorInfo(
        title: tr('Terhalang Cloudflare', 'Blocked by Cloudflare'),
        message: tr(
          'Situs sumber memerlukan verifikasi Cloudflare. Buka di WebView untuk verifikasi lalu coba lagi.',
          'The source site requires Cloudflare verification. Open in WebView to verify, then try again.',
        ),
        technicalDetail: raw,
        icon: Icons.shield_outlined,
        isCloudflareOrBlocked: true,
      );
    }

    // 1. Source / Extension inactive or missing
    if (lower.contains('extension untuk komik ini sedang tidak aktif') ||
        lower.contains('source tidak tersedia') ||
        lower.contains('runtime js') ||
        lower.contains('ekstensi tidak aktif') ||
        // English UI messages thrown by the reader/detail screens.
        lower.contains('extension for this comic is disabled') ||
        lower.contains('extension is disabled')) {
      return FriendlyErrorInfo(
        title: tr('Extension tidak aktif', 'Extension disabled'),
        message:
            tr('Aktifkan atau pasang ulang extension sumber ini di tab Browse → Extensions.', 'Enable or reinstall this source extension in Browse → Extensions.'),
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
        title: tr('Suwayomi Engine tidak terjangkau', 'Suwayomi Engine unreachable'),
        message:
            tr('Pastikan server Suwayomi aktif atau periksa URL-nya di Pengaturan → Lanjutan.', 'Make sure the Suwayomi server is running or check its URL in Settings → Advanced.'),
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
        title: tr('Koneksi waktu habis', 'Connection timed out'),
        message:
            tr('Server terlalu lama merespons. Periksa koneksi lalu coba lagi.', 'The server took too long to respond. Check your connection and try again.'),
        technicalDetail: raw,
        icon: Icons.timer_off_outlined,
      );
    }

    // 4. HTTP 4xx / 5xx status codes
    final statusCode = _extractHttpStatus(error, raw);
    if (statusCode != null) {
      if (statusCode == 403 || statusCode == 503 || lower.contains('cloudflare')) {
        return FriendlyErrorInfo(
          title: tr('Akses dibatasi server', 'Access restricted by server'),
          message:
              tr('Situs sumber menolak akses (HTTP $statusCode) atau dilindungi Cloudflare.', 'The source site denied access (HTTP $statusCode) or is protected by Cloudflare.'),
          technicalDetail: raw,
          icon: Icons.shield_outlined,
          isCloudflareOrBlocked: true,
        );
      }
      if (statusCode == 404) {
        return FriendlyErrorInfo(
          title: tr('Konten tidak ditemukan', 'Content not found'),
          message:
              tr('Halaman atau chapter mungkin telah dipindahkan atau dihapus (HTTP 404).', 'The page or chapter may have been moved or removed (HTTP 404).'),
          technicalDetail: raw,
          icon: Icons.search_off_rounded,
        );
      }
      if (statusCode == 429) {
        return FriendlyErrorInfo(
          title: tr('Terlalu banyak permintaan', 'Too many requests'),
          message:
              tr('Server sedang membatasi permintaan sementara (HTTP 429). Tunggu sebentar lalu coba lagi.', 'The server is rate-limiting requests (HTTP 429). Wait a moment and try again.'),
          technicalDetail: raw,
          icon: Icons.hourglass_top_rounded,
        );
      }
      if (statusCode >= 500 && statusCode <= 599) {
        return FriendlyErrorInfo(
          title: tr('Server sumber bermasalah', 'Source server error'),
          message:
              tr('Situs sumber sedang mengalami gangguan (HTTP $statusCode). Coba lagi nanti.', 'The source site is having problems (HTTP $statusCode). Try again later.'),
          technicalDetail: raw,
          icon: Icons.cloud_off_rounded,
        );
      }
      if (statusCode >= 400 && statusCode <= 499) {
        return FriendlyErrorInfo(
          title: tr('Permintaan ditolak server', 'Request rejected by server'),
          message:
              tr('Server sumber mengembalikan error HTTP $statusCode. Coba muat ulang.', 'The source server returned HTTP error $statusCode. Try reloading.'),
          technicalDetail: raw,
          icon: Icons.error_outline_rounded,
        );
      }
    }

    if (lower.contains('cloudflare')) {
      return FriendlyErrorInfo(
        title: tr('Terhalang Cloudflare', 'Blocked by Cloudflare'),
        message:
            tr('Situs sumber sedang mengaktifkan proteksi Cloudflare. Coba lagi beberapa saat lagi.', 'The source site has Cloudflare protection on. Try again in a while.'),
        technicalDetail: raw,
        icon: Icons.shield_outlined,
        isCloudflareOrBlocked: true,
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
        title: tr('Tidak ada koneksi', 'No connection'),
        message:
            tr('Tidak dapat terhubung ke server. Periksa internet atau pengaturan DoH lalu coba lagi.', 'Could not reach the server. Check your internet or DoH settings and try again.'),
        technicalDetail: raw,
        icon: Icons.wifi_off_rounded,
      );
    }

    // 6. Generic fallback
    return FriendlyErrorInfo(
      title: tr('Terjadi kesalahan', 'Something went wrong'),
      message: tr('Gagal memuat data. Coba lagi atau lihat detail teknisnya.', 'Failed to load data. Try again or view the technical details.'),
      technicalDetail: raw.isEmpty ? tr('Error tidak diketahui', 'Unknown error') : raw,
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
            label: Text(tr('Salin', 'Copy')),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: technicalDetail));
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(content: Text(tr('Detail error disalin', 'Error details copied'))),
              );
            },
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Tutup', 'Close')),
          ),
        ],
      ),
    );
  }
}
