import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/utils/crash_logger.dart';
import 'package:komiflow/core/widgets/empty_state.dart';
import 'package:komiflow/extensions/engines/local_source.dart';
import 'package:komiflow/extensions/manga_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/features/browse/browse_screen.dart';
import 'package:komiflow/features/browse/source_browse_screen.dart';
import 'package:komiflow/features/browse/widgets/source_filter_sheet.dart';
import 'package:komiflow/features/detail/manga_detail_screen.dart';
import 'package:komiflow/features/more/crash_log_screen.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';
import 'package:komiflow/models/enums.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/models/local_browse_filter.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:komiflow/services/tachibk_importer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Minimal protobuf encoder helpers for building synthetic `.tachibk` test files.
Uint8List _encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  while (true) {
    if ((v & ~0x7f) == 0) {
      out.add(v);
      break;
    }
    out.add((v & 0x7f) | 0x80);
    v = v >>> 7;
  }
  return Uint8List.fromList(out);
}

Uint8List _fieldVarint(int fieldNumber, int value) {
  final tag = _encodeVarint((fieldNumber << 3) | 0);
  final val = _encodeVarint(value);
  return Uint8List.fromList([...tag, ...val]);
}

Uint8List _fieldBytes(int fieldNumber, List<int> payload) {
  final tag = _encodeVarint((fieldNumber << 3) | 2);
  final len = _encodeVarint(payload.length);
  return Uint8List.fromList([...tag, ...len, ...payload]);
}

Uint8List _fieldString(int fieldNumber, String value) =>
    _fieldBytes(fieldNumber, utf8.encode(value));

Uint8List _fieldFloat32(int fieldNumber, double value) {
  final tag = _encodeVarint((fieldNumber << 3) | 5);
  final bd = ByteData(4)..setFloat32(0, value, Endian.little);
  return Uint8List.fromList([...tag, ...bd.buffer.asUint8List()]);
}

