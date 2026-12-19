import '../../models/chapter.dart';

/// Pure index math for the paged (non-webtoon) reader.
///
/// When [withTransitions] is on, the `PageView` gets one extra item before the
/// first spread ("Awal chapter") and one after the last spread ("Selesai
/// chapter → Lanjut"). Keeping this logic out of the widget makes it testable.
class ReaderPagedLayout {
  const ReaderPagedLayout({
    required this.pageCount,
    required this.doublePage,
    required this.withTransitions,
  });

  final int pageCount;
  final bool doublePage;
  final bool withTransitions;

  /// Number of page spreads (1 page each, or 2 pages in double-page mode).
  int get spreadCount {
    if (pageCount <= 0) return 0;
    return doublePage ? (pageCount / 2).ceil() : pageCount;
  }

  /// 1 when a leading transition card is shown, otherwise 0.
  int get leadingOffset => withTransitions && pageCount > 0 ? 1 : 0;

  /// Total `PageView` items, transition cards included.
  int get itemCount {
    if (pageCount <= 0) return 0;
    return spreadCount + leadingOffset * 2;
  }

  bool isLeadingCard(int item) => leadingOffset == 1 && item == 0;

  bool isTrailingCard(int item) => leadingOffset == 1 && item == itemCount - 1;

  bool isTransitionCard(int item) =>
      isLeadingCard(item) || isTrailingCard(item);

  /// Spread index rendered by [item] (only meaningful for non-card items).
  int spreadForItem(int item) => item - leadingOffset;

  /// `PageView` item that shows [pageIndex].
  int itemForPage(int pageIndex) {
    if (pageCount <= 0) return 0;
    final clamped = pageIndex.clamp(0, pageCount - 1);
    final spread = doublePage ? clamped ~/ 2 : clamped;
    return spread + leadingOffset;
  }

  /// First page index shown by [item]. Transition cards map to the nearest
  /// real page (first page for the leading card, last page for the trailing).
  int pageForItem(int item) {
    if (pageCount <= 0) return 0;
    if (isLeadingCard(item)) return 0;
    if (isTrailingCard(item)) return pageCount - 1;
    final spread = spreadForItem(item).clamp(0, spreadCount - 1);
    final page = doublePage ? spread * 2 : spread;
    return page.clamp(0, pageCount - 1);
  }
}

/// Number of chapters missing between [from] and [to] based on chapter
/// numbers, e.g. Ch. 10 → Ch. 13 returns 2. Returns 0 when unknown.
int missingChapterCount(Chapter from, Chapter to) {
  final a = from.chapterNumber;
  final b = to.chapterNumber;
  if (a < 0 || b < 0) return 0;
  final gap = (b - a).abs().floor() - 1;
  return gap > 0 ? gap : 0;
}
