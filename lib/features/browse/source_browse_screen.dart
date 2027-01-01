import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/utils/friendly_error.dart';
import '../../core/utils/multi_tag_filter_helper.dart';
import '../../core/utils/security_guard.dart';
import '../../core/widgets/empty_state.dart';
import '../../extensions/engines/local_source.dart';
import '../../extensions/manga_source.dart';
import '../../models/app_settings.dart';
import '../../models/enums.dart';
import '../../models/local_browse_filter.dart';
import '../../models/manga.dart';
import '../../models/source_filter.dart';
import '../../providers/app_providers.dart';
import '../../services/source_tag_suggestion_service.dart';
import '../../services/webview_platform_service.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import 'widgets/source_filter_sheet.dart';
import '../../core/l10n/app_language.dart';

enum SourceBrowseMode { popular, latest, search, filtered }

/// Optional filter preset passed when tapping a Genre/Tag, Author, Status,
/// Group, Series, Type, or Rating from [MangaDetailScreen].
class SourceFilterPreset {
  const SourceFilterPreset({
    this.genre,
    this.author,
    this.status,
    this.categoryLabel,
    this.categoryValue,
    this.sortByRating = false,
  });

  final String? genre;
  final String? author;
  final MangaStatus? status;
  final String? categoryLabel;
  final String? categoryValue;
  final bool sortByRating;

  String? get fallbackQuery =>
      author ?? genre ?? categoryValue;
}

class SourceBrowseScreen extends ConsumerStatefulWidget {
  const SourceBrowseScreen({
    super.key,
    required this.source,
    this.initialMode = SourceBrowseMode.popular,
    this.initialQuery = '',
    this.initialFilterPreset,
  });

  final MangaSource source;
  final SourceBrowseMode initialMode;
  final String initialQuery;
  final SourceFilterPreset? initialFilterPreset;

  /// Applies [preset] onto [filters] in-place and returns `true` if at least
  /// one native filter matched.
  static bool applyPresetToFilters(
    List<SourceFilter> filters,
    SourceFilterPreset preset,
  ) =>
      _SourceBrowseScreenState.applyPresetToFilters(filters, preset);

  @override
  ConsumerState<SourceBrowseScreen> createState() => _SourceBrowseScreenState();
}

