import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/widgets/category_picker_dialog.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/browse/widgets/source_filter_sheet.dart';
import 'package:komiflow/features/reader/chapter_part_slicer.dart';
import 'package:komiflow/features/reader/reader_screen.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:komiflow/services/source_tag_suggestion_service.dart';
import 'package:material_ui/material_ui.dart';

class _FakeLongGallerySource extends MangaSource {
  _FakeLongGallerySource({required this.pageCount});

  final int pageCount;

  @override
  String get id => 'test.hitomi.long';

  @override
  String get name => 'Hitomi (ID)';

  @override
  String get baseUrl => 'https://hitomi.la';

  @override
  String get lang => 'id';

  @override
  bool get isNsfw => true;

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
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    return List<PageItem>.generate(
      pageCount,
      (i) => PageItem(
        index: i,
        // Use empty imageUrl so widget test renders lightweight placeholder
        // without external network I/O.
        imageUrl: '',
      ),
    );
  }
}

Future<void> _pumpUntilReady(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
}

void main() {
  setUp(() {
    AppLang.current = AppLanguage.id;
    SourceTagSuggestionService.instance.clearCache();
    SourceTagSuggestionService.instance.debugFetcherOverride = null;
  });

  tearDown(() {
    SourceTagSuggestionService.instance.debugFetcherOverride = null;
    SourceTagSuggestionService.instance.clearCache();
  });

  group('SourceTagSuggestionService & CommaTagToken', () {
    test('encodes Hitomi tagindex URIs matching search.js rules', () {
      expect(
        SourceTagSuggestionService.buildTagIndexUri(
          SourceTagNamespace.female,
          '',
        ).toString(),
        'https://tagindex.hitomi.la/female.json',
      );
      expect(
        SourceTagSuggestionService.buildTagIndexUri(
          SourceTagNamespace.female,
          'preg',
        ).toString(),
        'https://tagindex.hitomi.la/female/p/r/e/g.json',
      );
      expect(
        SourceTagSuggestionService.buildTagIndexUri(
          SourceTagNamespace.female,
          '-big_breasts',
        ).toString(),
        'https://tagindex.hitomi.la/female/b/i/g/_/b/r/e/a/s/t/s.json',
      );
      expect(
        SourceTagSuggestionService.buildTagIndexUri(
          SourceTagNamespace.group,
          'dmm.com',
        ).toString(),
        'https://tagindex.hitomi.la/group/d/m/m/dot/c/o/m.json',
      );
    });

    test('parses tagindex JSON and formats counts cleanly', () {
      final items = SourceTagSuggestionService.parseTagIndexJson(
        '[["sole female",502039,"female"],["impregnation",83030,"female"],["big balls",5220,"female"],["rare",412,"female"]]',
      );
      expect(items.length, 4);
      expect(items[0].value, 'sole female');
      expect(items[0].formattedCount, '502K');
      expect(items[1].formattedCount, '83K');
      expect(items[2].formattedCount, '5.2K');
      expect(items[3].formattedCount, '412');
    });

    test('detects all 7 Hitomi taxonomy namespaces accurately', () {
      expect(
        SourceTagSuggestionService.detectNamespace('Groups', hitomiSource: true),
        SourceTagNamespace.group,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Artists', hitomiSource: true),
        SourceTagNamespace.artist,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Series', hitomiSource: true),
        SourceTagNamespace.series,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Characters', hitomiSource: true),
        SourceTagNamespace.character,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Male Tags', hitomiSource: true),
        SourceTagNamespace.male,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Female Tags', hitomiSource: true),
        SourceTagNamespace.female,
      );
      expect(
        SourceTagSuggestionService.detectNamespace('Tags', hitomiSource: true),
        SourceTagNamespace.tag,
      );
    });

    test('CommaTagToken parses and formats include & exclude tags cleanly', () {
      final parsed = CommaTagToken.parseAll(
        ' big breasts , -rape, pregnant, BIG BREASTS , - ',
      );
      expect(parsed.length, 3);
      expect(parsed[0].value, 'big breasts');
      expect(parsed[0].excluded, isFalse);
      expect(parsed[1].value, 'rape');
      expect(parsed[1].excluded, isTrue);
      expect(parsed[2].value, 'pregnant');
      expect(parsed[2].excluded, isFalse);
      expect(
        CommaTagToken.formatAll(parsed),
        'big breasts, -rape, pregnant',
      );
    });

    test('falls back to shorter prefix when deep tagindex query misses', () async {
      SourceTagSuggestionService.instance.debugFetcherOverride = (uri) async {
        if (uri.path == '/female/p/r/e/g.json') {
          return const [
            SourceTagSuggestion(
              value: 'impregnation',
              namespace: 'female',
              count: 83030,
            ),
            SourceTagSuggestion(
              value: 'pregnant',
              namespace: 'female',
              count: 61451,
            ),
          ];
        }
        return const [];
      };

      final res = await SourceTagSuggestionService.instance.fetchSuggestions(
        namespace: SourceTagNamespace.female,
        query: 'pregnan',
        useHitomiTagIndex: true,
      );
      expect(res.any((s) => s.value == 'pregnant'), isTrue);
    });
  });

  group('ChapterPartSlicer & AppSettings.chapterSplitSize', () {
    test('does not split normal chapters under threshold', () {
      expect(ChapterPartSlicer.shouldSplit(40, chunkSize: 40), isFalse);
      expect(ChapterPartSlicer.shouldSplit(54, chunkSize: 40), isFalse);
      final single = ChapterPartSlicer.buildParts(54, chunkSize: 40);
      expect(single.length, 1);
      expect(single.first.startPage, 0);
      expect(single.first.endPage, 54);
    });

    test('splits long chapters cleanly and absorbs tiny trailing remainders', () {
      final parts200 = ChapterPartSlicer.buildParts(200, chunkSize: 40);
      expect(parts200.length, 5);
      expect(parts200[0].startPage, 0);
      expect(parts200[0].endPage, 40);
      expect(parts200[4].startPage, 160);
      expect(parts200[4].endPage, 200);

      // 84 pages with chunkSize 40 would leave only 4 pages -> absorbed into part 2
      final parts84 = ChapterPartSlicer.buildParts(84, chunkSize: 40);
      expect(parts84.length, 2);
      expect(parts84[0].endPage, 40);
      expect(parts84[1].startPage, 40);
      expect(parts84[1].endPage, 84);

      // Disabled (0) keeps full single part
      final disabled = ChapterPartSlicer.buildParts(300, chunkSize: 0);
      expect(disabled.length, 1);
      expect(disabled.first.endPage, 300);

      expect(ChapterPartSlicer.partIndexForGlobalPage(parts200, 0), 0);
      expect(ChapterPartSlicer.partIndexForGlobalPage(parts200, 39), 0);
      expect(ChapterPartSlicer.partIndexForGlobalPage(parts200, 40), 1);
      expect(ChapterPartSlicer.partIndexForGlobalPage(parts200, 199), 4);
    });

    test('AppSettings persists chapter_split_size cleanly', () {
      const defaults = AppSettings();
      expect(defaults.chapterSplitSize, 40);
      final modified = defaults.copyWith(chapterSplitSize: 50);
      final restored = AppSettings.fromKeyValues(modified.toKeyValues());
      expect(restored.chapterSplitSize, 50);
    });
  });

  group('Mobile 360x780 Widget Regressions', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets(
      'Hitomi filter sheet shows autocomplete, popular chips, and Browse picker without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SourceTagSuggestionService.instance.debugFetcherOverride = (uri) async {
          if (uri.path == '/female.json') {
            return const [
              SourceTagSuggestion(
                value: 'big breasts',
                namespace: 'female',
                count: 487986,
              ),
              SourceTagSuggestion(
                value: 'sole female',
                namespace: 'female',
                count: 502039,
              ),
            ];
          }
          if (uri.path == '/female/p/r/e/g.json') {
            return const [
              SourceTagSuggestion(
                value: 'impregnation',
                namespace: 'female',
                count: 83030,
              ),
              SourceTagSuggestion(
                value: 'pregnant',
                namespace: 'female',
                count: 61451,
              ),
            ];
          }
          return const [];
        };

        final hitomiFilters = <SourceFilter>[
          const HeaderSourceFilter(
            id: 'h1',
            name: 'Separate tags with commas (,)',
          ),
          TextSourceFilter(id: 'f_groups', name: 'Groups'),
          TextSourceFilter(id: 'f_female', name: 'Female Tags'),
          TextSourceFilter(id: 'f_male', name: 'Male Tags'),
        ];

        SourceFilterSheetResult? sheetResult;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      sheetResult = await showSourceFilterSheetWithLocal(
                        context,
                        sourceName: 'Hitomi (ID)',
                        sourceBaseUrl: 'https://hitomi.la',
                        filters: hitomiFilters,
                      );
                    },
                    child: const Text('Buka Filter'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Filter'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Female Tags field renders Browse button & autocomplete input.
        final browseBtn = find.byKey(const ValueKey('taxonomy-browse-f_female'));
        final inputFinder = find.byKey(const ValueKey('taxonomy-input-f_female'));
        expect(browseBtn, findsOneWidget);
        await tester.ensureVisible(inputFinder);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(inputFinder);
        await tester.pump();
        await tester.enterText(inputFinder, 'preg');
        await tester.pump(const Duration(milliseconds: 220));
        await _pumpUntilReady(tester);

        // Suggestions appear live!
        expect(find.text('pregnant'), findsOneWidget);
        expect(find.text('impregnation'), findsOneWidget);

        // Tap "pregnant" to include it as a chip.
        await tester.ensureVisible(find.text('pregnant'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.text('pregnant'));
        await _pumpUntilReady(tester);

        // Open Browse modal ("Pilih") and verify Popular + A-Z render cleanly at 360dp.
        await tester.ensureVisible(browseBtn);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(browseBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await _pumpUntilReady(tester);
        expect(find.text('Populer'), findsOneWidget);
        expect(find.text('A'), findsOneWidget);
        expect(find.text('big breasts'), findsOneWidget);

        // Tap big breasts twice -> include then exclude.
        await tester.tap(find.text('big breasts').last);
        await tester.pump();
        await tester.tap(find.text('big breasts').last);
        await tester.pump();

        // Tap Selesai on Browse picker
        await tester.tap(find.text('Selesai'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Apply filter sheet
        await tester.tap(find.text('Terapkan'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(sheetResult, isNotNull);
        final femaleOut = sheetResult!.filters
            .whereType<TextSourceFilter>()
            .firstWhere((f) => f.id == 'f_female');
        expect(femaleOut.state, 'pregnant, -big breasts');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'showCategoryPickerDialog creates new category inline and auto-checks it',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Set<int>? picked;
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () async {
                        final cats =
                            await ref.read(databaseProvider).getCategories();
                        if (!context.mounted) return;
                        picked = await showCategoryPickerDialog(
                          context,
                          ref,
                          title: 'Pilih Kategori',
                          initialCategories: cats,
                          initialSelectedIds: const {1},
                        );
                      },
                      child: const Text('Buka Kategori'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Kategori'));
        await _pumpUntilReady(tester);

        // Tap "+ Buat kategori baru"
        await tester.tap(find.byKey(const ValueKey('category-picker-new-button')));
        await _pumpUntilReady(tester);

        // Validation: empty name shows error
        await tester.tap(find.byKey(const ValueKey('category-picker-new-submit')));
        await tester.pump();
        expect(find.text('Nama kategori tidak boleh kosong'), findsOneWidget);

        // Enter a valid brand new category name
        await tester.enterText(
          find.byKey(const ValueKey('category-picker-new-input')),
          'Doujin Favorit',
        );
        await tester.tap(find.byKey(const ValueKey('category-picker-new-submit')));
        await _pumpUntilReady(tester, ticks: 12);

        // New category appears in the list & is auto-checked!
        expect(find.text('Doujin Favorit'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('category-picker-save-button')));
        await _pumpUntilReady(tester);

        final allCats = await tester.runAsync(
          () => AppDatabase.instance.getCategories(),
        );
        final created = allCats!.firstWhere((c) => c.name == 'Doujin Favorit');
        expect(picked, isNotNull);
        expect(picked!.contains(created.id), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'ReaderScreen auto-splits 200-page chapter into 5 parts and jumps cleanly at 360dp',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fakeSource = _FakeLongGallerySource(pageCount: 200);
        final registry = SourceRegistry.fromSources({fakeSource.id: fakeSource});

        final manga = Manga(
          id: 'test.hitomi.long::g1',
          sourceId: fakeSource.id,
          url: '/g/1',
          title: 'Long Anthology 200p',
        );
        final chapter = Chapter(
          id: 'test.hitomi.long::c1',
          mangaId: manga.id,
          url: '/g/1/ch1',
          name: 'Gallery',
          chapterNumber: 1,
        );
        await tester.runAsync(() async {
          await AppDatabase.instance.upsertManga(manga);
          await AppDatabase.instance.upsertChapters(manga.id, [chapter]);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWithValue(registry),
            ],
            child: MaterialApp(
              home: ReaderScreen(
                manga: manga,
                chapters: [chapter],
                initialChapter: chapter,
                initialPage: 0,
              ),
            ),
          ),
        );

        await _pumpUntilReady(tester, ticks: 12);

        // Part pill appears on top bar as Bag. 1/5 with zero overflow!
        expect(find.byKey(const ValueKey('reader-part-picker-button')), findsOneWidget);
        expect(find.text('Bag. 1/5'), findsOneWidget);
        // Bottom slider end shows 40 (part 1 end), NOT 200!
        expect(find.text('40'), findsOneWidget);

        // Open Part Picker sheet & jump to Bagian 3 (Hal. 81–120)
        await tester.tap(find.byKey(const ValueKey('reader-part-picker-button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('Pilih Bagian Chapter'), findsOneWidget);
        expect(find.text('Bagian 3 (Hal. 81–120)'), findsOneWidget);

        await tester.tap(find.text('Bagian 3 (Hal. 81–120)'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await _pumpUntilReady(tester);

        expect(find.text('Bag. 3/5'), findsOneWidget);
        expect(find.text('81'), findsOneWidget);
        expect(find.text('120'), findsOneWidget);

        // Database saved global page 80 (Hal. 81) and totalPages 200!
        final savedChapters = await tester.runAsync(
          () => AppDatabase.instance.getChaptersForManga(manga.id),
        );
        expect(savedChapters!.first.lastPageRead, 80);
        expect(savedChapters.first.totalPages, 200);
        expect(savedChapters.first.isRead, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
