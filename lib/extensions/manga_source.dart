import '../models/chapter.dart';
import '../models/manga.dart';
import '../models/page_item.dart';
import '../models/source_filter.dart';

class PagedMangaResult {
  const PagedMangaResult({
    required this.items,
    this.hasNextPage = false,
  });

  final List<Manga> items;
  final bool hasNextPage;
}

abstract class MangaSource {
  String get id;
  String get name;
  String get lang;
  String get baseUrl;
  String get iconUrl => '';
  String get packageGroupId => id;
  String get packageDisplayName => name;
  bool get supportsLatest => true;
  bool get supportsFilters => false;
  bool get isLocal => false;
  bool get isNsfw => false;

  Map<String, String> get defaultHeaders => const {};

  Future<PagedMangaResult> fetchPopular(int page);
  Future<PagedMangaResult> fetchLatest(int page);
  Future<PagedMangaResult> search(String query, int page);

  /// Returns the list of configurable filters exposed by this source (genres,
  /// include/exclude tags, sort order, status, ratings, etc.).
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async =>
      const [];

  /// Executes a filtered search query. Engines that do not override this fall
  /// back to standard [search].
  Future<PagedMangaResult> searchWithFilters(
    String query,
    int page,
    List<SourceFilter> filters,
  ) =>
      search(query, page);

  Future<Manga> fetchMangaDetails(Manga manga);
  Future<List<Chapter>> fetchChapters(Manga manga);
  Future<List<PageItem>> fetchChapterPages(Chapter chapter);

  /// Releases any native resources held by this source (e.g. QuickJS runtimes).
  void dispose() {}
}
