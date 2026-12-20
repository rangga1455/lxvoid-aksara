import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/utils/security_guard.dart';
import 'package:komiflow/extensions/extension_manager.dart';
import 'package:komiflow/features/browse/extensions_tab.dart';
import 'package:komiflow/features/browse/widgets/extension_dialogs.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object payload, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(payload),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

void main() {
  setUp(() {
    AppLang.current = AppLanguage.id;
  });

  group('ExtensionManager repo URL normalization & detection', () {
    test('unwraps mihon:// and tachiyomi:// deep links and normalizes GitHub URLs', () {
      expect(
        ExtensionManager.normalizeRepoUrl(
          'mihon://extension-store?url=https%3A%2F%2Fgithub.com%2Fkeiyoushi%2Fextensions%2Fraw%2Frepo%2Findex.pb',
        ),
        'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb',
      );
      expect(
        ExtensionManager.normalizeRepoUrl(
          'tachiyomi://add-repo?url=https://github.com/cuong-tran/manga-repo/blob/repo/index.pb?raw=true',
        ),
        'https://raw.githubusercontent.com/cuong-tran/manga-repo/repo/index.pb',
      );
      expect(
        ExtensionManager.normalizeRepoUrl(
          '  raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.json\n',
        ),
        'https://raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.json',
      );
    });

    test('rejects empty, malformed, unsupported scheme, and localhost URLs', () {
      expect(
        () => ExtensionManager.normalizeRepoUrl('   '),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ExtensionManager.normalizeRepoUrl('not a valid url'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ExtensionManager.normalizeRepoUrl('ftp://example.invalid/index.json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => ExtensionManager.normalizeRepoUrl('http://127.0.0.1:8080/index.json'),
        throwsA(isA<SecurityException>()),
      );
    });

    test('detects Mihon URLs with query params, deep links, blob, and repo.json', () {
      expect(
        ExtensionManager.isMihonRepoUrl(
          'https://github.com/keiyoushi/extensions/blob/repo/index.pb?raw=true',
        ),
        isTrue,
      );
      expect(
        ExtensionManager.isMihonRepoUrl(
          'mihon://extension-store?url=https%3A%2F%2Fgithub.com%2Fkeiyoushi%2Fextensions%2Fraw%2Frepo%2Findex.pb',
        ),
        isTrue,
      );
      expect(
        ExtensionManager.isMihonRepoUrl(
          'https://raw.githubusercontent.com/yuzono/manga-repo/repo/repo.json',
        ),
        isTrue,
      );
      expect(
        ExtensionManager.deriveSiblingMihonIndexJsonUrl(
          'https://github.com/keiyoushi/extensions/blob/repo/index.pb?raw=true',
        ),
        'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json',
      );
      expect(
        ExtensionManager.deriveSiblingMihonIndexJsonUrl(
          'https://raw.githubusercontent.com/yuzono/manga-repo/repo/repo.json',
        ),
        'https://raw.githubusercontent.com/yuzono/manga-repo/repo/index.json',
      );
    });
  });

  group('ExtensionManager.fetchAllRepos & duplicate protection', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('rejects duplicate repos across URL variants without touching built-in repo', () async {
      final manager = ExtensionManager(db: AppDatabase.instance);

      await manager.addRepo(
        'Keiyoushi',
        'mihon://extension-store?url=https%3A%2F%2Fgithub.com%2Fkeiyoushi%2Fextensions%2Fraw%2Frepo%2Findex.pb',
      );

      await expectLater(
        manager.addRepo(
          'Keiyoushi 2',
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb',
        ),
        throwsA(isA<FormatException>()),
      );

      final repos = await AppDatabase.instance.getExtensionRepos();
      expect(repos.where((r) => r.isBuiltin).length, 1);
      expect(
        repos.where((r) => r.url.contains('keiyoushi/extensions')).length,
        1,
      );
    });

    test('falls back from 404 index.min.json to sibling index.json', () async {
      final requestedUrls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          final url = options.uri.toString();
          requestedUrls.add(url);
          if (url.endsWith('index.min.json')) {
            return _jsonResponse({'error': 'Not Found'}, statusCode: 404);
          }
          if (url.endsWith('index.json')) {
            return _jsonResponse({
              'name': 'Keiyoushi',
              'extensionList': {
                'extensions': [
                  {
                    'name': 'Komik Test',
                    'packageName': 'eu.kanade.tachiyomi.extension.id.komiktest',
                    'versionName': '1.4.2',
                    'resources': {
                      'apkUrl': 'https://example.invalid/komiktest.apk',
                    },
                  },
                ],
              },
            });
          }
          return _jsonResponse({}, statusCode: 404);
        });

      final manager = ExtensionManager(db: AppDatabase.instance, dio: dio);
      await manager.addRepo(
        '',
        'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json',
      );

      final results = await manager.fetchAllRepos();
      final kei = results.firstWhere(
        (r) => r.repo.url.contains('keiyoushi/extensions'),
      );
      expect(kei.error, isNull);
      expect(kei.repo.name, 'Keiyoushi');
      expect(kei.extensions.length, 1);
      expect(kei.extensions.first.name, 'Komik Test');
      expect(
        requestedUrls,
        containsAllInOrder([
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json',
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json',
        ]),
      );
    });

    test('falls back from "Outdated App" index.min.json stub to sibling index.json', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          final url = options.uri.toString();
          if (url.endsWith('index.min.json')) {
            return _jsonResponse([
              {
                'name': 'Outdated App',
                'pkg': 'eu.kanade.tachiyomi.extension.all.outdated',
                'apk': 'outdated.apk',
                'lang': 'all',
                'version': '1.4.1',
                'nsfw': 0,
              },
            ]);
          }
          if (url.endsWith('index.json')) {
            return _jsonResponse({
              'name': 'FelipeGFA',
              'extensionList': {
                'extensions': [
                  {
                    'name': 'Manga Satu',
                    'packageName': 'eu.kanade.tachiyomi.extension.id.mangasatu',
                    'versionName': '1.6.1',
                    'resources': {
                      'apkUrl': 'https://example.invalid/mangasatu.apk',
                    },
                  },
                  {
                    'name': 'Manga Dua',
                    'packageName': 'eu.kanade.tachiyomi.extension.en.mangadua',
                    'versionName': '1.6.2',
                    'resources': {
                      'apkUrl': 'https://example.invalid/mangadua.apk',
                    },
                  },
                ],
              },
            });
          }
          return _jsonResponse({}, statusCode: 404);
        });

      final manager = ExtensionManager(db: AppDatabase.instance, dio: dio);
      await manager.addRepo(
        '',
        'https://raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.min.json',
      );

      final results = await manager.fetchAllRepos();
      final felipe = results.firstWhere(
        (r) => r.repo.url.contains('FelipeGFA/extensoes'),
      );
      expect(felipe.error, isNull);
      expect(felipe.repo.name, 'FelipeGFA');
      expect(felipe.extensions.length, 2);
    });

    test('preserves real network timeout error instead of masking as binary .pb error', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubHttpAdapter((options) async {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionTimeout,
            message: 'Connection timed out',
          );
        });

      final manager = ExtensionManager(db: AppDatabase.instance, dio: dio);
      await manager.addRepo(
        'Test Min',
        'https://raw.githubusercontent.com/example-org/manga/repo/index.min.json',
      );

      final results = await manager.fetchAllRepos();
      final failed = results.firstWhere(
        (r) => r.repo.url.contains('example-org/manga'),
      );
      expect(failed.error, isNotNull);
      expect(failed.error!.toLowerCase(), contains('timed out'));
      expect(failed.error, isNot(contains('index.pb biner')));
    });
  });

  group('Add repo UI flows at 360dp phone size', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    testWidgets(
      'ExtensionsTab dropdown opens ManageReposDialog and validates/adds/deduplicates repos at 360dp',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Prevent default MangaDex seeding (which has an https iconUrl that
        // triggers CachedNetworkImage -> path_provider in unit tests).
        await tester.runAsync(() async {
          final db = await AppDatabase.instance.database;
          await db.insert('app_settings', {
            'key': 'default_ext_seeded',
            'value': '1',
          });
        });

        final container = ProviderContainer(
          overrides: [
            availableRepoExtensionsProvider.overrideWith(
              (_) async => const <RepoFetchResult>[],
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.runAsync(() async {
          await container.read(settingsProvider.future);
          await container.read(extensionReposProvider.future);
          await container.read(installedExtensionsProvider.future);
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: ExtensionsTab())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        // Open compact repo dropdown -> tap "Kelola / Tambah Repo…"
        await tester.tap(find.byTooltip('Pilih Repository'));
        await tester.pumpAndSettle();
        expect(find.text('Kelola / Tambah Repo…'), findsOneWidget);

        await tester.tap(find.text('Kelola / Tambah Repo…'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Kelola Extension Repositories'), findsOneWidget);

        // Submitting empty URL shows inline validation error
        await tester.tap(find.byKey(const ValueKey('manage-repos-submit-button')));
        await tester.pump();
        expect(
          find.text('Masukkan URL repositori terlebih dahulu.'),
          findsOneWidget,
        );

        // Submitting a Keiyoushi mihon:// deep link succeeds and shows confirmation
        await tester.enterText(
          find.byKey(const ValueKey('manage-repos-url-field')),
          'mihon://extension-store?url=https%3A%2F%2Fgithub.com%2Fkeiyoushi%2Fextensions%2Fraw%2Frepo%2Findex.pb',
        );
        await tester.enterText(
          find.byKey(const ValueKey('manage-repos-name-field')),
          'Keiyoushi',
        );
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('manage-repos-submit-button')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text('Repositori ditambahkan. Memuat daftar ekstensi…'),
          findsOneWidget,
        );
        expect(find.text('Keiyoushi'), findsOneWidget);
        expect(
          find.text(
            'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb',
          ),
          findsOneWidget,
        );

        // Adding the same repo again shows duplicate error inline
        await tester.enterText(
          find.byKey(const ValueKey('manage-repos-url-field')),
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.pb',
        );
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('manage-repos-submit-button')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(find.text('Repositori ini sudah terdaftar.'), findsOneWidget);
      },
    );

    testWidgets(
      'AddRepoDialog (Settings) validates URL, adds repo, and pops cleanly at 360dp',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Prevent default MangaDex seeding (which has an https iconUrl that
        // triggers CachedNetworkImage -> path_provider in unit tests).
        await tester.runAsync(() async {
          final db = await AppDatabase.instance.database;
          await db.insert('app_settings', {
            'key': 'default_ext_seeded',
            'value': '1',
          });
        });

        final container = ProviderContainer(
          overrides: [
            availableRepoExtensionsProvider.overrideWith(
              (_) async => const <RepoFetchResult>[],
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.runAsync(() => container.read(extensionReposProvider.future));

        bool? dialogResult;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => FilledButton(
                    onPressed: () async {
                      dialogResult = await showDialog<bool>(
                        context: ctx,
                        builder: (_) => const AddRepoDialog(),
                      );
                    },
                    child: const Text('Buka Dialog'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Dialog'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const ValueKey('add-repo-url-field')),
          'invalid url',
        );
        await tester.tap(find.byKey(const ValueKey('add-repo-submit-button')));
        await tester.pump();
        expect(
          find.textContaining('spasi'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('add-repo-url-field')),
          'https://github.com/cuong-tran/manga-repo/blob/repo/index.pb?raw=true',
        );
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('add-repo-submit-button')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(dialogResult, isTrue);

        final saved = await tester.runAsync(
          () => AppDatabase.instance.getExtensionRepos(),
        );
        expect(
          saved!.any(
            (r) =>
                r.url ==
                'https://raw.githubusercontent.com/cuong-tran/manga-repo/repo/index.pb',
          ),
          isTrue,
        );
      },
    );
  });
}
