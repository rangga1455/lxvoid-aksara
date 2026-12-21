import 'package:dio/dio.dart';

import '../../core/utils/chapter_ordering.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../models/source_filter.dart';
import '../../services/http_service.dart';
import '../manga_source.dart';

class MangaDexSource extends MangaSource {
  MangaDexSource(this.manifest, {Dio? dio})
      : _dio = dio ?? HttpService.instance.dio;

  final ExtensionManifest manifest;
  final Dio _dio;
  List<MapEntry<String, String>>? _cachedTagPairs;

  String get _apiBase =>
      (manifest.config['apiBaseUrl']?.toString() ?? 'https://api.mangadex.org')
          .replaceAll(RegExp(r'/+$'), '');

  String get _uploadsBase =>
      (manifest.config['uploadsBaseUrl']?.toString() ??
              'https://uploads.mangadex.org')
          .replaceAll(RegExp(r'/+$'), '');

  bool get _dataSaver => manifest.config['dataSaver'] == true;

  List<String> get _translatedLanguages {
    final raw = manifest.config['translatedLanguages'];
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => e.toString()).toList();
    }
    return const ['en'];
  }

  List<String> get _contentRatings {
    final raw = manifest.config['contentRatings'];
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => e.toString()).toList();
    }
    return const ['safe', 'suggestive'];
  }

  @override
  String get id => manifest.id;

  @override
  String get name => manifest.name;

  @override
  String get lang => manifest.lang;

  @override
  String get baseUrl => manifest.baseUrl.isNotEmpty ? manifest.baseUrl : _apiBase;

  @override
  String get iconUrl => manifest.iconUrl;

  @override
  bool get isNsfw => manifest.nsfw;

  @override
  bool get supportsFilters => true;

  @override
  Map<String, String> get defaultHeaders => const {
        'Referer': 'https://mangadex.org/',
      };

  static const int _pageSize = 24;

  String _buildUrl(String path, List<MapEntry<String, String>> queryPairs) {
    if (queryPairs.isEmpty) return '$_apiBase$path';
    final query = queryPairs
        .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    return '$_apiBase$path?$query';
  }

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    return _fetchMangaList(
      page: page,
      orderKey: 'order[followedCount]',
      orderDir: 'desc',
    );
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    return _fetchMangaList(
      page: page,
      orderKey: 'order[latestUploadedChapter]',
      orderDir: 'desc',
    );
  }

  static const List<MapEntry<String, String>> _sortOptions = [
    MapEntry('order[followedCount]', 'Populer (Pengikut)'),
    MapEntry('order[latestUploadedChapter]', 'Update Chapter Terbaru'),
    MapEntry('order[rating]', 'Rating Tertinggi'),
    MapEntry('order[relevance]', 'Relevansi'),
    MapEntry('order[year]', 'Tahun Rilis'),
    MapEntry('order[createdAt]', 'Baru Ditambahkan'),
  ];

  static const List<MapEntry<String, String>> _statusOptions = [
    MapEntry('ongoing', 'Berjalan (Ongoing)'),
    MapEntry('completed', 'Tamat (Completed)'),
    MapEntry('hiatus', 'Hiatus'),
    MapEntry('cancelled', 'Dibatalkan (Cancelled)'),
  ];

  static const List<MapEntry<String, String>> _demographicOptions = [
    MapEntry('shounen', 'Shounen'),
    MapEntry('shoujo', 'Shoujo'),
    MapEntry('seinen', 'Seinen'),
    MapEntry('josei', 'Josei'),
  ];

  static const List<MapEntry<String, String>> _ratingOptions = [
    MapEntry('safe', 'Safe'),
    MapEntry('suggestive', 'Suggestive'),
    MapEntry('erotica', 'Erotica'),
    MapEntry('pornographic', 'Pornographic (18+)'),
  ];

  static const List<MapEntry<String, String>> _fallbackGenreTags = [
    MapEntry('391b0423-d847-456f-aff0-8b0cfc03066b', 'Action'),
    MapEntry('87cc87cd-a395-47af-b27a-93258283bbc6', 'Adventure'),
    MapEntry('4d32cc48-9f00-4cca-9b5a-a839f0764984', 'Comedy'),
    MapEntry('b9af3a63-f058-46de-a9a0-e0c13906197a', 'Drama'),
    MapEntry('cdc58593-87dd-415e-bbc0-2ec27bf404cc', 'Fantasy'),
    MapEntry('cdad7e68-1419-41dd-bdce-27753074a640', 'Horror'),
    MapEntry('ace04997-f6bd-436e-b261-779182193d3d', 'Isekai'),
    MapEntry('ee968100-4191-4968-93d3-f82d72be7e46', 'Mystery'),
    MapEntry('3b60b75c-a2d7-4860-ab56-05f391bb889c', 'Psychological'),
    MapEntry('423e2eae-a7a2-4a8b-ac03-a8351462d71d', 'Romance'),
    MapEntry('256c8bd9-4904-4360-bf4f-508a76d67183', 'Sci-Fi'),
    MapEntry('e5301a23-ebd9-49dd-a0cb-2add944c7fe9', 'Slice of Life'),
    MapEntry('69964a64-2f90-4d33-beeb-f3ed2875eb4c', 'Sports'),
    MapEntry('eabc5b4c-6aff-42f3-b657-3e90cbd00b75', 'Supernatural'),
    MapEntry('07251805-a27e-4d59-b488-f0bfbec15168', 'Thriller'),
  ];

  Future<List<MapEntry<String, String>>> _loadTagPairs() async {
    if (_cachedTagPairs != null) return _cachedTagPairs!;
    try {
      final resp = await _dio.get<Map<String, dynamic>>('$_apiBase/manga/tag');
      final raw = (resp.data?['data'] as List?) ?? const [];
      final genres = <MapEntry<String, String>>[];
      final themes = <MapEntry<String, String>>[];
      final others = <MapEntry<String, String>>[];

      for (final item in raw) {
        if (item is! Map) continue;
        final id = (item['id'] ?? '').toString().trim();
        final attrs = item['attributes'];
        if (id.isEmpty || attrs is! Map) continue;
        final nameMap = attrs['name'];
        final name = nameMap is Map
            ? _pickLocalized(nameMap.cast<String, dynamic>())
            : '';
        if (name.isEmpty) continue;
        final group = (attrs['group'] ?? '').toString().toLowerCase();
        final entry = MapEntry(id, name);
        if (group == 'genre') {
          genres.add(entry);
        } else if (group == 'theme') {
          themes.add(entry);
        } else {
          others.add(entry);
        }
      }
      genres.sort((a, b) => a.value.compareTo(b.value));
      themes.sort((a, b) => a.value.compareTo(b.value));
      others.sort((a, b) => a.value.compareTo(b.value));

      final combined = [...genres, ...themes, ...others];
      if (combined.isNotEmpty) {
        _cachedTagPairs = combined;
        return combined;
      }
    } catch (_) {}
    _cachedTagPairs = _fallbackGenreTags;
    return _fallbackGenreTags;
  }

  @override
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async {
    if (forceRefresh) _cachedTagPairs = null;
    final tagPairs = await _loadTagPairs();
    final defaultRatings = _contentRatings.toSet();

    return [
      SortSourceFilter(
        id: 'md.sort',
        name: 'Urutkan',
        values: _sortOptions.map((e) => e.value).toList(),
        defaultSelection: const SourceSortSelection(index: 0, ascending: false),
      ),
      SelectSourceFilter(
        id: 'md.tag_mode',
        name: 'Mode Kecocokan Genre',
        values: const [
          'AND (Harus cocok semua genre)',
          'OR (Salah satu genre cocok)',
        ],
        defaultIndex: 0,
      ),
      TextSourceFilter(
        id: 'md.year',
        name: 'Tahun Rilis',
        hint: 'Contoh: 2024',
      ),
      GroupSourceFilter(
        id: 'md.status',
        name: 'Status Publikasi',
        filters: _statusOptions
            .map((e) => CheckBoxSourceFilter(id: e.key, name: e.value))
            .toList(),
      ),
      GroupSourceFilter(
        id: 'md.demo',
        name: 'Demografi',
        filters: _demographicOptions
            .map((e) => CheckBoxSourceFilter(id: e.key, name: e.value))
            .toList(),
      ),
      GroupSourceFilter(
        id: 'md.rating',
        name: 'Rating Konten',
        filters: _ratingOptions
            .map(
              (e) => CheckBoxSourceFilter(
                id: e.key,
                name: e.value,
                defaultValue: defaultRatings.contains(e.key),
              ),
            )
            .toList(),
      ),
      GroupSourceFilter(
        id: 'md.genres',
        name: 'Genre & Tema',
        filters: tagPairs
            .map((e) => TriStateSourceFilter(id: e.key, name: e.value))
            .toList(),
      ),
    ];
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    return _fetchMangaList(
      page: page,
      query: query.trim(),
      orderKey: 'order[relevance]',
      orderDir: 'desc',
    );
  }

  @override
  Future<PagedMangaResult> searchWithFilters(
    String query,
    int page,
    List<SourceFilter> filters,
  ) async {
    var orderKey = query.trim().isNotEmpty
        ? 'order[relevance]'
        : 'order[followedCount]';
    var orderDir = 'desc';
    var includedTagsMode = 'AND';
    String? year;
    final statuses = <String>[];
    final demographics = <String>[];
    final selectedRatings = <String>[];
    var ratingsCustomized = false;
    final includedTags = <String>[];
    final excludedTags = <String>[];

    for (final f in filters) {
      if (f is SortSourceFilter && f.selection != null) {
        final idx = f.selection!.index.clamp(0, _sortOptions.length - 1);
        orderKey = _sortOptions[idx].key;
        orderDir = f.selection!.ascending ? 'asc' : 'desc';
      } else if (f is SelectSourceFilter && f.id == 'md.tag_mode') {
        includedTagsMode = f.selectedIndex == 1 ? 'OR' : 'AND';
      } else if (f is TextSourceFilter && f.id == 'md.year') {
        final parsedYear = int.tryParse(f.state.trim());
        if (parsedYear != null && parsedYear >= 1900 && parsedYear <= 2100) {
          year = '$parsedYear';
        }
      } else if (f is GroupSourceFilter) {
        if (f.id == 'md.status') {
          for (final c in f.filters.whereType<CheckBoxSourceFilter>()) {
            if (c.state) statuses.add(c.id);
          }
        } else if (f.id == 'md.demo') {
          for (final c in f.filters.whereType<CheckBoxSourceFilter>()) {
            if (c.state) demographics.add(c.id);
          }
        } else if (f.id == 'md.rating') {
          if (f.isModified) ratingsCustomized = true;
          for (final c in f.filters.whereType<CheckBoxSourceFilter>()) {
            if (c.state) selectedRatings.add(c.id);
          }
        } else if (f.id == 'md.genres') {
          for (final t in f.filters.whereType<TriStateSourceFilter>()) {
            if (t.state == FilterTriState.include) {
              includedTags.add(t.id);
            } else if (t.state == FilterTriState.exclude) {
              excludedTags.add(t.id);
            }
          }
        }
      }
    }

    return _fetchMangaList(
      page: page,
      query: query.trim(),
      orderKey: orderKey,
      orderDir: orderDir,
      includedTags: includedTags,
      excludedTags: excludedTags,
      includedTagsMode: includedTagsMode,
      statuses: statuses,
      demographics: demographics,
      ratingsOverride:
          ratingsCustomized && selectedRatings.isNotEmpty ? selectedRatings : null,
      year: year,
    );
  }

  Future<PagedMangaResult> _fetchMangaList({
    required int page,
    String? query,
    required String orderKey,
    required String orderDir,
    List<String> includedTags = const [],
    List<String> excludedTags = const [],
    String includedTagsMode = 'AND',
    List<String> statuses = const [],
    List<String> demographics = const [],
    List<String>? ratingsOverride,
    String? year,
  }) async {
    final offset = ((page - 1).clamp(0, 400)) * _pageSize;
    final ratingsToUse = ratingsOverride ?? _contentRatings;
    final params = <MapEntry<String, String>>[
      MapEntry('limit', '$_pageSize'),
      MapEntry('offset', '$offset'),
      const MapEntry('includes[]', 'cover_art'),
      const MapEntry('includes[]', 'author'),
      const MapEntry('includes[]', 'artist'),
      MapEntry(orderKey, orderDir),
      if (query != null && query.isNotEmpty) MapEntry('title', query),
      if ((query == null || query.isEmpty) &&
          includedTags.isEmpty &&
          excludedTags.isEmpty &&
          statuses.isEmpty &&
          demographics.isEmpty)
        const MapEntry('hasAvailableChapters', 'true'),
      for (final langCode in _translatedLanguages)
        MapEntry('availableTranslatedLanguage[]', langCode),
      for (final rating in ratingsToUse)
        MapEntry('contentRating[]', rating),
      if (includedTags.isNotEmpty)
        MapEntry('includedTagsMode', includedTagsMode),
      for (final tagId in includedTags) MapEntry('includedTags[]', tagId),
      for (final tagId in excludedTags) MapEntry('excludedTags[]', tagId),
      for (final st in statuses) MapEntry('status[]', st),
      for (final dm in demographics) MapEntry('publicationDemographic[]', dm),
      if (year != null && year.isNotEmpty) MapEntry('year', year),
    ];

    final url = _buildUrl('/manga', params);
    final resp = await _dio.get<Map<String, dynamic>>(url);
    final body = resp.data ?? const {};
    final dataList = (body['data'] as List?) ?? const [];
    final total = (body['total'] as num?)?.toInt() ?? 0;

    final mangas = dataList
        .whereType<Map>()
        .map((raw) => _parseManga(raw.cast<String, dynamic>(), thumbSize: 256))
        .toList();

    return PagedMangaResult(
      items: mangas,
      hasNextPage: offset + mangas.length < total && mangas.isNotEmpty,
    );
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final mangaUuid = manga.url;
    final url = _buildUrl('/manga/$mangaUuid', const [
      MapEntry('includes[]', 'cover_art'),
      MapEntry('includes[]', 'author'),
      MapEntry('includes[]', 'artist'),
    ]);
    final resp = await _dio.get<Map<String, dynamic>>(url);
    final data = (resp.data?['data'] as Map?)?.cast<String, dynamic>();
    if (data == null) return manga;
    final parsed = _parseManga(data, thumbSize: 512);

    var ratingText = parsed.rating;
    try {
      final statResp = await _dio.get<Map<String, dynamic>>(
        '$_apiBase/statistics/manga/$mangaUuid',
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      final statMap = statResp.data?['statistics']?[mangaUuid];
      if (statMap is Map) {
        final ratingObj = statMap['rating'];
        if (ratingObj is Map) {
          final bayesian = (ratingObj['bayesian'] as num?)?.toDouble() ??
              (ratingObj['average'] as num?)?.toDouble();
          if (bayesian != null && bayesian > 0) {
            ratingText = '${bayesian.toStringAsFixed(2)} / 10';
          }
        }
      }
    } catch (_) {}

    return manga.copyWith(
      title: parsed.title,
      originalTitle: parsed.originalTitle.isNotEmpty
          ? parsed.originalTitle
          : manga.originalTitle,
      author: parsed.author,
      artist: parsed.artist,
      description: parsed.description,
      genres: parsed.genres,
      status: parsed.status,
      rating: ratingText.isNotEmpty ? ratingText : manga.rating,
      thumbnailUrl: parsed.thumbnailUrl,
    );
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final mangaUuid = manga.url;
    final allChapters = <Chapter>[];
    var offset = 0;
    const limit = 100;
    var hasMore = true;
    var guardPages = 0;

    while (hasMore && guardPages < 10) {
      guardPages++;
      final params = <MapEntry<String, String>>[
        MapEntry('limit', '$limit'),
        MapEntry('offset', '$offset'),
        const MapEntry('order[chapter]', 'desc'),
        const MapEntry('order[volume]', 'desc'),
        const MapEntry('includes[]', 'scanlation_group'),
        const MapEntry('includeExternalUrl', '0'),
        for (final langCode in _translatedLanguages)
          MapEntry('translatedLanguage[]', langCode),
        for (final rating in _contentRatings)
          MapEntry('contentRating[]', rating),
      ];

      final url = _buildUrl('/manga/$mangaUuid/feed', params);
      final resp = await _dio.get<Map<String, dynamic>>(url);
      final body = resp.data ?? const {};
      final dataList = (body['data'] as List?) ?? const [];
      final total = (body['total'] as num?)?.toInt() ?? 0;

      for (final raw in dataList) {
        if (raw is! Map) continue;
        final item = raw.cast<String, dynamic>();
        final attrs = (item['attributes'] as Map?)?.cast<String, dynamic>() ?? {};
        final externalUrl = attrs['externalUrl'];
        final pages = (attrs['pages'] as num?)?.toInt() ?? 0;
        if (externalUrl != null && pages == 0) continue;

        final chapterId = (item['id'] ?? '').toString();
        if (chapterId.isEmpty) continue;

        final chNumStr = attrs['chapter']?.toString() ?? '';
        final chNum = double.tryParse(chNumStr) ?? -1;
        final volStr = attrs['volume']?.toString() ?? '';
        final chTitle = (attrs['title']?.toString() ?? '').trim();
        final chLang = (attrs['translatedLanguage']?.toString() ?? '').toUpperCase();

        final buffer = StringBuffer();
        if (volStr.isNotEmpty) buffer.write('Vol.$volStr ');
        if (chNumStr.isNotEmpty) {
          buffer.write('Ch.$chNumStr');
        } else {
          buffer.write('Oneshot');
        }
        if (chTitle.isNotEmpty) buffer.write(' - $chTitle');

        final relationships = (item['relationships'] as List?) ?? const [];
        final groups = <String>[];
        for (final rel in relationships) {
          if (rel is Map && rel['type'] == 'scanlation_group') {
            final relAttrs = rel['attributes'];
            if (relAttrs is Map && relAttrs['name'] != null) {
              groups.add(relAttrs['name'].toString());
            }
          }
        }
        final scanlator = [
          if (chLang.isNotEmpty) '[$chLang]',
          if (groups.isNotEmpty) groups.join(', ') else 'No Group',
        ].join(' ');

        final publishAt = attrs['publishAt']?.toString() ??
            attrs['readableAt']?.toString() ??
            attrs['createdAt']?.toString();
        final uploadedAt = publishAt != null
            ? (DateTime.tryParse(publishAt)?.millisecondsSinceEpoch ?? 0)
            : 0;

        allChapters.add(
          Chapter(
            id: Chapter.buildId(manga.id, chapterId),
            mangaId: manga.id,
            url: chapterId,
            name: buffer.toString().trim(),
            chapterNumber: chNum,
            scanlator: scanlator,
            uploadedAt: uploadedAt,
            totalPages: pages,
          ),
        );
      }

      offset += dataList.length;
      hasMore = dataList.isNotEmpty && offset < total;
    }

    return ChapterOrdering.normalizeFetchedChapters(
      allChapters,
      mangaTitle: manga.title,
    );
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    final chapterUuid = chapter.url;
    final url = '$_apiBase/at-home/server/$chapterUuid';
    final resp = await _dio.get<Map<String, dynamic>>(url);
    final body = resp.data ?? const {};
    final baseUrl = body['baseUrl']?.toString() ?? '';
    final chapterData = (body['chapter'] as Map?)?.cast<String, dynamic>() ?? {};
    final hash = chapterData['hash']?.toString() ?? '';

    final qualityKey = _dataSaver ? 'dataSaver' : 'data';
    final qualityPath = _dataSaver ? 'data-saver' : 'data';
    List<dynamic> files = (chapterData[qualityKey] as List?) ?? const [];
    String activePath = qualityPath;
    if (files.isEmpty) {
      files = (chapterData['data'] as List?) ?? const [];
      activePath = 'data';
    }

    final pages = <PageItem>[];
    for (var i = 0; i < files.length; i++) {
      final fileName = files[i].toString();
      pages.add(
        PageItem(
          index: i,
          imageUrl: '$baseUrl/$activePath/$hash/$fileName',
          headers: defaultHeaders,
        ),
      );
    }
    return pages;
  }

  Manga _parseManga(Map<String, dynamic> data, {int thumbSize = 256}) {
    final mangaUuid = (data['id'] ?? '').toString();
    final attrs = (data['attributes'] as Map?)?.cast<String, dynamic>() ?? {};

    final titleMap = (attrs['title'] as Map?)?.cast<String, dynamic>() ?? {};
    final altTitles = (attrs['altTitles'] as List?) ?? const [];
    String title = _pickLocalized(titleMap);
    if (title.isEmpty) {
      for (final alt in altTitles) {
        if (alt is Map) {
          title = _pickLocalized(alt.cast<String, dynamic>());
          if (title.isNotEmpty) break;
        }
      }
    }
    if (title.isEmpty) title = 'Tanpa Judul';

    final origLang = (attrs['originalLanguage'] ?? '').toString().trim().toLowerCase();
    final originalTitle = _pickOriginalTitle(
      titleMap: titleMap,
      altTitles: altTitles,
      originalLang: origLang,
      primaryTitle: title,
    );

    final contentRating = (attrs['contentRating'] ?? '').toString().trim();
    final fallbackRating = contentRating.isNotEmpty
        ? '${contentRating[0].toUpperCase()}${contentRating.substring(1)}'
        : '';

    final descMap =
        (attrs['description'] as Map?)?.cast<String, dynamic>() ?? {};
    final description = _pickLocalized(descMap);

    final tags = (attrs['tags'] as List?) ?? const [];
    final genres = <String>[];
    for (final t in tags) {
      if (t is Map) {
        final tAttrs = t['attributes'];
        if (tAttrs is Map && tAttrs['name'] is Map) {
          final name = _pickLocalized((tAttrs['name'] as Map).cast<String, dynamic>());
          if (name.isNotEmpty) genres.add(name);
        }
      }
    }

    String coverFile = '';
    final authors = <String>[];
    final artists = <String>[];
    final relationships = (data['relationships'] as List?) ?? const [];
    for (final rel in relationships) {
      if (rel is! Map) continue;
      final type = rel['type']?.toString() ?? '';
      final relAttrs = rel['attributes'];
      if (relAttrs is! Map) continue;
      if (type == 'cover_art' && relAttrs['fileName'] != null) {
        coverFile = relAttrs['fileName'].toString();
      } else if (type == 'author' && relAttrs['name'] != null) {
        authors.add(relAttrs['name'].toString());
      } else if (type == 'artist' && relAttrs['name'] != null) {
        artists.add(relAttrs['name'].toString());
      }
    }

    final coverUrl = coverFile.isNotEmpty
        ? '$_uploadsBase/covers/$mangaUuid/$coverFile.$thumbSize.jpg'
        : '';

    return Manga(
      id: Manga.buildId(id, mangaUuid),
      sourceId: id,
      url: mangaUuid,
      title: title,
      originalTitle: originalTitle,
      author: authors.toSet().join(', '),
      artist: artists.toSet().join(', '),
      description: description,
      genres: genres,
      status: MangaStatus.fromString(attrs['status']?.toString()),
      rating: fallbackRating,
      thumbnailUrl: coverUrl,
    );
  }

  String _pickOriginalTitle({
    required Map<String, dynamic> titleMap,
    required List<dynamic> altTitles,
    required String originalLang,
    required String primaryTitle,
  }) {
    final normPrimary = primaryTitle.trim().toLowerCase();
    final preferredOrder = <String>[
      if (originalLang.isNotEmpty) originalLang,
      'ja',
      'ko',
      'zh',
      'zh-hk',
      'ja-ro',
      'ko-ro',
      'zh-ro',
    ];

    for (final langKey in preferredOrder) {
      final fromTitle = titleMap[langKey]?.toString().trim() ?? '';
      if (fromTitle.isNotEmpty && fromTitle.toLowerCase() != normPrimary) {
        return fromTitle;
      }
      for (final alt in altTitles) {
        if (alt is Map) {
          final v = alt[langKey]?.toString().trim() ?? '';
          if (v.isNotEmpty && v.toLowerCase() != normPrimary) {
            return v;
          }
        }
      }
    }
    return '';
  }

  String _pickLocalized(Map<String, dynamic> map) {
    if (map.isEmpty) return '';
    for (final preferred in [..._translatedLanguages, 'en', 'id', 'ja-ro', 'ja']) {
      final val = map[preferred]?.toString().trim() ?? '';
      if (val.isNotEmpty) return val;
    }
    for (final val in map.values) {
      final s = val?.toString().trim() ?? '';
      if (s.isNotEmpty) return s;
    }
    return '';
  }
}
