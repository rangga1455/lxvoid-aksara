import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_js_runtime/flutter_js.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/manga_metadata_parser.dart';
import '../../core/utils/security_guard.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../services/http_service.dart';
import '../manga_source.dart';

/// Cross-platform JavaScript extension engine powered by QuickJS (`flutter_js_runtime`),
/// designed to run Mangayomi-compatible `MProvider` JS extensions identically on
/// Android and Windows while routing all network traffic through Lxvoid Aksara's DoH Dio client.
class MangayomiJsSource extends MangaSource {
  MangayomiJsSource(this.manifest, {Dio? dio})
      : _dio = dio ?? HttpService.instance.dio;

  final ExtensionManifest manifest;
  final Dio _dio;

  JavascriptRuntime? _runtime;
  bool _initialized = false;
  Future<void> _serialLock = Future.value();

  int _nextCallId = 1;
  final Map<int, Completer<dynamic>> _pendingCalls = {};

  int _nextDomId = 1;
  final Map<int, dom.Node> _domNodes = {};

  final Map<String, List<Chapter>> _cachedChaptersByUrl = {};
  Map<String, String> _cachedHeaders = const {};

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
  Map<String, String> get defaultHeaders => _cachedHeaders.isNotEmpty
      ? _cachedHeaders
      : (baseUrl.isNotEmpty ? {'Referer': '$baseUrl/'} : const {});

  String get _scriptSource => (manifest.config['script'] ?? '').toString();

