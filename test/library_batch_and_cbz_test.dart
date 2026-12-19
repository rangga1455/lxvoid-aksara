import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/extensions/engines/local_source.dart';
import 'package:komiflow/features/library/library_screen.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:komiflow/services/download_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Seeds [count] library manga with 3 chapters each; returns their ids.
Future<List<String>> _seedLibrary(AppDatabase db, int count) async {
  final ids = <String>[];
  for (var i = 1; i <= count; i++) {
    final manga = Manga(
      id: Manga.buildId('test.src', 'm$i'),
      sourceId: 'test.src',
      url: 'm$i',
      title: 'Judul $i',
      status: MangaStatus.ongoing,
    );
    await db.upsertManga(manga);
    await db.setMangaInLibrary(manga.id, true);
    await db.upsertChapters(manga.id, [
      for (var c = 3; c >= 1; c--)
        Chapter(
          id: Chapter.buildId(manga.id, 'c$c'),
          mangaId: manga.id,
          url: 'c$c',
          name: 'Ch. $c',
          chapterNumber: c.toDouble(),
        ),
    ]);
    ids.add(manga.id);
  }
  return ids;
}

void main() {
  group('Batch library actions (database)', () {
    setUp(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDown(() async {
      await AppDatabase.instance.close();
    });

    test('mark read/unread for many manga keeps reading history', () async {
      final db = AppDatabase.instance;
      final ids = await _seedLibrary(db, 2);
      final firstCh = Chapter.buildId(ids.first, 'c1');
      await db.updateChapterProgress(
        mangaId: ids.first,
        chapterId: firstCh,
        lastPageRead: 4,
        totalPages: 10,
        markRead: false,
        recordHistory: true,
      );

      final changed = await db.markAllChaptersReadForMangas(ids, true);
      expect(changed, 6);
      final lib = await db.getLibraryManga();
      expect(lib.every((m) => m.unreadCount == 0), isTrue);
      expect(await db.getHistoryEntries(), hasLength(1));

      // Already-read chapters are not counted again
      expect(await db.markAllChaptersReadForMangas(ids, true), 0);

      final reset = await db.markAllChaptersReadForMangas([ids.first], false);
      expect(reset, 3);
      final ch = await db.getChapterById(firstCh);
      expect(ch!.isRead, isFalse);
      expect(ch.lastPageRead, 0);
      expect(await db.getHistoryEntries(), hasLength(1));
    });

    test('move categories and remove from library in bulk', () async {
      final db = AppDatabase.instance;
      final ids = await _seedLibrary(db, 3);
      final catId = await db.addCategory('Batch Test');

      await db.setCategoriesForMangas(ids.take(2).toList(), [catId]);
      var lib = await db.getLibraryManga();
      expect(
        lib.where((m) => m.categoryIds.contains(catId)).map((m) => m.id),
        unorderedEquals(ids.take(2)),
      );

      // Empty selection falls back to Default (id 1)
      await db.setCategoriesForMangas([ids.last], const []);
      lib = await db.getLibraryManga();
      expect(lib.firstWhere((m) => m.id == ids.last).categoryIds, [1]);

      await db.removeMangasFromLibrary(ids.take(2).toList());
      lib = await db.getLibraryManga();
      expect(lib.map((m) => m.id), [ids.last]);
      // Chapters stay so re-adding restores progress
      expect(await db.getChaptersForManga(ids.first), hasLength(3));
    });
  });

  group('CBZ downloads', () {
    late Directory tempRoot;

    setUp(() async {
      await AppDatabase.instance.initForTesting();
      tempRoot = await Directory.systemTemp.createTemp('lxvoid_cbz_test_');
    });

    tearDown(() async {
      await AppDatabase.instance.close();
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    });

    test('packs pages in order, reader loads it, delete removes only the file',
        () async {
      final downloads = Directory(p.join(tempRoot.path, 'downloads'));
      final chapterDir = Directory(p.join(downloads.path, 'src', 'manga', 'ch'));
      await chapterDir.create(recursive: true);
      for (final name in ['0002.jpg', '0010.png', '0001.jpg', 'notes.txt']) {
        await File(p.join(chapterDir.path, name)).writeAsBytes([1, 2, 3]);
      }
      final cbzPath = '${chapterDir.path}.cbz';

      await DownloadService.packDirectoryAsCbz(
        sourceDirPath: chapterDir.path,
        cbzPath: cbzPath,
      );
      expect(await File(cbzPath).exists(), isTrue);
      expect(await File('$cbzPath.part').exists(), isFalse);

      final archive = ZipDecoder().decodeBytes(await File(cbzPath).readAsBytes());
      expect(
        archive.files.map((f) => f.name),
        ['0001.jpg', '0002.jpg', '0010.png'],
      );

      final pages = await LocalSource.loadPagesFromLocalPath(cbzPath);
      expect(pages, hasLength(3));
      // Natural page order is kept (the reader renumbers extracted files)
      expect(pages.map((pg) => p.extension(pg.localFilePath!)), [
        '.jpg',
        '.jpg',
        '.png',
      ]);

      final settings = await AppDatabase.instance.loadSettings();
      await AppDatabase.instance.saveSettings(
        settings.copyWith(downloadPath: downloads.path),
      );
      final service = DownloadService(db: AppDatabase.instance);
      final sibling = File(p.join(downloads.path, 'src', 'manga', 'keep.cbz'));
      await sibling.writeAsBytes([9]);

      await service.deleteDownloadedChapter(
        Chapter(
          id: 'c',
          mangaId: 'm',
          url: 'u',
          name: 'Ch',
          isDownloaded: true,
          downloadPath: cbzPath,
        ),
      );
      expect(await File(cbzPath).exists(), isFalse);
      expect(await sibling.exists(), isTrue);
      // The page folder was not part of the delete request
      expect(await chapterDir.exists(), isTrue);
    });

    test('refuses to delete a .cbz outside the downloads root', () async {
      final downloads = Directory(p.join(tempRoot.path, 'downloads'));
      await downloads.create(recursive: true);
      final outside = File(p.join(tempRoot.path, 'precious.cbz'));
      await outside.writeAsBytes([1]);

      final settings = await AppDatabase.instance.loadSettings();
      await AppDatabase.instance.saveSettings(
        settings.copyWith(downloadPath: downloads.path),
      );
      await DownloadService(db: AppDatabase.instance).deleteDownloadedChapter(
        Chapter(
          id: 'x',
          mangaId: 'm',
          url: 'u',
          name: 'Ch',
          isDownloaded: true,
          downloadPath: outside.path,
        ),
      );
      expect(await outside.exists(), isTrue);
    });

    test('empty folder cannot be packed', () async {
      final dir = Directory(p.join(tempRoot.path, 'empty'));
      await dir.create();
      await expectLater(
        DownloadService.packDirectoryAsCbz(
          sourceDirPath: dir.path,
          cbzPath: '${dir.path}.cbz',
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('Library multi-select UI', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets('long-press selects, action bar marks chapters read',
        (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      late List<String> ids;
      await tester.runAsync(() async {
        ids = await _seedLibrary(AppDatabase.instance, 2);
      });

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
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const ValueKey('library-batch-bar')), findsNothing);

      await tester.longPress(find.text('Judul 1'));
      await tester.pump();
      expect(find.text('1 dipilih'), findsOneWidget);
      expect(find.byKey(const ValueKey('library-batch-bar')), findsOneWidget);

      // In selection mode a normal tap toggles instead of opening Detail
      await tester.tap(find.text('Judul 2'));
      await tester.pump();
      expect(find.text('2 dipilih'), findsOneWidget);

      await tester.tap(find.text('Tandai Dibaca'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('library-batch-bar')), findsNothing);
      late int unread;
      await tester.runAsync(() async {
        final lib = await AppDatabase.instance.getLibraryManga();
        unread = lib
            .where((m) => ids.contains(m.id))
            .fold(0, (sum, m) => sum + m.unreadCount);
      });
      expect(unread, 0);
    });
  });
}
