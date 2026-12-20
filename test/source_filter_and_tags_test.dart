import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/extensions/engines/suwayomi_source.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/features/browse/source_browse_screen.dart';
import 'package:komiflow/features/browse/widgets/source_filter_sheet.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

class _TestSettingsNotifier extends SettingsNotifier {
  _TestSettingsNotifier(this._initial);
  final AppSettings _initial;

  @override
  Future<AppSettings> build() async => _initial;
}

class _FakeDynamicFilterSource extends MangaSource {
  _FakeDynamicFilterSource(this.filterSequence);

  final List<List<SourceFilter>> filterSequence;
  int getFiltersCalls = 0;

  @override
  String get id => 'test.pixhen_fake';

  @override
  String get name => 'Pix Hentai Test';

  @override
  String get lang => 'id';

  @override
  String get baseUrl => 'https://example.invalid';

  @override
  bool get supportsFilters => true;

  @override
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async {
    final idx = getFiltersCalls.clamp(0, filterSequence.length - 1);
    getFiltersCalls++;
    return filterSequence[idx].deepClone();
  }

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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
    AppLang.current = AppLanguage.en;
  });

  tearDownAll(() async {
    AppLang.current = AppLanguage.id;
    await AppDatabase.instance.close();
  });

  group('SourceFilterListExt.looksIncomplete & nativePosition', () {
    test('detects placeholder/empty filter lists vs populated lists', () {
      expect(<SourceFilter>[].looksIncomplete, isTrue);
      expect(
        <SourceFilter>[
          const HeaderSourceFilter(
            id: 'f.0',
            name: "Tap 'Reset' to load filters",
          ),
        ].looksIncomplete,
        isTrue,
      );
      expect(
        <SourceFilter>[
          const HeaderSourceFilter(
            id: 'f.0',
            name: "Press 'Reset' to attempt to show genres",
          ),
          GroupSourceFilter(id: 'f.1', name: 'Genres', filters: const []),
        ].looksIncomplete,
        isTrue,
      );
      expect(
        <SourceFilter>[
          SelectSourceFilter(
            id: 'f.0',
            name: 'Category',
            values: const ['Default', 'Big Boobs', 'Milf'],
          ),
        ].looksIncomplete,
        isFalse,
      );
      expect(
        <SourceFilter>[
          TextSourceFilter(id: 'f.0', name: 'Tags'),
        ].looksIncomplete,
        isFalse,
      );
    });

    test('parseSuwayomiFilters & buildSuwayomiFilterChanges preserve explicit nativePosition', () {
      final raw = [
        {
          '__typename': 'HeaderFilter',
          'name': 'Info',
          'position': 0,
        },
        // Position 1 omitted (unsupported custom subclass in extension)
        {
          '__typename': 'SelectFilter',
          'name': 'Category',
          'values': ['Default', 'Big Boobs', 'Milf'],
          'selectDefault': 0,
          'position': 2,
        },
        {
          '__typename': 'GroupFilter',
          'name': 'Genres',
          'position': 4,
          'filters': [
            {
              '__typename': 'TriStateFilter',
              'name': 'Action',
              'triStateDefault': 'IGNORE',
              'position': 3,
            },
          ],
        },
      ];

      final parsed = SuwayomiSource.parseSuwayomiFilters(raw);
      (parsed[1] as SelectSourceFilter).selectedIndex = 2;
      ((parsed[2] as GroupSourceFilter).filters[0] as TriStateSourceFilter)
          .state = FilterTriState.include;

      final changes = SuwayomiSource.buildSuwayomiFilterChanges(parsed);
      expect(changes, [
        {'position': 2, 'selectState': 2},
        {
          'position': 4,
          'groupChange': {'position': 3, 'triState': 'INCLUDE'},
        },
      ]);
    });
  });

  group('SourceBrowseScreen.applyPresetToFilters for Select & Text tag sources', () {
    test('matches OceanWP / Pix Hentai Category & Tag SelectSourceFilter including aliases', () {
      final filters = <SourceFilter>[
        const HeaderSourceFilter(
          id: 'f.0',
          name: 'Filter tidak bisa dikombinasikan dengan pencarian teks',
        ),
        SelectSourceFilter(
          id: 'f.2',
          name: 'Category',
          values: const ['Default', 'Big Boobs', 'Indonesia', 'Milf'],
        ),
        SelectSourceFilter(
          id: 'f.3',
          name: 'Tag',
          values: const ['Default', 'Creampie', 'Nakadashi'],
        ),
      ];

      // Exact Category match
      final f1 = filters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          f1,
          const SourceFilterPreset(genre: 'Milf'),
        ),
        isTrue,
      );
      expect((f1[1] as SelectSourceFilter).selectedIndex, 3);

      // Exact Tag match (second SelectFilter)
      final f2 = filters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          f2,
          const SourceFilterPreset(genre: 'Creampie'),
        ),
        isTrue,
      );
      expect((f2[2] as SelectSourceFilter).selectedIndex, 1);

      // Bilingual alias: "Sub Indo" -> "Indonesia"
      final f3 = filters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          f3,
          const SourceFilterPreset(genre: 'Sub Indo'),
        ),
        isTrue,
      );
      expect((f3[1] as SelectSourceFilter).selectedIndex, 2);
    });

    test('matches Hitomi-style Tags TextSourceFilter with ♀/♂ gender symbols', () {
      final hitomiFilters = <SourceFilter>[
        const HeaderSourceFilter(
          id: 'f.0',
          name: 'Separate tags with commas (,)',
        ),
        const HeaderSourceFilter(
          id: 'f.1',
          name: 'Prepend with dash (-) to exclude',
        ),
        TextSourceFilter(id: 'f.2', name: 'Groups'),
        TextSourceFilter(id: 'f.3', name: 'Artists'),
        TextSourceFilter(id: 'f.4', name: 'Tags'),
      ];

      final fFemale = hitomiFilters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          fFemale,
          const SourceFilterPreset(genre: 'Big Breasts ♀'),
        ),
        isTrue,
      );
      expect((fFemale[4] as TextSourceFilter).state, 'female:big_breasts');

      final fMale = hitomiFilters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          fMale,
          const SourceFilterPreset(genre: 'Bald ♂'),
        ),
        isTrue,
      );
      expect((fMale[4] as TextSourceFilter).state, 'male:bald');

      final fNeutral = hitomiFilters.deepClone();
      expect(
        SourceBrowseScreen.applyPresetToFilters(
          fNeutral,
          const SourceFilterPreset(genre: 'Full Color'),
        ),
        isTrue,
      );
      expect((fNeutral[4] as TextSourceFilter).state, 'full_color');
    });

    test('matches Akuma-style split Female/Male Tags TextSourceFilter', () {
      final akumaFilters = <SourceFilter>[
        TextSourceFilter(id: 'f.0', name: 'Female Tags'),
        TextSourceFilter(id: 'f.1', name: 'Male Tags'),
        TextSourceFilter(id: 'f.2', name: 'Other Tags'),
      ];

      expect(
        SourceBrowseScreen.applyPresetToFilters(
          akumaFilters,
          const SourceFilterPreset(genre: 'Big Breasts ♀'),
        ),
        isTrue,
      );
      expect((akumaFilters[0] as TextSourceFilter).state, 'big breasts');
    });
  });

  group('SourceBrowseScreen single Filter button & SourceFilterSheet UX', () {
    testWidgets(
      'SourceBrowseScreen renders only one Filter button (in mode bar, not in AppBar)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final source = _FakeDynamicFilterSource([
          [
            SelectSourceFilter(
              id: 'f.0',
              name: 'Category',
              values: const ['Default', 'Milf'],
            ),
          ],
        ]);

        final container = ProviderContainer(
          overrides: [
            libraryProvider.overrideWith((_) async => const []),
            settingsProvider.overrideWith(
              () => _TestSettingsNotifier(const AppSettings()),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: SourceBrowseScreen(source: source),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        // Only the lower mode-bar Filter button should exist; AppBar has no tune icon.
        expect(
          find.byKey(const ValueKey('source-browse-filter-button')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byIcon(Icons.tune_rounded),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SourceFilterSheet Reset reloads incomplete filters and opens searchable picker for 40+ options',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        final manyCategories = <String>[
          'Default',
          for (var i = 1; i <= 40; i++) 'Genre $i',
          'Milf',
          'Toket Besar',
        ];
        List<SourceFilter>? applied;
        var refreshCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () async {
                      applied = await showSourceFilterSheet(
                        ctx,
                        sourceName: 'Pix Hentai',
                        filters: const [
                          HeaderSourceFilter(
                            id: 'f.0',
                            name: "Tap 'Reset' to load filters",
                          ),
                        ],
                        onRefreshFilters: () async {
                          refreshCount++;
                          return [
                            SelectSourceFilter(
                              id: 'f.2',
                              name: 'Category',
                              nativePosition: 2,
                              values: manyCategories,
                            ),
                          ];
                        },
                      );
                    },
                    child: const Text('Open Filter'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Filter'));
        await tester.pumpAndSettle();

        // Initially shows placeholder header, and Reset IS enabled to reload filters.
        expect(find.text("Tap 'Reset' to load filters"), findsOneWidget);
        await tester.tap(find.text('Reset'));
        await tester.pumpAndSettle();

        expect(refreshCount, 1);
        expect(
          find.byKey(const ValueKey('searchable-select-f.2')),
          findsOneWidget,
        );

        // Open searchable picker, search for "Milf", pick it, and Apply.
        await tester.tap(find.byKey(const ValueKey('searchable-select-f.2')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('searchable-select-search-field')),
          'Milf',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.text('Milf'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Apply'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(applied, isNotNull);
        final sel = applied!.first as SelectSourceFilter;
        expect(sel.values[sel.selectedIndex], 'Milf');
      },
    );
  });
}