  Map<String, dynamic> get _sourceMeta {
    final raw = manifest.config['sourceMeta'];
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return {
      'name': manifest.name,
      'id': manifest.id.hashCode.abs(),
      'baseUrl': baseUrl,
      'apiUrl': (manifest.config['apiUrl'] ?? '').toString(),
      'lang': manifest.lang,
      'iconUrl': manifest.iconUrl,
      'isNsfw': manifest.nsfw,
      'version': manifest.version,
      'dateFormat': '',
      'dateFormatLocale': '',
      'additionalParams': '',
    };
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serialLock = _serialLock.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        _domNodes.clear();
        _nextDomId = 1;
      }
    });
    return completer.future;
  }

  Future<void> _ensureInitialized() async {
    if (_initialized && _runtime != null) return;
    if (_scriptSource.trim().isEmpty) {
      throw StateError(
        'Script JavaScript untuk "${manifest.name}" kosong. Coba reinstall ekstensi ini.',
      );
    }

    final rt = getJavascriptRuntime(xhr: false);
    _runtime = rt;

    rt.onMessage('_kf_dom', _handleDomMessage);
    rt.onMessage('_kf_http', (dynamic args) {
      _handleHttpMessage(args);
      return null;
    });
    rt.onMessage('_kf_result', (dynamic args) {
      _handleCallResult(args);
      return null;
    });

    final metaJson = jsonEncode(_sourceMeta);
    final initPrelude = rt.evaluate(
      'globalThis.__kf_source = $metaJson;\n$_jsPrelude',
    );
    if (initPrelude.isError) {
      dispose();
      throw StateError(
        'Gagal menginisialisasi runtime JS: ${initPrelude.stringResult}',
      );
    }

    // Load user extension script and instantiate DefaultExtension
    final wrappedScript = '''
$_scriptSource
;
(function() {
  if (typeof DefaultExtension !== 'undefined') {
    globalThis.__kf_ext = new DefaultExtension();
  } else if (typeof extension !== 'undefined') {
    globalThis.__kf_ext = extension;
  } else {
    throw new Error('DefaultExtension class tidak ditemukan di script JS');
  }
  if (!globalThis.__kf_ext.source) {
    globalThis.__kf_ext.source = globalThis.__kf_source;
  }
  __kf_initPrefsFromExtension();
})();
''';

    final loadRes = rt.evaluate(wrappedScript);
    if (loadRes.isError) {
      dispose();
      throw StateError(
        'Gagal memuat ekstensi JS "${manifest.name}": ${loadRes.stringResult}',
      );
    }

    _initialized = true;

    // Fetch default headers from extension if defined
    try {
      final hdrs = await _invokeRaw('getHeaders', [baseUrl]);
      if (hdrs is Map) {
        _cachedHeaders = hdrs.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        );
      }
    } catch (_) {}
  }

  Future<dynamic> _invokeMethod(String method, List<dynamic> args) {
    return _runSerialized(() async {
      await _ensureInitialized();
      return _invokeRaw(method, args);
    });
  }

  Future<dynamic> _invokeRaw(String method, List<dynamic> args) async {
    final rt = _runtime;
    if (rt == null) throw StateError('Runtime JS tidak aktif');

    final callId = _nextCallId++;
    final completer = Completer<dynamic>();
    _pendingCalls[callId] = completer;

    final argsJson = jsonEncode(args);
    final evalRes = rt.evaluate(
      '__kf_invoke($callId, ${jsonEncode(method)}, $argsJson);',
    );
    rt.executePendingJob();

    if (evalRes.isError) {
      _pendingCalls.remove(callId);
      throw StateError('JS error ($method): ${evalRes.stringResult}');
    }

    return completer.future.timeout(
      const Duration(seconds: 35),
      onTimeout: () {
        _pendingCalls.remove(callId);
        throw TimeoutException(
          'Ekstensi JS "${manifest.name}" timeout saat memanggil $method()',
        );
      },
    );
  }

  void _handleCallResult(dynamic rawArgs) {
    if (rawArgs is! Map) return;
    final callId = (rawArgs['callId'] as num?)?.toInt();
    if (callId == null) return;
    final completer = _pendingCalls.remove(callId);
    if (completer == null || completer.isCompleted) return;

    if (rawArgs['ok'] == true) {
      completer.complete(rawArgs['data']);
    } else {
      completer.completeError(
        StateError(rawArgs['error']?.toString() ?? 'Unknown JS extension error'),
      );
    }
  }

  Future<void> _handleHttpMessage(dynamic rawArgs) async {
    if (rawArgs is! Map) return;
    final reqId = (rawArgs['id'] as num?)?.toInt();
    if (reqId == null) return;

    final method = (rawArgs['method'] ?? 'GET').toString().toUpperCase();
    final url = (rawArgs['url'] ?? '').toString().trim();
    final headersRaw = rawArgs['headers'];
    final headers = <String, dynamic>{};
    if (headersRaw is Map) {
      headersRaw.forEach((k, v) {
        if (v != null) headers[k.toString()] = v.toString();
      });
    }
    final body = rawArgs['body'];

    Map<String, dynamic> responsePayload;
    try {
      // Validate initial URL and every redirect hop against SSRF (blocks localhost/Suwayomi/LAN/metadata)
      var currentUri = SecurityGuard.validateExternalExtensionUrl(url);
      late Response<String> resp;
      var currentMethod = method;
      var currentBody = body;

      for (var hop = 0; hop <= 5; hop++) {
        resp = await _dio.request<String>(
          currentUri.toString(),
          data: currentBody,
          options: Options(
            method: currentMethod,
            headers: headers.isEmpty ? null : headers,
            responseType: ResponseType.plain,
            followRedirects: false,
            validateStatus: (_) => true,
          ),
        );
        final code = resp.statusCode ?? 0;
        final loc = resp.headers.value('location');
        if (code >= 300 && code < 400 && loc != null && loc.isNotEmpty) {
          if (hop == 5) {
            throw const SecurityException('Terlalu banyak redirect');
          }
          currentUri = SecurityGuard.validateExternalExtensionUrl(
            currentUri.resolve(loc).toString(),
          );
          if (code == 301 || code == 302 || code == 303) {
            currentMethod = 'GET';
            currentBody = null;
          }
          continue;
        }
        break;
      }

      const maxBodyChars = 15 * 1024 * 1024;
      final bodyText = resp.data ?? '';
      if (bodyText.length > maxBodyChars) {
        throw const SecurityException('Ukuran respons melebihi batas aman (15 MB)');
      }

      final respHeaders = <String, String>{};
      resp.headers.forEach((k, vals) {
        respHeaders[k.toLowerCase()] = vals.join(', ');
      });
      responsePayload = {
        'ok': true,
        'statusCode': resp.statusCode ?? 0,
        'body': bodyText,
        'headers': respHeaders,
        'url': currentUri.toString(),
      };
    } catch (e) {
      responsePayload = {
        'ok': false,
        'error': e.toString(),
      };
    }

    final rt = _runtime;
    if (rt != null) {
      rt.evaluate('__kf_http_done($reqId, ${jsonEncode(responsePayload)});');
      rt.executePendingJob();
    }
  }

  String _handleDomMessage(dynamic rawArgs) {
    if (rawArgs is! Map) return 'null';
    final op = rawArgs['op']?.toString() ?? '';

    try {
      switch (op) {
        case 'parse':
          final htmlStr = rawArgs['html']?.toString() ?? '';
          final doc = html_parser.parse(htmlStr);
          final handleId = _storeNode(doc);
          return jsonEncode({'id': handleId});

        case 'select':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final selector = rawArgs['selector']?.toString() ?? '';
          final found = _queryAll(node, selector);
          final ids = found.map(_storeNode).toList();
          return jsonEncode({'ids': ids});

        case 'selectFirst':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final selector = rawArgs['selector']?.toString() ?? '';
          final found = _queryAll(node, selector);
          return jsonEncode({
            'id': found.isNotEmpty ? _storeNode(found.first) : null,
          });

        case 'text':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          return jsonEncode({'v': node?.text ?? ''});

        case 'innerHtml':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final v = node is dom.Element
              ? node.innerHtml
              : (node is dom.Document ? (node.body?.innerHtml ?? '') : '');
          return jsonEncode({'v': v});

        case 'outerHtml':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final v = node is dom.Element
              ? node.outerHtml
              : (node is dom.Document ? node.outerHtml : '');
          return jsonEncode({'v': v});

        case 'attr':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final attrName = rawArgs['name']?.toString() ?? '';
          final v = node is dom.Element ? (node.attributes[attrName] ?? '') : '';
          return jsonEncode({'v': v});

        case 'className':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final v = node is dom.Element ? node.className : '';
          return jsonEncode({'v': v});

        case 'idAttr':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final v = node is dom.Element ? node.id : '';
          return jsonEncode({'v': v});

        case 'localName':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final v = node is dom.Element ? (node.localName ?? '') : '';
          return jsonEncode({'v': v});

        case 'getHref':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          String v = '';
          if (node is dom.Element) {
            v = node.attributes['href'] ??
                node.querySelector('a')?.attributes['href'] ??
                '';
          }
          return jsonEncode({'v': v});

        case 'getSrc':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          String v = '';
          if (node is dom.Element) {
            final target = node.localName == 'img'
                ? node
                : (node.querySelector('img') ?? node);
            for (final key in const [
              'data-src',
              'data-lazy-src',
              'data-original',
              'data-cfsrc',
              'src',
            ]) {
              final cand = (target.attributes[key] ?? '').trim();
              if (cand.isNotEmpty && !cand.startsWith('data:image/svg')) {
                v = cand;
                break;
              }
            }
          }
          return jsonEncode({'v': v});

        case 'children':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final list = node is dom.Element
              ? node.children
              : (node is dom.Document ? node.children : const <dom.Element>[]);
          return jsonEncode({'ids': list.map(_storeNode).toList()});

        case 'parent':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final parent = node?.parent;
          return jsonEncode({
            'id': parent != null ? _storeNode(parent) : null,
          });

        case 'nextSibling':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final next = node is dom.Element ? node.nextElementSibling : null;
          return jsonEncode({'id': next != null ? _storeNode(next) : null});

        case 'prevSibling':
          final node = _domNodes[(rawArgs['id'] as num?)?.toInt()];
          final prev = node is dom.Element ? node.previousElementSibling : null;
          return jsonEncode({'id': prev != null ? _storeNode(prev) : null});

        default:
          return jsonEncode({'v': ''});
      }
    } catch (_) {
      return jsonEncode({'v': '', 'ids': const [], 'id': null});
    }
  }

  int _storeNode(dom.Node node) {
    final id = _nextDomId++;
    _domNodes[id] = node;
    return id;
  }

  List<dom.Element> _queryAll(dom.Node? node, String selector) {
    if (node == null || selector.trim().isEmpty) return const [];
    final trimmed = selector.trim();

    // Support jQuery-style `:contains("...")` used in some Mangayomi JS scripts
    final containsMatch =
        RegExp(r'^(.*?):contains\(["\x27]?(.*?)["\x27]?\)$').firstMatch(trimmed);
    if (containsMatch != null) {
      final baseSel = containsMatch.group(1)!.trim();
      final needle = containsMatch.group(2)!.toLowerCase();
      final candidates = _rawQueryAll(node, baseSel.isEmpty ? '*' : baseSel);
      return candidates
          .where((el) => el.text.toLowerCase().contains(needle))
          .toList();
    }

    return _rawQueryAll(node, trimmed);
  }

  List<dom.Element> _rawQueryAll(dom.Node node, String selector) {
    try {
      if (node is dom.Document) return node.querySelectorAll(selector);
      if (node is dom.Element) return node.querySelectorAll(selector);
    } catch (_) {}
    return const [];
  }

  String _resolveUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (baseUrl.isEmpty) return trimmed;
    try {
      return Uri.parse('$baseUrl/').resolve(trimmed).toString();
    } catch (_) {
      return trimmed;
    }
  }

  // ==================== MangaSource IMPLEMENTATION ====================

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    final res = await _invokeMethod('getPopular', [page]);
    return _parsePagedResult(res);
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    final res = await _invokeMethod('getLatestUpdates', [page]);
    return _parsePagedResult(res);
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    final res = await _invokeMethod('search', [query.trim(), page, const []]);
    return _parsePagedResult(res);
  }

  PagedMangaResult _parsePagedResult(dynamic raw) {
    if (raw is! Map) return const PagedMangaResult(items: []);
    final list = (raw['list'] as List?) ?? const [];
    final hasNext = raw['hasNextPage'] == true;
    final items = <Manga>[];

    for (final entry in list) {
      if (entry is! Map) continue;
      final link = (entry['link'] ?? entry['url'] ?? '').toString().trim();
      if (link.isEmpty) continue;
      final title = MangaMetadataParser.repairMojibake(
        (entry['name'] ?? entry['title'] ?? link).toString().trim(),
      );
      final cover = _resolveUrl(
        (entry['imageUrl'] ?? entry['cover'] ?? '').toString(),
      );
      items.add(
        Manga(
          id: Manga.buildId(id, link),
          sourceId: id,
          url: link,
          title: title,
          thumbnailUrl: cover,
        ),
      );
    }
    return PagedMangaResult(items: items, hasNextPage: hasNext);
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final raw = await _invokeMethod('getDetail', [manga.url]);
    if (raw is! Map) return manga;

    final title = MangaMetadataParser.repairMojibake(
      (raw['name'] ?? '').toString().trim(),
    );
    final desc = MangaMetadataParser.repairMojibake(
      (raw['description'] ?? '').toString().trim(),
    );
    final author = MangaMetadataParser.repairMojibake(
      (raw['author'] ?? '').toString().trim(),
    );
    final artist = MangaMetadataParser.repairMojibake(
      (raw['artist'] ?? '').toString().trim(),
    );
    final cover = _resolveUrl((raw['imageUrl'] ?? '').toString());
    final rawGenres = raw['genre'] ?? raw['genres'];
    final genres = rawGenres is List
        ? rawGenres.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : manga.genres;

    final status = _parseMangayomiStatus(raw['status']);

    // Cache chapters returned alongside details so fetchChapters avoids a 2nd request
    final rawChapters = raw['chapters'];
    if (rawChapters is List) {
      _cachedChaptersByUrl[manga.url] = _parseChapters(
        manga.id,
        rawChapters,
        mangaTitle: title.isNotEmpty ? title : manga.title,
      );
    }

    return manga.copyWith(
      title: title.isNotEmpty ? title : manga.title,
      description: desc.isNotEmpty ? desc : manga.description,
      author: author.isNotEmpty ? author : manga.author,
      artist: artist.isNotEmpty ? artist : manga.artist,
      thumbnailUrl: cover.isNotEmpty ? cover : manga.thumbnailUrl,
      genres: genres,
      status: status != MangaStatus.unknown ? status : manga.status,
    );
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final cached = _cachedChaptersByUrl.remove(manga.url);
    if (cached != null) return cached;

    final raw = await _invokeMethod('getDetail', [manga.url]);
    if (raw is! Map) return const [];
    final rawChapters = raw['chapters'];
    if (rawChapters is! List) return const [];
    return _parseChapters(manga.id, rawChapters, mangaTitle: manga.title);
  }

  List<Chapter> _parseChapters(
    String mangaId,
    List<dynamic> rawChapters, {
    required String mangaTitle,
  }) {
    final result = <Chapter>[];

    for (final entry in rawChapters) {
      if (entry is! Map) continue;
      final chUrl = (entry['url'] ?? entry['link'] ?? '').toString().trim();
      if (chUrl.isEmpty) continue;
      final chName = (entry['name'] ?? 'Chapter').toString().trim();
      final scanlator = (entry['scanlator'] ?? '').toString().trim();
      final dateRaw = entry['dateUpload'];
      final uploadedAt = int.tryParse(dateRaw?.toString() ?? '') ?? 0;

      result.add(
        Chapter(
          id: Chapter.buildId(mangaId, chUrl),
          mangaId: mangaId,
          url: chUrl,
          name: chName,
          chapterNumber: -1.0,
          scanlator: scanlator,
          uploadedAt: uploadedAt,
        ),
      );
    }
    return ChapterOrdering.normalizeFetchedChapters(
      result,
      mangaTitle: mangaTitle,
    );
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    final raw = await _invokeMethod('getPageList', [chapter.url]);
    if (raw is! List) return const [];

    final pages = <PageItem>[];
    for (final entry in raw) {
      String imgUrl = '';
      Map<String, String> headers = Map<String, String>.from(defaultHeaders);

      if (entry is String) {
        imgUrl = _resolveUrl(entry);
      } else if (entry is Map) {
        imgUrl = _resolveUrl((entry['url'] ?? entry['imageUrl'] ?? '').toString());
        if (entry['headers'] is Map) {
          (entry['headers'] as Map).forEach((k, v) {
            if (v != null) headers[k.toString()] = v.toString();
          });
        }
      }
      if (imgUrl.isEmpty) continue;
      pages.add(
        PageItem(
          index: pages.length,
          imageUrl: imgUrl,
          headers: headers,
        ),
      );
    }
    return pages;
  }

  MangaStatus _parseMangayomiStatus(dynamic raw) {
    if (raw is num) {
      switch (raw.toInt()) {
        case 0:
          return MangaStatus.ongoing;
        case 1:
          return MangaStatus.completed;
        case 2:
          return MangaStatus.hiatus;
        case 3:
          return MangaStatus.cancelled;
        default:
          return MangaStatus.unknown;
      }
    }
    return MangaStatus.fromString(raw?.toString());
  }

  @override
  void dispose() {
    for (final completer in _pendingCalls.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Runtime JS "${manifest.name}" telah ditutup'),
        );
      }
    }
    _pendingCalls.clear();
    _runtime?.dispose();
    _runtime = null;
    _initialized = false;
    _domNodes.clear();
  }
}

