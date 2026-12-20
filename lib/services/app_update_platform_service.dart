import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/constants.dart';
import '../core/l10n/app_language.dart';
import '../models/app_settings.dart';

class NativeAppInfo {
  const NativeAppInfo({
    required this.versionName,
    required this.versionCode,
    required this.packageName,
    required this.supportedAbis,
  });

  final String versionName;
  final int versionCode;
  final String packageName;
  final List<String> supportedAbis;
}

enum ApkInstallStatus { launched, needsPermission, unsupported, error }

class ApkInstallResult {
  const ApkInstallResult({required this.status, this.message = ''});

  final ApkInstallStatus status;
  final String message;
}

/// Bridges Flutter to Android's native `AppUpdatePlatformBridge` for:
/// - app version & CPU ABI discovery (`getAppInfo`)
/// - Android 13+ notification permission & rich chapter/app update notifications
/// - `FileProvider` APK installer (`installApk`)
/// - `WorkManager` periodic background library updates
/// - notification tap deep-link routing (`updates` / `app_update`)
class AppUpdatePlatformService {
  AppUpdatePlatformService._() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static final AppUpdatePlatformService instance = AppUpdatePlatformService._();

  static const MethodChannel _channel = MethodChannel(
    'com.lxvoid.aksara/app_updates',
  );

  static const String routeUpdates = 'updates';
  static const String routeAppUpdate = 'app_update';

  final StreamController<String> _routeController =
      StreamController<String>.broadcast();

  Stream<String> get routeStream => _routeController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onNotificationRoute') {
      final route = call.arguments?.toString().trim() ?? '';
      if (route.isNotEmpty) {
        _routeController.add(route);
      }
    }
    return null;
  }

  bool get isAndroidSupported => Platform.isAndroid;

  Future<NativeAppInfo> getAppInfo() async {
    if (!Platform.isAndroid) {
      return const NativeAppInfo(
        versionName: AppConstants.appVersion,
        versionCode: 1,
        packageName: 'com.lxvoid.aksara',
        supportedAbis: [],
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppInfo');
      if (raw != null) {
        final abis = ((raw['supportedAbis'] as List?) ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
        return NativeAppInfo(
          versionName:
              (raw['versionName']?.toString().trim().isNotEmpty ?? false)
                  ? raw['versionName'].toString().trim()
                  : AppConstants.appVersion,
          versionCode: (raw['versionCode'] as num?)?.toInt() ?? 1,
          packageName:
              (raw['packageName'] ?? 'com.lxvoid.aksara').toString(),
          supportedAbis: abis,
        );
      }
    } catch (_) {}
    return const NativeAppInfo(
      versionName: AppConstants.appVersion,
      versionCode: 1,
      packageName: 'com.lxvoid.aksara',
      supportedAbis: ['arm64-v8a'],
    );
  }

  Future<bool> hasNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('hasNotificationPermission')) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'requestNotificationPermission',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> showChapterUpdateNotification({
    required int newChapters,
    List<String> titles = const [],
    String summary = '',
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'showChapterUpdateNotification',
            {
              'newChapters': newChapters,
              'titles': titles,
              'summary': summary,
              'isEnglish': AppLang.isEnglish,
            },
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> showAppUpdateNotification({
    required String version,
    String summary = '',
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'showAppUpdateNotification',
            {
              'version': version,
              'summary': summary,
              'isEnglish': AppLang.isEnglish,
            },
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<ApkInstallResult> installApk(String filePath) async {
    if (!Platform.isAndroid) {
      return ApkInstallResult(
        status: ApkInstallStatus.unsupported,
        message: tr(
          'Instalasi APK hanya tersedia di Android.',
          'APK installation is only available on Android.',
        ),
      );
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'installApk',
        {'filePath': filePath},
      );
      final status = raw?['status']?.toString() ?? 'error';
      final msg = raw?['message']?.toString() ?? '';
      return switch (status) {
        'launched' => const ApkInstallResult(status: ApkInstallStatus.launched),
        'needs_permission' => ApkInstallResult(
            status: ApkInstallStatus.needsPermission,
            message: tr(
              'Aktifkan izin "Install aplikasi tidak dikenal" lalu tekan Pasang lagi.',
              'Allow "Install unknown apps" permission, then tap Install again.',
            ),
          ),
        _ => ApkInstallResult(
            status: ApkInstallStatus.error,
            message: msg.isNotEmpty
                ? msg
                : tr(
                    'Gagal membuka installer APK.',
                    'Failed to open APK installer.',
                  ),
          ),
      };
    } catch (e) {
      return ApkInstallResult(
        status: ApkInstallStatus.error,
        message: e.toString(),
      );
    }
  }

  Future<void> syncBackgroundSchedule(AppSettings settings) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>(
        'scheduleBackgroundLibraryUpdate',
        {
          'intervalHours': settings.backgroundUpdateIntervalHours,
          'wifiOnly': settings.backgroundUpdateWifiOnly,
          'onlyCharging': settings.backgroundUpdateOnlyCharging,
        },
      );
    } catch (_) {}
  }

  Future<String?> consumePendingRoute() async {
    if (!Platform.isAndroid) return null;
    try {
      final route =
          await _channel.invokeMethod<String>('consumePendingRoute');
      if (route != null && route.trim().isNotEmpty) {
        return route.trim();
      }
    } catch (_) {}
    return null;
  }

  Future<void> completeBackgroundUpdate({bool success = true}) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'completeBackgroundUpdate',
        {'success': success},
      );
    } catch (_) {}
  }
}
