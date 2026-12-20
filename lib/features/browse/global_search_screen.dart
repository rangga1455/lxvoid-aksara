import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../extensions/manga_source.dart';
import '../../models/app_settings.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/source_filter.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import 'global_search_filters.dart';
import 'source_browse_screen.dart';
import '../../core/l10n/app_language.dart';

class _SourceSearchResult {
  const _SourceSearchResult({
    required this.source,
    this.items = const [],
    this.isLoading = false,
    this.error,
    this.note,
  });

  final MangaSource source;
  final List<Manga> items;
  final bool isLoading;
  final String? error;

  /// Short explanation of how the filters were applied for this source.
  final String? note;
}

class GlobalSearchScreen extends ConsumerStatefulWidget {
  const GlobalSearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  ConsumerState<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends ConsumerState<GlobalSearchScreen> {
  static const _filterLoadTimeout = Duration(seconds: 15);

  final _controller = TextEditingController();
  final Map<String, _SourceSearchResult> _results = {};

  /// Filter lists per source id, loaded once per screen.
  final Map<String, Future<List<SourceFilter>>> _filterCache = {};

  GlobalSearchOptions _options = const GlobalSearchOptions();
  String _lastQuery = '';
  int _searchToken = 0;

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuery;
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runGlobalSearch(widget.initialQuery.trim());
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<List<SourceFilter>> _filtersFor(MangaSource source) {
    return _filterCache.putIfAbsent(source.id, () async {
      try {
        return await source.getFilters().timeout(_filterLoadTimeout);
      } catch (_) {
        return const <SourceFilter>[];
      }
    });
  }

  List<MangaSource> _targetSources() => ref
      .read(sourceRegistryProvider)
      .allSources
      .where((s) => _options.acceptsLanguage(s.lang))
      .toList();

  Future<void> _runGlobalSearch(String query) async {
    final trimmed = query.trim();
    // A genre/status filter alone is enough to browse without a title.
    if (trimmed.isEmpty && !_options.hasGenreOrStatus) return;
    FocusScope.of(context).unfocus();
    if (trimmed.isNotEmpty) {
      ref.read(settingsProvider.notifier).updateSettings(
        (s) => s.copyWith(
          recentGlobalSearches: AppSettings.pushRecentSearch(
            s.recentGlobalSearches,
            trimmed,
          ),
        ),
      );
    }

    final token = ++_searchToken;
    final options = _options;
    final sources = _targetSources();
    setState(() {
      _lastQuery = trimmed;
      _results.clear();
      for (final s in sources) {
        _results[s.id] = _SourceSearchResult(source: s, isLoading: true);
      }
    });

    await Future.wait(
      sources.map((source) async {
        _SourceSearchResult result;
        try {
          result = await _searchOne(source, trimmed, options);
        } catch (e) {
          result = _SourceSearchResult(source: source, error: e.toString());
        }
        if (!mounted || token != _searchToken) return;
        setState(() => _results[source.id] = result);
      }),
    );
  }

  Future<_SourceSearchResult> _searchOne(
    MangaSource source,
    String query,
    GlobalSearchOptions options,
  ) async {
    if (!options.hasGenreOrStatus) {
      final res = await source.search(query, 1);
      return _SourceSearchResult(source: source, items: res.items);
    }

    AppliedSourceFilters? applied;
    if (source.supportsFilters) {
      final filters = await _filtersFor(source);
      if (filters.isNotEmpty) {
        applied = applyGlobalOptions(filters, options);
      }
    }

    final usedSourceFilters = applied != null && applied.changedAnything;
    if (!usedSourceFilters && query.isEmpty) {
      // Without a title and without matching filters there is nothing to ask.
      return _SourceSearchResult(
        source: source,
        note: tr('Sumber ini tidak punya filter genre/status yang cocok.', 'This source has no matching genre/status filter.'),
      );
    }

    final res = usedSourceFilters
        ? await source.searchWithFilters(query, 1, applied.filters)
        : await source.search(query, 1);

    final items = res.items
        .where(
          (m) => mangaMatchesOptions(
            m,
            options,
            skipGenres: applied?.matchedGenres ?? const {},
            skipStatus: applied?.statusApplied ?? false,
          ),
        )
        .toList();

    final wantedGenres = options.genres.keys.map(normalizeGenre).toSet();
    final missing = wantedGenres.difference(applied?.matchedGenres ?? {});
    String? note;
    if (usedSourceFilters && missing.isEmpty) {
      note = null;
    } else if (usedSourceFilters) {
      note = tr('Sebagian genre tidak ada di filter source; disaring dari hasil.', 'Some genres are not in the source filter; results are filtered instead.');
    } else {
      note = tr('Filter disaring dari hasil pencarian judul.', 'Filters applied to the title search results.');
    }

    return _SourceSearchResult(source: source, items: items, note: note);
  }

  Future<void> _openFilterSheet() async {
    final sources = ref.read(sourceRegistryProvider).allSources;
    final languages = sources.map((s) => s.lang.toLowerCase()).toSet().toList()
      ..sort();
    final discovered = _discoverGenres(sources);

    final picked = await showModalBottomSheet<GlobalSearchOptions>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _GlobalSearchFilterSheet(
        initial: _options,
        languages: languages,
        discoveredGenres: discovered,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _options = picked);
    if (_controller.text.trim().isNotEmpty || picked.hasGenreOrStatus) {
      _runGlobalSearch(_controller.text);
    }
  }

  Future<List<String>> _discoverGenres(List<MangaSource> sources) async {
    final lists = await Future.wait(
      sources.where((s) => s.supportsFilters).map(_filtersFor),
    );
    final byKey = <String, String>{
      for (final g in kCommonGenres) normalizeGenre(g): g,
    };
    for (final list in lists) {
      for (final name in collectGenreNames(list)) {
        byKey.putIfAbsent(normalizeGenre(name), () => name);
      }
    }
    byKey.remove('');
    final out = byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  int _rank(_SourceSearchResult r) {
    if (r.items.isNotEmpty) return 0;
    if (r.isLoading) return 1;
    if (r.error == null) return 2;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final libraryIds = (ref.watch(libraryProvider).value ?? const [])
        .map((m) => m.id)
        .toSet();
    final rows = _results.values
        .where(
          (r) =>
              !_options.hideEmptySources ||
              r.isLoading ||
              r.items.isNotEmpty,
        )
        .toList()
      ..sort((a, b) {
        final byRank = _rank(a).compareTo(_rank(b));
        if (byRank != 0) return byRank;
        return b.items.length.compareTo(a.items.length);
      });
    final loadingCount = _results.values.where((r) => r.isLoading).length;
    final withResults = _results.values.where((r) => r.items.isNotEmpty).length;

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: widget.initialQuery.isEmpty,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr('Cari judul di semua sumber aktif...', 'Search titles in all active sources...'),
            border: InputBorder.none,
            filled: false,
          ),
          onSubmitted: _runGlobalSearch,
        ),
        actions: [
          IconButton(
            tooltip: tr('Filter (genre, status, bahasa)', 'Filter (genre, status, language)'),
            onPressed: _openFilterSheet,
            icon: Badge(
              isLabelVisible: _options.activeCount > 0,
              label: Text('${_options.activeCount}'),
              child: const Icon(Icons.tune_rounded),
            ),
          ),
          IconButton(
            tooltip: tr('Cari', 'Search'),
            icon: const Icon(Icons.search),
            onPressed: () => _runGlobalSearch(_controller.text),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_options.activeCount > 0)
            _ActiveFilterBar(
              options: _options,
              onChanged: (o) {
                setState(() => _options = o);
                _runGlobalSearch(_controller.text);
              },
              onEdit: _openFilterSheet,
            ),
          if (_results.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      loadingCount > 0
                          ? tr('Mencari di ${_results.length} sumber... ($loadingCount tersisa)', 'Searching ${_results.length} sources... ($loadingCount left)')
                          : tr('$withResults dari ${_results.length} sumber punya hasil', '$withResults of ${_results.length} sources have results'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: rows.isEmpty
                ? _buildEmptyOrRecent(context)
                : ListView.builder(
                    padding: EdgeInsets.only(
                      bottom: 24 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: rows.length,
                    itemBuilder: (context, index) => _buildRow(
                      context,
                      rows[index],
                      libraryIds,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyOrRecent(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final recents =
        ref.watch(settingsProvider).value?.recentGlobalSearches ?? const [];
    if (_results.isEmpty && recents.isNotEmpty) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Riwayat Pencarian', 'Recent searches'),
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              TextButton(
                onPressed: () => ref
                    .read(settingsProvider.notifier)
                    .updateSettings(
                      (s) => s.copyWith(recentGlobalSearches: const []),
                    ),
                child: Text(tr('Hapus semua', 'Clear all')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in recents)
                InputChip(
                  avatar: const Icon(Icons.search_rounded, size: 16),
                  label: Text(q),
                  onPressed: () {
                    _controller.text = q;
                    _runGlobalSearch(q);
                  },
                  onDeleted: () => ref
                      .read(settingsProvider.notifier)
                      .updateSettings(
                        (s) => s.copyWith(
                          recentGlobalSearches: s.recentGlobalSearches
                              .where((e) => e != q)
                              .toList(),
                        ),
                      ),
                ),
            ],
          ),
        ],
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _results.isEmpty
              ? tr(
                  'Ketik judul komik, atau pilih genre lewat tombol filter, lalu cari di semua extension aktif.',
                  'Type a comic title, or pick genres with the filter button, then search all active extensions.',
                )
              : tr(
                  'Tidak ada sumber yang memberi hasil.',
                  'No source returned results.',
                ),
          textAlign: TextAlign.center,
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    _SourceSearchResult r,
    Set<String> libraryIds,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          title: Text(
            r.source.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            [
              r.source.lang.toUpperCase(),
              if (!r.isLoading && r.items.isNotEmpty) tr('${r.items.length} hasil', '${r.items.length} results'),
              if (r.note != null) r.note!,
            ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: tr('Buka di sumber', 'Open in source'),
            icon: const Icon(Icons.arrow_forward),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SourceBrowseScreen(
                    source: r.source,
                    initialMode: SourceBrowseMode.search,
                    initialQuery: _lastQuery,
                  ),
                ),
              );
            },
          ),
        ),
        if (r.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: LinearProgressIndicator(),
          )
        else if (r.error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              'Error: ${r.error}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: cs.error),
            ),
          )
        else if (r.items.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(tr('Tidak ada hasil.', 'No results.')),
          )
        else
          SizedBox(
            height: 210,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: r.items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, idx) {
                final manga = r.items[idx].copyWith(
                  inLibrary: libraryIds.contains(r.items[idx].id),
                );
                return SizedBox(
                  width: 132,
                  child: MangaCard(
                    manga: manga,
                    displayMode: LibraryDisplayMode.compactGrid,
                    showInLibraryBadge: true,
                    showChapterBadges: false,
                    headers: r.source.defaultHeaders,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => MangaDetailScreen(manga: manga),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        const Divider(height: 16),
      ],
    );
  }
}

/// Horizontal strip of the active filters; tap a chip to remove it.
class _ActiveFilterBar extends StatelessWidget {
  const _ActiveFilterBar({
    required this.options,
    required this.onChanged,
    required this.onEdit,
  });

  final GlobalSearchOptions options;
  final ValueChanged<GlobalSearchOptions> onChanged;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chips = <Widget>[
      for (final e in options.genres.entries)
        InputChip(
          label: Text(e.key),
          avatar: Icon(
            e.value == FilterTriState.include
                ? Icons.add_rounded
                : Icons.remove_rounded,
            size: 16,
            color: e.value == FilterTriState.include ? cs.primary : cs.error,
          ),
          onDeleted: () {
            final next = Map<String, FilterTriState>.from(options.genres)
              ..remove(e.key);
            onChanged(options.copyWith(genres: next));
          },
        ),
      if (options.status != GlobalStatusFilter.any)
        InputChip(
          label: Text(options.status.label),
          onDeleted: () =>
              onChanged(options.copyWith(status: GlobalStatusFilter.any)),
        ),
      if (options.languages.isNotEmpty)
        InputChip(
          label: Text(
            options.languages.map((l) => l.toUpperCase()).join(', '),
          ),
          onDeleted: () => onChanged(options.copyWith(languages: const {})),
        ),
      if (options.hideEmptySources)
        InputChip(
          label: Text(tr('Hanya yang ada hasil', 'Only with results')),
          onDeleted: () =>
              onChanged(options.copyWith(hideEmptySources: false)),
        ),
    ];

    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          for (final c in chips) ...[c, const SizedBox(width: 6)],
          ActionChip(
            avatar: const Icon(Icons.edit_rounded, size: 16),
            label: Text(tr('Ubah', 'Change')),
            onPressed: onEdit,
          ),
        ],
      ),
    );
  }
}

