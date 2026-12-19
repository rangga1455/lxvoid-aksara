import '../../core/utils/title_matcher.dart';
import '../../models/chapter.dart';
import '../../models/manga.dart';

/// A search result judged to be the same comic, with its similarity score.
class SourceMatch {
  const SourceMatch(this.manga, this.score);

  final Manga manga;
  final double score;
}

/// Picks the result whose title (or original title) best matches [titles].
/// Returns null when nothing reaches [TitleMatcher.minScore].
SourceMatch? pickBestMatch(
  List<Manga> results,
  List<String> titles, {
  double minScore = TitleMatcher.minScore,
}) {
  final wanted = titles.where((t) => t.trim().isNotEmpty).toList();
  if (wanted.isEmpty) return null;
  SourceMatch? best;
  for (final m in results) {
    final candidates = [
      m.title,
      if (m.originalTitle.trim().isNotEmpty) m.originalTitle,
    ];
    var score = 0.0;
    for (final c in candidates) {
      final s = TitleMatcher.bestScore(c, wanted);
      if (s > score) score = s;
    }
    if (score >= minScore && (best == null || score > best.score)) {
      best = SourceMatch(m, score);
    }
  }
  return best;
}

/// Chapter count and newest chapter of one source's chapter list.
class ChapterSummary {
  const ChapterSummary({
    required this.count,
    this.latestName = '',
    this.latestNumber = -1,
    this.latestUploadedAt = 0,
  });

  static const empty = ChapterSummary(count: 0);

  final int count;
  final String latestName;
  final double latestNumber;
  final int latestUploadedAt;
}

/// The newest chapter is the one with the highest chapter number; when no
/// chapter has a number, the most recently uploaded one, then the first in
/// the source's own order (sources usually list newest first).
ChapterSummary summarizeChapters(List<Chapter> chapters) {
  if (chapters.isEmpty) return ChapterSummary.empty;
  Chapter latest = chapters.first;
  for (final c in chapters) {
    final better = c.chapterNumber > latest.chapterNumber ||
        (c.chapterNumber == latest.chapterNumber &&
            c.uploadedAt > latest.uploadedAt);
    if (better) latest = c;
  }
  final newestUpload = chapters.fold<int>(
    0,
    (prev, c) => c.uploadedAt > prev ? c.uploadedAt : prev,
  );
  return ChapterSummary(
    count: chapters.length,
    latestName: latest.name,
    latestNumber: latest.chapterNumber,
    latestUploadedAt:
        latest.uploadedAt > 0 ? latest.uploadedAt : newestUpload,
  );
}

/// Unique, non-empty titles to search with: main title first.
List<String> searchTitlesFor(Manga manga, {Iterable<String> extra = const []}) {
  final seen = <String>{};
  final out = <String>[];
  for (final t in [manga.title, manga.originalTitle, ...extra]) {
    final trimmed = t.trim();
    if (trimmed.isEmpty) continue;
    final key = TitleMatcher.normalize(trimmed);
    if (key.isEmpty || !seen.add(key)) continue;
    out.add(trimmed);
  }
  return out;
}
