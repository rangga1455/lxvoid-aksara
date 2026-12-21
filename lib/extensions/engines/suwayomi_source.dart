import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/manga_metadata_parser.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../models/source_filter.dart';
import '../../services/suwayomi_bridge_service.dart';
import '../manga_source.dart';

/// Executes Mihon / Yuzono / Keiyoushi extensions seamlessly through the local
/// (or remote LAN) Suwayomi-Server bridge so `.pb` / `.apk` / `.jar` extensions
/// work inside Lxvoid Aksara's native Library, Browse, Reader, and Downloader.
class SuwayomiSource extends MangaSource {
  SuwayomiSource(this.manifest, {SuwayomiBridgeService? bridge})
      : _bridge = bridge ?? SuwayomiBridgeService.instance;

  final ExtensionManifest manifest;
  final SuwayomiBridgeService _bridge;

  final Map<int, List<Chapter>> _cachedChapters = {};
  List<SourceFilter>? _cachedFilterTemplates;

  String get suwayomiSourceId =>
      (manifest.config['suwayomiSourceId'] ?? '').toString();

  @override
  String get id => manifest.id;

  @override
  String get name => manifest.name;

  @override
  String get lang => manifest.lang;

  @override
  String get baseUrl => manifest.baseUrl;

  @override
  String get iconUrl => manifest.iconUrl.isNotEmpty
      ? _bridge.resolveUrl(manifest.iconUrl)
      : '';

  @override
  String get packageGroupId {
    final pkg = (manifest.config['pkgName'] ?? '').toString().trim();
    return pkg.isNotEmpty ? 'pkg:$pkg' : id;
  }

  @override
  String get packageDisplayName {
    final saved = (manifest.config['pkgDisplayName'] ?? '').toString().trim();
    if (saved.isNotEmpty) return saved;
    return manifest.name
        .replaceFirst(RegExp(r'\s*\([A-Za-z0-9_-]{2,8}\)$'), '')
        .trim();
  }

  @override
  bool get supportsLatest => manifest.config['supportsLatest'] != false;

  @override
  bool get supportsFilters => true;

  @override
  bool get isNsfw => manifest.nsfw;

  int? _extractSuwayomiId(String urlField) {
    if (urlField.startsWith('suwayomi::')) {
      return int.tryParse(urlField.substring('suwayomi::'.length));
    }
    return int.tryParse(urlField);
  }

  @override
  Future<PagedMangaResult> fetchPopular(int page) {
    return _fetchSourceList(type: 'POPULAR', page: page);
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) {
    return _fetchSourceList(type: 'LATEST', page: page);
  }

  @override
  Future<PagedMangaResult> search(String query, int page) {
    return _fetchSourceList(type: 'SEARCH', page: page, query: query.trim());
  }

