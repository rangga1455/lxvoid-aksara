import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/source_filter.dart';
import '../../core/l10n/app_language.dart';

/// Status choice offered by Global Search. Applied through a source's own
/// "Status" filter when it has one, otherwise to the results that report a
/// status.
enum GlobalStatusFilter {
  any('Semua', 'Any'),
  ongoing('Berlangsung', 'Ongoing'),
  completed('Tamat', 'Completed');

  const GlobalStatusFilter(this._labelId, this._labelEn);
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);
}

/// Genres offered before any source filter list has been loaded.
const List<String> kCommonGenres = [
  'Action',
  'Adventure',
  'Comedy',
  'Drama',
  'Fantasy',
  'Harem',
  'Historical',
  'Horror',
  'Isekai',
  'Josei',
  'Martial Arts',
  'Mecha',
  'Mystery',
  'Psychological',
  'Romance',
  'School Life',
  'Sci-Fi',
  'Seinen',
  'Shoujo',
  'Shounen',
  'Slice of Life',
  'Sports',
  'Supernatural',
  'Tragedy',
];

/// Options picked in the Global Search filter sheet.
class GlobalSearchOptions {
  const GlobalSearchOptions({
    this.genres = const {},
    this.status = GlobalStatusFilter.any,
    this.languages = const {},
    this.hideEmptySources = false,
  });

  /// Genre name -> include / exclude. [FilterTriState.ignore] is never stored.
  final Map<String, FilterTriState> genres;
  final GlobalStatusFilter status;

  /// Source language codes to search. Empty means every language.
  final Set<String> languages;

  /// Hide source rows that returned no result or failed.
  final bool hideEmptySources;

  Iterable<String> get includedGenres => genres.entries
      .where((e) => e.value == FilterTriState.include)
      .map((e) => e.key);

  Iterable<String> get excludedGenres => genres.entries
      .where((e) => e.value == FilterTriState.exclude)
      .map((e) => e.key);

  bool get hasGenreOrStatus =>
      genres.isNotEmpty || status != GlobalStatusFilter.any;

  int get activeCount =>
      genres.length +
      (status != GlobalStatusFilter.any ? 1 : 0) +
      (languages.isNotEmpty ? 1 : 0) +
      (hideEmptySources ? 1 : 0);

  bool acceptsLanguage(String lang) =>
      languages.isEmpty || languages.contains(lang.toLowerCase());

  GlobalSearchOptions copyWith({
    Map<String, FilterTriState>? genres,
    GlobalStatusFilter? status,
    Set<String>? languages,
    bool? hideEmptySources,
  }) {
    return GlobalSearchOptions(
      genres: genres ?? this.genres,
      status: status ?? this.status,
      languages: languages ?? this.languages,
      hideEmptySources: hideEmptySources ?? this.hideEmptySources,
    );
  }

  /// Cycles a genre ignore -> include -> exclude -> ignore.
  GlobalSearchOptions toggleGenre(String genre) {
    final next = Map<String, FilterTriState>.from(genres);
    final key = next.keys.firstWhere(
      (k) => normalizeGenre(k) == normalizeGenre(genre),
      orElse: () => genre,
    );
    final state = (next[key] ?? FilterTriState.ignore).next();
    if (state == FilterTriState.ignore) {
      next.remove(key);
    } else {
      next[key] = state;
    }
    return copyWith(genres: next);
  }
}

/// Lowercases and strips everything but letters and digits so "Sci-Fi",
/// "sci fi" and "SciFi" compare equal.
String normalizeGenre(String raw) =>
    raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u00c0-\uffff]+'), '');

/// Result of mapping [GlobalSearchOptions] onto one source's filter list.
class AppliedSourceFilters {
  const AppliedSourceFilters({
    required this.filters,
    required this.matchedGenres,
    required this.statusApplied,
  });

  final List<SourceFilter> filters;

  /// Normalized genre names that this source's filters could express.
  final Set<String> matchedGenres;
  final bool statusApplied;

  bool get changedAnything => matchedGenres.isNotEmpty || statusApplied;
}

bool _isGenreGroup(String name) {
  final n = name.toLowerCase();
  return n.contains('genre') ||
      n.contains('tag') ||
      n.contains('kategori') ||
      n.contains('categor') ||
      n.contains('theme');
}

bool _isStatusFilter(String name) {
  final n = name.toLowerCase();
  return n.contains('status');
}

int _statusIndex(List<String> values, GlobalStatusFilter status) {
  final wanted = switch (status) {
    GlobalStatusFilter.ongoing => const [
        'ongoing',
        'berlangsung',
        'publishing',
        'releasing',
        'on going',
        'berjalan',
      ],
    GlobalStatusFilter.completed => const [
        'completed',
        'complete',
        'tamat',
        'finished',
        'selesai',
        'ended',
      ],
    GlobalStatusFilter.any => const <String>[],
  };
  for (var i = 0; i < values.length; i++) {
    final v = values[i].toLowerCase().trim();
    if (wanted.any((w) => v == w || v.startsWith(w))) return i;
  }
  return -1;
}

