import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/utils/manga_metadata_parser.dart';
import 'package:komiflow/models/manga.dart';

void main() {
  group('MangaMetadataParser.repairMojibake', () {
    test('repairs all real Doujindesu CP1252-decoded Japanese titles', () {
      // 1. Oyomesan wa Maou!? (contains 0x81, 0xAD soft hyphen, CP1252 symbols)
      expect(
        MangaMetadataParser.repairMojibake(
          'ã\u0081Šå«\u0081ã\u0081•ã‚“ã\u0081¯é\u00AD”çŽ‹!?',
        ),
        'お嫁さんは魔王!?',
      );

      // 2. Elf Harem Monogatari (exact NBSP 0xA0 AND Jsoup-normalized space 0x20)
      expect(
        MangaMetadataParser.repairMojibake(
          'ã‚¨ãƒ«ãƒ•ãƒ\u008Fãƒ¼ãƒ¬ãƒ\u00A0ç‰©èªž',
        ),
        'エルフハーレム物語',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          'ã‚¨ãƒ«ãƒ•ãƒ\u008Fãƒ¼ãƒ¬ãƒ ç‰©èªž',
        ),
        'エルフハーレム物語',
      );

      // 3. The Swim Club Succubi (0x81, 0x90, 0xAD soft hyphen)
      expect(
        MangaMetadataParser.repairMojibake(
          'æ°´æ³³éƒ¨ã\u0081®ã‚µã‚­ãƒ¥ãƒ\u0090ã‚¹é\u0081”',
        ),
        '水泳部のサキュバス達',
      );

      // 4. Kanojo wa Sukidarake (exact NBSP 0xA0 AND Jsoup-normalized space 0x20)
      expect(
        MangaMetadataParser.repairMojibake(
          'å½¼å¥³ã\u0081¯ã‚¹ã‚­ã\u0081\u00A0ã‚‰ã\u0081‘',
        ),
        '彼女はスキだらけ',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          'å½¼å¥³ã\u0081¯ã‚¹ã‚­ã\u0081 ã‚‰ã\u0081‘',
        ),
        '彼女はスキだらけ',
      );

      // 5. Jokyoushi 5-nin to Boku 1-ri (ASCII digits interleaved with CJK)
      expect(
        MangaMetadataParser.repairMojibake(
          'å¥³æ•™å¸«5äººã\u0081¨åƒ•1äºº',
        ),
        '女教師5人と僕1人',
      );

      // 6. Seireki 2200 Nen no Ota
      expect(
        MangaMetadataParser.repairMojibake(
          'è¥¿æš¦2200å¹´ã\u0081®ã‚ªã‚¿',
        ),
        '西暦2200年のオタ',
      );
    });

    test('recovers Jsoup-normalized 0xA0 in 2nd byte and trimmed tail', () {
      // 校 = E6 A0 A1 -> `æ ¡` (2nd byte 0xA0 -> space)
      expect(
        MangaMetadataParser.repairMojibake('å\u00AD¦æ ¡'),
        '学校',
      );
      // 堕落 = E5 A0 95 E8 90 BD -> `å •è\u0090½`
      expect(
        MangaMetadataParser.repairMojibake('å •è\u0090½'),
        '堕落',
      );
      // 催眠 = E5 82 AC E7 9C A0 -> trailing 0xA0 trimmed to `å‚¬çœ`
      expect(
        MangaMetadataParser.repairMojibake('å‚¬çœ'),
        '催眠',
      );
      // エルフハーレム with trailing 0xA0 trimmed before EOF or comma/markdown
      expect(
        MangaMetadataParser.repairMojibake('ã‚¨ãƒ«ãƒ•ãƒ\u008Fãƒ¼ãƒ¬ãƒ'),
        'エルフハーレム',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          '**ã‚¨ãƒ«ãƒ•ãƒ\u008Fãƒ¼ãƒ¬ãƒ**',
        ),
        '**エルフハーレム**',
      );
    });

    test('repairs common 2-byte Latin, Cyrillic, typographic & mixed strings', () {
      expect(MangaMetadataParser.repairMojibake('A Babyâ€™s Nest'), 'A Baby’s Nest');
      expect(MangaMetadataParser.repairMojibake('CafÃ© & PokÃ©mon'), 'Café & Pokémon');
      expect(MangaMetadataParser.repairMojibake('YÅ«zÅ\u008DnÅ\u008D'), 'Yūzōnō');
      expect(MangaMetadataParser.repairMojibake('ÐŸÑ€Ð¸Ð²ÐµÑ‚'), 'Привет');
      expect(
        MangaMetadataParser.repairMojibake(
          'Oyomesan wa Maou!?, ã\u0081Šå«\u0081ã\u0081•ã‚“ã\u0081¯é\u00AD”çŽ‹!?',
        ),
        'Oyomesan wa Maou!?, お嫁さんは魔王!?',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          'Café’ — å¥³æ•™å¸«5äººã\u0081¨åƒ•1äºº',
        ),
        'Café’ — 女教師5人と僕1人',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          'Café «hi» — å¥³æ•™å¸«',
        ),
        'Café «hi» — 女教師',
      );
      expect(
        MangaMetadataParser.repairMojibake(
          '«Café», å¥³æ•™å¸«',
        ),
        '«Café», 女教師',
      );
    });

    test('repairs double-encoded mojibake in up to 2 passes', () {
      // `お` = E3 81 8A -> `ã\u0081Š` -> UTF-8 bytes C3 A3 C2 81 C5 A0 -> CP1252 `Ã£Â\u0081Å\u00A0`
      expect(
        MangaMetadataParser.repairMojibake('Ã£Â\u0081Å\u00A0'),
        'お',
      );
      // `’` = E2 80 99 -> `â€™` -> double-encoded `Ã¢â‚¬â„¢`
      expect(
        MangaMetadataParser.repairMojibake('A BabyÃ¢â‚¬â„¢s Nest'),
        'A Baby’s Nest',
      );
    });

    test('leaves legitimate accented, macron, CJK, Hangul, and symbol strings untouched', () {
      const cleanSamples = [
        '',
        'One Piece',
        'Café',
        'Pokémon',
        'Über',
        'Naïve Résumé',
        'Chloé & Brontë',
        'Ångström',
        'São Paulo — Français • Español',
        'Yūzōnō',
        'Sōsō no Frieren',
        '«Bonjour»',
        '«café» ',
        'café’ ',
        'café… ',
        'café’”',
        '“É”',
        '«É»',
        '«Ö»',
        'ß…',
        '10 × 20',
        '멋진 신세계',
        '인간실격',
        '일진녀 과외하기',
        'セ○クスしなくても出られる部屋で孕むまでした。',
        'お嫁さんは魔王!?',
        'エルフハーレム物語',
        '🔥 Manga ★ 100%',
      ];

      for (final sample in cleanSamples) {
        expect(
          MangaMetadataParser.repairMojibake(sample),
          sample,
          reason: 'Clean string must remain unchanged: "$sample"',
        );
      }
    });
  });

  group('MangaMetadataParser.parse', () {
    test('repairs garbled Judul Alternatif and prefers native script over English alt', () {
      final manga = Manga(
        id: 'test-1',
        sourceId: 'doujindesu',
        url: '/manga/oyomesan',
        title: 'Oyomesan wa Maou!?',
        description:
            '**Judul Alternatif:** Bride is a Demon Lord?, ã\u0081Šå«\u0081ã\u0081•ã‚“ã\u0081¯é\u00AD”çŽ‹!?\n'
            '**Tipe:** Manga\n'
            'Sinopsis: A Babyâ€™s Nest',
      );

      final parsed = MangaMetadataParser.parse(manga);
      expect(parsed.originalTitle, 'お嫁さんは魔王!?');
      expect(
        parsed.cleanSynopsis,
        contains('Judul Alternatif: Bride is a Demon Lord?, お嫁さんは魔王!?'),
      );
      expect(parsed.cleanSynopsis, contains('Sinopsis: A Baby’s Nest'));
    });

    test('repairs already-stored garbled originalTitle from SQLite', () {
      final manga = Manga(
        id: 'test-2',
        sourceId: 'doujindesu',
        url: '/manga/elf-harem',
        title: 'Elf Harem Monogatari',
        originalTitle: 'ã‚¨ãƒ«ãƒ•ãƒ\u008Fãƒ¼ãƒ¬ãƒ ç‰©èªž',
        description: '1, 5-6. Elf Harem no Mori',
      );

      final parsed = MangaMetadataParser.parse(manga);
      expect(parsed.originalTitle, 'エルフハーレム物語');
    });
  });
}