const String _jsPrelude = r'''
// ==================== Lxvoid Aksara Mangayomi JS Bridge ====================
globalThis.__kf_http_pending = {};
globalThis.__kf_http_seq = 1;
globalThis.__kf_prefs_store = {};

function __kf_dom(payload) {
  var raw = sendMessage('_kf_dom', JSON.stringify(payload));
  if (!raw || raw === 'null') return {};
  try { return JSON.parse(raw); } catch (_) { return {}; }
}

function __kf_http_done(id, payload) {
  var cb = globalThis.__kf_http_pending[id];
  if (!cb) return;
  delete globalThis.__kf_http_pending[id];
  if (payload && payload.ok) {
    cb.resolve({
      statusCode: payload.statusCode || 0,
      body: payload.body || '',
      headers: payload.headers || {},
      request: { url: payload.url || cb.url }
    });
  } else {
    cb.reject(new Error((payload && payload.error) || 'HTTP request failed'));
  }
}

class Client {
  constructor(options) {
    this._options = options || {};
  }
  _req(method, url, headersOrOpts, body) {
    var headers = {};
    var reqBody = body;
    if (headersOrOpts && typeof headersOrOpts === 'object') {
      if (headersOrOpts.headers && typeof headersOrOpts.headers === 'object' && Object.keys(headersOrOpts).length <= 3) {
        headers = headersOrOpts.headers;
        if (headersOrOpts.body !== undefined) reqBody = headersOrOpts.body;
      } else {
        headers = headersOrOpts;
      }
    }
    return new Promise(function(resolve, reject) {
      var id = globalThis.__kf_http_seq++;
      globalThis.__kf_http_pending[id] = { resolve: resolve, reject: reject, url: url };
      sendMessage('_kf_http', JSON.stringify({
        id: id,
        method: method,
        url: String(url || ''),
        headers: headers,
        body: reqBody === undefined ? null : reqBody
      }));
    });
  }
  get(url, headers) { return this._req('GET', url, headers, null); }
  post(url, headers, body) { return this._req('POST', url, headers, body); }
  put(url, headers, body) { return this._req('PUT', url, headers, body); }
  delete(url, headers, body) { return this._req('DELETE', url, headers, body); }
  patch(url, headers, body) { return this._req('PATCH', url, headers, body); }
  head(url, headers) { return this._req('HEAD', url, headers, null); }
}

class Element {
  constructor(id) {
    this._id = id;
  }
  select(selector) {
    if (!this._id) return [];
    var r = __kf_dom({ op: 'select', id: this._id, selector: String(selector || '') });
    return (r.ids || []).map(function(i) { return new Element(i); });
  }
  selectFirst(selector) {
    if (!this._id) return null;
    var r = __kf_dom({ op: 'selectFirst', id: this._id, selector: String(selector || '') });
    return r.id ? new Element(r.id) : null;
  }
  get text() {
    if (!this._id) return '';
    return __kf_dom({ op: 'text', id: this._id }).v || '';
  }
  get innerHtml() {
    if (!this._id) return '';
    return __kf_dom({ op: 'innerHtml', id: this._id }).v || '';
  }
  get outerHtml() {
    if (!this._id) return '';
    return __kf_dom({ op: 'outerHtml', id: this._id }).v || '';
  }
  get className() {
    if (!this._id) return '';
    return __kf_dom({ op: 'className', id: this._id }).v || '';
  }
  get id() {
    if (!this._id) return '';
    return __kf_dom({ op: 'idAttr', id: this._id }).v || '';
  }
  get localName() {
    if (!this._id) return '';
    return __kf_dom({ op: 'localName', id: this._id }).v || '';
  }
  attr(name) {
    if (!this._id) return '';
    return __kf_dom({ op: 'attr', id: this._id, name: String(name || '') }).v || '';
  }
  hasAttr(name) {
    return this.attr(name).length > 0;
  }
  get getHref() {
    if (!this._id) return '';
    return __kf_dom({ op: 'getHref', id: this._id }).v || '';
  }
  get getSrc() {
    if (!this._id) return '';
    return __kf_dom({ op: 'getSrc', id: this._id }).v || '';
  }
  get children() {
    if (!this._id) return [];
    var r = __kf_dom({ op: 'children', id: this._id });
    return (r.ids || []).map(function(i) { return new Element(i); });
  }
  get parent() {
    if (!this._id) return null;
    var r = __kf_dom({ op: 'parent', id: this._id });
    return r.id ? new Element(r.id) : null;
  }
  get nextElementSibling() {
    if (!this._id) return null;
    var r = __kf_dom({ op: 'nextSibling', id: this._id });
    return r.id ? new Element(r.id) : null;
  }
  get previousElementSibling() {
    if (!this._id) return null;
    var r = __kf_dom({ op: 'prevSibling', id: this._id });
    return r.id ? new Element(r.id) : null;
  }
  getElementsByTagName(tag) { return this.select(tag); }
  getElementsByClassName(cls) { return this.select('.' + String(cls).trim().split(/\s+/).join('.')); }
  getElementById(id) { return this.selectFirst('#' + id); }
  xpath(expr) { return []; }
  xpathFirst(expr) { return ''; }
}

class Document extends Element {
  constructor(html) {
    var r = __kf_dom({ op: 'parse', html: String(html || '') });
    super(r.id || 0);
  }
  get body() { return this.selectFirst('body') || this; }
}

class SharedPreferences {
  get(key) {
    var v = globalThis.__kf_prefs_store[key];
    return v === undefined ? '' : v;
  }
  getString(key, def) {
    var v = globalThis.__kf_prefs_store[key];
    return v === undefined ? (def || '') : String(v);
  }
}

class MProvider {
  constructor() {
    this.source = globalThis.__kf_source || {};
  }
  get supportsLatest() { return true; }
  getHeaders(url) { return {}; }
  getFilterList() { return []; }
  getSourcePreferences() { return []; }
}

function __kf_initPrefsFromExtension() {
  try {
    var ext = globalThis.__kf_ext;
    if (!ext || typeof ext.getSourcePreferences !== 'function') return;
    var prefs = ext.getSourcePreferences() || [];
    for (var i = 0; i < prefs.length; i++) {
      var p = prefs[i];
      if (!p || !p.key) continue;
      if (p.editTextPreference && p.editTextPreference.value !== undefined) {
        globalThis.__kf_prefs_store[p.key] = String(p.editTextPreference.value);
      } else if (p.listPreference) {
        var idx = p.listPreference.valueIndex || 0;
        var vals = p.listPreference.entryValues || [];
        globalThis.__kf_prefs_store[p.key] = vals[idx] !== undefined ? String(vals[idx]) : '';
      } else if (p.switchPreferenceCompat && p.switchPreferenceCompat.value !== undefined) {
        globalThis.__kf_prefs_store[p.key] = Boolean(p.switchPreferenceCompat.value);
      } else if (p.checkBoxPreference && p.checkBoxPreference.value !== undefined) {
        globalThis.__kf_prefs_store[p.key] = Boolean(p.checkBoxPreference.value);
      } else if (p.multiSelectListPreference) {
        globalThis.__kf_prefs_store[p.key] = p.multiSelectListPreference.values || [];
      }
    }
  } catch (_) {}
}

// String helper extensions widely used in Mangayomi JS scripts
String.prototype.substringBefore = function(delimiter) {
  var idx = this.indexOf(delimiter);
  return idx === -1 ? String(this) : this.substring(0, idx);
};
String.prototype.substringAfter = function(delimiter) {
  var idx = this.indexOf(delimiter);
  return idx === -1 ? String(this) : this.substring(idx + delimiter.length);
};
String.prototype.substringBeforeLast = function(delimiter) {
  var idx = this.lastIndexOf(delimiter);
  return idx === -1 ? String(this) : this.substring(0, idx);
};
String.prototype.substringAfterLast = function(delimiter) {
  var idx = this.lastIndexOf(delimiter);
  return idx === -1 ? String(this) : this.substring(idx + delimiter.length);
};
String.prototype.substringBetween = function(left, right) {
  var s = this.substringAfter(left);
  return s.substringBefore(right);
};

function parseDates(dates, format, locale) {
  return (dates || []).map(function(d) {
    var t = Date.parse(String(d || ''));
    return isNaN(t) ? String(Date.now()) : String(t);
  });
}

function unpackJs(packed) {
  try {
    var m = /eval\(function\(p,a,c,k,e,[dr]\)\{[\s\S]*?\}\('([\s\S]*?)',(\d+),(\d+),'([\s\S]*?)'\.split\('\|'\)/.exec(String(packed || ''));
    if (!m) return String(packed || '');
    var p = m[1], a = parseInt(m[2], 10), c = parseInt(m[3], 10), k = m[4].split('|');
    var e = function(c2) {
      return (c2 < a ? '' : e(parseInt(c2 / a, 10))) + ((c2 = c2 % a) > 35 ? String.fromCharCode(c2 + 29) : c2.toString(36));
    };
    while (c--) {
      if (k[c]) p = p.replace(new RegExp('\\b' + e(c) + '\\b', 'g'), k[c]);
    }
    return p;
  } catch (_) {
    return String(packed || '');
  }
}

// Base64 polyfills
if (typeof btoa === 'undefined') {
  globalThis.btoa = function(str) {
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
    var output = '';
    for (var block = 0, charCode, i = 0, map = chars; str.charAt(i | 0) || (map = '=', i % 1); output += map.charAt(63 & block >> 8 - i % 1 * 8)) {
      charCode = str.charCodeAt(i += 3 / 4);
      block = block << 8 | charCode;
    }
    return output;
  };
}
if (typeof atob === 'undefined') {
  globalThis.atob = function(input) {
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
    var str = String(input).replace(/=+$/, '');
    var output = '';
    for (var bc = 0, bs = 0, buffer, i = 0; buffer = str.charAt(i++); ~buffer && (bs = bc % 4 ? bs * 64 + buffer : buffer, bc++ % 4) ? output += String.fromCharCode(255 & bs >> (-2 * bc & 6)) : 0) {
      buffer = chars.indexOf(buffer);
    }
    return output;
  };
}

function __kf_invoke(callId, method, args) {
  Promise.resolve()
    .then(function() {
      var ext = globalThis.__kf_ext;
      if (!ext || typeof ext[method] !== 'function') {
        if (method === 'getLatestUpdates' && ext && typeof ext.getPopular === 'function') {
          return ext.getPopular.apply(ext, args || []);
        }
        throw new Error('Method ' + method + ' tidak tersedia pada ekstensi ini');
      }
      return ext[method].apply(ext, args || []);
    })
    .then(function(data) {
      sendMessage('_kf_result', JSON.stringify({ callId: callId, ok: true, data: data === undefined ? null : data }));
    })
    .catch(function(err) {
      var msg = (err && (err.message || err.stack)) ? String(err.message || err.stack) : String(err);
      sendMessage('_kf_result', JSON.stringify({ callId: callId, ok: false, error: msg }));
    });
}
''';