/// Clones [filters] and switches on every genre / status entry that matches
/// [options]. The source's own list is never modified.
AppliedSourceFilters applyGlobalOptions(
  List<SourceFilter> filters,
  GlobalSearchOptions options,
) {
  final wanted = <String, FilterTriState>{
    for (final e in options.genres.entries) normalizeGenre(e.key): e.value,
  };
  final matched = <String>{};
  var statusApplied = false;

  void visit(List<SourceFilter> list, {required bool insideGenreGroup}) {
    for (final f in list) {
      switch (f) {
        case GroupSourceFilter():
          visit(
            f.filters,
            insideGenreGroup: insideGenreGroup || _isGenreGroup(f.name),
          );
        case TriStateSourceFilter():
          final want = wanted[normalizeGenre(f.name)];
          if (want != null) {
            f.state = want;
            matched.add(normalizeGenre(f.name));
          }
        case CheckBoxSourceFilter():
          // A checkbox can only include, so only use it for included genres
          // and only where it sits in a genre-like group.
          final want = wanted[normalizeGenre(f.name)];
          if (want == FilterTriState.include && insideGenreGroup) {
            f.state = true;
            matched.add(normalizeGenre(f.name));
          }
        case SelectSourceFilter():
          if (_isStatusFilter(f.name) &&
              options.status != GlobalStatusFilter.any) {
            final idx = _statusIndex(f.values, options.status);
            if (idx >= 0) {
              f.selectedIndex = idx;
              statusApplied = true;
            }
          } else if (_isGenreGroup(f.name)) {
            // Single-choice genre dropdown: pick the first included genre it has.
            for (final g in options.includedGenres) {
              final idx = f.values.indexWhere(
                (v) => normalizeGenre(v) == normalizeGenre(g),
              );
              if (idx >= 0) {
                f.selectedIndex = idx;
                matched.add(normalizeGenre(g));
                break;
              }
            }
          }
        case HeaderSourceFilter():
        case SeparatorSourceFilter():
        case TextSourceFilter():
        case SortSourceFilter():
          break;
      }
    }
  }

  final cloned = filters.deepClone();
  visit(cloned, insideGenreGroup: false);
  return AppliedSourceFilters(
    filters: cloned,
    matchedGenres: matched,
    statusApplied: statusApplied,
  );
}

/// Collects genre-like names from a source's filters, for the genre picker.
Set<String> collectGenreNames(List<SourceFilter> filters) {
  final out = <String>{};
  void visit(List<SourceFilter> list, bool insideGenreGroup) {
    for (final f in list) {
      switch (f) {
        case GroupSourceFilter():
          visit(f.filters, insideGenreGroup || _isGenreGroup(f.name));
        case TriStateSourceFilter():
          if (insideGenreGroup && f.name.trim().isNotEmpty) out.add(f.name.trim());
        case CheckBoxSourceFilter():
          if (insideGenreGroup && f.name.trim().isNotEmpty) out.add(f.name.trim());
        case SelectSourceFilter():
          if (_isGenreGroup(f.name)) {
            out.addAll(
              f.values
                  .map((v) => v.trim())
                  .where((v) => v.isNotEmpty && !_isPlaceholderValue(v)),
            );
          }
        default:
          break;
      }
    }
  }

  visit(filters, false);
  return out;
}

bool _isPlaceholderValue(String v) {
  final n = v.toLowerCase();
  return n == 'all' ||
      n == 'semua' ||
      n == 'any' ||
      n == 'none' ||
      n == '<select>' ||
      n == '-' ||
      n.startsWith('<');
}

/// Client-side check used on result lists. Unknown data (no genres, unknown
/// status) is kept, because search results often leave those fields empty.
///
/// [skipGenres] / [skipStatus] are set when the source already applied them.
bool mangaMatchesOptions(
  Manga manga,
  GlobalSearchOptions options, {
  Set<String> skipGenres = const {},
  bool skipStatus = false,
}) {
  if (!skipStatus && options.status != GlobalStatusFilter.any) {
    final s = manga.status;
    if (s != MangaStatus.unknown) {
      final ok = switch (options.status) {
        GlobalStatusFilter.ongoing =>
          s == MangaStatus.ongoing || s == MangaStatus.hiatus,
        GlobalStatusFilter.completed => s == MangaStatus.completed,
        GlobalStatusFilter.any => true,
      };
      if (!ok) return false;
    }
  }

  if (manga.genres.isEmpty || options.genres.isEmpty) return true;
  final have = manga.genres.map(normalizeGenre).toSet();
  for (final e in options.genres.entries) {
    final key = normalizeGenre(e.key);
    if (skipGenres.contains(key)) continue;
    if (e.value == FilterTriState.include && !have.contains(key)) return false;
    if (e.value == FilterTriState.exclude && have.contains(key)) return false;
  }
  return true;
}
