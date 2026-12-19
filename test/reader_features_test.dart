import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/features/reader/reader_paging.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/chapter.dart';

Chapter _ch(double number) => Chapter(
      id: 'c$number',
      mangaId: 'm',
      url: '/c/$number',
      name: 'Ch. $number',
      chapterNumber: number,
    );

void main() {
  group('ReaderPagedLayout', () {
    test('without transitions matches plain page indexes', () {
      const layout = ReaderPagedLayout(
        pageCount: 5,
        doublePage: false,
        withTransitions: false,
      );
      expect(layout.itemCount, 5);
      expect(layout.isTransitionCard(0), isFalse);
      expect(layout.isTransitionCard(4), isFalse);
      expect(layout.itemForPage(3), 3);
      expect(layout.pageForItem(3), 3);
    });

    test('adds leading and trailing cards around single pages', () {
      const layout = ReaderPagedLayout(
        pageCount: 5,
        doublePage: false,
        withTransitions: true,
      );
      expect(layout.itemCount, 7);
      expect(layout.isLeadingCard(0), isTrue);
      expect(layout.isTrailingCard(6), isTrue);
      expect(layout.isTransitionCard(3), isFalse);
      expect(layout.itemForPage(0), 1);
      expect(layout.itemForPage(4), 5);
      expect(layout.pageForItem(1), 0);
      expect(layout.pageForItem(5), 4);
      // Cards map to the nearest real page
      expect(layout.pageForItem(0), 0);
      expect(layout.pageForItem(6), 4);
      // Out-of-range page indexes are clamped
      expect(layout.itemForPage(99), 5);
    });

    test('double-page spreads with an odd page count', () {
      const layout = ReaderPagedLayout(
        pageCount: 5,
        doublePage: true,
        withTransitions: true,
      );
      expect(layout.spreadCount, 3);
      expect(layout.itemCount, 5);
      expect(layout.itemForPage(0), 1);
      expect(layout.itemForPage(1), 1);
      expect(layout.itemForPage(4), 3);
      expect(layout.pageForItem(2), 2);
      expect(layout.pageForItem(3), 4);
      expect(layout.isTrailingCard(4), isTrue);
    });

    test('empty chapter has no items', () {
      const layout = ReaderPagedLayout(
        pageCount: 0,
        doublePage: false,
        withTransitions: true,
      );
      expect(layout.itemCount, 0);
      expect(layout.leadingOffset, 0);
      expect(layout.itemForPage(3), 0);
    });
  });

  group('missingChapterCount', () {
    test('detects gaps between whole chapter numbers', () {
      expect(missingChapterCount(_ch(10), _ch(11)), 0);
      expect(missingChapterCount(_ch(10), _ch(13)), 2);
      expect(missingChapterCount(_ch(13), _ch(10)), 2);
    });

    test('ignores decimals and unknown numbers', () {
      expect(missingChapterCount(_ch(10), _ch(10.5)), 0);
      expect(missingChapterCount(_ch(-1), _ch(20)), 0);
    });
  });

  group('AppSettings reader, pin & CBZ fields', () {
    test('round-trip through key/value storage', () {
      final original = const AppSettings().copyWith(
        showChapterTransition: false,
        autoScrollSpeed: 7,
        readerDimPercent: 40,
        readerTintPercent: 55,
        readerTintColor: AppSettings.readerTintPresets[2],
        volumeKeyNavigation: true,
        invertVolumeKeys: true,
        immersiveReader: false,
        pinnedSourceGroups: ['suwayomi.pkg.a', 'mangadex', 'suwayomi.pkg.a'],
        downloadAsCbz: true,
      );
      final restored = AppSettings.fromKeyValues(original.toKeyValues());

      expect(restored.showChapterTransition, isFalse);
      expect(restored.autoScrollSpeed, 7);
      expect(restored.readerDimPercent, 40);
      expect(restored.readerTintPercent, 55);
      expect(restored.readerTintColor, AppSettings.readerTintPresets[2]);
      expect(restored.volumeKeyNavigation, isTrue);
      expect(restored.invertVolumeKeys, isTrue);
      expect(restored.immersiveReader, isFalse);
      // Duplicates are dropped, order kept
      expect(restored.pinnedSourceGroups, ['suwayomi.pkg.a', 'mangadex']);
      expect(restored.downloadAsCbz, isTrue);
    });

    test('defaults and clamping for missing or corrupted values', () {
      final restored = AppSettings.fromKeyValues({
        'auto_scroll_speed': '99',
        'reader_dim_percent': '500',
        'pinned_source_groups': '{not json',
      });
      expect(restored.showChapterTransition, isTrue);
      expect(restored.immersiveReader, isTrue);
      expect(restored.autoScrollSpeed, 10);
      expect(restored.readerDimPercent, 80);
      expect(restored.pinnedSourceGroups, isEmpty);
      expect(restored.downloadAsCbz, isFalse);
    });

    test('auto-scroll speed grows with level', () {
      expect(
        AppSettings.autoScrollPixelsPerSecond(1) <
            AppSettings.autoScrollPixelsPerSecond(10),
        isTrue,
      );
      expect(
        AppSettings.autoScrollPixelsPerSecond(0),
        AppSettings.autoScrollPixelsPerSecond(1),
      );
    });
  });
}
