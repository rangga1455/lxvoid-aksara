import '../../models/chapter.dart';
import 'chapter_number_parser.dart';

/// Canonical chapter numbering and ordering helpers shared across all source
/// engines, `MangaDetailScreen`, and `ReaderScreen`.
///
/// Why this exists:
/// - Many Mihon / Keiyoushi extensions leave `SChapter.chapter_number == -1`
///   and expect the app to parse numbers from `chapter.name`.
/// - Some sites list chapters newest-first (`Ch 50 .. Ch 1`) while others list
///   oldest-first (`Ch 1 .. Ch 50`).
/// - Normalizing fetched lists to canonical newest-first `sourceOrder` and
///   sorting via parsed chapter numbers guarantees Chapter 1 is always at the
///   start of reading order (and at the top when displaying ascending).
class ChapterOrdering {
  ChapterOrdering._();

  /// Returns the most reliable non-negative chapter number for [chapter].
  ///
  /// When [chapter.name] contains a clear chapter number (e.g. `"Chapter 1"`,
  /// `"Ch. 12.5"`, `"Bab 3"`), that parsed value takes precedence — which also
  /// transparently repairs older cached rows that stored inverted synthetic
  /// numbers from earlier app versions. Falls back to [chapter.chapterNumber]
  /// when the title has no recognizable number.
  static double effectiveChapterNumber(
    Chapter chapter, {
    String mangaTitle = '',
  }) {
    final explicit = ChapterNumberParser.parseExplicit(
      mangaTitle: mangaTitle,
      chapterName: chapter.name,
    );
    if (explicit >= 0) return explicit;
    if (chapter.chapterNumber >= 0) return chapter.chapterNumber;
    return ChapterNumberParser.parse(
      mangaTitle: mangaTitle,
      chapterName: chapter.name,
    );
  }

  /// Detects whether a chapter list is ordered oldest-first (`Ch 1 -> Ch N`)
  /// rather than Mihon's canonical newest-first (`Ch N -> Ch 1`).
  static bool detectsOldestFirst(
    List<Chapter> chapters, {
    String mangaTitle = '',
  }) {
    if (chapters.length < 2) return false;

    final numbers = <double>[];
    for (final ch in chapters) {
      final n = effectiveChapterNumber(ch, mangaTitle: mangaTitle);
      if (n >= 0) numbers.add(n);
    }

    if (numbers.length >= 2) {
      var ascPairs = 0;
      var descPairs = 0;
      for (var i = 0; i < numbers.length - 1; i++) {
        final diff = numbers[i + 1] - numbers[i];
        if (diff > 0) {
          ascPairs++;
        } else if (diff < 0) {
          descPairs++;
        }
      }
      if (ascPairs > descPairs) return true;
      if (descPairs > ascPairs) return false;
      if (numbers.first != numbers.last) {
        return numbers.first < numbers.last;
      }
    }

    // Fallback: compare upload timestamps when chapters are unnumbered.
    final dates = chapters
        .map((c) => c.uploadedAt)
        .where((ts) => ts > 0)
        .toList();
    if (dates.length >= 2 && dates.first != dates.last) {
      return dates.first < dates.last;
    }

    return false;
  }

  /// Normalizes freshly fetched chapters from any source engine:
  /// 1. Populates missing `chapterNumber` (`< 0`) using [ChapterNumberParser].
  /// 2. Reverses lists returned oldest-first so the returned list is always in
  ///    canonical newest-first order (`sourceOrder: 0` = newest, `N - 1` = oldest),
  ///    preventing reversed ordering when saved via `AppDatabase.upsertChapters`.
  static List<Chapter> normalizeFetchedChapters(
    List<Chapter> fetched, {
    required String mangaTitle,
  }) {
    if (fetched.isEmpty) return const [];

    final withNumbers = fetched.map((ch) {
      final parsed = ChapterNumberParser.parse(
        mangaTitle: mangaTitle,
        chapterName: ch.name,
      );
      final resolvedNum = ch.chapterNumber >= 0 ? ch.chapterNumber : parsed;
      return ch.copyWith(chapterNumber: resolvedNum);
    }).toList();

    final ordered = detectsOldestFirst(withNumbers, mangaTitle: mangaTitle)
        ? withNumbers.reversed.toList()
        : withNumbers;

    return [
      for (var i = 0; i < ordered.length; i++) ordered[i].copyWith(sourceOrder: i),
    ];
  }

