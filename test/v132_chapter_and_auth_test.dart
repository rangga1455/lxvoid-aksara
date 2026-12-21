import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/utils/chapter_number_parser.dart';
import 'package:komiflow/core/utils/chapter_ordering.dart';
import 'package:komiflow/core/utils/friendly_error.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/detail/manga_detail_screen.dart';
import 'package:komiflow/features/reader/reader_screen.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

class _FakeAuthTestSource extends MangaSource {
  _FakeAuthTestSource({
    required this.id,
    required this.name,
    required this.chaptersToReturn,
    this.pagesToReturn = const [],
    this.chaptersError,
    this.pagesError,
  });

  @override
  final String id;

  @override
  final String name;

  @override
  String get lang => 'id';

  @override
  String get baseUrl => 'https://example.invalid';

  final List<Chapter> chaptersToReturn;
  final List<PageItem> pagesToReturn;
  final Object? chaptersError;
  final Object? pagesError;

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
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    if (chaptersError != null) throw chaptersError!;
    return chaptersToReturn;
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    if (pagesError != null) throw pagesError!;
    return pagesToReturn;
  }
}

void main() {
  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
  });

  tearDown(() => AppLang.current = AppLanguage.id);

  group('ChapterNumberParser', () {
    test('parses explicit chapter markers across EN, ID, and CJK titles', () {
      expect(ChapterNumberParser.parse(chapterName: 'Chapter 1'), 1.0);
      expect(ChapterNumberParser.parse(chapterName: 'Ch. 12.5'), 12.5);
      expect(ChapterNumberParser.parse(chapterName: 'Bab 3 - Awal'), 3.0);
      expect(ChapterNumberParser.parse(chapterName: 'Episode 4'), 4.0);
      expect(ChapterNumberParser.parse(chapterName: 'Part 2'), 2.0);
      expect(ChapterNumberParser.parse(chapterName: '#7'), 7.0);
      expect(ChapterNumberParser.parse(chapterName: '第12話'), 12.0);
      expect(ChapterNumberParser.parse(chapterName: 'Prologue'), 0.0);
    });

    test('parses sub-letters and extra suffixes consistently', () {
      expect(ChapterNumberParser.parse(chapterName: 'Chapter 12a'), 12.1);
      expect(ChapterNumberParser.parse(chapterName: 'Chapter 12b'), 12.2);
      expect(ChapterNumberParser.parse(chapterName: 'Chapter 12 Extra'), 12.5);
    });

    test('strips manga title numbers and ignores volume/year/resolution noise', () {
      expect(
        ChapterNumberParser.parse(
          mangaTitle: 'Yosei Shoukan 3-goushitsu Lacy',
          chapterName: 'Yosei Shoukan 3-goushitsu Lacy - Chapter 1',
        ),
        1.0,
      );
      expect(
        ChapterNumberParser.parse(
          mangaTitle: '86',
          chapterName: '86 - Special',
        ),
        -1.0,
      );
      expect(
        ChapterNumberParser.parse(chapterName: 'Vol. 2 Ch. 15'),
        15.0,
      );
      expect(
        ChapterNumberParser.parse(chapterName: 'Vol. 2'),
        -1.0,
      );
      expect(
        ChapterNumberParser.parse(chapterName: '[ID] Chapter 5 (2026) 1080p'),
        5.0,
      );
    });
  });

  group('ChapterOrdering', () {
    Chapter makeChapter(
      String id,
      String name, {
      double num = -1.0,
      int sourceOrder = 0,
      int uploadedAt = 0,
    }) =>
        Chapter(
          id: id,
          mangaId: 'm1',
          url: '/$id',
          name: name,
          chapterNumber: num,
          sourceOrder: sourceOrder,
          uploadedAt: uploadedAt,
        );

    test('normalizes both oldest-first and newest-first lists to canonical order', () {
      final oldestFirst = [
        makeChapter('c1', 'Chapter 1'),
        makeChapter('c2', 'Chapter 2'),
        makeChapter('c3', 'Chapter 3'),
      ];
      final newestFirst = [
        makeChapter('c3', 'Chapter 3'),
        makeChapter('c2', 'Chapter 2'),
        makeChapter('c1', 'Chapter 1'),
      ];

      final normA = ChapterOrdering.normalizeFetchedChapters(
        oldestFirst,
        mangaTitle: 'Sample Series',
      );
      final normB = ChapterOrdering.normalizeFetchedChapters(
        newestFirst,
        mangaTitle: 'Sample Series',
      );

      expect(normA.map((c) => c.id).toList(), ['c3', 'c2', 'c1']);
      expect(normB.map((c) => c.id).toList(), ['c3', 'c2', 'c1']);
      expect(normA.map((c) => c.sourceOrder).toList(), [0, 1, 2]);
      expect(normB.map((c) => c.sourceOrder).toList(), [0, 1, 2]);
      expect(normA.map((c) => c.chapterNumber).toList(), [3.0, 2.0, 1.0]);
      expect(normB.map((c) => c.chapterNumber).toList(), [3.0, 2.0, 1.0]);
    });

    test('repairs legacy inverted synthetic chapter numbers on display sort', () {
      // Simulates rows saved by older versions that assigned (length - i) to
      // an oldest-first source: Chapter 1 wrongly got chapterNumber=3.0.
      final legacyCorrupted = [
        makeChapter('c1', 'Chapter 1', num: 3.0, sourceOrder: 0),
        makeChapter('c2', 'Chapter 2', num: 2.0, sourceOrder: 1),
        makeChapter('c3', 'Chapter 3', num: 1.0, sourceOrder: 2),
      ];

      final asc = ChapterOrdering.sortForDisplay(
        legacyCorrupted,
        descending: false,
        mangaTitle: 'Sample Series',
      );
      expect(asc.map((c) => c.name).toList(), [
        'Chapter 1',
        'Chapter 2',
        'Chapter 3',
      ]);

      final desc = ChapterOrdering.sortForDisplay(
        legacyCorrupted,
        descending: true,
        mangaTitle: 'Sample Series',
      );
      expect(desc.map((c) => c.name).toList(), [
        'Chapter 3',
        'Chapter 2',
        'Chapter 1',
      ]);
    });

    test('sorts mixed numbered, re-uploaded decimals, and unnumbered extras without cycles', () {
      final mixed = [
        makeChapter('extra', 'Bonus Extra', num: -1.0, sourceOrder: 0),
        makeChapter('c1_5', 'Chapter 1.5', num: 1.5, sourceOrder: 1),
        makeChapter('c2', 'Chapter 2', num: 2.0, sourceOrder: 2),
        makeChapter('c1', 'Chapter 1', num: 1.0, sourceOrder: 3),
        makeChapter('info', 'Pengumuman', num: -1.0, sourceOrder: 4),
      ];

      final asc = ChapterOrdering.sortAscending(mixed, mangaTitle: 'Demo');
      expect(asc.map((c) => c.id).toList(), [
        'info',
        'c1',
        'c1_5',
        'extra',
        'c2',
      ]);
    });

    test('detects oldest-first via uploadedAt when chapters have no numbers', () {
      final unnumbered = [
        makeChapter('a', 'Prolog Pertama', uploadedAt: 1000),
        makeChapter('b', 'Cerita Utama', uploadedAt: 2000),
        makeChapter('c', 'Penutup', uploadedAt: 3000),
      ];
      expect(ChapterOrdering.detectsOldestFirst(unnumbered), isTrue);
    });
  });

  group('FriendlyError auth & challenge mapping', () {
    test('maps LOGIN_REQUIRED and CLOUDFLARE_CHALLENGE in ID and EN', () {
      AppLang.current = AppLanguage.id;
      final loginId = FriendlyError.describe(
        Exception('LOGIN_REQUIRED: Redirect ke /login/'),
      );
      expect(loginId.isCloudflareOrBlocked, isTrue);
      expect(loginId.icon, Icons.lock_person_outlined);
      expect(loginId.message.toLowerCase(), contains('webview'));

      AppLang.current = AppLanguage.en;
      final loginEn = FriendlyError.describe(
        Exception('LOGIN_REQUIRED: Redirect to /login/'),
      );
      expect(loginEn.isCloudflareOrBlocked, isTrue);
      expect(loginEn.message.toLowerCase(), contains('webview'));

      final cfEn = FriendlyError.describe(
        Exception('CLOUDFLARE_CHALLENGE: HTTP 403'),
      );
      expect(cfEn.isCloudflareOrBlocked, isTrue);
      expect(cfEn.message.toLowerCase(), contains('cloudflare'));
    });
  });

  group('Mobile UI regressions (360x780)', () {
    testWidgets(
      'MangaDetailScreen displays Chapter 1 at top by default and keeps minimized sheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const manga = Manga(
          id: 'test.order::series1',
          sourceId: 'test.order',
          url: '/series/1',
          title: 'Order Check Series',
          author: 'Author A',
          status: MangaStatus.ongoing,
          genres: ['Action'],
        );

        // Store intentionally inverted legacy synthetic numbers in DB.
        const chapters = [
          Chapter(
            id: 'test.order::series1::ch1',
            mangaId: 'test.order::series1',
            url: '/ch/1',
            name: 'Chapter 1',
            chapterNumber: 3.0,
            sourceOrder: 0,
          ),
          Chapter(
            id: 'test.order::series1::ch2',
            mangaId: 'test.order::series1',
            url: '/ch/2',
            name: 'Chapter 2',
            chapterNumber: 2.0,
            sourceOrder: 1,
          ),
          Chapter(
            id: 'test.order::series1::ch3',
            mangaId: 'test.order::series1',
            url: '/ch/3',
            name: 'Chapter 3',
            chapterNumber: 1.0,
            sourceOrder: 2,
          ),
        ];

        final fakeSource = _FakeAuthTestSource(
          id: 'test.order',
          name: 'OrderSource',
          chaptersToReturn: ChapterOrdering.normalizeFetchedChapters(
            chapters,
            mangaTitle: manga.title,
          ),
        );
        final registry = SourceRegistry.fromSources({
          fakeSource.id: fakeSource,
        });

        await tester.runAsync(() async {
          await AppDatabase.instance.upsertManga(manga);
          await AppDatabase.instance.upsertChapters(manga.id, chapters);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWithValue(registry),
            ],
            child: const MaterialApp(home: MangaDetailScreen(manga: manga)),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 350)),
        );
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 350)),
        );
        await tester.pump();

        // Sheet remains minimized by default!
        expect(find.text('Chapter 1'), findsNothing);

        // Open sheet -> Chapter 1 must appear visually ABOVE Chapter 2 & Chapter 3.
        await tester.tap(find.byTooltip('Buka panel chapter & preview'));
        await tester.pumpAndSettle();

        final y1 = tester.getTopLeft(find.text('Chapter 1')).dy;
        final y2 = tester.getTopLeft(find.text('Chapter 2')).dy;
        final y3 = tester.getTopLeft(find.text('Chapter 3')).dy;
        expect(y1, lessThan(y2));
        expect(y2, lessThan(y3));
      },
    );

    testWidgets(
      'ReaderScreen shows Retry and Open in WebView on LOGIN_REQUIRED and empty pages at 360x780',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const manga = Manga(
          id: 'test.login::series1',
          sourceId: 'test.login',
          url: '/series/login',
          title: 'Login Gated Series',
        );
        const chapter = Chapter(
          id: 'test.login::series1::ch3',
          mangaId: 'test.login::series1',
          url: '/chapter/3',
          name: 'Chapter 3',
          chapterNumber: 3.0,
        );

        final loginSource = _FakeAuthTestSource(
          id: 'test.login',
          name: 'LoginSource',
          chaptersToReturn: const [chapter],
          pagesError: Exception('LOGIN_REQUIRED: butuh login di WebView'),
        );
        final registry = SourceRegistry.fromSources({
          loginSource.id: loginSource,
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWithValue(registry),
            ],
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
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();

        expect(find.text('Coba Lagi'), findsOneWidget);
        expect(find.text('Buka di WebView'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Also test empty pages state (0 pages returned without exception).
        final emptySource = _FakeAuthTestSource(
          id: 'test.empty',
          name: 'EmptySource',
          chaptersToReturn: const [chapter],
          pagesToReturn: const [],
        );
        final emptyRegistry = SourceRegistry.fromSources({
          emptySource.id: emptySource,
        });
        final emptyChapter = chapter.copyWith(mangaId: 'test.empty::series1');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWithValue(emptyRegistry),
            ],
            child: MaterialApp(
              home: ReaderScreen(
                manga: manga.copyWith(
                  id: 'test.empty::series1',
                  sourceId: 'test.empty',
                ),
                chapters: [emptyChapter],
                initialChapter: emptyChapter,
              ),
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump();

        expect(find.text('Coba Lagi'), findsOneWidget);
        expect(find.text('Buka di WebView'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MangaDetailScreen exposes Open in WebView when chapters fail with LOGIN_REQUIRED',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const manga = Manga(
          id: 'test.detail_login::series1',
          sourceId: 'test.detail_login',
          url: '/series/gated',
          title: 'Login Gated Detail',
        );
        final gatedSource = _FakeAuthTestSource(
          id: 'test.detail_login',
          name: 'GatedSource',
          chaptersToReturn: const [],
          chaptersError: Exception('LOGIN_REQUIRED: butuh login di WebView'),
        );
        final registry = SourceRegistry.fromSources({
          gatedSource.id: gatedSource,
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourceRegistryProvider.overrideWithValue(registry),
            ],
            child: const MaterialApp(home: MangaDetailScreen(manga: manga)),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }

        await tester.tap(find.byTooltip('Buka panel chapter & preview'));
        await tester.pumpAndSettle();

        expect(find.text('Buka di WebView'), findsWidgets);
        expect(find.text('Coba Lagi'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
