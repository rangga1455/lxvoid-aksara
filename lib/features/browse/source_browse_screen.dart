import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/utils/security_guard.dart';
import '../../extensions/engines/local_source.dart';
import '../../extensions/manga_source.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/source_filter.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import 'widgets/source_filter_sheet.dart';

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
  final List<Manga> _items = [];
  int _page = 1;
  bool _hasNextPage = true;
  bool _loading = false;
  int _requestToken = 0;
  String? _error;
  bool _showSearchBar = false;

  List<SourceFilter> _filters = const [];
  bool _filtersLoaded = false;
  bool _loadingFilters = false;

  bool get _hasActiveFilters => _filters.hasActiveFilters;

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
        final fetched = await widget.source.getFilters();
        final matched = applyPresetToFilters(fetched, preset);
        if (!mounted || token != _requestToken) return;
        _filters = fetched;
        _filtersLoaded = true;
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
    String norm(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');

    var matched = false;

    // Helper to find top-level select+text pair (used by Doujindesu-style "Filter Tipe" + "Nama")
    bool trySelectPlusText(List<String> optionKeywords, String textVal) {
      SelectSourceFilter? typeSelect;
      int? optionIdx;
      for (final f in filters.whereType<SelectSourceFilter>()) {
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
      final textFilter = filters.whereType<TextSourceFilter>().firstOrNull;
      if (textFilter == null) return false;
      typeSelect.selectedIndex = optionIdx;
      textFilter.state = textVal;
      return true;
    }

    // 1. Genre / Tag
    if (preset.genre != null && preset.genre!.trim().isNotEmpty) {
      final target = norm(preset.genre!);
      bool matchNode(SourceFilter f) {
        if (f is GroupSourceFilter) {
          for (final child in f.filters) {
            if (matchNode(child)) return true;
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
        if (matchNode(f)) {
          matched = true;
          break;
        }
      }
      if (!matched) {
        matched = trySelectPlusText(
          const ['genre', 'tag'],
          preset.genre!.trim(),
        );
      }
    }

    // 2. Author / Artist
    if (preset.author != null && preset.author!.trim().isNotEmpty) {
      final authorText = preset.author!.trim();
      for (final f in filters.whereType<TextSourceFilter>()) {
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
      for (final f in filters.whereType<SelectSourceFilter>()) {
        for (var i = 0; i < f.values.length; i++) {
          if (norm(f.values[i]) == valNorm) {
            f.selectedIndex = i;
            matched = true;
            break;
          }
        }
        if (matched) break;
      }

      // Or direct match in a TextFilter (e.g., Tahun Rilis)
      if (!matched) {
        for (final f in filters.whereType<TextSourceFilter>()) {
          final fn = f.name.toLowerCase();
          if (fn.contains(labelLower) ||
              (labelLower == 'tahun' && fn.contains('year'))) {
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
    final hasActiveFilters = _hasActiveFilters;

    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _page = 1;
        _hasNextPage = true;
        _items.clear();
      }
    });

    try {
      final result = switch (targetMode) {
        SourceBrowseMode.popular => await widget.source.fetchPopular(targetPage),
        SourceBrowseMode.latest => await widget.source.fetchLatest(targetPage),
        SourceBrowseMode.search => hasActiveFilters
            ? await widget.source.searchWithFilters(
                query,
                targetPage,
                activeFilters,
              )
            : await widget.source.search(query, targetPage),
        SourceBrowseMode.filtered => await widget.source.searchWithFilters(
            query,
            targetPage,
            activeFilters,
          ),
      };

      if (!mounted || token != _requestToken) return;
      final existingIds = _items.map((e) => e.id).toSet();
      final deduped =
          result.items.where((m) => !existingIds.contains(m.id)).toList();
      setState(() {
        _items.addAll(deduped);
        _hasNextPage = result.hasNextPage;
        _page = targetPage + 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _openFilterSheet() async {
    if (!widget.source.supportsFilters) return;
    if (!_filtersLoaded) {
      setState(() => _loadingFilters = true);
      try {
        final fetched = await widget.source.getFilters();
        if (!mounted) return;
        setState(() {
          _filters = fetched;
          _filtersLoaded = true;
          _loadingFilters = false;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _loadingFilters = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memuat filter source: $e')),
        );
        return;
      }
    }

    if (!mounted) return;
    final updated = await showSourceFilterSheet(
      context,
      sourceName: widget.source.name,
      filters: _filters,
    );
    if (updated == null || !mounted) return;

    setState(() {
      _filters = updated;
      if (_filters.hasActiveFilters) {
        _mode = SourceBrowseMode.filtered;
      } else if (_searchController.text.trim().isNotEmpty) {
        _mode = SourceBrowseMode.search;
      } else {
        _mode = SourceBrowseMode.popular;
      }
    });
    _load(reset: true);
  }

  void _resetFilters() {
    setState(() {
      _filters = _filters.resetAll();
      _mode = _searchController.text.trim().isNotEmpty
          ? SourceBrowseMode.search
          : SourceBrowseMode.popular;
    });
    _load(reset: true);
  }

  Future<void> _importLocalArchive() async {
    if (widget.source is! LocalSource) return;
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Pilih File Komik (.cbz / .zip)',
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
      SnackBar(content: Text('$copied arsip berhasil diimpor ke Local Source')),
    );
    _filtersLoaded = false;
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final libraryIds = (ref.watch(libraryProvider).value ?? const [])
        .map((m) => m.id)
        .toSet();
    final activeFilterCount = _filters.activeFilterCount;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: _showSearchBar
            ? TextField(
                controller: _searchController,
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Cari di ${widget.source.name}...',
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
                onSubmitted: (_) {
                  _mode = _hasActiveFilters
                      ? SourceBrowseMode.filtered
                      : SourceBrowseMode.search;
                  _load(reset: true);
                },
              )
            : Text(widget.source.name),
        actions: [
          IconButton(
            tooltip: _showSearchBar ? 'Tutup pencarian' : 'Cari',
            icon: Icon(_showSearchBar ? Icons.close : Icons.search_rounded),
            onPressed: () {
              setState(() {
                _showSearchBar = !_showSearchBar;
                if (!_showSearchBar) {
                  _searchController.clear();
                  if (_mode == SourceBrowseMode.search) {
                    _mode = _hasActiveFilters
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
          if (widget.source.supportsFilters)
            IconButton(
              tooltip: 'Filter Genre, Urutan & Lainnya',
              icon: _loadingFilters
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Badge(
                      isLabelVisible: activeFilterCount > 0,
                      label: Text('$activeFilterCount'),
                      child: const Icon(Icons.tune_rounded),
                    ),
              onPressed: _loadingFilters ? null : _openFilterSheet,
            ),
          if (widget.source.isLocal)
            IconButton(
              tooltip: 'Impor file .cbz / .zip ke Local Source',
              icon: const Icon(Icons.upload_file_outlined),
              onPressed: _importLocalArchive,
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('Populer'),
                  selected: _mode == SourceBrowseMode.popular,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    setState(() => _mode = SourceBrowseMode.popular);
                    _load(reset: true);
                  },
                ),
                const SizedBox(width: 8),
                if (widget.source.supportsLatest)
                  ChoiceChip(
                    label: const Text('Terbaru'),
                    selected: _mode == SourceBrowseMode.latest,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _mode = SourceBrowseMode.latest);
                      _load(reset: true);
                    },
                  ),
                const Spacer(),
                if (widget.source.supportsFilters)
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          activeFilterCount > 0 ? cs.primaryContainer : null,
                      foregroundColor:
                          activeFilterCount > 0 ? cs.onPrimaryContainer : null,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    onPressed: _loadingFilters ? null : _openFilterSheet,
                    icon: const Icon(Icons.tune_rounded, size: 17),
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
                    onPressed: _importLocalArchive,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Impor'),
                  ),
                ],
              ],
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
                if (!_filters.hasActiveFilters) {
                  _resetFilters();
                } else {
                  _load(reset: true);
                }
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
                if (!_filters.hasActiveFilters) {
                  _resetFilters();
                } else {
                  _load(reset: true);
                }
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
                if (!_filters.hasActiveFilters) {
                  _resetFilters();
                } else {
                  _load(reset: true);
                }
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
                if (!_filters.hasActiveFilters) {
                  _resetFilters();
                } else {
                  _load(reset: true);
                }
              },
            ),
          );
        } else if (f is TextSourceFilter && f.isModified) {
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
                if (!_filters.hasActiveFilters) {
                  _resetFilters();
                } else {
                  _load(reset: true);
                }
              },
            ),
          );
        }
      }
    }

    collect(_filters);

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
            label: const Text('Reset Semua', style: TextStyle(fontSize: 11.5)),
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
      return const Center(child: CircularProgressIndicator());
    }
    if (_items.isEmpty && _error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off_rounded, size: 48),
              const SizedBox(height: 12),
              Text(
                'Gagal memuat dari ${widget.source.name}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                _error!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _load(reset: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.source.isLocal
                    ? Icons.folder_open_rounded
                    : Icons.search_off_rounded,
                size: 56,
              ),
              const SizedBox(height: 12),
              Text(
                widget.source.isLocal
                    ? 'Folder Local Source masih kosong'
                    : 'Tidak ada hasil ditemukan',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                widget.source.isLocal
                    ? 'Klik "Impor" di atas, atau letakkan folder komik / file .cbz ke folder Local Source di Settings.'
                    : 'Coba ubah filter genre/urutan, kata kunci lain, atau ganti tab Populer/Terbaru.',
                textAlign: TextAlign.center,
              ),
              if (_hasActiveFilters) ...[
                const SizedBox(height: 14),
                FilledButton.tonal(
                  onPressed: _resetFilters,
                  child: const Text('Reset Filter'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cols = (constraints.maxWidth / 155).floor().clamp(2, 8);
          return GridView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(12),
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
