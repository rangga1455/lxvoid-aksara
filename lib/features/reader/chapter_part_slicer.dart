import '../../core/l10n/app_language.dart';

/// One virtual slice ("Bagian") of a long chapter so the Reader and Page
/// Preview Grid only mount and decode a bounded number of pages at a time,
/// dramatically reducing RAM pressure, decode CPU spikes, and device heat on
/// single-chapter galleries (e.g. 150–1,000+ page doujin/anthologies).
class ChapterPart {
  const ChapterPart({
    required this.partIndex,
    required this.totalParts,
    required this.startPage,
    required this.endPage,
  });

  /// 0-based part index.
  final int partIndex;

  /// Total number of parts in this chapter.
  final int totalParts;

  /// Inclusive 0-based global page index.
  final int startPage;

  /// Exclusive 0-based global page index.
  final int endPage;

  int get pageCount => endPage - startPage;
  int get displayPartNumber => partIndex + 1;
  int get displayStartPage => startPage + 1;
  int get displayEndPage => endPage;

  bool containsGlobalPage(int globalPage) =>
      globalPage >= startPage && globalPage < endPage;

  String shortLabel() => tr(
        'Bag. $displayPartNumber ($displayStartPage–$displayEndPage)',
        'Pt. $displayPartNumber ($displayStartPage–$displayEndPage)',
      );

  String fullLabel() => tr(
        'Bagian $displayPartNumber (Hal. $displayStartPage–$displayEndPage)',
        'Part $displayPartNumber (Pages $displayStartPage–$displayEndPage)',
      );
}

/// Pure helper that slices a long chapter into comfortable reading parts while
/// avoiding tiny trailing parts.
class ChapterPartSlicer {
  const ChapterPartSlicer._();

  /// Default page budget per virtual part.
  static const int defaultChunkSize = 40;

  /// Allowed user-selectable chunk sizes (`0` disables auto-splitting).
  static const List<int> chunkSizeOptions = [0, 30, 40, 50, 80];

  /// Minimum extra pages beyond [chunkSize] before splitting activates, so a
  /// 45-page chapter isn't split into awkward tiny pieces.
  static const int _minOverflowToSplit = 15;

  /// Trailing remainders smaller than this are merged into the previous part.
  static const int _minTailPages = 10;

  /// Returns `true` when [totalPages] should be split under [chunkSize].
  static bool shouldSplit(int totalPages, {int chunkSize = defaultChunkSize}) {
    if (chunkSize <= 0) return false;
    return totalPages >= chunkSize + _minOverflowToSplit;
  }

  /// Splits [totalPages] into 1 or more [ChapterPart] slices.
  static List<ChapterPart> buildParts(
    int totalPages, {
    int chunkSize = defaultChunkSize,
  }) {
    if (totalPages <= 0) return const [];
    if (!shouldSplit(totalPages, chunkSize: chunkSize)) {
      return [
        ChapterPart(
          partIndex: 0,
          totalParts: 1,
          startPage: 0,
          endPage: totalPages,
        ),
      ];
    }

    final rawRanges = <(int, int)>[];
    var start = 0;
    while (start < totalPages) {
      var end = start + chunkSize;
      if (end >= totalPages) {
        end = totalPages;
      } else if (totalPages - end < _minTailPages) {
        // Absorb tiny remainder into this part so the final part isn't 1–9 pages.
        end = totalPages;
      }
      rawRanges.add((start, end));
      start = end;
    }

    final total = rawRanges.length;
    return [
      for (var i = 0; i < total; i++)
        ChapterPart(
          partIndex: i,
          totalParts: total,
          startPage: rawRanges[i].$1,
          endPage: rawRanges[i].$2,
        ),
    ];
  }

  /// Returns the 0-based part index containing [globalPage].
  static int partIndexForGlobalPage(List<ChapterPart> parts, int globalPage) {
    if (parts.isEmpty) return 0;
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].containsGlobalPage(globalPage)) return i;
    }
    if (globalPage < 0) return 0;
    return parts.length - 1;
  }

  static String formatOptionLabel(int chunkSize) {
    if (chunkSize <= 0) {
      return tr('Nonaktif (tampilkan penuh)', 'Off (show full chapter)');
    }
    if (chunkSize == defaultChunkSize) {
      return tr('$chunkSize halaman (Default)', '$chunkSize pages (Default)');
    }
    return tr('$chunkSize halaman', '$chunkSize pages');
  }

  static String formatShortChipLabel(int chunkSize) {
    if (chunkSize <= 0) return tr('Mati', 'Off');
    return tr('$chunkSize hal', '$chunkSize pg');
  }
}
