import 'package:dio/dio.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../core/utils/manga_metadata_parser.dart';
import '../../core/utils/security_guard.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../services/http_service.dart';
import '../manga_source.dart';

/// Declarative HTML + CSS selector engine so external extensions written in JSON
/// work identically on both Android and Windows with zero native code.
class HtmlCssSource extends MangaSource {
  HtmlCssSource(this.manifest, {Dio? dio})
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
    return {'Referer': '$baseUrl/'};
  }

  Map<String, dynamic> _section(String key) {
    final raw = manifest.config[key];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return const {};
  }

  String _renderUrl(String template, {int page = 1, String query = ''}) {
    return template
        .replaceAll('{{baseUrl}}', baseUrl)
        .replaceAll('{{page}}', page.toString())
        .replaceAll('{{query}}', Uri.encodeQueryComponent(query));
  }

  String _resolveUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    try {
      return Uri.parse('$baseUrl/').resolve(trimmed).toString();
    } catch (_) {
      return trimmed;
    }
  }

  String _extractAttr(
    dom.Element? root,
    String selector,
    List<String> attrs,
  ) {
    if (root == null || selector.isEmpty) return '';
    final el = selector == ':self' ? root : root.querySelector(selector);
    if (el == null) return '';
    for (final attr in attrs) {
      final val = (el.attributes[attr] ?? '').trim();
      if (val.isNotEmpty) return val;
    }
    return '';
  }

  String _extractText(dom.Element? root, String selector) {
    if (root == null || selector.isEmpty) return '';
    final el = selector == ':self' ? root : root.querySelector(selector);
    return (el?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  Future<dom.Document> _fetchDoc(String url) async {
    SecurityGuard.validateExternalExtensionUrl(url);
    final resp = await _dio.get<String>(
      url,
      options: Options(
        headers: defaultHeaders,
        responseType: ResponseType.plain,
      ),
    );
    return html_parser.parse(resp.data ?? '');
  }

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    final template = (manifest.config['popularUrl'] ?? '').toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _parseListPage(_renderUrl(template, page: page));
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    final template =
        (manifest.config['latestUrl'] ?? manifest.config['popularUrl'] ?? '')
            .toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _parseListPage(_renderUrl(template, page: page));
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    final template = (manifest.config['searchUrl'] ?? '').toString();
    if (template.isEmpty) return const PagedMangaResult(items: []);
    return _parseListPage(_renderUrl(template, page: page, query: query));
  }

  Future<PagedMangaResult> _parseListPage(String url) async {
    final doc = await _fetchDoc(url);
    final cfg = _section('list');
    final itemSel = (cfg['itemSelector'] ?? '').toString();
    if (itemSel.isEmpty) return const PagedMangaResult(items: []);

    final titleSel = (cfg['titleSelector'] ?? 'a').toString();
    final urlSel = (cfg['urlSelector'] ?? 'a').toString();
    final urlAttr = (cfg['urlAttr'] ?? 'href').toString();
    final coverSel = (cfg['coverSelector'] ?? 'img').toString();
    final coverAttrs = ((cfg['coverAttrs'] as List?) ??
            const ['data-src', 'data-lazy-src', 'src'])
        .map((e) => e.toString())
        .toList();
    final nextPageSel = (cfg['nextPageSelector'] ?? '').toString();

    final elements = doc.querySelectorAll(itemSel);
    final items = <Manga>[];
    for (final el in elements) {
      final rawUrl = _extractAttr(el, urlSel, [urlAttr]);
      final resolvedUrl = _resolveUrl(rawUrl);
      if (resolvedUrl.isEmpty) continue;

      final title = MangaMetadataParser.repairMojibake(
        _extractText(el, titleSel),
      );
      final cover = _resolveUrl(_extractAttr(el, coverSel, coverAttrs));
      items.add(
        Manga(
          id: Manga.buildId(id, resolvedUrl),
          sourceId: id,
          url: resolvedUrl,
          title: title.isNotEmpty ? title : resolvedUrl,
          thumbnailUrl: cover,
        ),
      );
    }

    final hasNext = nextPageSel.isNotEmpty
        ? doc.querySelector(nextPageSel) != null
        : items.length >= 12;

    return PagedMangaResult(items: items, hasNextPage: hasNext);
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final doc = await _fetchDoc(_resolveUrl(manga.url));
    final body = doc.body;
    final cfg = _section('details');
    final coverAttrs = ((cfg['coverAttrs'] as List?) ??
            const ['data-src', 'data-lazy-src', 'src'])
        .map((e) => e.toString())
        .toList();

    final title = MangaMetadataParser.repairMojibake(
      _extractText(body, (cfg['titleSelector'] ?? '').toString()),
    );
    final desc = MangaMetadataParser.repairMojibake(
      _extractText(body, (cfg['descriptionSelector'] ?? '').toString()),
    );
    final author = MangaMetadataParser.repairMojibake(
      _extractText(body, (cfg['authorSelector'] ?? '').toString()),
    );
    final statusStr =
        _extractText(body, (cfg['statusSelector'] ?? '').toString());
    final cover = _resolveUrl(
      _extractAttr(body, (cfg['coverSelector'] ?? '').toString(), coverAttrs),
    );
    final genreSel = (cfg['genreSelector'] ?? '').toString();
    final genres = genreSel.isNotEmpty
        ? doc
            .querySelectorAll(genreSel)
            .map((e) => e.text.trim())
            .where((t) => t.isNotEmpty)
            .toSet()
            .toList()
        : manga.genres;

    return manga.copyWith(
      title: title.isNotEmpty ? title : manga.title,
      description: desc.isNotEmpty ? desc : manga.description,
      author: author.isNotEmpty ? author : manga.author,
      status: statusStr.isNotEmpty
          ? MangaStatus.fromString(statusStr)
          : manga.status,
      thumbnailUrl: cover.isNotEmpty ? cover : manga.thumbnailUrl,
      genres: genres,
    );
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final doc = await _fetchDoc(_resolveUrl(manga.url));
    final cfg = _section('chapters');
    final itemSel = (cfg['itemSelector'] ?? '').toString();
    if (itemSel.isEmpty) return const [];

    final nameSel = (cfg['nameSelector'] ?? 'a').toString();
    final urlSel = (cfg['urlSelector'] ?? 'a').toString();
    final urlAttr = (cfg['urlAttr'] ?? 'href').toString();
    final reverse = cfg['reverse'] == true;

    final elements = doc.querySelectorAll(itemSel);
    final list = <Chapter>[];
    final numRegex = RegExp(r'(\d+(?:\.\d+)?)');

    for (final el in elements) {
      final chUrl = _resolveUrl(_extractAttr(el, urlSel, [urlAttr]));
      if (chUrl.isEmpty) continue;
      final chName = _extractText(el, nameSel);
      final match = numRegex.firstMatch(chName);
      final double chNum =
          match != null ? (double.tryParse(match.group(1)!) ?? -1.0) : -1.0;

      list.add(
        Chapter(
          id: Chapter.buildId(manga.id, chUrl),
          mangaId: manga.id,
          url: chUrl,
          name: chName.isNotEmpty ? chName : 'Chapter',
          chapterNumber: chNum,
        ),
      );
    }

    return reverse ? list.reversed.toList() : list;
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    final doc = await _fetchDoc(_resolveUrl(chapter.url));
    final cfg = _section('pages');
    final imgSel = (cfg['imageSelector'] ?? 'img').toString();
    final imgAttrs = ((cfg['imageAttrs'] as List?) ??
            const ['data-src', 'data-lazy-src', 'src'])
        .map((e) => e.toString())
        .toList();

    final imgs = doc.querySelectorAll(imgSel);
    final pages = <PageItem>[];
    for (final img in imgs) {
      String raw = '';
      for (final attr in imgAttrs) {
        final v = (img.attributes[attr] ?? '').trim();
        if (v.isNotEmpty && !v.startsWith('data:image/svg')) {
          raw = v;
          break;
        }
      }
      final url = _resolveUrl(raw);
      if (url.isEmpty) continue;
      pages.add(
        PageItem(
          index: pages.length,
          imageUrl: url,
          headers: defaultHeaders,
        ),
      );
    }
    return pages;
  }
}
