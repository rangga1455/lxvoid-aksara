import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/utils/friendly_error.dart';
import 'package:komiflow/core/widgets/empty_state.dart';
import 'package:komiflow/extensions/extension_manager.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/browse/browse_screen.dart';
import 'package:komiflow/features/browse/extensions_tab.dart';
import 'package:komiflow/features/library/library_screen.dart';
import 'package:komiflow/features/more/more_screen.dart';
import 'package:komiflow/features/reader/reader_screen.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

/// Valid 1x1 transparent PNG so Image.memory decodes cleanly in widget tests.
final Uint8List _tinyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _FakeMemorySource extends MangaSource {
  @override
  String get id => 'test.fake_reader';

  @override
  String get name => 'Fake Reader Source';

  @override
  String get lang => 'id';

  @override
  String get baseUrl => 'https://example.invalid';

  @override
  Future<PagedMangaResult> fetchPopular(int page) async =>
      const PagedMangaResult(items: []);

  @override
  Future<PagedMangaResult> fetchLatest(int page) async =>
      const PagedMangaResult(items: []);

  @override
  Future<PagedMangaResult> search(String query, int page) async =>
      const PagedMangaResult(items: []);

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async => manga;

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async => const [];

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async => [
        PageItem(index: 0, memoryBytes: _tinyPng),
        PageItem(index: 1, memoryBytes: _tinyPng),
        PageItem(index: 2, memoryBytes: _tinyPng),
      ];
}