Uint8List _concat(List<Uint8List> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUp(() {
    AppLang.current = AppLanguage.id;
  });

  group('TachibkDecoder & TachibkImporter', () {
    test('decodes gzipped .tachibk protobuf and imports safely into SQLite', () async {
      final ch1 = _concat([
        _fieldString(1, '/ch/1'),
        _fieldString(2, 'Chapter 1'),
        _fieldVarint(4, 1), // read = true
        _fieldVarint(5, 1), // bookmark = true
        _fieldVarint(6, 7), // lastPageRead = 7
        _fieldFloat32(9, 1.0),
        _fieldVarint(10, 1),
      ]);
      final ch2 = _concat([
        _fieldString(1, '/ch/2'),
        _fieldString(2, 'Chapter 2'),
        _fieldVarint(4, 0),
        _fieldFloat32(9, 2.0),
        _fieldVarint(10, 0),
      ]);
      final hist1 = _concat([
        _fieldString(1, '/ch/1'),
        _fieldVarint(2, 1730000000000),
      ]);
      final manga1 = _concat([
        _fieldVarint(1, 987654321), // sourceId
        _fieldString(2, '/manga/sample-one'),
        _fieldString(3, 'Sample Mihon Comic'),
        _fieldString(5, 'Author X'),
        _fieldString(6, 'Synopsis text'),
        _fieldString(7, 'Action'),
        _fieldString(7, 'Comedy'),
        _fieldVarint(8, 1), // ongoing
        _fieldString(9, 'https://example.com/cover.jpg'),
        _fieldBytes(16, ch1),
        _fieldBytes(16, ch2),
        _fieldVarint(17, 1), // category order 1
        _fieldBytes(100, hist1),
      ]);
      final cat1 = _concat([
        _fieldString(1, 'Favorit Mihon'),
        _fieldVarint(2, 1),
      ]);
      final src1 = _concat([
        _fieldString(1, 'SampleSource'),
        _fieldVarint(2, 987654321),
      ]);
      final backupProto = _concat([
        _fieldBytes(1, manga1),
        _fieldBytes(2, cat1),
        _fieldBytes(101, src1),
      ]);
      final gzBytes = Uint8List.fromList(GZipEncoder().encode(backupProto));

      final decoded = TachibkDecoder.decode(gzBytes);
      expect(decoded.manga.length, 1);
      expect(decoded.manga.first.title, 'Sample Mihon Comic');
      expect(decoded.manga.first.genres, ['Action', 'Comedy']);
      expect(decoded.manga.first.chapters.length, 2);
      expect(decoded.manga.first.chapters.first.read, isTrue);
      expect(decoded.manga.first.chapters.first.bookmark, isTrue);
      expect(decoded.manga.first.chapters.first.lastPageRead, 7);
      expect(decoded.categories.first.name, 'Favorit Mihon');
      expect(decoded.sources[987654321], 'SampleSource');

      await AppDatabase.instance.initForTesting();
      addTearDown(AppDatabase.instance.close);
      final db = AppDatabase.instance;

      final result = await TachibkImporter.importBytes(gzBytes, db: db);
      expect(result.mangaCount, 1);
      expect(result.categoryCount, 1);
      expect(result.chapterCount, 2);
      expect(result.historyCount, 1);

      final library = await db.getLibraryManga();
      expect(library.length, 1);
      expect(library.first.title, 'Sample Mihon Comic');
      expect(library.first.status, MangaStatus.ongoing);
      expect(library.first.genres, ['Action', 'Comedy']);

      final chapters = await db.getChaptersForManga(library.first.id);
      expect(chapters.length, 2);
      final importedCh1 = chapters.firstWhere((c) => c.url == '/ch/1');
      expect(importedCh1.isRead, isTrue);
      expect(importedCh1.isBookmarked, isTrue);
      expect(importedCh1.lastPageRead, 7);
    });
  });

  group('CrashLogger', () {
    test('records, merges native logs, builds report, and clears cleanly', () async {
      final tempDir = await Directory.systemTemp.createTemp('crash_log_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final logFile = File(p.join(tempDir.path, 'flutter_crash_logs.txt'));

      var nativeText = '=== [2026-12-21T00:00:00Z] [NativeTest] ===\nNative warning';
      final logger = CrashLogger.instance;
      logger.fileResolverOverride = () async => logFile;
      logger.nativeLogReaderOverride = () async => nativeText;
      logger.nativeLogClearerOverride = () async => nativeText = '';
      addTearDown(() {
        logger.fileResolverOverride = null;
        logger.nativeLogReaderOverride = null;
        logger.nativeLogClearerOverride = null;
      });

      await logger.record('UnitTest', StateError('Boom test'), StackTrace.current);
      final all = await logger.readAllLogs();
      expect(all, contains('Boom test'));
      expect(all, contains('Native warning'));

      final report = await logger.buildFullReport();
      expect(report, contains('Lxvoid Aksara'));
      expect(report, contains('Boom test'));

      await logger.clearLogs();
      expect(await logger.readAllLogs(), isEmpty);
    });
  });

  group('LocalBrowseFilterOptions & SourceNativeFilterCapabilities', () {
    test('detects missing Sort, Status, and Multi-Tag on limited sources', () {
      final limited = SourceNativeFilterCapabilities.detect([
        SelectSourceFilter(
          id: '0',
          name: 'Category',
          values: const ['All', 'Action'],
        ),
      ]);
      expect(limited.hasSort, isFalse);
      expect(limited.hasStatus, isFalse);
      expect(limited.hasMultiTag, isFalse);
      expect(limited.needsLocalFallback, isTrue);

      final rich = SourceNativeFilterCapabilities.detect([
        SortSourceFilter(id: '0', name: 'Sort', values: const ['Latest']),
        SelectSourceFilter(id: '1', name: 'Status', values: const ['All', 'Ongoing']),
        GroupSourceFilter(
          id: '2',
          name: 'Genre',
          filters: [
            TriStateSourceFilter(id: '2.0', name: 'Action'),
            TriStateSourceFilter(id: '2.1', name: 'Romance'),
          ],
        ),
      ]);
      expect(rich.hasSort, isTrue);
      expect(rich.hasStatus, isTrue);
      expect(rich.hasMultiTag, isTrue);
      expect(rich.needsLocalFallback, isFalse);
    });

    test('filters by status, multi-tag include/exclude, and sorts titles', () {
      final items = [
        const Manga(
          id: '1',
          sourceId: 's',
          url: '/1',
          title: 'Zeta Story',
          status: MangaStatus.ongoing,
          genres: ['Action', 'Comedy'],
        ),
        const Manga(
          id: '2',
          sourceId: 's',
          url: '/2',
          title: 'Alpha Story',
          status: MangaStatus.ongoing,
          genres: ['Action', 'Comedy', 'Horror'],
        ),
        const Manga(
          id: '3',
          sourceId: 's',
          url: '/3',
          title: 'Beta Story',
          status: MangaStatus.completed,
          genres: ['Action', 'Comedy'],
        ),
      ];

      const opts = LocalBrowseFilterOptions(
        sort: LocalBrowseSortOption.titleAsc,
        status: MangaStatus.ongoing,
        includedTags: {'Action', 'Comedy'},
        excludedTags: {'Horror'},
      );
      final res = opts.applyTo(items);
      expect(res.map((e) => e.id).toList(), ['1']);

      const sortDesc = LocalBrowseFilterOptions(
        sort: LocalBrowseSortOption.titleDesc,
      );
      expect(
        sortDesc.applyTo(items).map((e) => e.title).toList(),
        ['Zeta Story', 'Beta Story', 'Alpha Story'],
      );
    });
  });

  group('AppSettings v1.3.0 fields & MangaDetailScreen.previousChapterIds', () {
    test('round-trips orientation, webtoonTapScroll & recent searches', () {
      var s = const AppSettings();
      s = s.copyWith(
        readerOrientation: ReaderOrientationOption.landscape,
        webtoonTapScroll: true,
        recentGlobalSearches: AppSettings.pushRecentSearch(
          AppSettings.pushRecentSearch(const [], 'One Piece'),
          'one piece',
        ),
        recentSourceSearches: const ['Solo', 'Tower'],
      );
      final restored = AppSettings.fromKeyValues(s.toKeyValues());
      expect(restored.readerOrientation, ReaderOrientationOption.landscape);
      expect(restored.webtoonTapScroll, isTrue);
      expect(restored.recentGlobalSearches, ['one piece']);
      expect(restored.recentSourceSearches, ['Solo', 'Tower']);
    });

    test('previousChapterIds selects strictly earlier chapters in reading order', () {
      final chapters = [
        const Chapter(id: 'c3', mangaId: 'm', url: '/3', name: 'Ch 3', chapterNumber: 3, sourceOrder: 0),
        const Chapter(id: 'c2', mangaId: 'm', url: '/2', name: 'Ch 2', chapterNumber: 2, sourceOrder: 1),
        const Chapter(id: 'c1', mangaId: 'm', url: '/1', name: 'Ch 1', chapterNumber: 1, sourceOrder: 2),
      ];
      expect(MangaDetailScreen.previousChapterIds(chapters, chapters[0]), ['c1', 'c2']);
      expect(MangaDetailScreen.previousChapterIds(chapters, chapters[1]), ['c1']);
      expect(MangaDetailScreen.previousChapterIds(chapters, chapters[2]), isEmpty);
    });
  });

  group('Widget checks on 360x780 phone viewport', () {
    testWidgets('BrowseScreen removes big global search box but keeps top-right globe', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final registry = SourceRegistry(
        installedExtensions: const [],
        localSourcePath: '',
      );
      addTearDown(registry.disposeAll);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sourceRegistryProvider.overrideWithValue(registry),
            installedExtensionsProvider.overrideWith(
              () => _FakeInstalledExtensionsNotifier(),
            ),
            libraryProvider.overrideWith((_) async => const []),
            settingsProvider.overrideWith(
              () => _FakeSettingsNotifier(
                const AppSettings(onboardingDismissed: true),
              ),
            ),
          ],
          child: const MaterialApp(home: BrowseScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('browse-global-search-entry')), findsNothing);
      expect(find.textContaining('Cari komik di semua sumber'), findsNothing);
      expect(find.byIcon(Icons.travel_explore_rounded), findsOneWidget);
    });

    testWidgets('Local Source screen shows only one Import button (no duplicate AppBar icon)', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final localSource = _FakeLocalSource();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryProvider.overrideWith((_) async => const []),
            settingsProvider.overrideWith(
              () => _FakeSettingsNotifier(const AppSettings()),
            ),
          ],
          child: MaterialApp(home: SourceBrowseScreen(source: localSource)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.upload_file_outlined), findsNothing);
      expect(find.byKey(const ValueKey('source-browse-local-import-button')), findsOneWidget);
    });

    testWidgets('SourceFilterSheet renders local extra filters & de-overlaps Reset at 360dp', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showSourceFilterSheetWithLocal(
                      context,
                      sourceName: 'Limited Source',
                      filters: [
                        SelectSourceFilter(
                          id: '0',
                          name: 'Category',
                          values: const ['Default', 'Action', 'Comedy'],
                        ),
                      ],
                      availableLocalTags: const ['Action', 'Drama', 'Slice of Life'],
                      onRefreshFilters: () async => const [],
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('source-filter-local-extra')), findsOneWidget);
      // Reset button should be disabled when 0 filters active and filter list is not incomplete
      final resetBtn = tester.widget<TextButton>(
        find.byKey(const ValueKey('source-filter-reset-button')),
      );
      expect(resetBtn.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ErrorStateView shows WebView button only for 403/Cloudflare errors', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorStateView(
              error: Exception('HTTP 403 Cloudflare challenge'),
              onRetry: () {},
              onOpenWebView: () => tapped = true,
            ),
          ),
        ),
      );

      final webBtn = find.byKey(const ValueKey('error-open-webview-button'));
      expect(webBtn, findsOneWidget);
      await tester.tap(webBtn);
      expect(tapped, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ErrorStateView(
              error: Exception('HTTP 404 Not Found'),
              onRetry: () {},
              onOpenWebView: () {},
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('error-open-webview-button')), findsNothing);
    });

    testWidgets('CrashLogScreen renders cleanly on 360dp viewport', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: CrashLogScreen(logsLoader: () async => ''),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('crash-log-copy-btn')), findsOneWidget);
      expect(find.text('Belum ada log crash'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _FakeLocalSource extends LocalSource {
  @override
  Future<PagedMangaResult> fetchPopular(int page) async =>
      const PagedMangaResult(items: [], hasNextPage: false);

  @override
  Future<PagedMangaResult> fetchLatest(int page) async =>
      const PagedMangaResult(items: [], hasNextPage: false);
}

class _FakeInstalledExtensionsNotifier extends InstalledExtensionsNotifier {
  @override
  Future<List<InstalledExtension>> build() async => const [];
}

class _FakeSettingsNotifier extends SettingsNotifier {
  _FakeSettingsNotifier(this._initial);
  final AppSettings _initial;

  @override
  Future<AppSettings> build() async => _initial;
}
