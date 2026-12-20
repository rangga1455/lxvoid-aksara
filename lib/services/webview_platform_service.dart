import 'dart:io';

import 'package:flutter/services.dart';

/// Platform channel for Android internal WebView (with cookie sync into the
/// native extension OkHttp cookie store) and native crash log retrieval.
class WebViewPlatformService {
  WebViewPlatformService._();

  static const MethodChannel _channel = MethodChannel(
    'com.lxvoid.aksara/diagnostics',
  );

  static bool get supportsInternalWebView => Platform.isAndroid;

  /// Opens [url] inside the in-app Android WebView activity.
  ///
  /// Cookies set by the website (including Cloudflare clearance and login
  /// sessions) are synchronized back into the extension network stack before
  /// the activity closes. Returns `true` when opened on Android, or `false`
  /// on platforms without an internal WebView.
  static Future<bool> openWebView({
    required String url,
    String? title,
    String? userAgent,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>('openWebView', {
        'url': url,
        'title': title ?? '',
        'userAgent': userAgent ?? '',
      });
      return result == true;
    } catch (_) {
      return false;
    }
  }

  /// Reads native Android crash & extension diagnostic logs.
  static Future<String> readNativeLogs() async {
    if (!Platform.isAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('readCrashLogs') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Clears native Android crash & extension diagnostic logs.
  static Future<void> clearNativeLogs() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('clearCrashLogs');
    } catch (_) {}
  }
}