void main() {
  group('FriendlyError mapping & ErrorStateView', () {
    test('maps common network, timeout, engine, HTTP, and generic errors', () {
      expect(
        FriendlyError.describe(const SocketException('Failed host lookup')).title,
        'Tidak ada koneksi',
      );
      expect(
        FriendlyError.describe(TimeoutException('timed out')).title,
        'Koneksi waktu habis',
      );
      expect(
        FriendlyError.describe(
          Exception('Extension untuk komik ini sedang tidak aktif.'),
        ).title,
        'Extension tidak aktif',
      );
      expect(
        FriendlyError.describe(
          Exception('Suwayomi Engine di http://127.0.0.1:4567 tidak terjangkau'),
        ).title,
        'Suwayomi Engine tidak terjangkau',
      );
      expect(
        FriendlyError.describe(Exception('HTTP 403 Cloudflare block')).title,
        'Akses dibatasi server',
      );
      expect(
        FriendlyError.describe(Exception('HTTP 404 Not Found')).title,
        'Konten tidak ditemukan',
      );
      expect(
        FriendlyError.describe(Exception('HTTP 429 Too Many Requests')).title,
        'Terlalu banyak permintaan',
      );
      expect(
        FriendlyError.describe(Exception('HTTP 502 Bad Gateway')).title,
        'Server sumber bermasalah',
      );
      expect(
        FriendlyError.describe(Exception('Unexpected foo bar')).title,
        'Terjadi kesalahan',
      );
    });

    testWidgets('ErrorStateView shows friendly message and technical detail dialog',
        (tester) async {
      var retried = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorStateView(
              error: const SocketException('Failed host lookup: demo.invalid'),
              onRetry: () => retried = true,
            ),
          ),
        ),
      );

      expect(find.text('Tidak ada koneksi'), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);

      await tester.tap(find.text('Coba Lagi'));
      expect(retried, isTrue);

      await tester.tap(find.text('Lihat detail'));
      await tester.pumpAndSettle();
      expect(find.text('Detail Error'), findsOneWidget);
      expect(find.textContaining('demo.invalid'), findsOneWidget);
    });
  });

  group('Android 360dp phone layout checks', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets(
      'C1: Reader webtoon bottom bar has zero overflow at 360dp and moves zoom to quick settings',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeSource = _FakeMemorySource();
        const manga = Manga(
          id: 'test.fake_reader::m1',
          sourceId: 'test.fake_reader',
          url: 'm1',
          title: 'Webtoon Panjang Uji Layar Sempit',
          readerModeOverride: ReaderMode.webtoon,
        );
        const chapter = Chapter(
          id: 'test.fake_reader::m1::ch1',
          mangaId: 'test.fake_reader::m1',
          url: 'ch1',
          name: 'Chapter 1',
          chapterNumber: 1,
        );

        await tester.runAsync(() async {
          await AppDatabase.instance.upsertManga(manga);
          await AppDatabase.instance.upsertChapters(manga.id, [chapter]);
        });

        final container = ProviderContainer(
          overrides: [
            sourceRegistryProvider.overrideWithValue(
              SourceRegistry.fromSources({fakeSource.id: fakeSource}),
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.runAsync(() => container.read(settingsProvider.future));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: ReaderScreen(
                manga: manga,
                chapters: [chapter],
                initialChapter: chapter,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // Zero layout overflow at 360dp
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('reader-bottom-controls')), findsOneWidget);
        expect(find.textContaining('Kec.'), findsOneWidget);
        // Zoom controls moved off bottom bar at 360dp
        expect(
          find.byKey(const ValueKey('reader-webtoon-zoom-controls')),
          findsNothing,
        );

        // Opening quick reader settings exposes Webtoon zoom controls
        await tester.tap(find.byTooltip('Pengaturan Reader'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        expect(find.text('Zoom Webtoon'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('reader-webtoon-zoom-controls')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'C2: Multi-language Sources row moves Pin & Settings into overflow menu at 360dp without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const pkg = 'eu.kanade.tachiyomi.extension.all.hitomi_mobile_check';
        await tester.runAsync(() async {
          final current = await AppDatabase.instance.loadSettings();
          await AppDatabase.instance.saveSettings(
            current.copyWith(
              enabledExtensionLanguages: const [],
              pinnedSourceGroups: const [],
            ),
          );
          for (final lang in ['id', 'en', 'ja']) {
            await AppDatabase.instance.upsertInstalledExtension(
              InstalledExtension(
                manifest: ExtensionManifest(
                  id: 'suwayomi.src.mobile_hitomi_$lang',
                  name: 'Hitomi Mobile (${lang.toUpperCase()})',
                  version: '1.4.41',
                  lang: lang,
                  engine: 'suwayomi_source',
                  baseUrl: 'http://127.0.0.1:4567',
                  nsfw: true,
                  config: const {
                    'pkgName': pkg,
                    'pkgDisplayName': 'Hitomi Mobile',
                    'suwayomiSourceId': '987654',
                  },
                ),
                isEnabled: true,
              ),
            );
          }
        });

        final container = ProviderContainer(
          overrides: [
            availableRepoExtensionsProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container.dispose);
        await tester.runAsync(() async {
          await container.read(installedExtensionsProvider.future);
          await container.read(settingsProvider.future);
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: BrowseScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(tester.takeException(), isNull);
        expect(find.text('Hitomi Mobile'), findsOneWidget);
        // Inline Pin & Settings icons are tucked into overflow menu on 360dp
        expect(find.byTooltip('Pengaturan Source'), findsNothing);
        expect(find.byTooltip('Pin ke atas'), findsNothing);
        expect(find.byTooltip('Opsi Source'), findsWidgets);

        final hitomiRow = find.ancestor(
          of: find.text('Hitomi Mobile'),
          matching: find.byType(ListTile),
        );
        await tester.tap(
          find.descendant(of: hitomiRow, matching: find.byTooltip('Opsi Source')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Pin ke atas'), findsOneWidget);
        expect(find.text('Pengaturan Source'), findsOneWidget);

        await tester.tap(find.text('Pin ke atas'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();
        expect(find.text('Dipin (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'C3 & D3: Library AppBar hides Pilih Beberapa and filter chip strip at 360dp while showing badge count',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer();
        addTearDown(container.dispose);
        await tester.runAsync(() async {
          await container.read(settingsProvider.future);
          await container.read(categoriesProvider.future);
          await container.read(libraryProvider.future);
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: LibraryScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(tester.takeException(), isNull);
        // On 360dp phone, "Pilih Beberapa" is hidden from AppBar
        expect(find.byTooltip('Pilih Beberapa'), findsNothing);
        expect(find.byTooltip('Cari di Library'), findsOneWidget);
        expect(find.byTooltip('Filter, Sortir & Tampilan'), findsOneWidget);
        expect(find.byTooltip('Perbarui Chapter Library'), findsOneWidget);

        // Open Filter sheet, enable 2 filters, verify badge shows "2" & no extra chip strip
        await tester.tap(find.byTooltip('Filter, Sortir & Tampilan'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Belum Dibaca'));
        await tester.pump();
        await tester.tap(find.text('Terunduh'));
        await tester.pump();
        expect(find.text('Reset'), findsOneWidget);

        Navigator.of(tester.element(find.text('Filter'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('2'), findsOneWidget);
        // Active filter chip strip is hidden on <600dp
        expect(find.text('Belum Dibaca'), findsNothing);

        // At desktop width (900dp), "Pilih Beberapa" and active filter chips appear
        tester.view.physicalSize = const Size(900, 780);
        await tester.pump();
        expect(find.byTooltip('Pilih Beberapa'), findsOneWidget);
        expect(find.text('Belum Dibaca'), findsOneWidget);
      },
    );

    testWidgets(
      'A & B: MoreScreen merges Backup+Restore and ExtensionsTab shows Updates section cleanly at 360dp',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Check MoreScreen at 360dp
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: MoreScreen()),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Mode Incognito'), findsOneWidget);
        expect(find.text('Antrean Unduhan'), findsOneWidget);
        expect(find.text('Kategori'), findsOneWidget);
        expect(find.text('Statistik'), findsOneWidget);
        expect(find.text('Data & Backup'), findsOneWidget);

        await tester.tap(find.text('Data & Backup'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Buat Cadangan (.json)'), findsOneWidget);
        expect(find.text('Pulihkan dari Backup (.json)'), findsOneWidget);
        Navigator.of(tester.element(find.text('Buat Cadangan (.json)'))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        // 2. Check ExtensionsTab at 360dp with update available
        const repoUrl = 'https://example.invalid/repo/index.json';
        const repo = ExtensionRepo(
          id: 99,
          name: 'Demo Repo',
          url: repoUrl,
        );
        const oldExt = InstalledExtension(
          manifest: ExtensionManifest(
            id: 'demo.update_ext',
            name: 'Demo Ext',
            version: '1.0.0',
            lang: 'id',
            engine: 'html_css',
            baseUrl: 'https://demo.invalid',
            repoUrl: repoUrl,
          ),
          isEnabled: true,
        );
        const newManifest = ExtensionManifest(
          id: 'demo.update_ext',
          name: 'Demo Ext',
          version: '2.0.0',
          lang: 'id',
          engine: 'html_css',
          baseUrl: 'https://demo.invalid',
          repoUrl: repoUrl,
        );

        await tester.runAsync(() async {
          await AppDatabase.instance.upsertInstalledExtension(oldExt);
        });

        final container = ProviderContainer(
          overrides: [
            availableRepoExtensionsProvider.overrideWith(
              (_) async => const [
                RepoFetchResult(repo: repo, extensions: [newManifest]),
              ],
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.runAsync(() async {
          await container.read(installedExtensionsProvider.future);
          await container.read(settingsProvider.future);
          await container.read(availableRepoExtensionsProvider.future);
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: Scaffold(body: ExtensionsTab())),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(tester.takeException(), isNull);
        expect(find.text('Pembaruan tersedia (1)'), findsOneWidget);
        expect(find.text('Perbarui'), findsOneWidget);
        expect(find.byTooltip('Filter Bahasa, 18+ & Repositori'), findsOneWidget);
      },
    );
  });
}
