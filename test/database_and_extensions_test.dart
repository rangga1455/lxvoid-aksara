import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/utils/language_catalog.dart';
import 'package:komiflow/core/utils/manga_metadata_parser.dart';
import 'package:komiflow/core/widgets/universal_image.dart';
import 'package:komiflow/extensions/engines/local_source.dart';
import 'package:komiflow/extensions/engines/suwayomi_source.dart';
import 'package:komiflow/extensions/extension_manager.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/browse/source_browse_screen.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/services/doh_service.dart';
import 'package:komiflow/services/download_service.dart';
import 'package:path/path.dart' as p;

void main() {
  group('AppDatabase Core Flow', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('Library, chapters, progress, migration, and backup/restore work',
        () async {
      final db = AppDatabase.instance;

      // Default categories seeded
      final cats = await db.getCategories();
      expect(cats.length, greaterThanOrEqualTo(1));
      final customCatId = await db.addCategory('Manhwa Action');

      final manga = Manga(
        id: Manga.buildId('org.mangadex.multi', 'demo-1'),
        sourceId: 'org.mangadex.multi',
        url: 'demo-1',
        title: 'Solo Sample',
        author: 'Tester',
        status: MangaStatus.ongoing,
      );

      await db.upsertManga(manga);
      await db.setMangaInLibrary(manga.id, true, categoryIds: [customCatId]);

      final ch1 = Chapter(
        id: Chapter.buildId(manga.id, 'ch-1'),
        mangaId: manga.id,
        url: 'ch-1',
        name: 'Chapter 1',
        chapterNumber: 1,
      );
      final ch2 = Chapter(
        id: Chapter.buildId(manga.id, 'ch-2'),
        mangaId: manga.id,
        url: 'ch-2',
        name: 'Chapter 2',
        chapterNumber: 2,
      );

      await db.upsertChapters(manga.id, [ch2, ch1]);
      await db.updateChapterProgress(
        mangaId: manga.id,
        chapterId: ch1.id,
        lastPageRead: 14,
        totalPages: 15,
        markRead: true,
        recordHistory: true,
      );

      final lib = await db.getLibraryManga();
      expect(lib.length, 1);
      expect(lib.first.unreadCount, 1);
      expect(lib.first.totalChapters, 2);
      expect(lib.first.categoryIds, contains(customCatId));

      final hist = await db.getHistoryEntries();
      expect(hist.length, 1);
      expect(hist.first.chapter.id, ch1.id);

      // Export backup
      final backup = await db.exportBackupData();
      expect((backup['manga'] as List).length, 1);

      // Install extension + verify
      const manifest = ExtensionManifest(
        id: 'test.ext',
        name: 'Test Ext',
        version: '1.0.0',
        lang: 'id',
        engine: 'html_css',
        baseUrl: 'https://example.invalid',
      );
      await db.upsertInstalledExtension(
        const InstalledExtension(manifest: manifest, isEnabled: true),
      );
      final exts = await db.getInstalledExtensions();
      expect(exts.any((e) => e.id == 'test.ext'), isTrue);

      // Migrate to new source preserves read progress
      final targetManga = Manga(
        id: Manga.buildId('test.ext', 'new-1'),
        sourceId: 'test.ext',
        url: 'new-1',
        title: 'Solo Sample',
      );
      final newCh1 = Chapter(
        id: Chapter.buildId(targetManga.id, 'n-1'),
        mangaId: targetManga.id,
        url: 'n-1',
        name: 'Chapter 1',
        chapterNumber: 1,
      );
      final newCh2 = Chapter(
        id: Chapter.buildId(targetManga.id, 'n-2'),
        mangaId: targetManga.id,
        url: 'n-2',
        name: 'Chapter 2',
        chapterNumber: 2,
      );

      await db.migrateManga(
        oldManga: lib.first,
        newManga: targetManga,
        newChapters: [newCh2, newCh1],
      );

      final migratedLib = await db.getLibraryManga();
      expect(migratedLib.length, 1);
      expect(migratedLib.first.id, targetManga.id);
      expect(migratedLib.first.unreadCount, 1); // ch1 marked read automatically!
    });

    test(
      'upsertChapters and importBackupData preserve reading history without ON DELETE CASCADE wipe',
      () async {
        final db = AppDatabase.instance;

        final manga = Manga(
          id: Manga.buildId('org.mangadex.multi', 'cascade-1'),
          sourceId: 'org.mangadex.multi',
          url: 'cascade-1',
          title: 'Cascade Guard Sample',
          status: MangaStatus.ongoing,
        );
        await db.upsertManga(manga);
        await db.setMangaInLibrary(manga.id, true);

        final ch1 = Chapter(
          id: Chapter.buildId(manga.id, 'ch-1'),
          mangaId: manga.id,
          url: 'ch-1',
          name: 'Chapter 1',
          chapterNumber: 1,
        );
        await db.upsertChapters(manga.id, [ch1]);
        await db.updateChapterProgress(
          mangaId: manga.id,
          chapterId: ch1.id,
          lastPageRead: 9,
          totalPages: 20,
          markRead: false,
          recordHistory: true,
        );

        final beforeRefresh = await db.getHistoryEntries();
        expect(beforeRefresh.length, 1);
        expect(beforeRefresh.first.lastPageRead, 9);

        // Re-fetching chapters (e.g. pulling to refresh or library update)
        // MUST NOT cascade-delete history entries via SQLite REPLACE!
        final ch2 = Chapter(
          id: Chapter.buildId(manga.id, 'ch-2'),
          mangaId: manga.id,
          url: 'ch-2',
          name: 'Chapter 2',
          chapterNumber: 2,
        );
        await db.upsertChapters(manga.id, [ch2, ch1]);

        final afterRefresh = await db.getHistoryEntries();
        expect(afterRefresh.length, 1);
        expect(afterRefresh.first.chapter.id, ch1.id);
        expect(afterRefresh.first.lastPageRead, 9);

        // Re-importing backup with overlapping manga & chapters MUST also keep history
        final backup = await db.exportBackupData();
        backup['history'] = <dynamic>[]; // Even if backup omits history
        await db.importBackupData(backup);

        final afterImport = await db.getHistoryEntries();
        expect(afterImport.length, 1);
        expect(afterImport.first.chapter.id, ch1.id);
      },
    );
  });

  group('LocalSource CBZ & Folder Scanning', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('komiflow_local_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('scans manga folder and reads pages from .cbz archive in natural order',
        () async {
      final mangaDir = Directory(p.join(tempDir.path, 'My Comic'));
      await mangaDir.create(recursive: true);
      await File(p.join(mangaDir.path, 'details.json')).writeAsString(
        '{"title": "Komik Uji Lokal", "author": "Rangga", "status": "completed"}',
      );

      // Build a real .cbz zip archive with 3 fake jpg entries
      final archive = Archive();
      archive.addFile(ArchiveFile('10.jpg', 3, Uint8List.fromList([1, 2, 3])));
      archive.addFile(ArchiveFile('2.jpg', 3, Uint8List.fromList([4, 5, 6])));
      archive.addFile(ArchiveFile('1.jpg', 3, Uint8List.fromList([7, 8, 9])));
      final zipBytes = ZipEncoder().encode(archive);
      await File(p.join(mangaDir.path, 'Chapter 01.cbz'))
          .writeAsBytes(zipBytes);

      final source = LocalSource(customRootPath: tempDir.path);
      final popular = await source.fetchPopular(1);
      expect(popular.items.length, 1);
      expect(popular.items.first.title, 'Komik Uji Lokal');
      expect(popular.items.first.author, 'Rangga');
      expect(popular.items.first.status, MangaStatus.completed);

      final chapters = await source.fetchChapters(popular.items.first);
      expect(chapters.length, 1);
      expect(chapters.first.chapterNumber, 1.0);

      final pages = await source.fetchChapterPages(chapters.first);
      expect(pages.length, 3);
      // Verify natural sorting via streaming Isolate extraction:
      // 1.jpg (7,8,9), 2.jpg (4,5,6), 10.jpg (1,2,3)
      expect(pages.every((pg) => pg.isLocal && !pg.isMemory), isTrue);
      expect(
        await File(pages[0].localFilePath!).readAsBytes(),
        Uint8List.fromList([7, 8, 9]),
      );
      expect(
        await File(pages[1].localFilePath!).readAsBytes(),
        Uint8List.fromList([4, 5, 6]),
      );
      expect(
        await File(pages[2].localFilePath!).readAsBytes(),
        Uint8List.fromList([1, 2, 3]),
      );
    });
  });

  group('Mangayomi JS Repo & Mihon .pb Detection', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('imports local Mangayomi .js file and rejects Mihon .pb cleanly',
        () async {
      final manager = ExtensionManager(db: AppDatabase.instance);

      const sampleJs = '''
const mangayomiSources = [
  {
    "name": "Demo Komik ID",
    "id": 999111,
    "baseUrl": "https://demo.invalid",
    "lang": "id",
    "version": "1.2.0",
    "itemType": 0,
    "sourceCodeLanguage": 1
  }
];
class DefaultExtension extends MProvider {
  async getPopular(page) { return { list: [], hasNextPage: false }; }
}
''';

      final count = await manager.importFromFileContent(
        sampleJs,
        fileName: 'demo_komik.js',
      );
      expect(count, 1);

      final installed = await AppDatabase.instance.getInstalledExtensions();
      final ext = installed.firstWhere((e) => e.id == 'mangayomi.999111');
      expect(ext.name, 'Demo Komik ID');
      expect(ext.engine, 'mangayomi_js');
      expect(ext.lang, 'id');
      expect(ext.manifest.config['script'], contains('DefaultExtension'));

      // Mihon .pb URL should be recognized and routed to Suwayomi Bridge
      expect(
        ExtensionManager.isMihonRepoUrl(
          'https://github.com/cuong-tran/manga-repo/raw/repo/index.pb',
        ),
        isTrue,
      );
      expect(
        ExtensionManager.isMihonRepoUrl(
          'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.min.json',
        ),
        isTrue,
      );
      expect(
        ExtensionManager.isMihonRepoUrl(
          'https://raw.githubusercontent.com/Swakshan/mangayomi-swak-extensions/main/index.json',
        ),
        isFalse,
      );
    });

    test(
      'derives sibling index.json URLs and parses Mihon v2 repos without cross-repo deduplication',
      () {
        expect(
          ExtensionManager.deriveSiblingMihonIndexJsonUrl(
            'https://github.com/cuong-tran/manga-repo/raw/repo/index.pb',
          ),
          'https://raw.githubusercontent.com/cuong-tran/manga-repo/repo/index.json',
        );
        expect(
          ExtensionManager.deriveSiblingMihonIndexJsonUrl(
            'https://raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.pb',
          ),
          'https://raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.json',
        );
        expect(
          ExtensionManager.deriveSiblingMihonIndexJsonUrl(
            'asset://assets/extensions/official_sample_repo.json',
          ),
          isNull,
        );

        const sharedPkg = 'eu.kanade.tachiyomi.extension.id.komikdemo';
        final felipeJson = {
          'name': 'FelipeGFA',
          'extensionList': {
            'extensions': [
              {
                'name': 'Komik Demo',
                'packageName': sharedPkg,
                'versionName': '1.6.4',
                'contentWarning': 'CONTENT_WARNING_SAFE',
                'resources': {
                  'jarUrl': 'https://github.com/FelipeGFA/extensoes/releases/download/r1/demo.jar',
                  'apkUrl': 'https://github.com/FelipeGFA/extensoes/releases/download/r1/demo.apk',
                  'iconUrl': 'https://cdn.jsdelivr.net/gh/FelipeGFA/demo.png',
                },
                'sources': [
                  {'id': '1', 'name': 'Komik Demo', 'language': 'id'},
                ],
              },
              {
                'name': 'Adult Demo',
                'packageName': 'eu.kanade.tachiyomi.extension.all.adultdemo',
                'versionName': '1.4.2',
                'contentWarning': 'CONTENT_WARNING_NSFW',
                'resources': {
                  'jarUrl': 'https://github.com/FelipeGFA/extensoes/releases/download/r1/adult.jar',
                },
              },
            ],
          },
        };

        final yuzonoJson = {
          'name': 'Yūzōnō',
          'extensionList': {
            'extensions': [
              {
                'name': 'Komik Demo',
                'packageName': sharedPkg,
                'versionName': '1.6.5',
                'contentWarning': 'CONTENT_WARNING_MIXED',
                'resources': {
                  'jarUrl': 'https://github.com/cuong-tran/manga-repo/releases/download/r2/demo.jar',
                },
              },
            ],
          },
        };

        final felipeParsed = ExtensionManager.parseMihonCatalogJson(
          felipeJson,
          repoUrl: 'https://raw.githubusercontent.com/FelipeGFA/extensoes/repo/index.pb',
        );
        final yuzonoParsed = ExtensionManager.parseMihonCatalogJson(
          yuzonoJson,
          repoUrl: 'https://github.com/cuong-tran/manga-repo/raw/repo/index.pb',
        );

        expect(felipeParsed, isNotNull);
        expect(yuzonoParsed, isNotNull);
        expect(felipeParsed!.repoName, 'FelipeGFA');
        expect(felipeParsed.extensions.length, 2);
        expect(yuzonoParsed!.repoName, 'Yūzōnō');
        expect(yuzonoParsed.extensions.length, 1);

        final felipeShared = felipeParsed.extensions.first;
        final yuzonoShared = yuzonoParsed.extensions.first;
        expect(felipeShared.lang, 'id');
        expect(felipeShared.nsfw, isFalse);
        expect(felipeShared.config['pkgName'], sharedPkg);
        expect(felipeShared.config['jarUrl'], contains('FelipeGFA'));
        expect(yuzonoShared.config['jarUrl'], contains('cuong-tran'));
        // Distinct manifest IDs per repo so overlapping packages stay independent
        expect(felipeShared.id, isNot(equals(yuzonoShared.id)));

        final felipeNsfw = felipeParsed.extensions[1];
        expect(felipeNsfw.lang, 'all');
        expect(felipeNsfw.nsfw, isTrue);

        // Legacy Mihon v1 index.min.json format
        final legacyParsed = ExtensionManager.parseMihonCatalogJson(
          [
            {
              'name': 'Tachiyomi: Legacy Manga',
              'pkg': 'eu.kanade.tachiyomi.extension.en.legacymanga',
              'apk': 'tachiyomi-en.legacymanga-v1.4.0.apk',
              'lang': 'en',
              'version': '1.4.0',
              'nsfw': 1,
            },
          ],
          repoUrl: 'https://example.invalid/repo/index.min.json',
        );
        expect(legacyParsed, isNotNull);
        expect(legacyParsed!.extensions.length, 1);
        expect(legacyParsed.extensions.first.name, 'Legacy Manga');
        expect(legacyParsed.extensions.first.nsfw, isTrue);
        expect(
          legacyParsed.extensions.first.config['apkUrl'],
          'https://example.invalid/repo/apk/tachiyomi-en.legacymanga-v1.4.0.apk',
        );
      },
    );

    test(
      'LanguageCatalog multi-select / single-select matching and AppSettings persistence work',
      () async {
        // Empty selection = show all languages
        expect(LanguageCatalog.matches('id', const []), isTrue);
        expect(LanguageCatalog.matches('pt-BR', const []), isTrue);

        // Single-language selection
        expect(LanguageCatalog.matches('id', const ['id']), isTrue);
        expect(LanguageCatalog.matches('in', const ['id']), isTrue);
        expect(LanguageCatalog.matches('en', const ['id']), isFalse);

        // Multi-language selection + regional & multi/all normalization
        const multiSel = ['id', 'en', 'all', 'pt'];
        expect(LanguageCatalog.matches('id', multiSel), isTrue);
        expect(LanguageCatalog.matches('en', multiSel), isTrue);
        expect(LanguageCatalog.matches('multi', multiSel), isTrue);
        expect(LanguageCatalog.matches('pt-BR', multiSel), isTrue);
        expect(LanguageCatalog.matches('ja', multiSel), isFalse);

        expect(LanguageCatalog.summaryLabel(const []), 'Semua Bahasa');
        expect(LanguageCatalog.summaryLabel(const ['id']), 'ID');
        expect(LanguageCatalog.summaryLabel(const ['en', 'id']), 'ID, EN');
        expect(
          LanguageCatalog.summaryLabel(const ['id', 'en', 'ja', 'ko']),
          '4 Bahasa',
        );
        expect(LanguageCatalog.formatCount(1383), '1.383');

        // Persist in SQLite via AppSettings
        const saved = AppSettings(enabledExtensionLanguages: ['en', 'id', 'pt']);
        await AppDatabase.instance.saveSettings(saved);
        final reloaded = await AppDatabase.instance.loadSettings();
        expect(reloaded.enabledExtensionLanguages, ['id', 'en', 'pt']);
      },
    );

    test(
      'SuwayomiSource parses all Mihon filter types and builds FilterChangeInput accurately',
      () {
        final rawGraphqlFilters = [
          {'__typename': 'HeaderFilter', 'name': 'Cari Lanjutan'},
          {'__typename': 'TextFilter', 'name': 'Author', 'textDefault': ''},
          {
            '__typename': 'SelectFilter',
            'name': 'Status',
            'selectDefault': 0,
            'values': ['All', 'Ongoing', 'Completed'],
          },
          {
            '__typename': 'SortFilter',
            'name': 'Order by',
            'values': ['Popular', 'Latest', 'Rating'],
            'sortDefault': {'index': 0, 'ascending': false},
          },
          {
            '__typename': 'GroupFilter',
            'name': 'Genres',
            'filters': [
              {'__typename': 'TriStateFilter', 'name': 'Action', 'triStateDefault': 'IGNORE'},
              {'__typename': 'TriStateFilter', 'name': 'Harem', 'triStateDefault': 'IGNORE'},
              {'__typename': 'TriStateFilter', 'name': 'Fantasy', 'triStateDefault': 'IGNORE'},
            ],
          },
        ];

        final parsed = SuwayomiSource.parseSuwayomiFilters(rawGraphqlFilters);
        expect(parsed.length, 5);
        expect(parsed.hasActiveFilters, isFalse);

        (parsed[1] as TextSourceFilter).state = 'Oda';
        (parsed[2] as SelectSourceFilter).selectedIndex = 2;
        (parsed[3] as SortSourceFilter).selection =
            const SourceSortSelection(index: 2, ascending: true);

        final genres = parsed[4] as GroupSourceFilter;
        (genres.filters[0] as TriStateSourceFilter).state = FilterTriState.include;
        (genres.filters[1] as TriStateSourceFilter).state = FilterTriState.exclude;

        expect(parsed.hasActiveFilters, isTrue);
        expect(parsed.activeFilterCount, 5);
        expect(genres.includedCount, 1);
        expect(genres.excludedCount, 1);

        final changes = SuwayomiSource.buildSuwayomiFilterChanges(parsed);
        expect(changes, [
          {'position': 1, 'textState': 'Oda'},
          {'position': 2, 'selectState': 2},
          {
            'position': 3,
            'sortState': {'index': 2, 'ascending': true},
          },
          {
            'position': 4,
            'groupChange': {'position': 0, 'triState': 'INCLUDE'},
          },
          {
            'position': 4,
            'groupChange': {'position': 1, 'triState': 'EXCLUDE'},
          },
        ]);
      },
    );

    test(
      'LocalSource supports include/exclude genre and status filters',
      () async {
        final tempDir =
            await Directory.systemTemp.createTemp('komiflow_filter_test_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final m1 = Directory(p.join(tempDir.path, 'Alpha'));
        await m1.create();
        await File(p.join(m1.path, 'details.json')).writeAsString(
          '{"title":"Alpha Quest","status":"ongoing","genre":["Action","Fantasy"]}',
        );
        final m2 = Directory(p.join(tempDir.path, 'Beta'));
        await m2.create();
        await File(p.join(m2.path, 'details.json')).writeAsString(
          '{"title":"Beta Romance","status":"completed","genre":["Action","Harem"]}',
        );

        final source = LocalSource(customRootPath: tempDir.path);
        final filters = await source.getFilters();
        final genreGroup =
            filters.whereType<GroupSourceFilter>().first;
        for (final g in genreGroup.filters.whereType<TriStateSourceFilter>()) {
          if (g.name == 'Action') g.state = FilterTriState.include;
          if (g.name == 'Harem') g.state = FilterTriState.exclude;
        }

        final res = await source.searchWithFilters('', 1, filters);
        expect(res.items.length, 1);
        expect(res.items.first.title, 'Alpha Quest');
      },
    );

    test(
      'MangaMetadataParser extracts original title and structured fields, and SourceFilterPreset applies them',
      () {
        const manga = Manga(
          id: 'test::1',
          sourceId: 'suwayomi.src.1',
          url: 'suwayomi::1',
          title: 'My Onee-chan is the coolest and strongest in the whole world.',
          author: 'Riboshika',
          status: MangaStatus.completed,
          genres: ['Full Color', 'Action'],
          description: '''
Tidak ada deskripsi yang tersedia bosque

**Tipe:** Doujinshi
**Group:** Riboshika Unit
**Karakter:** Tidak Diketahui
**Seri:** Original
**Judul Alternatif:** 僕のお姉ちゃんは世界で一番強くてかっこいいんだ。, My Onee-chan is the coolest and strongest in the whole world.
''',
        );

        final parsed = MangaMetadataParser.parse(manga);
        expect(parsed.originalTitle, '僕のお姉ちゃんは世界で一番強くてかっこいいんだ。');
        expect(parsed.extraFields.map((e) => '${e.key}:${e.value}'), [
          'Tipe:Doujinshi',
          'Group:Riboshika Unit',
          'Karakter:Tidak Diketahui',
          'Seri:Original',
        ]);
        expect(parsed.cleanSynopsis, contains('Tidak ada deskripsi yang tersedia bosque'));
        expect(parsed.cleanSynopsis, contains('Tipe: Doujinshi'));
        expect(parsed.cleanSynopsis, contains('Group: Riboshika Unit'));

        // Verify Doujindesu-style filters match Tag, Author, Group, Status, & Tipe presets
        List<SourceFilter> makeDoujindesuFilters() => [
              SelectSourceFilter(
                id: 'f.1',
                name: 'Filter Tipe',
                values: const ['Tidak Ada', 'Penulis', 'Grup', 'Genre', 'Seri', 'Karakter'],
              ),
              TextSourceFilter(id: 'f.2', name: 'Nama'),
              SelectSourceFilter(
                id: 'f.4',
                name: 'Status',
                values: const ['Semua', 'Berlanjut', 'Selesai', 'Hiatus'],
              ),
              SelectSourceFilter(
                id: 'f.5',
                name: 'Kategori',
                values: const ['Semua', 'Doujinshi', 'Manga', 'Manhwa'],
              ),
              GroupSourceFilter(
                id: 'f.7',
                name: 'Genre',
                filters: [
                  CheckBoxSourceFilter(id: 'f.7.0', name: 'Action'),
                  CheckBoxSourceFilter(id: 'f.7.1', name: 'Full Color'),
                ],
              ),
            ];

        // 1. Tag click ("Full Color")
        final fTag = makeDoujindesuFilters();
        expect(
          SourceBrowseScreen.applyPresetToFilters(
            fTag,
            const SourceFilterPreset(genre: 'Full Color'),
          ),
          isTrue,
        );
        expect(
          ((fTag[4] as GroupSourceFilter).filters[1] as CheckBoxSourceFilter).state,
          isTrue,
        );

        // 2. Author click ("Riboshika")
        final fAuthor = makeDoujindesuFilters();
        expect(
          SourceBrowseScreen.applyPresetToFilters(
            fAuthor,
            const SourceFilterPreset(author: 'Riboshika'),
          ),
          isTrue,
        );
        expect((fAuthor[0] as SelectSourceFilter).selectedIndex, 1);
        expect((fAuthor[1] as TextSourceFilter).state, 'Riboshika');

        // 3. Group click ("Riboshika Unit")
        final fGroup = makeDoujindesuFilters();
        expect(
          SourceBrowseScreen.applyPresetToFilters(
            fGroup,
            const SourceFilterPreset(
              categoryLabel: 'Group',
              categoryValue: 'Riboshika Unit',
            ),
          ),
          isTrue,
        );
        expect((fGroup[0] as SelectSourceFilter).selectedIndex, 2);
        expect((fGroup[1] as TextSourceFilter).state, 'Riboshika Unit');

        // 4. Tipe click ("Doujinshi")
        final fType = makeDoujindesuFilters();
        expect(
          SourceBrowseScreen.applyPresetToFilters(
            fType,
            const SourceFilterPreset(
              categoryLabel: 'Tipe',
              categoryValue: 'Doujinshi',
            ),
          ),
          isTrue,
        );
        expect((fType[3] as SelectSourceFilter).selectedIndex, 1);

        // 5. Status click (Completed -> Selesai)
        final fStatus = makeDoujindesuFilters();
        expect(
          SourceBrowseScreen.applyPresetToFilters(
            fStatus,
            const SourceFilterPreset(status: MangaStatus.completed),
          ),
          isTrue,
        );
        expect((fStatus[2] as SelectSourceFilter).selectedIndex, 2);
      },
    );
  });

  group('Review Reliability Fixes (Downloads, DoH Negative Cache, Lifecycle)',
      () {
    test(
      'DownloadService.buildScopedDirectoryName prevents same-name chapter collisions',
      () {
        final dirA = DownloadService.buildScopedDirectoryName(
          'Chapter 1',
          'manga::ch::scanlator-a',
        );
        final dirB = DownloadService.buildScopedDirectoryName(
          'Chapter 1',
          'manga::ch::scanlator-b',
        );
        final dirAAgain = DownloadService.buildScopedDirectoryName(
          'Chapter 1',
          'manga::ch::scanlator-a',
        );
        expect(dirA, isNot(equals(dirB)));
        expect(dirA, equals(dirAAgain));
        expect(dirA.startsWith('Chapter 1_'), isTrue);
      },
    );

    test(
      'SourceRegistry.disposeAll invokes dispose on every registered source',
      () {
        final s1 = _DisposableDummySource('dummy.1');
        final s2 = _DisposableDummySource('dummy.2');
        final registry = SourceRegistry.fromSources({
          s1.id: s1,
          s2.id: s2,
        });

        expect(s1.disposed, isFalse);
        expect(s2.disposed, isFalse);
        registry.disposeAll();
        expect(s1.disposed, isTrue);
        expect(s2.disposed, isTrue);
      },
    );

    test(
      'DohService caches failed lookups negatively within TTL to avoid repeated stalls',
      () async {
        final doh = DohService.instance;
        doh.clearCache();
        var calls = 0;
        doh.debugResolverOverride = (host, option) async {
          calls++;
          return const [];
        };
        addTearDown(() {
          doh.debugResolverOverride = null;
          doh.clearCache();
        });

        final first = await doh.resolveHost('missing.example.invalid');
        final second = await doh.resolveHost('missing.example.invalid');
        expect(first, isEmpty);
        expect(second, isEmpty);
        expect(calls, 1);

        // Clearing cache forces a fresh lookup
        doh.clearCache();
        await doh.resolveHost('missing.example.invalid');
        expect(calls, 2);
      },
    );

    test('isAvifBytes detects ftypavif, ftypavis, and ftypmif1+avif headers safely',
        () {
      // Exact Hitomi AVIF magic bytes: 00 00 00 20 'f' 't' 'y' 'p' 'a' 'v' 'i' 'f'
      final hitomiAvif = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70,
        0x61, 0x76, 0x69, 0x66, 0x00, 0x00, 0x00, 0x00,
      ]);
      expect(isAvifBytes(hitomiAvif), isTrue);
      expect(isAnimatedAvifBytes(hitomiAvif), isFalse);

      // Animated AVIF (`ftypavis`)
      final animAvif = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70,
        0x61, 0x76, 0x69, 0x73, 0x00, 0x00, 0x00, 0x00,
      ]);
      expect(isAvifBytes(animAvif), isTrue);
      expect(isAnimatedAvifBytes(animAvif), isTrue);

      // Compatible brand AVIF (`ftypmif1` with `avif` at byte 16)
      final compatAvif = Uint8List.fromList([
        0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
        0x6d, 0x69, 0x66, 0x31, 0x00, 0x00, 0x00, 0x00,
        0x61, 0x76, 0x69, 0x66,
      ]);
      expect(isAvifBytes(compatAvif), isTrue);

      // Non-AVIF formats & tiny buffers must safely return false
      final jpeg = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46,
        0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01,
      ]);
      expect(isAvifBytes(jpeg), isFalse);
      expect(isAvifBytes(Uint8List(0)), isFalse);
      expect(isAvifBytes(Uint8List.fromList([1, 2, 3])), isFalse);
    });
  });
}

class _DisposableDummySource extends MangaSource {
  _DisposableDummySource(this.id);

  @override
  final String id;
  bool disposed = false;

  @override
  String get name => id;

  @override
  String get lang => 'en';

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
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async => const [];

  @override
  void dispose() {
    disposed = true;
  }
}
