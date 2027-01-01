import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'http_service.dart';

/// Taxonomy namespace supported by Hitomi-style tag autocomplete & pickers.
enum SourceTagNamespace {
  group('group'),
  artist('artist'),
  series('series'),
  character('character'),
  male('male'),
  female('female'),
  tag('tag'),
  global('global');

  const SourceTagNamespace(this.apiArea);

  /// Path segment used by `https://tagindex.hitomi.la/<apiArea>[/...].json`.
  final String apiArea;
}

/// A single tag/artist/group/series/character suggestion entry.
class SourceTagSuggestion {
  const SourceTagSuggestion({
    required this.value,
    required this.namespace,
    this.count,
  });

  final String value;
  final String namespace;
  final int? count;

  String get normalizedKey => value.trim().toLowerCase();

  String get formattedCount {
    final c = count;
    if (c == null || c <= 0) return '';
    if (c >= 1000000) {
      return '${(c / 1000000).toStringAsFixed(1)}M';
    }
    if (c >= 10000) {
      return '${(c / 1000).round()}K';
    }
    if (c >= 1000) {
      return '${(c / 1000).toStringAsFixed(1)}K';
    }
    return '$c';
  }
}

/// One parsed tag token inside a comma-separated filter text field
/// (e.g. `big breasts, -rape, pregnant`).
class CommaTagToken {
  const CommaTagToken({
    required this.value,
    this.excluded = false,
  });

  final String value;
  final bool excluded;

  String get normalizedKey => value.trim().toLowerCase();

  String format() => excluded ? '-$value' : value;

  CommaTagToken copyWith({String? value, bool? excluded}) => CommaTagToken(
        value: value ?? this.value,
        excluded: excluded ?? this.excluded,
      );

  /// Parses a comma-separated tag field into deduplicated [CommaTagToken]s.
  static List<CommaTagToken> parseAll(String raw) {
    if (raw.trim().isEmpty) return <CommaTagToken>[];
    final out = <CommaTagToken>[];
    final seen = <String>{};
    for (final part in raw.split(',')) {
      var trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      var excluded = false;
      if (trimmed.startsWith('-')) {
        excluded = true;
        trimmed = trimmed.substring(1).trim();
      }
      if (trimmed.isEmpty) continue;
      final key = trimmed.toLowerCase();
      if (seen.add(key)) {
        out.add(CommaTagToken(value: trimmed, excluded: excluded));
      }
    }
    return out;
  }

  /// Formats [tokens] back into the exact comma-separated syntax expected by
  /// Hitomi (`tag1, -excluded, tag2`).
  static String formatAll(List<CommaTagToken> tokens) {
    return tokens
        .where((t) => t.value.trim().isNotEmpty)
        .map((t) => t.format())
        .join(', ');
  }
}

class _SuggestionCacheEntry {
  const _SuggestionCacheEntry(this.items, this.expiresAt);
  final List<SourceTagSuggestion> items;
  final DateTime expiresAt;

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}

/// Provides live autocomplete & popular tag lists for Hitomi-style text filter
/// fields (`Groups`, `Artists`, `Series`, `Characters`, `Male Tags`,
/// `Female Tags`, `Tags`), backed by Hitomi's official lightweight
/// `tagindex.hitomi.la` JSON index over the app's built-in DoH stack, plus
/// in-memory caching and offline/local fallbacks.
class SourceTagSuggestionService {
  SourceTagSuggestionService._();
  static final SourceTagSuggestionService instance =
      SourceTagSuggestionService._();

  static const String _tagIndexBase = 'https://tagindex.hitomi.la';
  static const int _maxCacheEntries = 320;
  static const Duration _cacheTtl = Duration(minutes: 30);

  final Map<String, _SuggestionCacheEntry> _cache = {};
  final Map<String, Future<List<SourceTagSuggestion>>> _inFlight = {};

  /// Optional test hook to stub network JSON fetches without real HTTP calls.
  @visibleForTesting
  Future<List<SourceTagSuggestion>> Function(Uri uri)? debugFetcherOverride;

