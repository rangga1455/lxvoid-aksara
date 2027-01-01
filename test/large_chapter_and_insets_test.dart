import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/widgets/universal_image.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/browse/widgets/extension_language_picker.dart';
import 'package:komiflow/features/browse/widgets/source_filter_sheet.dart';
import 'package:komiflow/features/reader/reader_screen.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/page_item.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/providers/app_providers.dart';

// Valid 1x1 transparent PNG bytes.
final Uint8List _k1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _LargeSingleChapterFakeSource extends MangaSource {
  _LargeSingleChapterFakeSource(this.pageCount);

  final int pageCount;

  @override
  String get id => 'test.large_hitomi_like';

  @override
  String get name => 'Large Gallery Fake';

  @override
  String get lang => 'all';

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
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    return List.generate(
      pageCount,
      (i) => PageItem(index: i, memoryBytes: _k1x1Png),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
    await AppDatabase.instance.saveSettings(
      const AppSettings(
        defaultReaderMode: ReaderMode.webtoon,
        appLanguage: 'en',
        showPageNumber: true,
        immersiveReader: false,
      ),
    );
    AppLang.current = AppLanguage.en;
  });

  tearDownAll(() async {
    AppLang.current = AppLanguage.id;
    await AppDatabase.instance.close();
  });

  group('AvifDecodePool & AVIF URL detection', () {
    test('AvifDecodePool caps concurrent native AVIF decodes at maxConcurrent', () async {
      final prevMax = AvifDecodePool.maxConcurrent;
      AvifDecodePool.maxConcurrent = 2;
      addTearDown(() => AvifDecodePool.maxConcurrent = prevMax);

      var active = 0;
      var peak = 0;
      final gates = List.generate(6, (_) => Completer<void>());

      final futures = <Future<int>>[];
      for (var i = 0; i < 6; i++) {
        futures.add(
          AvifDecodePool.run(() async {
            active++;
            if (active > peak) peak = active;
            await gates[i].future;
            active--;
            if (i == 1) throw StateError('simulated decode failure');
            return i;
          }).catchError((_) => -1),
        );
      }

      // Let microtasks enter the pool.
      await Future<void>.delayed(Duration.zero);
      expect(peak, 2);
      expect(AvifDecodePool.activeCount, 2);
      expect(AvifDecodePool.waitingCount, 4);

      // Release all tasks one by one (including one that throws).
      for (final g in gates) {
        g.complete();
        await Future<void>.delayed(Duration.zero);
      }

      final settled = await Future.wait(futures);
      expect(settled, [0, -1, 2, 3, 4, 5]);
      expect(peak, 2);
      expect(AvifDecodePool.activeCount, 0);
      expect(AvifDecodePool.waitingCount, 0);
    });

    test('UniversalImage.looksLikeAvifUrl detects direct and proxied AVIF URLs', () {
      expect(
        UniversalImage.looksLikeAvifUrl('https://cdn.example/img/001.avif'),
        isTrue,
      );
      expect(
        UniversalImage.looksLikeAvifUrl(
          'http://127.0.0.1:45123/mihon-proxy/abcdef/page?sourceId=42&index=0'
          '&url=https%3A%2F%2Fba.gold-usergeneratedcontent.net%2F123%2Fhash.avif'
          '&pageUrl=',
        ),
        isTrue,
      );
      expect(
        UniversalImage.looksLikeAvifUrl(
          'http://127.0.0.1:45123/mihon-proxy/abcdef/page?sourceId=42&index=0'
          '&url=https%3A%2F%2Fcdn.example%2Fpage.webp&pageUrl=',
        ),
        isFalse,
      );
      expect(
        UniversalImage.looksLikeAvifUrl('https://cdn.example/page.jpg'),
        isFalse,
      );
    });
  });

  group('Large single-chapter Reader performance', () {
    testWidgets(
      '200-page webtoon chapter mounts only visible/buffered pages instead of all 200',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        final fakeSource = _LargeSingleChapterFakeSource(200);
        const manga = Manga(
          id: 'test.large_hitomi_like::g1',
          sourceId: 'test.large_hitomi_like',
          url: '/g1',
          title: '200-Page Single-Chapter Gallery',
          readerModeOverride: ReaderMode.webtoon,
        );
        const chapter = Chapter(
          id: 'test.large_hitomi_like::g1::ch1',
          mangaId: 'test.large_hitomi_like::g1',
          url: '/g1/ch1',
          name: 'Gallery',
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
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();

        // Right after pages load (before decode completes), placeholder heights
        // prevent ListView.builder from mounting all 200 pages at once.
        final mountedBeforeDecode =
            find.byType(UniversalImage).evaluate().length;
        expect(mountedBeforeDecode, greaterThan(0));
        expect(mountedBeforeDecode, lessThan(15));
        expect(tester.takeException(), isNull);

        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);

        // Hide overlay so the floating page counter pill renders (wait past
        // kDoubleTapTimeout = 300ms so single tap resolves), and verify it
        // stays cleanly above the 48dp 3-button Android nav bar.
        await tester.tapAt(const Offset(180, 390));
        await tester.pump(const Duration(milliseconds: 450));
        // With auto-splitting active (default 40p), badge shows "1 / 200 • Bag. 1/5".
        final badgeFinder = find.textContaining('1 / 200');
        expect(badgeFinder, findsOneWidget);
        final badgeRect = tester.getRect(badgeFinder);
        expect(badgeRect.bottom, lessThanOrEqualTo(780.0 - 48.0));
      },
    );
  });

  group('Android 3-button navigation bar bottom-sheet inset protection', () {
    testWidgets(
      'SourceFilterSheet footer (Reset/Cancel/Apply) sits cleanly above 48dp bottom nav bar',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () {
                      showSourceFilterSheet(
                        ctx,
                        sourceName: 'Hitomi',
                        filters: [
                          TextSourceFilter(
                            id: 'series',
                            name: 'Series',
                            state: '',
                          ),
                          TextSourceFilter(
                            id: 'tags',
                            name: 'Tags',
                            state: '',
                          ),
                        ],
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

        expect(tester.takeException(), isNull);
        final footerRow = find.byKey(const ValueKey('source-filter-footer-row'));
        expect(footerRow, findsOneWidget);
        expect(find.text('Reset'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Apply'), findsOneWidget);

        final footerRect = tester.getRect(footerRow);
        // Must clear the 48dp Android 3-button nav bar completely.
        expect(footerRect.bottom, lessThanOrEqualTo(780.0 - 48.0));
      },
    );

    testWidgets(
      'ExtensionLanguagePicker footer sits cleanly above 48dp bottom nav bar at 360dp',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        tester.view.padding = const FakeViewPadding(bottom: 48);
        tester.view.viewPadding = const FakeViewPadding(bottom: 48);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);

        final container = ProviderContainer();
        addTearDown(container.dispose);
        await tester.runAsync(() => container.read(settingsProvider.future));

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (ctx, ref, _) => Center(
                    child: FilledButton(
                      onPressed: () {
                        showExtensionLanguagePicker(
                          ctx,
                          ref,
                          languageCounts: const {'en': 120, 'id': 45, 'ja': 80},
                        );
                      },
                      child: const Text('Open Languages'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Languages'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final footerRow =
            find.byKey(const ValueKey('language-picker-footer-row'));
        expect(footerRow, findsOneWidget);

        final footerRect = tester.getRect(footerRow);
        expect(footerRect.bottom, lessThanOrEqualTo(780.0 - 48.0));
      },
    );
  });
}
