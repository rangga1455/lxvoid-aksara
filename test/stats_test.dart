import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/features/more/stats_screen.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/reading_stats.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _seed(AppDatabase db) async {
  Future<String> addManga(
    String key,
    MangaStatus status,
    List<String> genres, {
    bool inLibrary = true,
    int chapters = 4,
  }) async {
    final manga = Manga(
      id: Manga.buildId('stats.src', key),
      sourceId: 'stats.src',
      url: key,
      title: 'Judul $key',
      status: status,
      genres: genres,
    );
    await db.upsertManga(manga);
    if (inLibrary) await db.setMangaInLibrary(manga.id, true);
    await db.upsertChapters(manga.id, [
      for (var c = chapters; c >= 1; c--)
        Chapter(
          id: Chapter.buildId(manga.id, 'c$c'),
          mangaId: manga.id,
          url: 'c$c',
          name: 'Ch. $c',
          chapterNumber: c.toDouble(),
        ),
    ]);
    return manga.id;
  }

  final a = await addManga('a', MangaStatus.ongoing, ['Action', 'Fantasy']);
  final b = await addManga('b', MangaStatus.completed, ['action', 'Romance']);
  await addManga('c', MangaStatus.hiatus, ['Fantasy', 'Action', 'Action']);
  // Not in library: must not count
  await addManga('d', MangaStatus.ongoing, ['Horror'], inLibrary: false);

  // Finish all 4 chapters of "b", read 1 of "a"
  await db.markAllChaptersReadForMangas([b], true);
  await db.updateChapterProgress(
    mangaId: a,
    chapterId: Chapter.buildId(a, 'c1'),
    lastPageRead: 9,
    totalPages: 10,
    markRead: true,
    recordHistory: true,
  );
  await db.updateChapterDownloadStatus(
    chapterId: Chapter.buildId(a, 'c2'),
    isDownloaded: true,
    downloadPath: '/tmp/x',
  );
}

void main() {
  test('rankGenres counts case-insensitively, once per title', () {
    final ranked = ReadingStats.rankGenres([
      ['Action', 'Fantasy'],
      ['action', 'Romance', ' '],
      ['Fantasy', 'Action', 'ACTION'],
    ]);
    expect(ranked.first.name, 'Action');
    expect(ranked.first.count, 3);
    expect(ranked[1].name, 'Fantasy');
    expect(ranked[1].count, 2);
    expect(ranked.map((g) => g.name), isNot(contains('')));
    expect(ReadingStats.rankGenres([
      ['A', 'B', 'C'],
    ], limit: 2), hasLength(2));
  });

  group('getReadingStats', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('aggregates Library, progress, downloads and genres', () async {
      final db = AppDatabase.instance;
      await _seed(db);
      final stats = await db.getReadingStats();

      expect(stats.libraryCount, 3);
      expect(stats.countFor(MangaStatus.ongoing), 1);
      expect(stats.countFor(MangaStatus.completed), 1);
      expect(stats.countFor(MangaStatus.hiatus), 1);
      expect(stats.totalChapters, 12);
      expect(stats.readChapters, 5);
      expect(stats.readPercent, 42);
      expect(stats.startedManga, 2);
      expect(stats.finishedManga, 1);
      expect(stats.downloadedChapters, 1);
      expect(stats.historyManga, 1);
      expect(stats.lastRead?.mangaTitle, 'Judul a');
      expect(stats.lastRead?.chapterName, 'Ch. 1');
      expect(stats.topGenres.first.name, 'Action');
      expect(stats.topGenres.first.count, 3);
      expect(stats.topGenres.map((g) => g.name), isNot(contains('Horror')));
    });

    test('empty database yields zeros', () async {
      final stats = await AppDatabase.instance.getReadingStats();
      expect(stats.libraryCount, 0);
      expect(stats.readFraction, 0);
      expect(stats.lastRead, isNull);
      expect(stats.topGenres, isEmpty);
    });
  });

  group('StatsScreen', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets('renders real numbers and genre bars', (tester) async {
      tester.view.physicalSize = const Size(900, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      late ReadingStats stats;
      await tester.runAsync(() async {
        await _seed(AppDatabase.instance);
        stats = await AppDatabase.instance.getReadingStats();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            readingStatsProvider.overrideWith((ref) async => stats),
          ],
          child: const MaterialApp(home: StatsScreen()),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.text('Statistik'), findsOneWidget);
      expect(find.text('Di Koleksi'), findsOneWidget);
      expect(find.text('42%'), findsWidgets);
      expect(find.text('Berjalan'), findsOneWidget);
      expect(find.text('Terakhir Dibaca'), findsOneWidget);
      expect(find.text('Judul a'), findsOneWidget);
      expect(find.text('Action'), findsOneWidget);
      expect(find.text('Fantasy'), findsOneWidget);
    });
  });
}