  @visibleForTesting
  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Returns `true` when [sourceName] or [sourceBaseUrl] belongs to Hitomi.
  static bool isHitomiSource({
    required String sourceName,
    String sourceBaseUrl = '',
  }) {
    final lowerName = sourceName.trim().toLowerCase();
    final lowerUrl = sourceBaseUrl.trim().toLowerCase();
    return lowerUrl.contains('hitomi.la') || lowerName.contains('hitomi');
  }

  /// Maps a [TextSourceFilter]'s label to a taxonomy [SourceTagNamespace], or
  /// returns `null` if the field is not a tag/taxonomy field (e.g. "Year" or
  /// generic "Name").
  static SourceTagNamespace? detectNamespace(
    String filterName, {
    required bool hitomiSource,
  }) {
    final lower = filterName.trim().toLowerCase();
    if (lower.isEmpty) return null;
    if (lower.contains('female')) return SourceTagNamespace.female;
    if (lower.contains('male') && !lower.contains('female')) {
      return SourceTagNamespace.male;
    }
    if (lower.contains('group') || lower.contains('circle')) {
      return SourceTagNamespace.group;
    }
    if (lower.contains('artist') ||
        (hitomiSource && lower.contains('author'))) {
      return SourceTagNamespace.artist;
    }
    if (lower.contains('series') || lower.contains('parod')) {
      return SourceTagNamespace.series;
    }
    if (lower.contains('character') || lower.contains('karakter')) {
      return SourceTagNamespace.character;
    }
    if (lower.contains('tag') || (hitomiSource && lower.contains('genre'))) {
      return SourceTagNamespace.tag;
    }
    return null;
  }

  /// Encodes a single query character using Hitomi's official `search.js`
  /// `encode_search_query_for_url` rules.
  static String encodeCharForTagIndex(String ch) {
    switch (ch) {
      case ' ':
        return '_';
      case '/':
        return 'slash';
      case '.':
        return 'dot';
      default:
        return Uri.encodeComponent(ch);
    }
  }

  /// Builds the exact `tagindex.hitomi.la` JSON endpoint for [namespace] and
  /// [rawQuery].
  static Uri buildTagIndexUri(
    SourceTagNamespace namespace,
    String rawQuery,
  ) {
    var cleaned = rawQuery
        .trim()
        .toLowerCase()
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.startsWith('-')) {
      cleaned = cleaned.substring(1).trim();
    }
    if (cleaned.length > 24) {
      cleaned = cleaned.substring(0, 24).trim();
    }

    if (cleaned.isEmpty) {
      return Uri.parse('$_tagIndexBase/${namespace.apiArea}.json');
    }

