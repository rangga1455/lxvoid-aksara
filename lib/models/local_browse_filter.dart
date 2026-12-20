import 'enums.dart';
import 'manga.dart';
import 'source_filter.dart';

/// Describes which filter capabilities a source provides natively so the UI can
/// supplement missing Sort, Status, or Multi-Tag controls cleanly on the client
/// side without duplicating controls the source already supports.
class SourceNativeFilterCapabilities {
  const SourceNativeFilterCapabilities({
    required this.hasSort,
    required this.hasStatus,
    required this.hasMultiTag,
  });

  final bool hasSort;
  final bool hasStatus;
  final bool hasMultiTag;

  bool get needsLocalFallback => !hasSort || !hasStatus || !hasMultiTag;

  static SourceNativeFilterCapabilities detect(List<SourceFilter> filters) {
    var hasSort = false;
    var hasStatus = false;
    var hasMultiTag = false;

    void scan(List<SourceFilter> list) {
      for (final f in list) {
        final lower = f.name.toLowerCase();
        if (f is SortSourceFilter) {
          hasSort = true;
        } else if (f is SelectSourceFilter &&
            (lower.contains('sort') ||
                lower.contains('urut') ||
                lower.contains('order'))) {
          hasSort = true;
        }

        if (lower.contains('status') || lower.contains('state')) {
          if (f is SelectSourceFilter ||
              f is GroupSourceFilter ||
              f is TriStateSourceFilter ||
              f is CheckBoxSourceFilter) {
            hasStatus = true;
          }
        }

        if (f is GroupSourceFilter) {
          final selectableCount = f.filters
              .where((c) => c is TriStateSourceFilter || c is CheckBoxSourceFilter)
              .length;
          if (selectableCount >= 2) {
            hasMultiTag = true;
          }
          scan(f.filters);
        } else if (f is TextSourceFilter &&
            (lower.contains('tag') || lower.contains('genre'))) {
          hasMultiTag = true;
        }
      }
    }

    scan(filters);
    return SourceNativeFilterCapabilities(
      hasSort: hasSort,
      hasStatus: hasStatus,
      hasMultiTag: hasMultiTag,
    );
  }
}

/// Client-side supplementary filter & sort options used when a source's native
/// filters lack Sort, Status, or Multi-Tag include/exclude controls.
class LocalBrowseFilterOptions {
  const LocalBrowseFilterOptions({
    this.sort = LocalBrowseSortOption.sourceDefault,
    this.status,
    this.includedTags = const {},
    this.excludedTags = const {},
  });

  final LocalBrowseSortOption sort;
  final MangaStatus? status;
  final Set<String> includedTags;
  final Set<String> excludedTags;

  bool get isActive =>
      sort != LocalBrowseSortOption.sourceDefault ||
      status != null ||
      includedTags.isNotEmpty ||
      excludedTags.isNotEmpty;

  int get activeCount =>
      (sort != LocalBrowseSortOption.sourceDefault ? 1 : 0) +
      (status != null ? 1 : 0) +
      includedTags.length +
      excludedTags.length;

  LocalBrowseFilterOptions copyWith({
    LocalBrowseSortOption? sort,
    MangaStatus? status,
    bool clearStatus = false,
    Set<String>? includedTags,
    Set<String>? excludedTags,
  }) {
    return LocalBrowseFilterOptions(
      sort: sort ?? this.sort,
      status: clearStatus ? null : (status ?? this.status),
      includedTags: includedTags != null
          ? Set.unmodifiable(includedTags)
          : this.includedTags,
      excludedTags: excludedTags != null
          ? Set.unmodifiable(excludedTags)
          : this.excludedTags,
    );
  }

  LocalBrowseFilterOptions reset() => const LocalBrowseFilterOptions();

  static String _normTag(String raw) => raw
      .replaceAll(RegExp(r'[♀♂]'), '')
      .replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_-]+'), '');

  bool matches(Manga manga) {
    if (status != null) {
      if (manga.status != status) return false;
    }

    if (includedTags.isNotEmpty || excludedTags.isNotEmpty) {
      final mangaTags = manga.genres.map(_normTag).where((t) => t.isNotEmpty).toSet();
      final titleNorm = _normTag(manga.title);

      for (final inc in includedTags) {
        final key = _normTag(inc);
        if (key.isEmpty) continue;
        final matchedGenre = mangaTags.contains(key);
        final matchedTitle = mangaTags.isEmpty && titleNorm.contains(key);
        if (!matchedGenre && !matchedTitle) return false;
      }

      for (final exc in excludedTags) {
        final key = _normTag(exc);
        if (key.isEmpty) continue;
        if (mangaTags.contains(key) ||
            (mangaTags.isEmpty && titleNorm.contains(key))) {
          return false;
        }
      }
    }

    return true;
  }

  List<Manga> applyTo(List<Manga> sourceItems) {
    final filtered = isActive
        ? sourceItems.where(matches).toList()
        : List<Manga>.from(sourceItems);
    switch (sort) {
      case LocalBrowseSortOption.sourceDefault:
        return filtered;
      case LocalBrowseSortOption.titleAsc:
        filtered.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        return filtered;
      case LocalBrowseSortOption.titleDesc:
        filtered.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
        return filtered;
    }
  }
}
