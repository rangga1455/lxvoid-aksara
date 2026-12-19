import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/utils/formatters.dart';
import 'package:komiflow/core/utils/security_guard.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/services/download_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('SecurityGuard SSRF & URI Scheme Hardening', () {
    test('blocks localhost, Suwayomi, LAN, cloud metadata, and obfuscated IPs',
        () {
      const blockedUrls = [
        'http://127.0.0.1:4567/api/graphql',
        'http://localhost:4567/api/graphql',
        'http://[::1]:4567/api/graphql',
        'http://[::ffff:127.0.0.1]/',
        'http://169.254.169.254/latest/meta-data/',
        'http://192.168.1.1/admin',
        'http://10.0.0.1/',
        'http://172.16.0.5/',
        'http://2130706433/', // Decimal 127.0.0.1
        'http://0x7f000001/', // Hex 127.0.0.1
        'http://0177.0.0.1/', // Octal 127.0.0.1
        'http://127.1/', // Shorthand loopback
        'file:///C:/Windows/System32/calc.exe',
        'ms-msdt:/id',
        'javascript:alert(1)',
      ];

      for (final url in blockedUrls) {
        expect(
          () => SecurityGuard.validateExternalExtensionUrl(url),
          throwsA(anything),
          reason: 'Expected SSRF/scheme guard to block: $url',
        );
      }

      // Public manga sites must still pass
      expect(
        SecurityGuard.validateExternalExtensionUrl('https://api.mangadex.org/manga')
            .host,
        'api.mangadex.org',
      );
      // Explicit trusted Suwayomi origin allowlist passes only for exact origin
      expect(
        SecurityGuard.validateExternalExtensionUrl(
          'http://127.0.0.1:4567/api/v1/manga/1/thumbnail',
          allowExactOrigin: 'http://127.0.0.1:4567',
        ).port,
        4567,
      );
    });

    test('safeLaunchableHttpUri rejects non-HTTP OS execution schemes', () {
      expect(
        SecurityGuard.safeLaunchableHttpUri('file:///C:/Windows/System32/cmd.exe'),
        isNull,
      );
      expect(SecurityGuard.safeLaunchableHttpUri('ms-settings:developers'), isNull);
      expect(SecurityGuard.safeLaunchableHttpUri('javascript:alert(1)'), isNull);
      expect(
        SecurityGuard.safeLaunchableHttpUri('https://mangadex.org/title/123'),
        isNotNull,
      );
    });
  });

  group('Path Traversal & Arbitrary Directory Deletion Prevention', () {
    test('sanitizePathSegment neutralizes dots, traversal, and Windows devices',
        () {
      expect(SecurityGuard.sanitizePathSegment('..'), 'item');
      expect(SecurityGuard.sanitizePathSegment('.'), 'item');
      expect(SecurityGuard.sanitizePathSegment('...'), 'item');
      expect(SecurityGuard.sanitizePathSegment('../../Windows'), '_.._Windows');
      expect(SecurityGuard.sanitizePathSegment('CON'), '_CON');
      expect(SecurityGuard.sanitizePathSegment('nul.txt'), '_nul.txt');
      expect(SecurityGuard.sanitizePathSegment('Normal Title...'), 'Normal Title');
    });

    test('deleteDownloadedChapter refuses to delete directories outside downloadsRoot',
        () async {
      await AppDatabase.instance.initForTesting();
      final tempRoot = await Directory.systemTemp.createTemp('lxvoid_sec_test_');
      final downloadsDir = Directory(p.join(tempRoot.path, 'downloads'));
      final victimDir = Directory(p.join(tempRoot.path, 'victim_documents'));
      await downloadsDir.create(recursive: true);
      await victimDir.create(recursive: true);
      final victimFile = File(p.join(victimDir.path, 'important.txt'));
      await victimFile.writeAsString('DO NOT DELETE');

      try {
        final settings = await AppDatabase.instance.loadSettings();
        await AppDatabase.instance.saveSettings(
          settings.copyWith(downloadPath: downloadsDir.path),
        );

        final dlService = DownloadService(db: AppDatabase.instance);
        final maliciousChapter = Chapter(
          id: 'ch-malicious',
          mangaId: 'm-1',
          url: 'u-1',
          name: 'Ch 1',
          isDownloaded: true,
          downloadPath: victimDir.path,
        );

        await dlService.deleteDownloadedChapter(maliciousChapter);
        expect(await victimDir.exists(), isTrue);
        expect(await victimFile.exists(), isTrue);

        // Legitimate chapter inside downloadsDir IS deleted cleanly
        final validChDir = Directory(p.join(downloadsDir.path, 'src', 'manga', 'ch1'));
        await validChDir.create(recursive: true);
        final validChapter = Chapter(
          id: 'ch-valid',
          mangaId: 'm-1',
          url: 'u-2',
          name: 'Ch 2',
          isDownloaded: true,
          downloadPath: validChDir.path,
        );
        await dlService.deleteDownloadedChapter(validChapter);
        expect(await validChDir.exists(), isFalse);
      } finally {
        await AppDatabase.instance.close();
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });

  group('Backup SQLi, Sensitive Setting Leak & Path Scrubbing', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('importBackupData blocks SQLi JSON keys, strips download_path & protects PIN',
        () async {
      final db = AppDatabase.instance;

      // Save local PIN hash first
      final pinHash = Formatters.hashPin('2468');
      expect(pinHash.startsWith('pbkdf2_v2\$'), isTrue);
      expect(Formatters.verifyPin('2468', pinHash), isTrue);
      expect(Formatters.verifyPin('0000', pinHash), isFalse);

      final initialSettings = await db.loadSettings();
      await db.saveSettings(
        initialSettings.copyWith(
          appLockEnabled: true,
          appLockPinHash: pinHash,
        ),
      );

      // Export MUST NOT leak app_lock_pin_hash or app_lock_enabled
      final exported = await db.exportBackupData();
      final exportedSettings = (exported['app_settings'] as List)
          .cast<Map<String, dynamic>>()
          .map((r) => r['key'])
          .toSet();
      expect(exportedSettings.contains('app_lock_pin_hash'), isFalse);
      expect(exportedSettings.contains('app_lock_enabled'), isFalse);

      // Crafted malicious backup attempting:
      // 1) SQL injection via JSON column key
      // 2) Arbitrary download_path injection
      // 3) Overwriting local PIN / disabling app lock
      // 4) Local file:// extension repo probing
      final maliciousBackup = <String, dynamic>{
        'categories': [
          {
            'id': 99,
            'name': 'Injected',
            'sort_order': 10,
            'is_default': 0,
            'name) VALUES (999,"pwn",0,0); DROP TABLE manga; --': 'boom',
          }
        ],
        'extension_repos': [
          {
            'id': 50,
            'name': 'Evil Local Probe',
            'url': 'file:///C:/Users/Victim/secrets.json',
          }
        ],
        'manga': [
          {
            'id': 'src::m1',
            'source_id': 'src',
            'url': 'm1',
            'title': 'Test Manga',
            'in_library': 1,
          }
        ],
        'chapters': [
          {
            'id': 'src::m1::ch::1',
            'manga_id': 'src::m1',
            'url': '1',
            'name': 'Ch 1',
            'is_downloaded': 1,
            'download_path': r'C:\Users\Victim\Documents',
          }
        ],
        'app_settings': [
          {'key': 'app_lock_enabled', 'value': '0'},
          {'key': 'app_lock_pin_hash', 'value': ''},
          {'key': 'download_path', 'value': r'C:\Windows'},
        ],
      };

      await db.importBackupData(maliciousBackup);

      // 1) Table still intact & category imported safely (malicious column ignored)
      final lib = await db.getLibraryManga();
      expect(lib.length, 1);

      // 2) download_path scrubbed to empty & is_downloaded forced false
      final chapters = await db.getChaptersForManga('src::m1');
      expect(chapters.length, 1);
      expect(chapters.first.isDownloaded, isFalse);
      expect(chapters.first.downloadPath, isEmpty);

      // 3) Local PIN lock untouched
      final postSettings = await db.loadSettings();
      expect(postSettings.appLockEnabled, isTrue);
      expect(postSettings.appLockPinHash, pinHash);
      expect(postSettings.downloadPath, isEmpty);

      // 4) file:// repo rejected
      final repos = await db.getExtensionRepos();
      expect(repos.any((r) => r.url.startsWith('file://')), isFalse);
    });
  });
}