    final segments = cleaned.runes
        .map((r) => encodeCharForTagIndex(String.fromCharCode(r)))
        .where((s) => s.isNotEmpty)
        .join('/');
    return Uri.parse('$_tagIndexBase/${namespace.apiArea}/$segments.json');
  }

  /// Fetches live suggestions for [namespace] + [query], merging with local
  /// known tags and curated offline fallbacks when network is unavailable or
  /// empty.
  Future<List<SourceTagSuggestion>> fetchSuggestions({
    required SourceTagNamespace namespace,
    required String query,
    required bool useHitomiTagIndex,
    List<String> localTags = const [],
    bool includeCuratedOnEmpty = false,
  }) async {
    var cleaned = query
        .trim()
        .toLowerCase()
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.startsWith('-')) {
      cleaned = cleaned.substring(1).trim();
    }

    final merged = <String, SourceTagSuggestion>{};

    void addAll(Iterable<SourceTagSuggestion> items) {
      for (final item in items) {
        final key = item.normalizedKey;
        if (key.isEmpty) continue;
        final existing = merged[key];
        if (existing == null ||
            ((item.count ?? 0) > (existing.count ?? 0))) {
          merged[key] = item;
        }
      }
    }

    if (useHitomiTagIndex) {
      final live = await _fetchHitomiWithFallback(namespace, cleaned);
      addAll(live);
    }

    // Merge matching local tags observed from this source.
    if (localTags.isNotEmpty) {
      final localSuggestions = _filterLocalTags(
        localTags,
        namespace: namespace,
        query: cleaned,
      );
      addAll(localSuggestions);
    }

    // On empty query (or when browsing popular / offline fallback), enrich with
    // curated popular tags for that exact Hitomi category so users can always
    // tap popular choices immediately without typing.
    if (useHitomiTagIndex &&
        (includeCuratedOnEmpty || merged.length < 12)) {
      final curated = curatedPopularFor(namespace);
      final filteredCurated = cleaned.isEmpty
          ? curated
          : curated
              .where((t) => t.value.toLowerCase().contains(cleaned))
              .toList();
      addAll(filteredCurated);
    }

    final result = merged.values.toList();
    result.sort((a, b) {
      if (cleaned.isNotEmpty) {
        final aExact = a.normalizedKey == cleaned ? 0 : 1;
        final bExact = b.normalizedKey == cleaned ? 0 : 1;
        if (aExact != bExact) return aExact - bExact;

        final aStarts = a.normalizedKey.startsWith(cleaned) ? 0 : 1;
        final bStarts = b.normalizedKey.startsWith(cleaned) ? 0 : 1;
        if (aStarts != bStarts) return aStarts - bStarts;
      }
      final countCmp = (b.count ?? -1).compareTo(a.count ?? -1);
      if (countCmp != 0) return countCmp;
      return a.normalizedKey.compareTo(b.normalizedKey);
    });
    return result;
  }

  /// Fetches a richer A–Z list for the visual tag browser dialog: loads the
  /// live `<area>/<letter>.json` bucket and combines it with matching local &
  /// curated items, prioritising tags that start with [letter].
  Future<List<SourceTagSuggestion>> fetchByLetter({
    required SourceTagNamespace namespace,
    required String letter,
    required bool useHitomiTagIndex,
    List<String> localTags = const [],
  }) async {
    final l = letter.trim().toLowerCase();
    if (l.isEmpty) {
      return fetchSuggestions(
        namespace: namespace,
        query: '',
        useHitomiTagIndex: useHitomiTagIndex,
        localTags: localTags,
        includeCuratedOnEmpty: true,
      );
    }

    final items = await fetchSuggestions(
      namespace: namespace,
      query: l,
      useHitomiTagIndex: useHitomiTagIndex,
      localTags: localTags,
      includeCuratedOnEmpty: true,
    );

    // Put items that start with the selected letter first, then contains.
    items.sort((a, b) {
      final aStarts = a.normalizedKey.startsWith(l) ? 0 : 1;
      final bStarts = b.normalizedKey.startsWith(l) ? 0 : 1;
      if (aStarts != bStarts) return aStarts - bStarts;
      final countCmp = (b.count ?? -1).compareTo(a.count ?? -1);
      if (countCmp != 0) return countCmp;
      return a.normalizedKey.compareTo(b.normalizedKey);
    });
    return items;
  }

  Future<List<SourceTagSuggestion>> _fetchHitomiWithFallback(
    SourceTagNamespace namespace,
    String cleanedQuery,
  ) async {
    final uri = buildTagIndexUri(namespace, cleanedQuery);
    final exact = await _fetchTagIndexUri(uri);
    if (exact.isNotEmpty || cleanedQuery.length <= 2) {
      return exact;
    }

    // If a longer prefix returned 404 (e.g. slight extra typing or less common
    // tail), step back up to 3 characters and filter locally.
    for (var back = 1; back <= 3; back++) {
      final subLen = cleanedQuery.length - back;
      if (subLen < 2) break;
      final prefix = cleanedQuery.substring(0, subLen).trimRight();
      if (prefix.isEmpty) break;
      final fallbackUri = buildTagIndexUri(namespace, prefix);
      final candidates = await _fetchTagIndexUri(fallbackUri);
      if (candidates.isNotEmpty) {
        final filtered = candidates
            .where((s) => s.normalizedKey.contains(cleanedQuery))
            .toList();
        if (filtered.isNotEmpty) return filtered;
      }
    }
    return const [];
  }

  Future<List<SourceTagSuggestion>> _fetchTagIndexUri(Uri uri) {
    final key = uri.toString();
    final cached = _cache[key];
    if (cached != null && !cached.isExpired) {
      return Future.value(cached.items);
    }

    return _inFlight.putIfAbsent(key, () async {
      try {
        final override = debugFetcherOverride;
        final List<SourceTagSuggestion> items;
        if (override != null) {
          items = await override(uri);
        } else {
          items = await _httpFetchTagIndex(uri);
        }
        _putCache(
          key,
          _SuggestionCacheEntry(items, DateTime.now().add(_cacheTtl)),
        );
        return items;
      } catch (_) {
        return const [];
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  Future<List<SourceTagSuggestion>> _httpFetchTagIndex(Uri uri) async {
    try {
      final resp = await HttpService.instance.dio.get<dynamic>(
        uri.toString(),
        options: Options(
          responseType: ResponseType.plain,
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
          headers: const {
            'Referer': 'https://hitomi.la/',
            'Origin': 'https://hitomi.la',
            'Accept': 'application/json, text/plain, */*',
          },
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null) return const [];
      final raw = resp.data.toString().trim();
      if (raw.isEmpty || !raw.startsWith('[')) return const [];
      return parseTagIndexJson(raw);
    } catch (_) {
      return const [];
    }
  }

  /// Parses Hitomi's official `tagindex` JSON array:
  /// `[["sole female", 502039, "female"], ["big breasts", 487986, "female"]]`.
  static List<SourceTagSuggestion> parseTagIndexJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) return const [];
    final out = <SourceTagSuggestion>[];
    for (final entry in decoded) {
      if (entry is! List || entry.isEmpty) continue;
      final value = entry[0]?.toString().trim() ?? '';
      if (value.isEmpty) continue;
      final count = entry.length > 1 && entry[1] is num
          ? (entry[1] as num).toInt()
          : null;
      final ns = entry.length > 2 ? entry[2]?.toString().trim() ?? '' : '';
      out.add(SourceTagSuggestion(value: value, namespace: ns, count: count));
    }
    return out;
  }

  void _putCache(String key, _SuggestionCacheEntry entry) {
    if (_cache.length >= _maxCacheEntries) {
      _cache.removeWhere((_, v) => v.isExpired);
      if (_cache.length >= _maxCacheEntries && _cache.isNotEmpty) {
        _cache.remove(_cache.keys.first);
      }
    }
    _cache[key] = entry;
  }

  static List<SourceTagSuggestion> _filterLocalTags(
    List<String> localTags, {
    required SourceTagNamespace namespace,
    required String query,
  }) {
    final out = <SourceTagSuggestion>[];
    for (final raw in localTags) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      final isFemale = t.contains('♀');
      final isMale = t.contains('♂');
      final clean = t.replaceAll(RegExp(r'[♀♂]'), '').trim();
      if (clean.isEmpty) continue;

      // Match gender markers when browsing female/male/tag namespaces.
      if (namespace == SourceTagNamespace.female && isMale) continue;
      if (namespace == SourceTagNamespace.male && isFemale) continue;
      if (namespace == SourceTagNamespace.tag && (isFemale || isMale)) continue;
      if (namespace == SourceTagNamespace.artist ||
          namespace == SourceTagNamespace.group ||
          namespace == SourceTagNamespace.series ||
          namespace == SourceTagNamespace.character) {
        continue;
      }

      if (query.isEmpty || clean.toLowerCase().contains(query)) {
        out.add(
          SourceTagSuggestion(
            value: clean.toLowerCase(),
            namespace: namespace.apiArea,
          ),
        );
      }
    }
    return out;
  }

  /// Curated popular tags per Hitomi namespace so users always see rich
  /// tappable options immediately (even offline or before typing).
  static List<SourceTagSuggestion> curatedPopularFor(
    SourceTagNamespace namespace,
  ) {
    final list = switch (namespace) {
      SourceTagNamespace.female => const [
          'sole female',
          'big breasts',
          'nakadashi',
          'stockings',
          'blowjob',
          'schoolgirl uniform',
          'anal',
          'ahegao',
          'x-ray',
          'bondage',
          'paizuri',
          'twintails',
          'glasses',
          'milf',
          'dark skin',
          'impregnation',
          'pregnant',
          'swimsuit',
          'lingerie',
          'bikini',
          'pantyhose',
          'catgirl',
          'elf',
          'demon girl',
          'maid',
          'nurse',
          'teacher',
          'netorare',
          'harem',
          'yuri',
          'lactation',
          'mind break',
          'defloration',
          'fingering',
          'footjob',
          'femdom',
          'collar',
          'blindfold',
          'sweating',
          'kemonomimi',
        ],
      SourceTagNamespace.male => const [
          'sole male',
          'anal',
          'dark skin',
          'big penis',
          'dilf',
          'glasses',
          'yaoi',
          'males only',
          'tomgirl',
          'crossdressing',
          'muscle',
          'ugly bastard',
          'tall man',
          'bondage',
          'ahegao',
          'mind control',
          'bbm',
          'teacher',
          'collar',
          'stockings',
          'virginity',
          'nakadashi',
          'blowjob',
          'tentacles',
        ],
      SourceTagNamespace.tag => const [
          'group',
          'digital',
          'mosaic censorship',
          'multi-work series',
          'full color',
          'variant set',
          'uncensored',
          'story arc',
          'webtoon',
          'tankoubon',
          'anthology',
          'ffm threesome',
          'mmf threesome',
          'harem',
          'incest',
          'netorare',
          'cheating',
          'time stop',
          'mind control',
          'body swap',
          'gender bender',
          'fantasy',
          'sci-fi',
          'comedy',
          'romance',
          '4-koma',
        ],
      SourceTagNamespace.series => const [
          'original',
          'blue archive',
          'touhou project',
          'fate grand order',
          'the idolmaster',
          'kantai collection',
          'pokemon',
          'genshin impact',
          'azur lane',
          'granblue fantasy',
          'naruto',
          'one piece',
          'dragon ball',
          'boku no hero academia',
          'hololive',
          'neon genesis evangelion',
          'bleach',
          'sword art online',
          'love live',
          'princess connect',
          'honkai star rail',
          'zenless zone zero',
          'nikke',
          'ranma 12',
        ],
      SourceTagNamespace.group => const [
          'crimson',
          'digital lover',
          'dmm.com',
          'clesta',
          'noraneko-no-tama',
          'akumu no takuhaibin',
          'alice no takarabako',
          'studio pal',
          'pink pineapple',
          'circle ohigetan',
          'fleur 9ed',
          'sanbun kyoden',
        ],
      SourceTagNamespace.artist => const [
          'ankoman',
          'mizuryu kei',
          'crimson',
          'saigado',
          'dikk0',
          'nakajima yuka',
          'ahemaru',
          'cle masahiro',
          'shindol',
          'asanagi',
          'ratatatat74',
          'fue',
          'alp',
          'michiking',
        ],
      SourceTagNamespace.character => const [
          'sensei',
          'teitoku',
          'gudao',
          'producer',
          'reimu hakurei',
          'asuka langley soryu',
          'nami',
          'marisa kirisame',
          'sakuya izayoi',
          'artoria pendragon',
          'mash kyrielight',
          'tifa lockhart',
          'chun-li',
          'hinata hyuga',
        ],
      SourceTagNamespace.global => const [
          'sole female',
          'big breasts',
          'nakadashi',
          'full color',
          'uncensored',
          'original',
        ],
    };

    return list
        .map((v) => SourceTagSuggestion(value: v, namespace: namespace.apiArea))
        .toList();
  }
}
