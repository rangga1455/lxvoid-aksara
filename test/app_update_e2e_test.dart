import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/features/more/app_update_dialog.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:komiflow/services/app_update_service.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AppUpdateService real HTTP end-to-end flow', () {
    late HttpServer server;
    late Directory tempRoot;
    HttpOverrides? prevOverrides;
    final fakeApkBytes = List<int>.generate(128 * 1024, (i) => (i * 31) & 0xFF);
    var mode = '404';

    setUpAll(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      tempRoot = await Directory.systemTemp.createTemp('lxvoid_upd_e2e_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/releases/latest') {
          if (mode == '404') {
            req.response.statusCode = 404;
            req.response.write('{"message":"Not Found"}');
            await req.response.close();
            return;
          }
          final tag = mode == 'same' ? 'v1.3.0' : 'v1.4.0';
          final base = 'http://127.0.0.1:${server.port}';
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'tag_name': tag,
              'name': 'Lxvoid Aksara $tag',
              'body': '- Perbaikan performa reader\n- Peningkatan kompatibilitas Hitomi',
              'html_url': '$base/releases/tag/$tag',
              'published_at': '2026-12-19T10:00:00Z',
              'assets': [
                {
                  'name': 'Lxvoid-Aksara-$tag-armeabi-v7a-release.apk',
                  'browser_download_url': '$base/assets/v7a.apk',
                  'size': fakeApkBytes.length,
                },
                {
                  'name': 'Lxvoid-Aksara-$tag-arm64-v8a-release.apk',
                  'browser_download_url': '$base/assets/arm64.apk',
                  'size': fakeApkBytes.length,
                },
                {
                  'name': 'Lxvoid-Aksara-$tag-universal.apk',
                  'browser_download_url': '$base/assets/universal.apk',
                  'size': fakeApkBytes.length,
                },
              ],
            }),
          );
          await req.response.close();
          return;
        }

        if (req.uri.path.startsWith('/assets/')) {
          req.response.statusCode = 200;
          req.response.headers.contentLength = fakeApkBytes.length;
          req.response.add(fakeApkBytes);
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
      HttpOverrides.global = prevOverrides;
    });

    AppUpdateService buildService() => AppUpdateService(
          dio: Dio(),
          latestReleaseUrlOverride:
              'http://127.0.0.1:${server.port}/releases/latest',
          tempDirectoryProvider: () async => tempRoot,
        );

    test('handles private/unpublished 404 gracefully', () async {
      mode = '404';
      final res = await buildService().checkForUpdate();
      expect(res.status, AppUpdateCheckStatus.noPublicReleaseYet);
      expect(res.currentVersion, '1.3.0');
    });

    test('reports upToDate when latest release matches current version', () async {
      mode = 'same';
      final res = await buildService().checkForUpdate();
      expect(res.status, AppUpdateCheckStatus.upToDate);
      expect(res.release?.version, '1.3.0');
    });

    test('detects v1.4.0 update, downloads APK with progress, and cleans stale APKs', () async {
      mode = 'update';
      final svc = buildService();
      final res = await svc.checkForUpdate();

      expect(res.status, AppUpdateCheckStatus.updateAvailable);
      expect(res.release, isNotNull);
      expect(res.release!.version, '1.4.0');
      expect(res.release!.changelog, contains('Hitomi'));
      expect(res.release!.preferredApk, isNotNull);

      // Plant a stale APK to prove cache cleanup removes older versions
      final updatesDir = Directory('${tempRoot.path}${Platform.pathSeparator}updates');
      await updatesDir.create(recursive: true);
      final stale = File('${updatesDir.path}${Platform.pathSeparator}old-v0.9.apk');
      await stale.writeAsBytes([1, 2, 3]);

      final progressEvents = <int>[];
      final downloaded = await svc.downloadApk(
        res.release!.preferredApk!,
        onProgress: (received, total) => progressEvents.add(received),
      );

      expect(await downloaded.exists(), isTrue);
      expect(await stale.exists(), isFalse);
      expect(await downloaded.readAsBytes(), equals(fakeApkBytes));
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.last, fakeApkBytes.length);
    });
  });

  group('AppUpdateDialog UI & skip persistence', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets('renders changelog, version transition, and persists skipped version',
        (WidgetTester tester) async {
      const release = AppReleaseInfo(
        tagName: 'v1.2.0',
        version: '1.2.0',
        name: 'Lxvoid Aksara v1.2.0',
        changelog: '- Auto-update aktif\n- Perbaikan Hitomi AVIF',
        htmlUrl: 'https://github.com/rangga1455/lxvoid-aksara/releases/tag/v1.2.0',
        publishedAt: '2026-12-19T10:00:00Z',
        assets: [
          AppReleaseAsset(
            name: 'Lxvoid-Aksara-v1.2.0-arm64-v8a-release.apk',
            downloadUrl: 'https://example.com/v1.2.0.apk',
            sizeBytes: 34 * 1024 * 1024,
          ),
        ],
        preferredApk: AppReleaseAsset(
          name: 'Lxvoid-Aksara-v1.2.0-arm64-v8a-release.apk',
          downloadUrl: 'https://example.com/v1.2.0.apk',
          sizeBytes: 34 * 1024 * 1024,
        ),
      );

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                ref.watch(settingsProvider);
                container = ProviderScope.containerOf(context);
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => showAppUpdateDialog(
                        context,
                        ref,
                        currentVersion: '1.1.0',
                        release: release,
                      ),
                      child: const Text('Buka Dialog'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buka Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Pembaruan Tersedia'), findsOneWidget);
      expect(find.text('v1.1.0 → v1.2.0'), findsOneWidget);
      expect(find.textContaining('Perbaikan Hitomi AVIF'), findsOneWidget);
      // Markdown list markers are rendered as bullets, not shown raw.
      expect(find.textContaining('- Perbaikan'), findsNothing);
      expect(find.text('Lewati Versi Ini'), findsOneWidget);

      await tester.tap(find.text('Lewati Versi Ini'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      final saved = container.read(settingsProvider).value;
      expect(saved?.skippedAppVersion, '1.2.0');
    });
  });
}
