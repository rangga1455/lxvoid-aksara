import 'enums.dart';

/// Most recently read chapter, for the Statistics page.
class LastReadInfo {
  const LastReadInfo({
    required this.mangaId,
    required this.mangaTitle,
    required this.chapterName,
    required this.readAt,
  });

  final String mangaId;
  final String mangaTitle;
  final String chapterName;
  final int readAt;
}

/// Genre/tag with the number of Library titles carrying it.
class GenreCount {
  const GenreCount(this.name, this.count);

  final String name;
  final int count;
}

/// Aggregated reading statistics computed from SQLite (Library titles only,
/// except [downloadedChapters] which counts every offline chapter).
class ReadingStats {
  const ReadingStats({
    this.libraryCount = 0,
    this.statusCounts = const {},
    this.totalChapters = 0,
    this.readChapters = 0,
    this.startedManga = 0,
    this.finishedManga = 0,
    this.downloadedChapters = 0,
    this.historyManga = 0,
    this.lastRead,
    this.topGenres = const [],
  });

  final int libraryCount;
  final Map<MangaStatus, int> statusCounts;

  /// Chapters belonging to Library titles.
  final int totalChapters;
  final int readChapters;

  /// Library titles with at least one chapter read.
  final int startedManga;

  /// Library titles whose every known chapter is read.
  final int finishedManga;

  final int downloadedChapters;

  /// Distinct titles present in reading history.
  final int historyManga;

  final LastReadInfo? lastRead;
  final List<GenreCount> topGenres;

  /// 0.0–1.0 share of Library chapters marked read.
  double get readFraction =>
      totalChapters <= 0 ? 0 : (readChapters / totalChapters).clamp(0.0, 1.0);

  int get readPercent => (readFraction * 100).round();

  int countFor(MangaStatus status) => statusCounts[status] ?? 0;

  /// Counts genres case-insensitively, keeping the first-seen spelling, and
  /// returns the [limit] most common (ties sorted alphabetically).
  static List<GenreCount> rankGenres(
    Iterable<List<String>> genreLists, {
    int limit = 10,
  }) {
    final counts = <String, int>{};
    final display = <String, String>{};
    for (final list in genreLists) {
      // A title counts once per genre even if the source repeats it
      final seen = <String>{};
      for (final raw in list) {
        final name = raw.trim();
        if (name.isEmpty) continue;
        final key = name.toLowerCase();
        if (!seen.add(key)) continue;
        display.putIfAbsent(key, () => name);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final ranked = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0
            ? byCount
            : display[a.key]!.compareTo(display[b.key]!);
      });
    return ranked
        .take(limit)
        .map((e) => GenreCount(display[e.key]!, e.value))
        .toList();
  }
}
