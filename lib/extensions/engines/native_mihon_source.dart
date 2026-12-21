import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/manga_metadata_parser.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../models/source_filter.dart';
import '../../services/native_mihon_bridge_service.dart';
import '../manga_source.dart';
import 'suwayomi_source.dart';

/// Executes Mihon / Keiyoushi / Yūzōnō / FelipeGFA `.apk` extensions directly
/// on Android via `NativeMihonBridgeService` (private `PathClassLoader` +
/// in-process loopback image proxy + DoH), with zero PC or Suwayomi server.
class NativeMihonSource extends MangaSource {
  NativeMihonSource(this.manifest, {NativeMihonBridgeService? bridge})
      : _bridge = bridge ?? NativeMihonBridgeService.instance;

  final ExtensionManifest manifest;
  final NativeMihonBridgeService _bridge;

  List<SourceFilter>? _cachedFilterTemplates;

  String get nativeSourceId =>
      (manifest.config['nativeSourceId'] ?? '').toString();

  bool get isConfigurable => manifest.config['isConfigurable'] != false;

  @override
  String get id => manifest.id;

  @override
  String get name => manifest.name;

  @override
  String get lang => manifest.lang;

  @override
  String get baseUrl => manifest.baseUrl;

  @override
  String get iconUrl => manifest.iconUrl;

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

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    final data = await _bridge.fetchPopular(nativeSourceId, page);
    return _parsePagedResult(data);
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    final data = await _bridge.fetchLatest(nativeSourceId, page);
    return _parsePagedResult(data);
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    final data = await _bridge.search(nativeSourceId, query.trim(), page);
    return _parsePagedResult(data);
  }

  @override
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedFilterTemplates != null &&
        !_cachedFilterTemplates!.looksIncomplete) {
      return _cachedFilterTemplates!.deepClone();
    }
    final rawFilters = await _bridge.getFilters(
      nativeSourceId,
      forceRefresh: forceRefresh,
    );
    final parsed = SuwayomiSource.parseSuwayomiFilters(rawFilters);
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
  ) async {
    final changes = SuwayomiSource.buildSuwayomiFilterChanges(filters);
    final data = await _bridge.search(
      nativeSourceId,
      query.trim(),
      page,
      filters: changes.isEmpty ? null : changes,
    );
    return _parsePagedResult(data);
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) =>
      fetchMangaDetailsWithOptions(manga);

  Future<Manga> fetchMangaDetailsWithOptions(
    Manga manga, {
    bool forceRefresh = false,
  }) async {
    final raw = await _bridge.fetchMangaDetails(
      nativeSourceId,
      mangaUrl: manga.url,
      title: manga.title,
      thumbnailUrl: manga.thumbnailUrl,
      forceRefresh: forceRefresh,
    );
    return _mergeMangaDetails(manga, raw);
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) =>
      fetchChaptersWithOptions(manga);

  Future<List<Chapter>> fetchChaptersWithOptions(
    Manga manga, {
    bool forceRefresh = false,
  }) async {
    final rawList = await _bridge.fetchChapters(
      nativeSourceId,
      mangaUrl: manga.url,
      title: manga.title,
      forceRefresh: forceRefresh,
    );

    final chapters = <Chapter>[];
    for (var i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is! Map) continue;
      final m = item.map((k, v) => MapEntry(k.toString(), v));
      final chUrl = (m['url'] ?? '').toString().trim();
      final chName = MangaMetadataParser.repairMojibake(
        (m['name'] ?? '').toString().trim(),
      );
      final rawNum = (m['chapterNumber'] as num?)?.toDouble() ?? -1.0;
      final dateMs = (m['dateUpload'] as num?)?.toInt() ?? 0;

      chapters.add(
        Chapter(
          id: Chapter.buildId(manga.id, chUrl),
          mangaId: manga.id,
          url: chUrl,
          name: chName.isNotEmpty ? chName : 'Chapter ${i + 1}',
          chapterNumber: rawNum >= 0 ? rawNum : -1.0,
          scanlator: MangaMetadataParser.repairMojibake(
            (m['scanlator'] ?? '').toString(),
          ),
          uploadedAt: dateMs,
          sourceOrder: i,
        ),
      );
    }
    return ChapterOrdering.normalizeFetchedChapters(
      chapters,
      mangaTitle: manga.title,
    );
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) =>
      fetchChapterPagesWithOptions(chapter);

  Future<List<PageItem>> fetchChapterPagesWithOptions(
    Chapter chapter, {
    bool forceRefresh = false,
  }) async {
    final rawPages = await _bridge.fetchChapterPages(
      nativeSourceId,
      chapterUrl: chapter.url,
      chapterName: chapter.name,
      forceRefresh: forceRefresh,
    );

    final pages = <PageItem>[];
    for (var i = 0; i < rawPages.length; i++) {
      final item = rawPages[i];
      if (item is! Map) continue;
      final imgUrl = (item['imageUrl'] ?? '').toString().trim();
      if (imgUrl.isEmpty) continue;
      pages.add(
        PageItem(
          index: (item['index'] as num?)?.toInt() ?? i,
          imageUrl: imgUrl,
        ),
      );
    }
    return pages;
  }

  Future<String> resolveMangaWebUrl(Manga manga) async {
    final native = await _bridge.getMangaWebUrl(
      nativeSourceId,
      mangaUrl: manga.url,
      title: manga.title,
    );
    if (native.isNotEmpty) return native;
    return _joinBaseUrl(manga.url);
  }

  Future<String> resolveChapterWebUrl(Chapter chapter) async {
    final native = await _bridge.getChapterWebUrl(
      nativeSourceId,
      chapterUrl: chapter.url,
      chapterName: chapter.name,
    );
    if (native.isNotEmpty) return native;
    return _joinBaseUrl(chapter.url);
  }

  Future<void> clearHttpCache() =>
      _bridge.clearHttpCache(sourceId: nativeSourceId);

  String _joinBaseUrl(String pathOrUrl) {
    final trimmed = pathOrUrl.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final base = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) return '';
    if (trimmed.isEmpty) return '$base/';
    return trimmed.startsWith('/') ? '$base$trimmed' : '$base/$trimmed';
  }

  PagedMangaResult _parsePagedResult(Map<String, dynamic> data) {
    final rawList = (data['mangas'] as List?) ?? const [];
    final hasNext = data['hasNextPage'] == true;
    final items = <Manga>[];

    for (final raw in rawList) {
      if (raw is! Map) continue;
      final m = raw.map((k, v) => MapEntry(k.toString(), v));
      final mangaUrl = (m['url'] ?? '').toString().trim();
      if (mangaUrl.isEmpty) continue;
      final title = MangaMetadataParser.repairMojibake(
        (m['title'] ?? 'Tanpa Judul').toString().trim(),
      );
      final thumb = (m['thumbnailUrl'] ?? '').toString().trim();
      final genres = ((m['genres'] as List?) ?? const [])
          .map((e) => MangaMetadataParser.repairMojibake(e.toString().trim()))
          .where((e) => e.isNotEmpty)
          .toList();

      items.add(
        Manga(
          id: Manga.buildId(id, mangaUrl),
          sourceId: id,
          url: mangaUrl,
          title: title.isNotEmpty ? title : 'Tanpa Judul',
          thumbnailUrl: thumb,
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
          status: _parseMihonStatus(m['status']),
        ),
      );
    }

    return PagedMangaResult(items: items, hasNextPage: hasNext);
  }

  Manga _mergeMangaDetails(Manga base, Map<String, dynamic> raw) {
    final title = MangaMetadataParser.repairMojibake(
      (raw['title'] ?? '').toString().trim(),
    );
    final thumb = (raw['thumbnailUrl'] ?? '').toString().trim();
    final author = MangaMetadataParser.repairMojibake(
      (raw['author'] ?? '').toString().trim(),
    );
    final artist = MangaMetadataParser.repairMojibake(
      (raw['artist'] ?? '').toString().trim(),
    );
    final description = MangaMetadataParser.repairMojibake(
      (raw['description'] ?? '').toString().trim(),
    );
    final genres = ((raw['genres'] as List?) ?? const [])
        .map((e) => MangaMetadataParser.repairMojibake(e.toString().trim()))
        .where((e) => e.isNotEmpty)
        .toList();
    final status = _parseMihonStatus(raw['status']);

    final updated = base.copyWith(
      title: title.isNotEmpty ? title : MangaMetadataParser.repairMojibake(base.title),
      thumbnailUrl: thumb.isNotEmpty ? thumb : base.thumbnailUrl,
      author: author.isNotEmpty ? author : MangaMetadataParser.repairMojibake(base.author),
      artist: artist.isNotEmpty ? artist : MangaMetadataParser.repairMojibake(base.artist),
      description: description.isNotEmpty
          ? description
          : MangaMetadataParser.repairMojibake(base.description),
      genres: genres.isNotEmpty ? genres : base.genres,
      status: status != MangaStatus.unknown ? status : base.status,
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

  MangaStatus _parseMihonStatus(dynamic raw) {
    if (raw is num) {
      switch (raw.toInt()) {
        case 1:
          return MangaStatus.ongoing;
        case 2:
        case 4: // PUBLISHING_FINISHED
          return MangaStatus.completed;
        case 5:
          return MangaStatus.cancelled;
        case 6:
          return MangaStatus.hiatus;
        default:
          return MangaStatus.unknown;
      }
    }
    return MangaStatus.fromString(raw?.toString());
  }
}
