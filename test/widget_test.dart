import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/app.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/features/browse/browse_screen.dart';
import 'package:komiflow/features/browse/extensions_tab.dart';
import 'package:komiflow/features/browse/widgets/source_filter_sheet.dart';
import 'package:komiflow/features/detail/manga_detail_screen.dart';
import 'package:komiflow/features/more/settings_screen.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:komiflow/core/l10n/app_language.dart';

void main() {
  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
  });

  // These tests check the Indonesian UI; the app language is a global that
  // the first test's fresh install would otherwise set from the test host.
  tearDown(() => AppLang.current = AppLanguage.id);

  testWidgets('KomiFlow renders adaptive navigation on Android and Windows sizes',
      (WidgetTester tester) async {
    // Test mobile/Android layout (NavigationBar)
    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    // Fresh install on an Indonesian phone -> Bahasa Indonesia.
    tester.platformDispatcher.localeTestValue = const Locale('id', 'ID');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(
      const ProviderScope(
        child: KomiFlowApp(),
      ),
    );
    // First async tick loads settingsProvider; second mounts MainShell & flushes DB queries
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Koleksi'), findsWidgets);
    expect(find.text('Jelajah'), findsWidgets);

    // Test desktop/Windows layout (NavigationRail)
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pump();

    expect(find.byType(NavigationRail), findsOneWidget);
  });

  testWidgets('Mihon-style Settings renders categories and live search',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    expect(find.text('Pengaturan'), findsOneWidget);
    expect(find.text('Tampilan'), findsOneWidget);
    expect(find.text('Koleksi'), findsOneWidget);
    expect(find.text('Pembaca'), findsOneWidget);
    expect(find.text('Unduhan'), findsOneWidget);
    expect(find.text('Sinkronisasi'), findsOneWidget);
    expect(find.text('Jelajah'), findsOneWidget);

    // Trigger live settings search
    await tester.tap(find.byIcon(Icons.search));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'DoH');
    await tester.pump();

    expect(find.text('DNS over HTTPS (DoH)'), findsOneWidget);
  });

  testWidgets('Extension language picker supports multi-select and single-select',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: BrowseScreen()),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    // Open language picker from Browse AppBar translate button
    await tester.tap(find.byIcon(Icons.translate_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Atur Bahasa Extension'), findsOneWidget);

    // Multi-select: tap Bahasa Indonesia and English
    await tester.tap(find.text('Bahasa Indonesia'));
    await tester.pump();
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(find.text('2 bahasa dipilih'), findsOneWidget);

    // Single-select preset: ID saja
    await tester.tap(find.text('ID saja'));
    await tester.pump();
    expect(find.text('1 bahasa dipilih'), findsOneWidget);

    // Add Japanese for multi-select again and apply
    await tester.tap(find.text('Jepang (日本語)'));
    await tester.pump();
    expect(find.text('2 bahasa dipilih'), findsOneWidget);

    await tester.tap(find.text('Terapkan'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final savedLangs =
        container.read(settingsProvider).value?.enabledExtensionLanguages ?? [];
    expect(savedLangs, ['id', 'ja']);
  });

  testWidgets('SourceFilterSheet toggles include/exclude genre and sort order',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final initialFilters = <SourceFilter>[
      SortSourceFilter(
        id: 'sort',
        name: 'Urutkan',
        values: const ['Populer', 'Rating'],
        defaultSelection: const SourceSortSelection(index: 0, ascending: false),
      ),
      GroupSourceFilter(
        id: 'genres',
        name: 'Genre',
        filters: [
          TriStateSourceFilter(id: 'action', name: 'Action'),
          TriStateSourceFilter(id: 'harem', name: 'Harem'),
        ],
      ),
    ];

    List<SourceFilter>? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () async {
                result = await showSourceFilterSheet(
                  context,
                  sourceName: 'DemoSource',
                  filters: initialFilters,
                );
              },
              child: const Text('Open Filter'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Filter'));
    await tester.pumpAndSettle();

    expect(find.text('Filter • DemoSource'), findsOneWidget);

    // 1 tap on Action -> INCLUDE (+1)
    await tester.tap(find.text('Action'));
    await tester.pump();
    // 2 taps on Harem -> EXCLUDE (-1)
    await tester.tap(find.text('Harem'));
    await tester.pump();
    await tester.tap(find.text('Harem'));
    await tester.pump();
    // Tap Rating sort option
    await tester.tap(find.text('Rating'));
    await tester.pump();

    expect(find.text('+1'), findsOneWidget);
    expect(find.text('-1'), findsOneWidget);

    await tester.tap(find.text('Terapkan'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    final sort = result![0] as SortSourceFilter;
    expect(sort.selection, const SourceSortSelection(index: 1, ascending: false));
    final genres = result![1] as GroupSourceFilter;
    expect((genres.filters[0] as TriStateSourceFilter).state, FilterTriState.include);
    expect((genres.filters[1] as TriStateSourceFilter).state, FilterTriState.exclude);
  });

  testWidgets(
      'MangaDetailScreen renders original title, extended metadata, and minimizable sheet',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const demoManga = Manga(
      id: 'builtin.local::demo_detail',
      sourceId: 'builtin.local',
      url: 'demo_detail',
      title: 'English Sample Title',
      originalTitle: '日本語オリジナルタイトル',
      author: 'Sensei Tester',
      status: MangaStatus.completed,
      rating: '8.90 / 10',
      genres: ['Action', 'Full Color'],
      description: 'Sinopsis singkat.\n**Tipe:** Doujinshi\n**Group:** Demo Circle',
    );
    const demoChapter = Chapter(
      id: 'builtin.local::demo_detail::ch1',
      mangaId: 'builtin.local::demo_detail',
      url: 'ch1',
      name: 'Chapter 01',
      chapterNumber: 1,
    );

    await tester.runAsync(() async {
      await AppDatabase.instance.upsertManga(demoManga);
      await AppDatabase.instance.upsertChapters(demoManga.id, [demoChapter]);
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: MangaDetailScreen(manga: demoManga)),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pump();

    // Original title right below main title + exact 6 metadata rows
    expect(find.text('English Sample Title'), findsOneWidget);
    expect(find.text('日本語オリジナルタイトル'), findsOneWidget);
    expect(find.text('Sumber'), findsOneWidget);
    expect(find.text('Pengarang'), findsOneWidget);
    expect(find.text('Terjemahan'), findsOneWidget);
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Rating'), findsOneWidget);
    expect(find.text('Bab'), findsOneWidget);
    expect(find.text('8.90 / 10'), findsOneWidget);
    // Extra fields (Tipe, Group) remain inside description, NOT as Info Card row labels
    expect(find.text('Tipe'), findsNothing);
    expect(find.text('Group'), findsNothing);

    // Sheet starts CLOSED (minimized) by default -> no chapter/preview content peeks out
    expect(find.text('Chapter 01'), findsNothing);
    expect(find.text('Baca'), findsOneWidget);

    // Tap centered handle bar to open sheet -> Chapter 01 becomes visible
    await tester.tap(find.byTooltip('Buka panel chapter & preview'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 01'), findsOneWidget);

    // Tap again to minimize sheet back -> chapter content hidden completely
    await tester.tap(find.byTooltip('Minimize panel ke bawah'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 01'), findsNothing);
  });

  testWidgets(
      'ExtensionsTab collapses multi-language package into a single row with 1-click delete',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const pkg = 'eu.kanade.tachiyomi.extension.all.hitomi_test';
    await tester.runAsync(() async {
      for (final lang in ['all', 'ar', 'ca', 'ceb', 'cs', 'da', 'de', 'en', 'id']) {
        await AppDatabase.instance.upsertInstalledExtension(
          InstalledExtension(
            manifest: ExtensionManifest(
              id: 'suwayomi.src.hitomi_$lang',
              name: 'Hitomi (${lang.toUpperCase()})',
              version: '1.4.41',
              lang: lang,
              engine: 'suwayomi_source',
              baseUrl: 'http://127.0.0.1:4567',
              nsfw: true,
              config: const {
                'pkgName': pkg,
              },
            ),
            isEnabled: lang == 'id' || lang == 'en',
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
        child: const MaterialApp(home: Scaffold(body: ExtensionsTab())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // All 9 language variants collapse into 1 single "Hitomi" row!
    expect(find.text('Hitomi'), findsOneWidget);
    expect(find.text('Hitomi (AR)'), findsNothing);
    expect(find.text('Hitomi (CEB)'), findsNothing);
    expect(find.textContaining('2/9 bahasa aktif'), findsOneWidget);

    // Tapping Hitomi opens per-package language management dialog
    await tester.tap(find.text('Hitomi'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Bahasa • Hitomi'), findsOneWidget);
    expect(find.text('Hanya ID & EN'), findsOneWidget);
  });

  testWidgets(
      'BrowseScreen Sources tab collapses multi-language package into 1 row with language dropdown',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1024, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const pkg = 'eu.kanade.tachiyomi.extension.all.hitomi_sources_test';
    await tester.runAsync(() async {
      // Clear any leftover extensions and language filter first
      await AppDatabase.instance.saveSettings(
        await AppDatabase.instance.loadSettings().then(
              (s) => s.copyWith(enabledExtensionLanguages: const []),
            ),
      );
      for (final lang in ['all', 'ar', 'de', 'en', 'id', 'ja']) {
        await AppDatabase.instance.upsertInstalledExtension(
          InstalledExtension(
            manifest: ExtensionManifest(
              id: 'suwayomi.src.hitomi_src_$lang',
              name: 'Hitomi (${lang.toUpperCase()})',
              version: '1.4.41',
              lang: lang,
              engine: 'suwayomi_source',
              baseUrl: 'http://127.0.0.1:4567',
              nsfw: true,
              config: const {'pkgName': pkg},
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

    // All 6 enabled Hitomi language sources collapse into 1 single "Hitomi" row in Sources!
    expect(find.text('Hitomi (AR)'), findsNothing);
    expect(find.text('Hitomi (DE)'), findsNothing);
    expect(find.textContaining('6 bahasa'), findsOneWidget);
  });
}
