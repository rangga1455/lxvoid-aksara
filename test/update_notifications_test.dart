import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/services/app_update_service.dart';

void main() {
  group('AppUpdateService.isNewerVersion', () {
    test('detects newer major, minor, and patch versions', () {
      expect(AppUpdateService.isNewerVersion('v1.0.1', '1.0.0'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.1.0', '1.0.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(AppUpdateService.isNewerVersion('v1.0.0', '1.0.0-beta.1'), isTrue);
      expect(
        AppUpdateService.isNewerVersion('v1.0.0-beta.2', '1.0.0-beta.1'),
        isTrue,
      );
    });

    test('returns false for equal, older, or invalid versions', () {
      expect(AppUpdateService.isNewerVersion('v1.0.0', '1.0.0'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.0+5', '1.0.0'), isFalse);
      expect(AppUpdateService.isNewerVersion('v0.9.9', '1.0.0'), isFalse);
      expect(AppUpdateService.isNewerVersion('v1.0.0-beta.1', '1.0.0'), isFalse);
      expect(AppUpdateService.isNewerVersion('invalid', '1.0.0'), isFalse);
    });
  });

  group('AppUpdateService.pickBestApkAsset', () {
    const assets = [
      AppReleaseAsset(
        name: 'checksums.txt',
        downloadUrl: 'https://example.com/checksums.txt',
        sizeBytes: 120,
      ),
      AppReleaseAsset(
        name: 'Lxvoid-Aksara-v1.1.0-armeabi-v7a-release.apk',
        downloadUrl: 'https://example.com/v7a.apk',
        sizeBytes: 30000000,
      ),
      AppReleaseAsset(
        name: 'Lxvoid-Aksara-v1.1.0-arm64-v8a-release.apk',
        downloadUrl: 'https://example.com/v8a.apk',
        sizeBytes: 33000000,
      ),
      AppReleaseAsset(
        name: 'Lxvoid-Aksara-v1.1.0-x86_64-release.apk',
        downloadUrl: 'https://example.com/x64.apk',
        sizeBytes: 36000000,
      ),
    ];

    test('prefers first matching CPU ABI in priority order', () {
      final pickedArm64 = AppUpdateService.pickBestApkAsset(
        assets,
        const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(pickedArm64?.name, contains('arm64-v8a'));

      final pickedV7 = AppUpdateService.pickBestApkAsset(
        assets,
        const ['armeabi-v7a'],
      );
      expect(pickedV7?.name, contains('armeabi-v7a'));
    });

    test('falls back to universal APK when no ABI matches', () {
      const universalAssets = [
        AppReleaseAsset(
          name: 'app-x86_64-release.apk',
          downloadUrl: 'https://example.com/x64.apk',
          sizeBytes: 36000000,
        ),
        AppReleaseAsset(
          name: 'Lxvoid-Aksara-v1.1.0.apk',
          downloadUrl: 'https://example.com/universal.apk',
          sizeBytes: 60000000,
        ),
      ];
      final picked = AppUpdateService.pickBestApkAsset(
        universalAssets,
        const ['arm64-v8a'],
      );
      expect(picked?.name, 'Lxvoid-Aksara-v1.1.0.apk');
    });

    test('returns null when release has no APK assets', () {
      const nonApk = [
        AppReleaseAsset(
          name: 'Lxvoid-Aksara-windows.zip',
          downloadUrl: 'https://example.com/win.zip',
          sizeBytes: 25000000,
        ),
      ];
      expect(
        AppUpdateService.pickBestApkAsset(nonApk, const ['arm64-v8a']),
        isNull,
      );
    });
  });

  group('AppSettings update & background notification persistence', () {
    test('round-trips new update and WorkManager schedule settings', () {
      const original = AppSettings(
        autoCheckAppUpdate: false,
        skippedAppVersion: '1.2.0',
        backgroundUpdateIntervalHours: 12,
        backgroundUpdateWifiOnly: false,
        backgroundUpdateOnlyCharging: true,
      );

      final restored = AppSettings.fromKeyValues(original.toKeyValues());
      expect(restored.autoCheckAppUpdate, isFalse);
      expect(restored.skippedAppVersion, '1.2.0');
      expect(restored.backgroundUpdateIntervalHours, 12);
      expect(restored.backgroundUpdateWifiOnly, isFalse);
      expect(restored.backgroundUpdateOnlyCharging, isTrue);
    });

    test('uses safe defaults when keys are absent', () {
      final defaults = AppSettings.fromKeyValues(const {});
      expect(defaults.autoCheckAppUpdate, isTrue);
      expect(defaults.skippedAppVersion, '');
      expect(defaults.backgroundUpdateIntervalHours, 0);
      expect(defaults.backgroundUpdateWifiOnly, isTrue);
      expect(defaults.backgroundUpdateOnlyCharging, isFalse);
    });
  });
}
