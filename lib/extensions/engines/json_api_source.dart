import 'package:dio/dio.dart';

import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/security_guard.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../services/http_service.dart';
import '../manga_source.dart';

/// Declarative JSON REST API engine with dot-path extraction & URL templating.
class JsonApiSource extends MangaSource {
  JsonApiSource(this.manifest, {Dio? dio})
      : _dio = dio ?? HttpService.instance.dio;

  final ExtensionManifest manifest;
  final Dio _dio;

  @override
  String get id => manifest.id;

  @override
  String get name => manifest.name;

  @override
  String get lang => manifest.lang;

  @override
  String get baseUrl => manifest.baseUrl.replaceAll(RegExp(r'/+$'), '');

  @override
  String get iconUrl => manifest.iconUrl;

  @override
  bool get isNsfw => manifest.nsfw;

  @override
  Map<String, String> get defaultHeaders {
    final raw = manifest.config['headers'];
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return const {'Accept': 'application/json'};
  }

  Map<String, dynamic> _section(String key) {
    final raw = manifest.config[key];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return const {};
  }

  String _render(String template, Map<String, String> vars) {
    var out = template.replaceAll('{{baseUrl}}', baseUrl);
    for (final entry in vars.entries) {
      out = out.replaceAll('{{${entry.key}}}', entry.value);
    }
    return out;
  }

  dynamic _readPath(dynamic node, String? path) {
    if (path == null || path.isEmpty || node == null) return node;
    dynamic current = node;
    for (final segment in path.split('.')) {
      if (current == null) return null;
      if (current is Map) {
        current = current[segment];
      } else if (current is List) {
        final idx = int.tryParse(segment);
        if (idx == null || idx < 0 || idx >= current.length) return null;
        current = current[idx];
      } else {
        return null;
      }
    }
    return current;
  }

  Future<dynamic> _fetchJson(String url) async {
    SecurityGuard.validateExternalExtensionUrl(url);
    final resp = await _dio.get<dynamic>(
      url,
      options: Options(headers: defaultHeaders),
    );
    return resp.data;
  }

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    final template = (manifest.config['popularUrl'] ?? '').toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _fetchList(_render(template, {'page': '$page'}));
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    final template =
        (manifest.config['latestUrl'] ?? manifest.config['popularUrl'] ?? '')
            .toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _fetchList(_render(template, {'page': '$page'}));
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    final template = (manifest.config['searchUrl'] ?? '').toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _fetchList(
      _render(template, {
        'page': '$page',
        'query': Uri.encodeQueryComponent(query.trim()),
      }),
    );
  }

  Future<PagedMangaResult> _fetchList(String url) async {
    final data = await _fetchJson(url);
    final cfg = _section('list');
    final rawItems = _readPath(data, cfg['itemsPath']?.toString());
    if (rawItems is! List) return const PagedMangaResult(items: []);

    final items = <Manga>[];
    for (final raw in rawItems) {
      final itemId = _readPath(raw, cfg['idPath']?.toString())?.toString() ?? '';
      final title =
          _readPath(raw, cfg['titlePath']?.toString())?.toString() ?? '';
      final cover =
          _readPath(raw, cfg['coverPath']?.toString())?.toString() ?? '';
      final urlTpl = (cfg['urlTemplate'] ?? '{{id}}').toString();
      final mangaUrl = _render(urlTpl, {'id': itemId});
      if (mangaUrl.isEmpty) continue;

      items.add(
        Manga(
          id: Manga.buildId(id, mangaUrl),
          sourceId: id,
          url: mangaUrl,
          title: title.isNotEmpty ? title : mangaUrl,
          thumbnailUrl: cover,
        ),
      );
    }

    return PagedMangaResult(items: items, hasNextPage: items.length >= 15);
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final template = (manifest.config['detailsUrl'] ?? '').toString();
    if (template.isEmpty) return manga;
    final data = await _fetchJson(_render(template, {'mangaId': manga.url}));
    final cfg = _section('details');
    final root = _readPath(data, cfg['rootPath']?.toString());

    final title = _readPath(root, cfg['titlePath']?.toString())?.toString() ?? '';
    final desc =
        _readPath(root, cfg['descriptionPath']?.toString())?.toString() ?? '';
    final author =
        _readPath(root, cfg['authorPath']?.toString())?.toString() ?? '';
    final status =
        _readPath(root, cfg['statusPath']?.toString())?.toString() ?? '';
    final cover = _readPath(root, cfg['coverPath']?.toString())?.toString() ?? '';
    final rawGenres = _readPath(root, cfg['genresPath']?.toString());
    final genres = rawGenres is List
        ? rawGenres.map((e) => e.toString()).toList()
        : manga.genres;

    return manga.copyWith(
      title: title.isNotEmpty ? title : manga.title,
      description: desc.isNotEmpty ? desc : manga.description,
      author: author.isNotEmpty ? author : manga.author,
      status: status.isNotEmpty ? MangaStatus.fromString(status) : manga.status,
      thumbnailUrl: cover.isNotEmpty ? cover : manga.thumbnailUrl,
      genres: genres,
    );
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final template = (manifest.config['chaptersUrl'] ?? '').toString();
    if (template.isEmpty) return const [];
    final data = await _fetchJson(_render(template, {'mangaId': manga.url}));
    final cfg = _section('chapters');
    final rawItems = _readPath(data, cfg['itemsPath']?.toString());
    if (rawItems is! List) return const [];

    final chapters = <Chapter>[];
    for (final raw in rawItems) {
      final chId = _readPath(raw, cfg['idPath']?.toString())?.toString() ?? '';
      final chName =
          _readPath(raw, cfg['namePath']?.toString())?.toString() ?? 'Chapter';
      final chNumRaw = _readPath(raw, cfg['numberPath']?.toString());
      final chNum = double.tryParse(chNumRaw?.toString() ?? '') ?? -1;
      final scanlator =
          _readPath(raw, cfg['scanlatorPath']?.toString())?.toString() ?? '';
      final urlTpl = (cfg['urlTemplate'] ?? '{{id}}').toString();
      final chUrl = _render(urlTpl, {'id': chId});
      if (chUrl.isEmpty) continue;

      chapters.add(
        Chapter(
          id: Chapter.buildId(manga.id, chUrl),
          mangaId: manga.id,
          url: chUrl,
          name: chName,
          chapterNumber: chNum,
          scanlator: scanlator,
        ),
      );
    }
    return ChapterOrdering.normalizeFetchedChapters(
      chapters,
      mangaTitle: manga.title,
    );
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    final template = (manifest.config['pagesUrl'] ?? '').toString();
    if (template.isEmpty) return const [];
    final data = await _fetchJson(_render(template, {'chapterId': chapter.url}));
    final cfg = _section('pages');
    final rawItems = _readPath(data, cfg['itemsPath']?.toString());
    if (rawItems is! List) return const [];

    final imgPath = cfg['imageUrlPath']?.toString() ?? '';
    final pages = <PageItem>[];
    for (var i = 0; i < rawItems.length; i++) {
      final entry = rawItems[i];
      final imgUrl =
          imgPath.isEmpty ? entry.toString() : (_readPath(entry, imgPath)?.toString() ?? '');
      if (imgUrl.isEmpty) continue;
      pages.add(
        PageItem(
          index: pages.length,
          imageUrl: imgUrl,
          headers: defaultHeaders,
        ),
      );
    }
    return pages;
  }
}