  @override
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedFilterTemplates != null &&
        !_cachedFilterTemplates!.looksIncomplete) {
      return _cachedFilterTemplates!.deepClone();
    }
    final data = await _bridge.graphql(
      r'''
      query SourceFilters($id: LongString!) {
        source(id: $id) {
          id
          filters {
            __typename
            ... on HeaderFilter { name }
            ... on SeparatorFilter { name }
            ... on TextFilter { name textDefault: default }
            ... on CheckBoxFilter { name checkBoxDefault: default }
            ... on TriStateFilter { name triStateDefault: default }
            ... on SelectFilter { name selectDefault: default values }
            ... on SortFilter {
              name
              values
              sortDefault: default { index ascending }
            }
            ... on GroupFilter {
              name
              filters {
                __typename
                ... on HeaderFilter { name }
                ... on SeparatorFilter { name }
                ... on TextFilter { name textDefault: default }
                ... on CheckBoxFilter { name checkBoxDefault: default }
                ... on TriStateFilter { name triStateDefault: default }
                ... on SelectFilter { name selectDefault: default values }
                ... on SortFilter {
                  name
                  values
                  sortDefault: default { index ascending }
                }
              }
            }
          }
        }
      }
      ''',
      variables: {'id': suwayomiSourceId},
    );

    final rawFilters = (data['source']?['filters'] as List?) ?? const [];
    final parsed = parseSuwayomiFilters(rawFilters);
    if (!parsed.looksIncomplete) {
      _cachedFilterTemplates = parsed;
    } else if (forceRefresh) {
      _cachedFilterTemplates = null;
    }
    return parsed.deepClone();
  }

  @override
  Future<PagedMangaResult> searchWithFilters(
    String query,
    int page,
    List<SourceFilter> filters,
  ) {
    final changes = buildSuwayomiFilterChanges(filters);
    return _fetchSourceList(
      type: 'SEARCH',
      page: page,
      query: query.trim(),
      filters: changes.isEmpty ? null : changes,
    );
  }

  static List<SourceFilter> parseSuwayomiFilters(
    List<dynamic> rawFilters, {
    String prefix = 'f',
  }) {
    final result = <SourceFilter>[];
    for (var i = 0; i < rawFilters.length; i++) {
      final raw = rawFilters[i];
      if (raw is! Map) continue;
      final m = raw.cast<String, dynamic>();
      final type = (m['__typename'] ?? '').toString();
      final name = (m['name'] ?? '').toString();
      final pos = (m['position'] as num?)?.toInt() ?? i;
      final id = '$prefix.$pos';

      switch (type) {
        case 'HeaderFilter':
          result.add(
            HeaderSourceFilter(id: id, name: name, nativePosition: pos),
          );
        case 'SeparatorFilter':
          result.add(
            SeparatorSourceFilter(id: id, name: name, nativePosition: pos),
          );
        case 'TextFilter':
          result.add(
            TextSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              defaultValue: (m['textDefault'] ?? m['default'] ?? '').toString(),
            ),
          );
        case 'CheckBoxFilter':
          result.add(
            CheckBoxSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              defaultValue: (m['checkBoxDefault'] ?? m['default']) == true,
            ),
          );
        case 'TriStateFilter':
          result.add(
            TriStateSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              defaultValue: FilterTriState.fromString(
                (m['triStateDefault'] ?? m['default'])?.toString(),
              ),
            ),
          );
        case 'SelectFilter':
          final values = (m['values'] as List?)
                  ?.map((v) => v.toString())
                  .toList() ??
              const <String>[];
          final defIdx =
              ((m['selectDefault'] ?? m['default']) as num?)?.toInt() ?? 0;
          result.add(
            SelectSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              values: values,
              defaultIndex: defIdx,
            ),
          );
        case 'SortFilter':
          final values = (m['values'] as List?)
                  ?.map((v) => v.toString())
                  .toList() ??
              const <String>[];
          final defMap = m['sortDefault'] ?? m['default'];
          SourceSortSelection? defSel;
          if (defMap is Map) {
            defSel = SourceSortSelection(
              index: (defMap['index'] as num?)?.toInt() ?? 0,
              ascending: defMap['ascending'] == true,
            );
          }
          result.add(
            SortSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              values: values,
              defaultSelection: defSel,
            ),
          );
        case 'GroupFilter':
          final children = parseSuwayomiFilters(
            (m['filters'] as List?) ?? const [],
            prefix: '$id.g',
          );
          result.add(
            GroupSourceFilter(
              id: id,
              name: name,
              nativePosition: pos,
              filters: children,
            ),
          );
        default:
          break;
      }
    }
    return result;
  }

  static List<Map<String, dynamic>> buildSuwayomiFilterChanges(
    List<SourceFilter> filters,
  ) {
    final changes = <Map<String, dynamic>>[];
    for (var i = 0; i < filters.length; i++) {
      final f = filters[i];
      final pos = f.nativePosition ?? i;
      if (f is GroupSourceFilter) {
        for (final childChange in buildSuwayomiFilterChanges(f.filters)) {
          changes.add({
            'position': pos,
            'groupChange': childChange,
          });
        }
      } else if (f.isModified) {
        final leaf = _buildLeafFilterChange(pos, f);
        if (leaf != null) changes.add(leaf);
      }
    }
    return changes;
  }

  static Map<String, dynamic>? _buildLeafFilterChange(
    int position,
    SourceFilter filter,
  ) {
    switch (filter) {
      case TextSourceFilter():
        return {'position': position, 'textState': filter.state};
      case CheckBoxSourceFilter():
        return {'position': position, 'checkBoxState': filter.state};
      case TriStateSourceFilter():
        return {'position': position, 'triState': filter.state.graphqlValue};
      case SelectSourceFilter():
        return {'position': position, 'selectState': filter.selectedIndex};
      case SortSourceFilter():
        final sel = filter.selection;
        if (sel == null) return null;
        return {
          'position': position,
          'sortState': {
            'index': sel.index,
            'ascending': sel.ascending,
          },
        };
      case HeaderSourceFilter():
      case SeparatorSourceFilter():
      case GroupSourceFilter():
        return null;
    }
  }

  Future<PagedMangaResult> _fetchSourceList({
    required String type,
    required int page,
    String? query,
    List<Map<String, dynamic>>? filters,
  }) async {
    final data = await _bridge.graphql(
      r'''
      mutation FetchList(
        $source: LongString!,
        $type: FetchSourceMangaType!,
        $page: Int!,
        $query: String,
        $filters: [FilterChangeInput!]
      ) {
        fetchSourceManga(input: {
          source: $source,
          type: $type,
          page: $page,
          query: $query,
          filters: $filters
        }) {
          hasNextPage
          mangas {
            id
            title
            thumbnailUrl
            author
            artist
            description
            genre
            status
            realUrl
          }
        }
      }
      ''',
      variables: {
        'source': suwayomiSourceId,
        'type': type,
        'page': page,
        if (query != null && query.isNotEmpty) 'query': query,
        if (filters != null && filters.isNotEmpty) 'filters': filters,
      },
    );

    final payload = data['fetchSourceManga'] as Map? ?? const {};
    final hasNext = payload['hasNextPage'] == true;
    final rawList = (payload['mangas'] as List?) ?? const [];

    final items = rawList.whereType<Map>().map((raw) {
      final m = raw.cast<String, dynamic>();
      final suwayomiId = (m['id'] as num?)?.toInt() ?? 0;
      final urlKey = 'suwayomi::$suwayomiId';
      final genres = (m['genre'] as List?)
              ?.map((e) => MangaMetadataParser.repairMojibake(e.toString()))
              .where((e) => e.isNotEmpty)
              .toList() ??
          const <String>[];

      return Manga(
        id: Manga.buildId(id, urlKey),
        sourceId: id,
        url: urlKey,
        title: MangaMetadataParser.repairMojibake(
          (m['title'] ?? 'Tanpa Judul').toString(),
        ),
        author: MangaMetadataParser.repairMojibake(
          (m['author'] ?? '').toString(),
        ),
        artist: MangaMetadataParser.repairMojibake(
          (m['artist'] ?? '').toString(),
        ),
        description: MangaMetadataParser.repairMojibake(
          (m['description'] ?? '').toString(),
        ),
        genres: genres,
        status: MangaStatus.fromString(m['status']?.toString()),
        thumbnailUrl: _bridge.resolveUrl((m['thumbnailUrl'] ?? '').toString()),
      );
    }).toList();

    return PagedMangaResult(items: items, hasNextPage: hasNext);
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final suwayomiId = _extractSuwayomiId(manga.url);
    if (suwayomiId == null) return manga;

    final data = await _bridge.graphql(
      r'''
      mutation FetchDetail($id: Int!) {
        fetchMangaAndChapters(input: { id: $id, fetchManga: true, fetchChapters: true }) {
          manga {
            id
            title
            thumbnailUrl
            author
            artist
            description
            genre
            status
          }
          chapters {
            id
            name
            chapterNumber
            scanlator
            uploadDate
            pageCount
            sourceOrder
          }
        }
      }
      ''',
      variables: {'id': suwayomiId},
    );

    final payload = data['fetchMangaAndChapters'] as Map? ?? const {};
    final m = (payload['manga'] as Map?)?.cast<String, dynamic>();
    final rawChapters = (payload['chapters'] as List?) ?? const [];

    final resolvedTitle = (m?['title']?.toString().trim().isNotEmpty ?? false)
        ? MangaMetadataParser.repairMojibake(m!['title'].toString().trim())
        : MangaMetadataParser.repairMojibake(manga.title);
    _cachedChapters[suwayomiId] = _parseChapters(
      manga.id,
      rawChapters,
      mangaTitle: resolvedTitle,
    );

    if (m == null) return manga;
    final genres = (m['genre'] as List?)
            ?.map((e) => MangaMetadataParser.repairMojibake(e.toString()))
            .where((e) => e.isNotEmpty)
            .toList() ??
        manga.genres;

    final thumb = _bridge.resolveUrl((m['thumbnailUrl'] ?? '').toString());
    final updated = manga.copyWith(
      title: (m['title']?.toString().trim().isNotEmpty ?? false)
          ? MangaMetadataParser.repairMojibake(m['title'].toString().trim())
          : MangaMetadataParser.repairMojibake(manga.title),
      author: MangaMetadataParser.repairMojibake(
        (m['author'] ?? manga.author).toString(),
      ),
      artist: MangaMetadataParser.repairMojibake(
        (m['artist'] ?? manga.artist).toString(),
      ),
      description: MangaMetadataParser.repairMojibake(
        (m['description'] ?? manga.description).toString(),
      ),
      genres: genres,
      status: MangaStatus.fromString(m['status']?.toString()),
      thumbnailUrl: thumb.isNotEmpty ? thumb : manga.thumbnailUrl,
    );
    final parsedMeta = MangaMetadataParser.parse(
      updated.copyWith(originalTitle: ''),
    );
    return updated.copyWith(
      originalTitle: parsedMeta.originalTitle.isNotEmpty
          ? parsedMeta.originalTitle
          : MangaMetadataParser.repairMojibake(updated.originalTitle),
      rating: parsedMeta.rating.isNotEmpty ? parsedMeta.rating : updated.rating,
    );
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final suwayomiId = _extractSuwayomiId(manga.url);
    if (suwayomiId == null) return const [];

    final cached = _cachedChapters.remove(suwayomiId);
    if (cached != null) return cached;

    final data = await _bridge.graphql(
      r'''
      mutation FetchCh($id: Int!) {
        fetchMangaAndChapters(input: { id: $id, fetchManga: false, fetchChapters: true }) {
          chapters {
            id
            name
            chapterNumber
            scanlator
            uploadDate
            pageCount
            sourceOrder
          }
        }
      }
      ''',
      variables: {'id': suwayomiId},
    );

    final rawChapters =
        (data['fetchMangaAndChapters']?['chapters'] as List?) ?? const [];
    return _parseChapters(manga.id, rawChapters, mangaTitle: manga.title);
  }

  List<Chapter> _parseChapters(
    String mangaId,
    List<dynamic> rawChapters, {
    required String mangaTitle,
  }) {
    final list = <Chapter>[];
    for (final raw in rawChapters) {
      if (raw is! Map) continue;
      final c = raw.cast<String, dynamic>();
      final chId = (c['id'] as num?)?.toInt();
      if (chId == null) continue;
      final chUrl = 'suwayomi::$chId';

      final uploadRaw = c['uploadDate'];
      final uploadedAt = int.tryParse(uploadRaw?.toString() ?? '') ?? 0;

      list.add(
        Chapter(
          id: Chapter.buildId(mangaId, chUrl),
          mangaId: mangaId,
          url: chUrl,
          name: MangaMetadataParser.repairMojibake(
            (c['name'] ?? 'Chapter').toString(),
          ),
          chapterNumber: (c['chapterNumber'] as num?)?.toDouble() ?? -1.0,
          scanlator: MangaMetadataParser.repairMojibake(
            (c['scanlator'] ?? '').toString(),
          ),
          uploadedAt: uploadedAt,
          totalPages: (c['pageCount'] as num?)?.toInt() ?? 0,
          sourceOrder: (c['sourceOrder'] as num?)?.toInt() ?? 0,
        ),
      );
    }
    return ChapterOrdering.normalizeFetchedChapters(
      list,
      mangaTitle: mangaTitle,
    );
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    final chapterId = _extractSuwayomiId(chapter.url);
    if (chapterId == null) return const [];

    final data = await _bridge.graphql(
      r'''
      mutation FetchPages($chapterId: Int!) {
        fetchChapterPages(input: { chapterId: $chapterId }) {
          pages
        }
      }
      ''',
      variables: {'chapterId': chapterId},
    );

    final rawPages = (data['fetchChapterPages']?['pages'] as List?) ?? const [];
    final pages = <PageItem>[];
    for (var i = 0; i < rawPages.length; i++) {
      final url = _bridge.resolveUrl(rawPages[i].toString());
      if (url.isEmpty) continue;
      pages.add(PageItem(index: pages.length, imageUrl: url));
    }
    return pages;
  }
}
