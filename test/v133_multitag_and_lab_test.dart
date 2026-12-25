import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/core/utils/multi_tag_filter_helper.dart';
import 'package:komiflow/features/detail/manga_detail_screen.dart';
import 'package:komiflow/features/library/library_screen.dart';
import 'package:komiflow/features/more/settings_screen.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/custom_tag.dart';
import 'package:komiflow/models/manga.dart';
import 'package:komiflow/models/source_filter.dart';
import 'package:komiflow/services/ai_vision_scanner_service.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
  });

  tearDownAll(() async {
    await AppDatabase.instance.close();
  });

  tearDown(() {
    AppLang.current = AppLanguage.id;
    SecretLabUnlock.debugDigestOverride = null;
  });

  group('MultiTagFilterHelper strict AND intersection', () {
    List<SourceFilter> buildGenreFilters({
      required List<String> checked,
      List<String> excluded = const [],
      String? modeValue,
    }) {
      return [
        if (modeValue != null)
          SelectSourceFilter(
            id: 'mode',
            name: 'Mode Kecocokan Genre',
            values: const ['AND (Harus cocok semua)', 'OR (Salah satu cocok)'],
            defaultIndex: 0,
            selectedIndex: modeValue == 'OR' ? 1 : 0,
          ),
        GroupSourceFilter(
          id: 'genres',
          name: 'Genre',
          filters: [
            for (final name in const ['Ahegao', 'Anal', 'Big Breast', 'NTR'])
              excluded.contains(name)
                  ? TriStateSourceFilter(
                      id: name,
                      name: name,
                      state: FilterTriState.exclude,
                    )
                  : CheckBoxSourceFilter(
                      id: name,
                      name: name,
                      state: checked.contains(name),
                    ),
          ],
        ),
      ];
    }

    const sampleItems = [
      Manga(
        id: 's::1',
        sourceId: 's',
        url: '/1',
        title: 'Only Ahegao',
        genres: ['Ahegao', 'Blowjob'],
      ),
      Manga(
        id: 's::2',
        sourceId: 's',
        url: '/2',
        title: 'Only Anal',
        genres: ['Anal', 'Full Color'],
      ),
      Manga(
        id: 's::3',
        sourceId: 's',
        url: '/3',
        title: 'Both Ahegao and Anal',
        genres: ['Ahegao', 'Anal', 'Big Breast'],
      ),
      Manga(
        id: 's::4',
        sourceId: 's',
        url: '/4',
        title: 'Both Plus Excluded NTR',
        genres: ['Ahegao', 'Anal', 'NTR'],
      ),
    ];

    test('narrows OR union results to strict AND intersection for 2+ tags', () {
      final filters = buildGenreFilters(checked: ['Ahegao', 'Anal']);
      final result = MultiTagFilterHelper.enforceStrictAndIfApplicable(
        sampleItems,
        filters,
      );
      expect(result.map((m) => m.id).toList(), ['s::3', 's::4']);
    });

    test('supports 3+ included tags and excluded tags together', () {
      final filters = buildGenreFilters(
        checked: ['Ahegao', 'Anal', 'Big Breast'],
        excluded: ['NTR'],
      );
      final result = MultiTagFilterHelper.enforceStrictAndIfApplicable(
        sampleItems,
        filters,
      );
      expect(result.map((m) => m.id).toList(), ['s::3']);
    });

    test('respects explicit OR mode when user chooses OR', () {
      final filters = buildGenreFilters(
        checked: ['Ahegao', 'Anal'],
        modeValue: 'OR',
      );
      final result = MultiTagFilterHelper.enforceStrictAndIfApplicable(
        sampleItems,
        filters,
      );
      expect(result.length, sampleItems.length);
    });

    test('does not drop results when cards have no genres metadata', () {
      const noGenreItems = [
        Manga(id: 'x::1', sourceId: 'x', url: '/1', title: 'Item 1'),
        Manga(id: 'x::2', sourceId: 'x', url: '/2', title: 'Item 2'),
      ];
      final filters = buildGenreFilters(checked: ['Ahegao', 'Anal']);
      final result = MultiTagFilterHelper.enforceStrictAndIfApplicable(
        noGenreItems,
        filters,
      );
      expect(result.length, 2);
    });
  });

  group('CustomTag, Multilingual Matcher, SQLite v3 & Backup Privacy', () {
    test('SecretLabUnlock verifies SHA-256 trigger case-insensitively', () {
      const testCode = 'demo-lab-trigger';
      SecretLabUnlock.debugDigestOverride =
          sha256.convert(utf8.encode(testCode)).toString();
      expect(SecretLabUnlock.matches(testCode), isTrue);
      expect(SecretLabUnlock.matches('  DEMO-LAB-TRIGGER  '), isTrue);
      expect(SecretLabUnlock.matches('wrong-code'), isFalse);
      expect(SecretLabUnlock.matches('tag custom'), isFalse);
      expect(SecretLabUnlock.matches(''), isFalse);
    });

    test('CustomTagMatcher matches English, Indonesian, Russian, and Japanese keywords', () {
      final pregTag = CustomTag(
        id: 1,
        name: 'Tahap Kehamilan',
        keywords: CustomTag.parseKeywordInput(
          'pregnant, kehamilan, беременности, 妊娠, botebara',
        ),
      );
      const russianComic = Manga(
        id: 'm::ru',
        sourceId: 's',
        url: '/ru',
        title: 'Дневник беременности [Russian] [Vahr]',
      );
      const jpComic = Manga(
        id: 'm::jp',
        sourceId: 's',
        url: '/jp',
        title: 'Ranma 1+1',
        originalTitle: '妊娠日記',
      );
      const unrelated = Manga(
        id: 'm::other',
        sourceId: 's',
        url: '/other',
        title: 'Action Adventure',
        genres: ['Action', 'Comedy'],
      );

      expect(CustomTagMatcher.matchesKeywords(pregTag, russianComic), isTrue);
      expect(CustomTagMatcher.matchesKeywords(pregTag, jpComic), isTrue);
      expect(CustomTagMatcher.matchesKeywords(pregTag, unrelated), isFalse);
    });

    test('persists custom tags in SQLite and exports/restores safely without leaking lab secrets', () async {
      final db = AppDatabase.instance;
      await db.saveSettings(
        const AppSettings(
          secretLabEnabled: true,
          aiVisionBaseUrl: 'http://192.168.43.10:11434/v1',
          aiVisionApiKey: 'sk-super-secret-key',
          aiVisionModel: 'qwen2.5vl:7b',
        ),
      );

      const manga = Manga(
        id: 'lab.test::m1',
        sourceId: 'lab.test',
        url: '/m1',
        title: 'Sample Tagged Manga',
        inLibrary: true,
      );
      await db.upsertManga(manga);
      await db.setMangaInLibrary(manga.id, true, categoryIds: [1]);

      final t1 = await db.upsertCustomTag(
        CustomTag(
          name: 'Tahap Kehamilan',
          colorValue: 0xFFE91E63,
          keywords: const ['pregnant', 'беременности'],
          aiPrompt: 'Deteksi progres kehamilan dari awal hingga akhir.',
        ),
      );
      final t2 = await db.upsertCustomTag(
        const CustomTag(name: 'Art Bagus', colorValue: 0xFF00BFA5),
      );
      await db.setCustomTagsForManga(manga.id, {t1.id, t2.id});

      final exported = await db.exportBackupData();
      // Sensitive AI & secret lab flags MUST NOT be exported in portable backups.
      final exportedSettingKeys = (exported['app_settings'] as List)
          .map((e) => (e as Map)['key'].toString())
          .toSet();
      expect(exportedSettingKeys.contains('secret_lab_enabled'), isFalse);
      expect(exportedSettingKeys.contains('ai_vision_api_key'), isFalse);
      expect(exportedSettingKeys.contains('ai_vision_base_url'), isFalse);
      expect(exportedSettingKeys.contains('ai_vision_model'), isFalse);

      // Custom tags & manga links ARE preserved in backup.
      expect((exported['custom_tags'] as List).length, greaterThanOrEqualTo(2));
      expect((exported['manga_custom_tags'] as List).length, greaterThanOrEqualTo(2));

      // Delete tags & verify restore brings them back cleanly.
      await db.deleteCustomTag(t1.id);
      await db.deleteCustomTag(t2.id);
      expect(await db.getCustomTagIdsForManga(manga.id), isEmpty);

      await db.importBackupData(exported);
      final restoredTags = await db.getCustomTags();
      expect(
        restoredTags.map((t) => t.name),
        containsAll(['Tahap Kehamilan', 'Art Bagus']),
      );
      final restoredLinks = await db.getCustomTagIdsForManga(manga.id);
      expect(restoredLinks.length, 2);

      // Clean up settings for subsequent tests.
      await db.saveSettings(const AppSettings());
    });
  });

  group('AiVisionScannerService OpenAI-compatible protocol', () {
    late HttpServer server;
    HttpOverrides? prevOverrides;
    Map<String, dynamic>? lastChatRequest;

    // Minimal valid 1x1 PNG bytes.
    final pngBytes = Uint8List.fromList([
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

    setUpAll(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/v1/models') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'data': [
                {'id': 'qwen2.5vl:7b'},
                {'id': 'minicpm-v:8b'},
              ],
            }),
          );
          await req.response.close();
          return;
        }
        if (req.uri.path == '/v1/chat/completions') {
          final rawBody = await utf8.decoder.bind(req).join();
          lastChatRequest = jsonDecode(rawBody) as Map<String, dynamic>;
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content':
                        '```json\n{"matched_ids": [11, 999], "reasons": {"11": "Terlihat progres dari awal hingga akhir."}}\n```',
                  },
                },
              ],
            }),
          );
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDownAll(() async {
      await server.close(force: true);
      HttpOverrides.global = prevOverrides;
    });

    test('normalizes URLs, selects evenly spaced sample indices, and parses fenced JSON', () {
      expect(
        AiVisionScannerService.normalizeBaseUrl('192.168.43.5:11434'),
        'http://192.168.43.5:11434/v1',
      );
      expect(
        AiVisionScannerService.normalizeBaseUrl(
          'https://openrouter.ai/api/v1/chat/completions',
        ),
        'https://openrouter.ai/api/v1',
      );
      expect(AiVisionScannerService.selectSampleIndices(30, 6), [0, 6, 12, 17, 23, 29]);
      expect(AiVisionScannerService.selectSampleIndices(4, 6), [0, 1, 2, 3]);
      expect(AiVisionScannerService.detectImageMime(pngBytes), 'image/png');
    });

    test('lists models, tests connection, and parses Vision scan JSON response end-to-end', () async {
      final scanner = AiVisionScannerService();
      final config = AiVisionConfig(
        baseUrl: 'http://127.0.0.1:${server.port}',
        model: 'qwen2.5vl:7b',
      );

      final conn = await scanner.testConnection(config);
      expect(conn.ok, isTrue);
      expect(conn.models, containsAll(['qwen2.5vl:7b', 'minicpm-v:8b']));

      const manga = Manga(
        id: 'v::1',
        sourceId: 's',
        url: '/1',
        title: 'Test Progression Comic',
      );
      const tags = [
        CustomTag(
          id: 11,
          name: 'Tahap Kehamilan',
          aiPrompt: 'Deteksi tahapan kehamilan',
        ),
        CustomTag(
          id: 12,
          name: 'Mecha',
          aiPrompt: 'Robot raksasa',
        ),
      ];
      final samples = [
        AiVisionSampleImage(bytes: pngBytes, mimeType: 'image/png', label: 'p.1/20'),
        AiVisionSampleImage(bytes: pngBytes, mimeType: 'image/png', label: 'p.20/20'),
      ];

      final res = await scanner.scanMangaWithVision(
        config: config,
        manga: manga,
        candidateTags: tags,
        images: samples,
      );

      expect(res.matchedTagIds, {11}); // 999 is ignored safely
      expect(res.reasons[11], contains('progres'));
      expect(res.pagesScanned, 2);
      expect(lastChatRequest?['model'], 'qwen2.5vl:7b');
      final parts =
          ((lastChatRequest?['messages'] as List).first as Map)['content'] as List;
      final imageParts = parts.where((p) => (p as Map)['type'] == 'image_url').toList();
      expect(imageParts.length, 2);
    });
  });

  group('Hidden UI & Mobile Layout (360x780)', () {
    testWidgets(
      'SettingsScreen hides Lab completely by default and unlocks on secret search code',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.runAsync(
          () => AppDatabase.instance.saveSettings(const AppSettings()),
        );

        await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: SettingsScreen())),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pump();

        // Completely hidden from category list!
        expect(find.text('Tag Custom & Lab'), findsNothing);

        // Also completely hidden from search results when searching "tag" or "ai"!
        await tester.tap(find.byIcon(Icons.search));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'ai vision');
        await tester.pump();
        expect(find.text('Tag Custom & Lab'), findsNothing);

        // Submitting the secret code unlocks Lab Mode and opens it!
        const testCode = 'demo-lab-trigger';
        SecretLabUnlock.debugDigestOverride =
            sha256.convert(utf8.encode(testCode)).toString();
        await tester.enterText(find.byType(TextField), testCode);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(find.text('Tag Custom Pribadi'), findsOneWidget);
        expect(find.text('Pemindai Gambar AI Vision'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MangaDetailScreen hides Custom Tags when locked and renders cleanly at 360dp when unlocked',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const manga = Manga(
          id: 'builtin.local::lab_detail',
          sourceId: 'builtin.local',
          url: 'lab_detail',
          title: 'Lab Detail Sample',
          author: 'Tester',
          genres: ['Drama'],
        );

        await tester.runAsync(() async {
          await AppDatabase.instance.saveSettings(
            const AppSettings(secretLabEnabled: false),
          );
          await AppDatabase.instance.upsertManga(manga);
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: MangaDetailScreen(manga: manga)),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }
        expect(find.text('Pindai AI'), findsNothing);
        expect(find.text('Atur Tag'), findsNothing);

        // Unlock lab -> Custom Tag controls appear without touching 6-row Info Card.
        await tester.runAsync(() async {
          await AppDatabase.instance.saveSettings(
            const AppSettings(secretLabEnabled: true),
          );
        });
        await tester.pumpWidget(
          const ProviderScope(
            key: ValueKey('lab-detail-unlocked'),
            child: MaterialApp(home: MangaDetailScreen(manga: manga)),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }
        expect(find.text('Atur Tag'), findsOneWidget);
        expect(find.text('Pindai AI'), findsOneWidget);
        expect(find.text('Sumber'), findsOneWidget);
        expect(find.text('Bab'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LibraryScreen filters strictly by 2+ Custom Tags (AND) only when Lab is unlocked',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.runAsync(() async {
          final db = AppDatabase.instance;
          await db.saveSettings(const AppSettings(secretLabEnabled: true));
          final tA = await db.upsertCustomTag(const CustomTag(name: 'TagAlpha'));
          final tB = await db.upsertCustomTag(const CustomTag(name: 'TagBeta'));

          const m1 = Manga(
            id: 'lib.tag::1',
            sourceId: 'builtin.local',
            url: 'lib1',
            title: 'Only Alpha Comic',
            inLibrary: true,
          );
          const m2 = Manga(
            id: 'lib.tag::2',
            sourceId: 'builtin.local',
            url: 'lib2',
            title: 'Alpha And Beta Comic',
            inLibrary: true,
          );
          await db.upsertManga(m1);
          await db.setMangaInLibrary(m1.id, true, categoryIds: [1]);
          await db.upsertManga(m2);
          await db.setMangaInLibrary(m2.id, true, categoryIds: [1]);
          await db.setCustomTagsForManga(m1.id, {tA.id});
          await db.setCustomTagsForManga(m2.id, {tA.id, tB.id});
        });

        await tester.pumpWidget(
          const ProviderScope(child: MaterialApp(home: LibraryScreen())),
        );
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 120)),
          );
          await tester.pump();
        }

        expect(find.text('Only Alpha Comic'), findsOneWidget);
        expect(find.text('Alpha And Beta Comic'), findsOneWidget);

        // Open filter sheet and select BOTH TagAlpha AND TagBeta.
        await tester.tap(find.byIcon(Icons.filter_list));
        await tester.pumpAndSettle();
        await tester.tap(find.text('TagAlpha'));
        await tester.pump();
        await tester.tap(find.text('TagBeta'));
        await tester.pump();

        // Dismiss sheet.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        expect(find.text('Only Alpha Comic'), findsNothing);
        expect(find.text('Alpha And Beta Comic'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