class _SourceBrowseScreenState extends ConsumerState<SourceBrowseScreen> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  late SourceBrowseMode _mode;
  final List<Manga> _rawItems = [];
  List<Manga> _items = [];
  int _page = 1;
  bool _hasNextPage = true;
  bool _loading = false;
  int _requestToken = 0;
  String? _error;
  bool _showSearchBar = false;

  List<SourceFilter> _filters = const [];
  LocalBrowseFilterOptions _localOptions = const LocalBrowseFilterOptions();
  List<String> _knownSourceTags = const [];
  bool _filtersLoaded = false;
  bool _loadingFilters = false;

  bool get _hasActiveFilters =>
      _filters.hasActiveFilters || _localOptions.isActive;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _searchController.text = widget.initialQuery;
    _showSearchBar = _mode == SourceBrowseMode.search;
    _scrollController.addListener(_onScroll);
    if (widget.initialFilterPreset != null) {
      _initWithFilterPreset(widget.initialFilterPreset!);
    } else {
      _load(reset: true);
    }
  }

  Future<void> _initWithFilterPreset(SourceFilterPreset preset) async {
    final token = ++_requestToken;
    setState(() {
      _loading = true;
      _error = null;
    });

    if (widget.source.supportsFilters) {
      try {
        var fetched = await widget.source.getFilters();
        if (fetched.looksIncomplete) {
          fetched = await widget.source.getFilters(forceRefresh: true);
        }
        final matched = applyPresetToFilters(fetched, preset);
        if (!mounted || token != _requestToken) return;
        _filters = fetched;
        _filtersLoaded = !fetched.looksIncomplete;
        if (matched && _filters.hasActiveFilters) {
          setState(() {
            _loading = false;
            _mode = SourceBrowseMode.filtered;
          });
          await _load(reset: true);
          return;
        }
      } catch (_) {}
    }

    if (!mounted || token != _requestToken) return;
    final fallback = (preset.fallbackQuery ?? '').trim();
    setState(() {
      _loading = false;
      if (fallback.isNotEmpty) {
        _searchController.text = fallback;
        _showSearchBar = true;
        _mode = SourceBrowseMode.search;
      } else {
        _mode = SourceBrowseMode.popular;
      }
    });
    await _load(reset: true);
  }

  /// Applies [preset] onto [filters] in-place and returns `true` if at least
  /// one native filter matched.
  static bool applyPresetToFilters(
    List<SourceFilter> filters,
    SourceFilterPreset preset,
  ) {
    String stripDecorations(String s) => s
        .replaceAll(RegExp(r'[♀♂]'), '')
        .replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '')
        .trim();

    String norm(String s) => stripDecorations(s)
        .toLowerCase()
        .replaceAll(RegExp(r'[\s_-]+'), '');

    Iterable<T> allOfType<T extends SourceFilter>(List<SourceFilter> list) sync* {
      for (final f in list) {
        if (f is T) yield f;
        if (f is GroupSourceFilter) {
          yield* allOfType<T>(f.filters);
        }
      }
    }

    bool isDefaultOptionLabel(String label) {
      final n = norm(label);
      return n.isEmpty ||
          n == 'default' ||
          n == 'all' ||
          n == 'semua' ||
          n == 'none' ||
          n == 'tidakada' ||
          n == 'any';
    }

    final allSelects = allOfType<SelectSourceFilter>(filters).toList();
    final allTexts = allOfType<TextSourceFilter>(filters).toList();

    var matched = false;

    // Helper to find select+text pair (used by Doujindesu-style "Filter Tipe" + "Nama")
    bool trySelectPlusText(List<String> optionKeywords, String textVal) {
      SelectSourceFilter? typeSelect;
      int? optionIdx;
      for (final f in allSelects) {
        for (var i = 0; i < f.values.length; i++) {
          final v = f.values[i].trim().toLowerCase();
          if (optionKeywords.any((kw) => v == kw || v.contains(kw))) {
            typeSelect = f;
            optionIdx = i;
            break;
          }
        }
        if (typeSelect != null) break;
      }
      if (typeSelect == null || optionIdx == null) return false;
      final textFilter = allTexts.firstOrNull;
      if (textFilter == null) return false;
      typeSelect.selectedIndex = optionIdx;
      textFilter.state = textVal;
      return true;
    }

    // 1. Genre / Tag
    if (preset.genre != null && preset.genre!.trim().isNotEmpty) {
      final rawGenre = preset.genre!.trim();
      final hasFemale = rawGenre.contains('♀');
      final hasMale = rawGenre.contains('♂');
      final cleanGenre = stripDecorations(rawGenre);
      final target = norm(rawGenre);

      // 1a. TriState & CheckBox filters (recursive inside Groups)
      bool matchToggleNode(SourceFilter f) {
        if (f is GroupSourceFilter) {
          for (final child in f.filters) {
            if (matchToggleNode(child)) return true;
          }
          return false;
        }
        if (f is TriStateSourceFilter && norm(f.name) == target) {
          f.state = FilterTriState.include;
          return true;
        }
        if (f is CheckBoxSourceFilter && norm(f.name) == target) {
          f.state = true;
          return true;
        }
        return false;
      }

      for (final f in filters) {
        if (matchToggleNode(f)) {
          matched = true;
          break;
        }
      }

      // 1b. SelectSourceFilter dropdowns (e.g. OceanWP / Pix Hentai Category & Tag filters)
      if (!matched && allSelects.isNotEmpty) {
        bool isTaxonomySelect(SelectSourceFilter f) {
          final n = f.name.toLowerCase();
          return n.contains('category') ||
              n.contains('kategori') ||
              n.contains('genre') ||
              n.contains('tag') ||
              n.contains('tema') ||
              n.contains('type') ||
              n.contains('tipe');
        }

        bool matchSelectOption(
          Iterable<SelectSourceFilter> candidates,
          Set<String> targetKeys,
        ) {
          for (final f in candidates) {
            for (var i = 0; i < f.values.length; i++) {
              if (i == f.defaultIndex && isDefaultOptionLabel(f.values[i])) {
                continue;
              }
              if (targetKeys.contains(norm(f.values[i]))) {
                f.selectedIndex = i;
                return true;
              }
            }
          }
          return false;
        }

        final taxonomySelects = allSelects.where(isTaxonomySelect).toList();
        final otherSelects =
            allSelects.where((f) => !isTaxonomySelect(f)).toList();

        // Exact match first (prefer Category/Genre/Tag selects over unrelated selects).
        matched = matchSelectOption(taxonomySelects, {target}) ||
            matchSelectOption(otherSelects, {target});

        // Strict bilingual aliases only when exact option name didn't match.
        if (!matched) {
          final aliases = switch (target) {
            'subindo' => const {'indonesia', 'indonesian', 'bahasaindonesia'},
            'indonesia' || 'indonesian' => const {'subindo'},
            'english' => const {'englishtranslated'},
            'englishtranslated' => const {'english'},
            _ => const <String>{},
          };
          if (aliases.isNotEmpty) {
            matched = matchSelectOption(taxonomySelects, aliases) ||
                matchSelectOption(otherSelects, aliases);
          }
        }
      }

      // 1c. Select+Text pair (e.g. Doujindesu "Filter Tipe" + "Nama")
      if (!matched) {
        matched = trySelectPlusText(
          const ['genre', 'tag'],
          cleanGenre,
        );
      }

      // 1d. Standalone tag TextSourceFilter (e.g. Hitomi "Tags", Akuma "Female Tags")
      if (!matched && allTexts.isNotEmpty) {
        TextSourceFilter? findTextFilter(bool Function(String lowerName) test) {
          for (final f in allTexts) {
            final ln = f.name.toLowerCase();
            if (ln.contains('exclude') || ln.contains('kecuali')) continue;
            if (test(ln)) return f;
          }
          return null;
        }

        final usesCommaTagSyntax = filters.whereType<HeaderSourceFilter>().any(
              (h) =>
                  h.name.toLowerCase().contains('comma') ||
                  h.name.toLowerCase().contains('dash'),
            );

        if (hasFemale) {
          final femaleBox = findTextFilter((ln) => ln.contains('female'));
          if (femaleBox != null) {
            femaleBox.state = cleanGenre.toLowerCase();
            matched = true;
          }
        } else if (hasMale) {
          final maleBox = findTextFilter(
            (ln) => ln.contains('male') && !ln.contains('female'),
          );
          if (maleBox != null) {
            maleBox.state = cleanGenre.toLowerCase();
            matched = true;
          }
        }

        if (!matched) {
          final tagBox = findTextFilter(
            (ln) => ln.contains('tag') || ln.contains('genre'),
          );
          if (tagBox != null) {
            final slug = cleanGenre
                .toLowerCase()
                .replaceAll(RegExp(r'\s+'), '_');
            if (hasFemale) {
              tagBox.state = 'female:$slug';
            } else if (hasMale) {
              tagBox.state = 'male:$slug';
            } else {
              tagBox.state = usesCommaTagSyntax ? slug : cleanGenre;
            }
            matched = true;
          }
        }
      }
    }

    // 2. Author / Artist
    if (preset.author != null && preset.author!.trim().isNotEmpty) {
      final authorText = preset.author!.trim();
      for (final f in allTexts) {
        final ln = f.name.toLowerCase();
        if (ln.contains('author') ||
            ln.contains('penulis') ||
            ln.contains('pengarang') ||
            ln.contains('artist')) {
          f.state = authorText;
          matched = true;
          break;
        }
      }
      if (!matched) {
        matched = trySelectPlusText(
          const ['penulis', 'pengarang', 'author', 'artist'],
          authorText,
        );
      }
    }

    // 3. Status
    if (preset.status != null && preset.status != MangaStatus.unknown) {
      final synonyms = switch (preset.status!) {
        MangaStatus.ongoing => const ['ongoing', 'berjalan', 'berlanjut', 'publishing'],
        MangaStatus.completed => const ['completed', 'tamat', 'selesai', 'finished'],
        MangaStatus.hiatus => const ['hiatus', 'terhenti'],
        MangaStatus.cancelled => const ['cancelled', 'canceled', 'dibatalkan'],
        MangaStatus.unknown => const <String>[],
      };

      bool matchStatusValue(String label) {
        final lower = label.toLowerCase();
        return synonyms.any((s) => lower.contains(s));
      }

      for (final f in filters) {
        if (f is SelectSourceFilter && f.name.toLowerCase().contains('status')) {
          for (var i = 0; i < f.values.length; i++) {
            if (matchStatusValue(f.values[i])) {
              f.selectedIndex = i;
              matched = true;
              break;
            }
          }
        } else if (f is GroupSourceFilter &&
            f.name.toLowerCase().contains('status')) {
          for (final child in f.filters) {
            if (child is CheckBoxSourceFilter && matchStatusValue(child.name)) {
              child.state = true;
              matched = true;
              break;
            } else if (child is TriStateSourceFilter &&
                matchStatusValue(child.name)) {
              child.state = FilterTriState.include;
              matched = true;
              break;
            }
          }
        }
        if (matched) break;
      }
    }

    // 4. Extra Category (Tipe / Group / Seri / Karakter / Tahun)
    if (preset.categoryLabel != null &&
        preset.categoryValue != null &&
        preset.categoryValue!.trim().isNotEmpty) {
      final labelLower = preset.categoryLabel!.trim().toLowerCase();
      final valTrim = preset.categoryValue!.trim();
      final valNorm = norm(valTrim);

      // Direct match inside a SelectFilter option (e.g. Kategori -> Doujinshi)
      for (final f in allSelects) {
        for (var i = 0; i < f.values.length; i++) {
          if (norm(f.values[i]) == valNorm) {
            f.selectedIndex = i;
            matched = true;
            break;
          }
        }
        if (matched) break;
      }

      // Or direct match in a TextFilter (e.g., Tahun Rilis, Groups, Series, Characters)
      if (!matched) {
        for (final f in allTexts) {
          final fn = f.name.toLowerCase();
          if (fn.contains(labelLower) ||
              (labelLower == 'tahun' && fn.contains('year')) ||
              (labelLower == 'group' && (fn.contains('group') || fn.contains('grup'))) ||
              (labelLower == 'seri' && (fn.contains('series') || fn.contains('parody'))) ||
              (labelLower == 'karakter' && fn.contains('character'))) {
            f.state = valTrim;
            matched = true;
            break;
          }
        }
      }

      // Or Select+Text pair (e.g., Doujindesu: Filter Tipe = Grup / Seri / Karakter + Nama)
      if (!matched) {
        final keywords = switch (labelLower) {
          'group' => const ['grup', 'group', 'circle'],
          'seri' => const ['seri', 'series', 'parody'],
          'karakter' => const ['karakter', 'character'],
          _ => [labelLower],
        };
        matched = trySelectPlusText(keywords, valTrim);
      }
    }

    // 5. Sort by Rating / Popular
    if (preset.sortByRating) {
      for (final f in filters) {
        if (f is SortSourceFilter) {
          var idx = f.values.indexWhere(
            (v) =>
                v.toLowerCase().contains('rating') ||
                v.toLowerCase().contains('score'),
          );
          if (idx < 0) {
            idx = f.values.indexWhere(
              (v) => v.toLowerCase().contains('popul'),
            );
          }
          if (idx >= 0) {
            f.selection = SourceSortSelection(index: idx, ascending: false);
            matched = true;
            break;
          }
        } else if (f is SelectSourceFilter &&
            (f.name.toLowerCase().contains('urut') ||
                f.name.toLowerCase().contains('sort') ||
                f.name.toLowerCase().contains('order'))) {
          var idx = f.values.indexWhere(
            (v) =>
                v.toLowerCase().contains('rating') ||
                v.toLowerCase().contains('score'),
          );
          if (idx < 0) {
            idx = f.values.indexWhere(
              (v) => v.toLowerCase().contains('popul'),
            );
          }
          if (idx >= 0) {
            f.selectedIndex = idx;
            matched = true;
            break;
          }
        }
      }
    }

    return matched;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loading || !_hasNextPage) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 320) {
      _load(reset: false);
    }
  }

  Future<void> _load({required bool reset}) async {
    // Only block duplicate pagination calls; always let a reset (mode switch,
    // search, or filter change) supersede an in-flight request via request token.
    if (!reset && _loading) return;
    final token = ++_requestToken;
    final targetPage = reset ? 1 : _page;
    final targetMode = _mode;
    final query = _searchController.text.trim();
    final activeFilters = _filters;

    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _page = 1;
        _hasNextPage = true;
        _rawItems.clear();
        _items = [];
      }
    });

    try {
      var pageCursor = targetPage;
      var hasNext = true;
      var autoAttempts = 0;

      while (true) {
        final result = switch (targetMode) {
          SourceBrowseMode.popular => await widget.source.fetchPopular(pageCursor),
          SourceBrowseMode.latest => await widget.source.fetchLatest(pageCursor),
          SourceBrowseMode.search => _filters.hasActiveFilters
              ? await widget.source.searchWithFilters(
                  query,
                  pageCursor,
                  activeFilters,
                )
              : await widget.source.search(query, pageCursor),
          SourceBrowseMode.filtered => await widget.source.searchWithFilters(
              query,
              pageCursor,
              activeFilters,
            ),
        };

        if (!mounted || token != _requestToken) return;
        final existingIds = _rawItems.map((e) => e.id).toSet();
        final deduped =
            result.items.where((m) => !existingIds.contains(m.id)).toList();
        _rawItems.addAll(deduped);
        hasNext = result.hasNextPage;
        pageCursor++;

        final strictItems = targetMode == SourceBrowseMode.filtered ||
                (targetMode == SourceBrowseMode.search &&
                    activeFilters.hasActiveFilters)
            ? MultiTagFilterHelper.enforceStrictAndIfApplicable(
                _rawItems,
                activeFilters,
              )
            : _rawItems;
        final visible = _localOptions.applyTo(strictItems);
        final clientNarrowed =
            _localOptions.isActive || strictItems.length < _rawItems.length;
        // If client-side filtering narrowed this page to < 6 visible titles, fetch up to
        // 3 more pages automatically so the grid doesn't look falsely empty.
        if (clientNarrowed &&
            visible.length < 6 &&
            hasNext &&
            autoAttempts < 3 &&
            deduped.isNotEmpty) {
          autoAttempts++;
          continue;
        }
        setState(() {
          _items = visible;
          _hasNextPage = hasNext;
          _page = pageCursor;
          _loading = false;
        });
        break;
      }
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<List<String>> _collectAvailableLocalTags() async {
    final byKey = <String, String>{};
    for (final m in _rawItems) {
      for (final g in m.genres) {
        final t = g.trim();
        if (t.isNotEmpty) byKey.putIfAbsent(t.toLowerCase(), () => t);
      }
    }
    try {
      if (_knownSourceTags.isEmpty) {
        _knownSourceTags = await ref
            .read(databaseProvider)
            .getKnownGenresForSource(widget.source.id);
      }
      for (final g in _knownSourceTags) {
        final t = g.trim();
        if (t.isNotEmpty) byKey.putIfAbsent(t.toLowerCase(), () => t);
      }
    } catch (_) {}
    final list = byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  Future<void> _openSourceInWebView() async {
    final url = widget.source.baseUrl.trim();
    if (url.isEmpty) return;
    final ua = ref.read(settingsProvider).value?.customUserAgent ?? '';
    final opened = await WebViewPlatformService.openWebView(
      url: url,
      title: widget.source.name,
      userAgent: ua,
    );
    if (opened && mounted) {
      _load(reset: true);
    }
  }

  void _recordSourceSearch(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    ref.read(settingsProvider.notifier).updateSettings(
      (s) => s.copyWith(
        recentSourceSearches: AppSettings.pushRecentSearch(
          s.recentSourceSearches,
          trimmed,
        ),
      ),
    );
  }

  Future<void> _openFilterSheet() async {
    if (widget.source.supportsFilters &&
        (!_filtersLoaded || _filters.looksIncomplete)) {
      final retryForce = _filtersLoaded && _filters.looksIncomplete;
      setState(() => _loadingFilters = true);
      try {
        final fetched = await widget.source.getFilters(
          forceRefresh: retryForce,
        );
        if (!mounted) return;
        setState(() {
          _filters = fetched;
          _filtersLoaded = !fetched.looksIncomplete;
          _loadingFilters = false;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _loadingFilters = false);
        final info = FriendlyError.describe(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Gagal memuat filter: ${info.title}', 'Failed to load filters: ${info.title}')),
            persist: false,
            showCloseIcon: true,
            action: SnackBarAction(
              label: tr('Lihat detail', 'View details'),
              onPressed: () => FriendlyError.showDetailDialog(
                context,
                title: tr('Detail Error Filter', 'Filter error details'),
                technicalDetail: info.technicalDetail,
              ),
            ),
          ),
        );
        return;
      }
    }

    final availableTags = await _collectAvailableLocalTags();
    if (!mounted) return;
    final result = await showSourceFilterSheetWithLocal(
      context,
      sourceName: widget.source.name,
      sourceBaseUrl: widget.source.baseUrl,
      filters: _filters,
      localOptions: _localOptions,
      availableLocalTags: availableTags,
      onRefreshFilters: widget.source.supportsFilters
          ? () async {
              final refreshed = await widget.source.getFilters(
                forceRefresh: true,
              );
              if (mounted) {
                setState(() {
                  _filters = refreshed.deepClone();
                  _filtersLoaded = !refreshed.looksIncomplete;
                });
              }
              return refreshed;
            }
          : null,
    );
    if (result == null || !mounted) return;

    final nativeChanged = result.filters.hasActiveFilters != _filters.hasActiveFilters ||
        result.filters.activeFilterCount != _filters.activeFilterCount;
    setState(() {
      _filters = result.filters;
      _localOptions = result.localOptions;
      _filtersLoaded = !result.filters.looksIncomplete;
      if (_filters.hasActiveFilters) {
        _mode = SourceBrowseMode.filtered;
      } else if (_searchController.text.trim().isNotEmpty) {
        _mode = SourceBrowseMode.search;
      } else if (_mode == SourceBrowseMode.filtered) {
        _mode = SourceBrowseMode.popular;
      }
    });

    if (nativeChanged || _filters.hasActiveFilters || _rawItems.isEmpty) {
      _load(reset: true);
    } else {
      final strictItems = _mode == SourceBrowseMode.filtered ||
              (_mode == SourceBrowseMode.search && _filters.hasActiveFilters)
          ? MultiTagFilterHelper.enforceStrictAndIfApplicable(
              _rawItems,
              _filters,
            )
          : _rawItems;
      final visible = _localOptions.applyTo(strictItems);
      setState(() => _items = visible);
      if ((_localOptions.isActive || strictItems.length < _rawItems.length) &&
          visible.length < 6 &&
          _hasNextPage) {
        _load(reset: false);
      }
    }
  }

  void _resetFilters() {
    setState(() {
      _filters = _filters.resetAll();
      _localOptions = _localOptions.reset();
      _mode = _searchController.text.trim().isNotEmpty
          ? SourceBrowseMode.search
          : SourceBrowseMode.popular;
    });
    _load(reset: true);
  }

  Future<void> _importLocalArchive() async {
    if (widget.source is! LocalSource) return;
    final picked = await FilePicker.pickFiles(
      dialogTitle: tr('Pilih File Komik (.cbz / .zip)', 'Choose comic files (.cbz / .zip)'),
      type: FileType.custom,
      allowedExtensions: const ['cbz', 'zip'],
    );
    if (picked.isEmpty) return;

    final local = widget.source as LocalSource;
    final root = await local.resolveRootDirectory();
    var copied = 0;
    for (final f in picked) {
      final safeName = SecurityGuard.sanitizePathSegment(p.basename(f.name));
      final dest = p.join(root.path, safeName);
      if (!SecurityGuard.isStrictlyInsideDirectory(dest, root.path)) continue;
      final bytes = await f.readAsBytes();
      await File(dest).writeAsBytes(bytes);
      copied++;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('$copied arsip berhasil diimpor ke Local Source', '$copied archives imported to Local Source'))),
    );
    _filtersLoaded = false;
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final libraryIds = (ref.watch(libraryProvider).value ?? const [])
        .map((m) => m.id)
        .toSet();
    final activeFilterCount =
        _filters.activeFilterCount + _localOptions.activeCount;
    final cs = Theme.of(context).colorScheme;
    final recentSourceSearches =
        ref.watch(settingsProvider).value?.recentSourceSearches ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: _showSearchBar
            ? TextField(
                controller: _searchController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: tr('Cari di ${widget.source.name}...', 'Search ${widget.source.name}...'),
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (val) {
                  _recordSourceSearch(val);
                  _mode = _filters.hasActiveFilters
                      ? SourceBrowseMode.filtered
                      : SourceBrowseMode.search;
                  _load(reset: true);
                },
              )
            : Text(widget.source.name),
        actions: [
          IconButton(
            tooltip: _showSearchBar ? tr('Tutup pencarian', 'Close search') : tr('Cari', 'Search'),
            icon: Icon(_showSearchBar ? Icons.close : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _showSearchBar = !_showSearchBar;
                if (!_showSearchBar) {
                  _searchController.clear();
                  if (_mode == SourceBrowseMode.search) {
                    _mode = _filters.hasActiveFilters
                        ? SourceBrowseMode.filtered
                        : SourceBrowseMode.popular;
                    _load(reset: true);
                  } else if (_mode == SourceBrowseMode.filtered) {
                    _load(reset: true);
                  }
                }
              });
            },
          ),
          if (!widget.source.isLocal &&
              WebViewPlatformService.supportsInternalWebView &&
              widget.source.baseUrl.trim().isNotEmpty)
            PopupMenuButton<String>(
              tooltip: tr('Opsi sumber', 'Source options'),
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (action) {
                if (action == 'webview') {
                  _openSourceInWebView();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'webview',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.public_rounded),
                    title: Text(tr('Buka di WebView', 'Open in WebView')),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: Column(
        children: [
          if (_showSearchBar &&
              _searchController.text.trim().isEmpty &&
              recentSourceSearches.isNotEmpty)
            Material(
              color: cs.surfaceContainerLow,
              child: SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  children: [
                    for (final q in recentSourceSearches) ...[
                      InputChip(
                        avatar: const Icon(Icons.history_rounded, size: 15),
                        label: Text(q, style: const TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onPressed: () {
                          _searchController.text = q;
                          _recordSourceSearch(q);
                          _mode = _filters.hasActiveFilters
                              ? SourceBrowseMode.filtered
                              : SourceBrowseMode.search;
                          _load(reset: true);
                        },
                        onDeleted: () => ref
                            .read(settingsProvider.notifier)
                            .updateSettings(
                              (s) => s.copyWith(
                                recentSourceSearches: s.recentSourceSearches
                                    .where((e) => e != q)
                                    .toList(),
                              ),
                            ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ChoiceChip(
                        label: Text(tr('Populer', 'Popular')),
                        selected: _mode == SourceBrowseMode.popular,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) {
                          setState(() => _mode = SourceBrowseMode.popular);
                          _load(reset: true);
                        },
                      ),
                      if (widget.source.supportsLatest) ...[
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(tr('Terbaru', 'Latest')),
                          selected: _mode == SourceBrowseMode.latest,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) {
                            setState(() => _mode = SourceBrowseMode.latest);
                            _load(reset: true);
                          },
                        ),
                      ],
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.tonalIcon(
                        key: const ValueKey('source-browse-filter-button'),
                        style: FilledButton.styleFrom(
                          backgroundColor: activeFilterCount > 0
                              ? cs.primaryContainer
                              : null,
                          foregroundColor: activeFilterCount > 0
                              ? cs.onPrimaryContainer
                              : null,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: _loadingFilters ? null : _openFilterSheet,
                        icon: _loadingFilters
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.tune_rounded, size: 17),
                        label: Text(
                          activeFilterCount > 0
                              ? 'Filter ($activeFilterCount)'
                              : 'Filter',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (widget.source.isLocal) ...[
                        const SizedBox(width: 6),
                        TextButton.icon(
                          key: const ValueKey('source-browse-local-import-button'),
                          onPressed: _importLocalArchive,
                          icon: const Icon(Icons.add, size: 18),
                          label: Text(tr('Impor', 'Import')),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_hasActiveFilters) _buildActiveFilterChipsBar(context),
          const Divider(height: 1),
          Expanded(
            child: _buildBody(libraryIds),
          ),
        ],
      ),
    );
  }

  void _onNativeChipRemoved() {
    if (!_hasActiveFilters) {
      _resetFilters();
      return;
    }
    if (!_filters.hasActiveFilters && _mode == SourceBrowseMode.filtered) {
      setState(() {
        _mode = _searchController.text.trim().isNotEmpty
            ? SourceBrowseMode.search
            : SourceBrowseMode.popular;
      });
    }
    _load(reset: true);
  }

  Widget _buildActiveFilterChipsBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chips = <Widget>[];

    void collect(List<SourceFilter> list) {
      for (final f in list) {
        if (f is GroupSourceFilter) {
          collect(f.filters);
        } else if (f is TriStateSourceFilter && f.isModified) {
          final isInc = f.state == FilterTriState.include;
          chips.add(
            InputChip(
              avatar: Icon(
                isInc ? Icons.check_rounded : Icons.close_rounded,
                size: 15,
                color: isInc ? cs.onPrimaryContainer : cs.onErrorContainer,
              ),
              label: Text(
                f.name,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: isInc ? cs.onPrimaryContainer : cs.onErrorContainer,
                ),
              ),
              backgroundColor: isInc ? cs.primaryContainer : cs.errorContainer,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: () {
                setState(() => f.state = f.defaultValue);
                _onNativeChipRemoved();
              },
            ),
          );
        } else if (f is CheckBoxSourceFilter && f.isModified) {
          chips.add(
            InputChip(
              label: Text(
                '${f.state ? '✓' : '✕'} ${f.name}',
                style: const TextStyle(fontSize: 11.5),
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: () {
                setState(() => f.state = f.defaultValue);
                _onNativeChipRemoved();
              },
            ),
          );
        } else if (f is SortSourceFilter && f.isModified && f.selection != null) {
          final idx = f.selection!.index.clamp(0, f.values.length - 1);
          final dir = f.selection!.ascending ? '↑' : '↓';
          chips.add(
            InputChip(
              label: Text(
                '${f.values[idx]} $dir',
                style: const TextStyle(fontSize: 11.5),
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: () {
                setState(() => f.selection = f.defaultSelection);
                _onNativeChipRemoved();
              },
            ),
          );
        } else if (f is SelectSourceFilter && f.isModified) {
          final val = f.values[f.selectedIndex.clamp(0, f.values.length - 1)];
          chips.add(
            InputChip(
              label: Text(
                '${f.name}: $val',
                style: const TextStyle(fontSize: 11.5),
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: () {
                setState(() => f.selectedIndex = f.defaultIndex);
                _onNativeChipRemoved();
              },
            ),
          );
        } else if (f is TextSourceFilter && f.isModified) {
          final hitomiSource = SourceTagSuggestionService.isHitomiSource(
            sourceName: widget.source.name,
            sourceBaseUrl: widget.source.baseUrl,
          );
          final ns = SourceTagSuggestionService.detectNamespace(
            f.name,
            hitomiSource: hitomiSource,
          );
          final tokens = ns != null ? CommaTagToken.parseAll(f.state) : const <CommaTagToken>[];
          if (tokens.isNotEmpty) {
            for (var i = 0; i < tokens.length; i++) {
              final tok = tokens[i];
              final isInc = !tok.excluded;
              chips.add(
                InputChip(
                  avatar: Icon(
                    isInc ? Icons.check_rounded : Icons.close_rounded,
                    size: 14,
                    color: isInc ? cs.onPrimaryContainer : cs.onErrorContainer,
                  ),
                  label: Text(
                    '${f.name}: ${tok.value}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isInc ? cs.onPrimaryContainer : cs.onErrorContainer,
                    ),
                  ),
                  backgroundColor: isInc ? cs.primaryContainer : cs.errorContainer,
                  deleteIconColor: isInc ? cs.onPrimaryContainer : cs.onErrorContainer,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onDeleted: () {
                    final next = List<CommaTagToken>.of(tokens)..removeAt(i);
                    setState(() => f.state = CommaTagToken.formatAll(next));
                    _onNativeChipRemoved();
                  },
                ),
              );
            }
          } else {
            chips.add(
              InputChip(
                label: Text(
                  '${f.name}: ${f.state}',
                  style: const TextStyle(fontSize: 11.5),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onDeleted: () {
                  setState(() => f.state = f.defaultValue);
                  _onNativeChipRemoved();
                },
              ),
            );
          }
        }
      }
    }

    collect(_filters);

    if (_localOptions.sort != LocalBrowseSortOption.sourceDefault) {
      chips.add(
        InputChip(
          label: Text(
            _localOptions.sort.label,
            style: const TextStyle(fontSize: 11.5),
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onDeleted: () {
            setState(() {
              _localOptions = _localOptions.copyWith(
                sort: LocalBrowseSortOption.sourceDefault,
              );
              _items = _localOptions.applyTo(_rawItems);
            });
          },
        ),
      );
    }
    if (_localOptions.status != null) {
      chips.add(
        InputChip(
          label: Text(
            '${tr('Status', 'Status')}: ${_localOptions.status!.label}',
            style: const TextStyle(fontSize: 11.5),
          ),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onDeleted: () {
            setState(() {
              _localOptions = _localOptions.copyWith(clearStatus: true);
              _items = _localOptions.applyTo(_rawItems);
            });
          },
        ),
      );
    }
    for (final tag in _localOptions.includedTags) {
      chips.add(
        InputChip(
          avatar: Icon(Icons.check_rounded, size: 15, color: cs.onPrimaryContainer),
          label: Text(
            tag,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: cs.onPrimaryContainer,
            ),
          ),
          backgroundColor: cs.primaryContainer,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onDeleted: () {
            setState(() {
              _localOptions = _localOptions.copyWith(
                includedTags: _localOptions.includedTags.where((e) => e != tag).toSet(),
              );
              _items = _localOptions.applyTo(_rawItems);
            });
          },
        ),
      );
    }
    for (final tag in _localOptions.excludedTags) {
      chips.add(
        InputChip(
          avatar: Icon(Icons.close_rounded, size: 15, color: cs.onErrorContainer),
          label: Text(
            tag,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: cs.onErrorContainer,
            ),
          ),
          backgroundColor: cs.errorContainer,
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onDeleted: () {
            setState(() {
              _localOptions = _localOptions.copyWith(
                excludedTags: _localOptions.excludedTags.where((e) => e != tag).toSet(),
              );
              _items = _localOptions.applyTo(_rawItems);
            });
          },
        ),
      );
    }

    return Container(
      height: 40,
      color: cs.surfaceContainerLow,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          for (final chip in chips) ...[
            chip,
            const SizedBox(width: 6),
          ],
          ActionChip(
            label: Text(tr('Reset Semua', 'Reset all'), style: TextStyle(fontSize: 11.5)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: _resetFilters,
          ),
        ],
      ),
    );
  }

  Widget _buildBody(Set<String> libraryIds) {
    if (_items.isEmpty && _loading) {
      return LoadingStateView(message: tr('Memuat dari ${widget.source.name}...', 'Loading from ${widget.source.name}...'));
    }
    if (_items.isEmpty && _error != null) {
      return ErrorStateView(
        error: _error!,
        onRetry: () => _load(reset: true),
        onOpenWebView: (!widget.source.isLocal &&
                WebViewPlatformService.supportsInternalWebView &&
                widget.source.baseUrl.trim().isNotEmpty)
            ? _openSourceInWebView
            : null,
      );
    }
    if (_items.isEmpty) {
      return EmptyStateView(
        icon: widget.source.isLocal
            ? Icons.folder_open_rounded
            : Icons.search_off_rounded,
        title: widget.source.isLocal
            ? tr('Folder Local Source masih kosong', 'Local Source folder is empty')
            : tr('Tidak ada hasil ditemukan', 'No results found'),
        message: widget.source.isLocal
            ? tr('Impor file .cbz/.zip atau letakkan folder komik di folder Local Source.', 'Import .cbz/.zip files or put comic folders in the Local Source folder.')
            : tr('Coba ubah filter, kata kunci lain, atau ganti tab Populer/Terbaru.', 'Try other filters or keywords, or switch between Popular/Latest.'),
        action: _hasActiveFilters
            ? FilledButton.tonal(
                onPressed: _resetFilters,
                child: Text(tr('Reset Filter', 'Reset filters')),
              )
            : null,
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cols = (constraints.maxWidth / 155).floor().clamp(2, 8);
          return GridView.builder(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              12,
              12,
              12,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 10,
              mainAxisSpacing: 12,
              childAspectRatio: 0.66,
            ),
            itemCount: _items.length + (_loading ? 1 : 0),
            itemBuilder: (context, index) {
              if (index >= _items.length) {
                return const Center(child: CircularProgressIndicator());
              }
              final manga = _items[index].copyWith(
                inLibrary: libraryIds.contains(_items[index].id),
              );
              final showBadge = ref
                      .watch(settingsProvider)
                      .value
                      ?.showInLibraryBadgeOnBrowse ??
                  true;
              return MangaCard(
                manga: manga,
                displayMode: LibraryDisplayMode.compactGrid,
                showInLibraryBadge: showBadge,
                showChapterBadges: false,
                headers: widget.source.defaultHeaders,
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => MangaDetailScreen(manga: manga),
                    ),
                  );
                  ref.invalidate(libraryProvider);
                },
              );
            },
          );
        },
      ),
    );
  }
}