class _GlobalSearchFilterSheet extends StatefulWidget {
  const _GlobalSearchFilterSheet({
    required this.initial,
    required this.languages,
    required this.discoveredGenres,
  });

  final GlobalSearchOptions initial;
  final List<String> languages;
  final Future<List<String>> discoveredGenres;

  @override
  State<_GlobalSearchFilterSheet> createState() =>
      _GlobalSearchFilterSheetState();
}

class _GlobalSearchFilterSheetState extends State<_GlobalSearchFilterSheet> {
  late GlobalSearchOptions _options = widget.initial;
  String _genreQuery = '';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.8,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (context, scrollController) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Filter Pencarian Global', 'Global search filters'),
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(
                    () => _options = const GlobalSearchOptions(),
                  ),
                  child: Text('Reset'),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              children: [
                Text('Status', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<GlobalStatusFilter>(
                  segments: [
                    for (final s in GlobalStatusFilter.values)
                      ButtonSegment(value: s, label: Text(s.label)),
                  ],
                  selected: {_options.status},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(
                    () => _options = _options.copyWith(status: v.first),
                  ),
                ),
                if (widget.languages.length > 1) ...[
                  const SizedBox(height: 18),
                  Text(tr('Bahasa sumber', 'Source language'), style: theme.textTheme.labelLarge),
                  const SizedBox(height: 4),
                  Text(
                    tr('Kosongkan untuk mencari di semua bahasa.', 'Leave empty to search all languages.'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final lang in widget.languages)
                        FilterChip(
                          label: Text(lang.toUpperCase()),
                          selected: _options.languages.contains(lang),
                          onSelected: (on) {
                            final next = Set<String>.from(_options.languages);
                            on ? next.add(lang) : next.remove(lang);
                            setState(
                              () => _options =
                                  _options.copyWith(languages: next),
                            );
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Sembunyikan sumber tanpa hasil', 'Hide sources without results')),
                  value: _options.hideEmptySources,
                  onChanged: (v) => setState(
                    () => _options = _options.copyWith(hideEmptySources: v),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text('Genre', style: theme.textTheme.labelLarge),
                    ),
                    Text(
                      tr('Ketuk: sertakan, ketuk lagi: kecualikan', 'Tap: include, tap again: exclude'),
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search_rounded, size: 20),
                    hintText: tr('Cari genre...', 'Search genres...'),
                  ),
                  onChanged: (v) => setState(() => _genreQuery = v),
                ),
                const SizedBox(height: 10),
                FutureBuilder<List<String>>(
                  future: widget.discoveredGenres,
                  builder: (context, snap) {
                    final all = snap.data ?? kCommonGenres;
                    final q = normalizeGenre(_genreQuery);
                    final shown = all
                        .where((g) => q.isEmpty || normalizeGenre(g).contains(q))
                        .toList();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (snap.connectionState != ConnectionState.done)
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: LinearProgressIndicator(),
                          ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final g in shown) _genreChip(context, g),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(_options),
                  icon: const Icon(Icons.search_rounded),
                  label: Text(tr('Terapkan & Cari', 'Apply & search')),
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _genreChip(BuildContext context, String genre) {
    final cs = Theme.of(context).colorScheme;
    final key = normalizeGenre(genre);
    final state = _options.genres.entries
        .firstWhere(
          (e) => normalizeGenre(e.key) == key,
          orElse: () => MapEntry(genre, FilterTriState.ignore),
        )
        .value;
    final included = state == FilterTriState.include;
    final excluded = state == FilterTriState.exclude;
    return FilterChip(
      label: Text(genre),
      selected: state != FilterTriState.ignore,
      showCheckmark: false,
      avatar: included
          ? Icon(Icons.add_rounded, size: 16, color: cs.primary)
          : excluded
              ? Icon(Icons.remove_rounded, size: 16, color: cs.error)
              : null,
      selectedColor: excluded ? cs.errorContainer : cs.primaryContainer,
      onSelected: (_) =>
          setState(() => _options = _options.toggleGenre(genre)),
    );
  }
}