  /// Sorts [chapters] in ascending reading order (`Chapter 1 -> Chapter 2 -> ...`).
  static List<Chapter> sortAscending(
    List<Chapter> chapters, {
    String mangaTitle = '',
  }) {
    if (chapters.length <= 1) return List<Chapter>.from(chapters);

    // Precompute effective numbers once so sorting is O(n log n) with zero
    // repeated regex evaluations.
    final numberById = <String, double>{
      for (final ch in chapters)
        ch.id: effectiveChapterNumber(ch, mangaTitle: mangaTitle),
    };

    // Order by stored `sourceOrder` first (tie-breaking stably by original index)
    // to detect whether `sourceOrder` runs oldest-first (possible for legacy
    // cached rows before normalization) and to assign a strict total-order key
    // for every chapter — guaranteeing a cycle-free comparator even when
    // numbered and unnumbered chapters (e.g. "Extra", "Oneshot") are mixed.
    final indexed = [
      for (var i = 0; i < chapters.length; i++) (index: i, chapter: chapters[i]),
    ];
    indexed.sort((a, b) {
      final orderCmp = a.chapter.sourceOrder.compareTo(b.chapter.sourceOrder);
      if (orderCmp != 0) return orderCmp;
      return a.index.compareTo(b.index);
    });
    final bySourceOrder = [for (final item in indexed) item.chapter];
    final sourceOrderIsOldestFirst = detectsOldestFirst(
      bySourceOrder,
      mangaTitle: mangaTitle,
    );
    final chronoList = sourceOrderIsOldestFirst
        ? bySourceOrder
        : bySourceOrder.reversed.toList();

    final chronoIndexById = <String, int>{};
    final sortKeyById = <String, double>{};
    double lastSeenNum = -1;
    var unnumberedStreak = 0;
    for (var i = 0; i < chronoList.length; i++) {
      final ch = chronoList[i];
      chronoIndexById[ch.id] = i;
      final n = numberById[ch.id] ?? ch.chapterNumber;
      if (n >= 0) {
        sortKeyById[ch.id] = n;
        lastSeenNum = n;
        unnumberedStreak = 0;
      } else {
        unnumberedStreak++;
        sortKeyById[ch.id] = lastSeenNum >= 0
            ? lastSeenNum + (unnumberedStreak * 1e-5)
            : -1e9 + i;
      }
    }

    final list = List<Chapter>.from(chapters);
    list.sort((a, b) {
      final keyA = sortKeyById[a.id] ?? -1e9;
      final keyB = sortKeyById[b.id] ?? -1e9;
      final keyCmp = keyA.compareTo(keyB);
      if (keyCmp != 0) return keyCmp;

      final chronoA = chronoIndexById[a.id] ?? 0;
      final chronoB = chronoIndexById[b.id] ?? 0;
      if (chronoA != chronoB) return chronoA.compareTo(chronoB);

      if (a.uploadedAt > 0 && b.uploadedAt > 0 && a.uploadedAt != b.uploadedAt) {
        return a.uploadedAt.compareTo(b.uploadedAt);
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  /// Sorts [chapters] for UI display.
  ///
  /// - `descending: false` (default): Chapter 1 at the top -> latest at bottom.
  /// - `descending: true`: latest chapter at the top -> Chapter 1 at bottom.
  static List<Chapter> sortForDisplay(
    List<Chapter> chapters, {
    required bool descending,
    String mangaTitle = '',
  }) {
    final asc = sortAscending(chapters, mangaTitle: mangaTitle);
    return descending ? asc.reversed.toList() : asc;
  }
}
