import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/app_settings.dart';
import '../../models/category.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import 'widgets/manga_card.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, this.onJumpToBrowse});

  final VoidCallback? onJumpToBrowse;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _searching = false;
  String _searchQuery = '';
  bool _filterUnread = false;
  bool _filterDownloaded = false;
  bool _filterCompleted = false;
  bool _filterStarted = false;
  int _selectedCategoryIndex = 0;

  @override
  Widget build(BuildContext context) {
    final libraryAsync = ref.watch(libraryProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final updateProgress = ref.watch(libraryUpdateProvider);

    final categories = categoriesAsync.value ??
        const [MangaCategory(id: 1, name: 'Default', sortOrder: 0, isDefault: true)];

    final allTabs = <MangaCategory?>[null, ...categories];
    if (_selectedCategoryIndex >= allTabs.length) {
      _selectedCategoryIndex = 0;
    }
    final activeCategory = allTabs[_selectedCategoryIndex];

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Cari di Library...',
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : const Text('Library'),
        actions: [
          IconButton(
            tooltip: _searching ? 'Tutup pencarian' : 'Cari di Library',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) _searchQuery = '';
              });
            },
          ),
          IconButton(
            tooltip: 'Filter, Sortir & Tampilan',
            icon: Badge(
              isLabelVisible: _filterUnread ||
                  _filterDownloaded ||
                  _filterCompleted ||
                  _filterStarted,
              child: const Icon(Icons.filter_list),
            ),
            onPressed: () => _showFilterSortSheet(context, settings),
          ),
          IconButton(
            tooltip: 'Perbarui Chapter Library',
            icon: updateProgress.isRunning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            onPressed: updateProgress.isRunning
                ? null
                : () async {
                    final result = await ref
                        .read(libraryUpdateProvider.notifier)
                        .runUpdate(categoryId: activeCategory?.id);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Update selesai: ${result.newChaptersFound} chapter baru'
                          '${result.errors > 0 ? ' (${result.errors} error)' : ''}',
                        ),
                      ),
                    );
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          if (updateProgress.isRunning)
            Material(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Memeriksa (${updateProgress.current + 1}/${updateProgress.total}): ${updateProgress.currentTitle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(value: updateProgress.fraction),
                  ],
                ),
              ),
            ),
          if (allTabs.length > 1)
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                itemCount: allTabs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final cat = allTabs[index];
                  final selected = index == _selectedCategoryIndex;
                  return ChoiceChip(
                    label: Text(cat == null ? 'Semua' : cat.name),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryIndex = index),
                  );
                },
              ),
            ),
          if (_filterUnread ||
              _filterDownloaded ||
              _filterCompleted ||
              _filterStarted)
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                children: [
                  if (_filterUnread) ...[
                    InputChip(
                      label: const Text('Belum Dibaca',
                          style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterUnread = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterDownloaded) ...[
                    InputChip(
                      label:
                          const Text('Terunduh', style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () =>
                          setState(() => _filterDownloaded = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterCompleted) ...[
                    InputChip(
                      label:
                          const Text('Tamat', style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterCompleted = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterStarted) ...[
                    InputChip(
                      label: const Text('Sudah Dimulai',
                          style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterStarted = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ActionChip(
                    label: const Text('Reset Filter',
                        style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _filterUnread = false;
                      _filterDownloaded = false;
                      _filterCompleted = false;
                      _filterStarted = false;
                    }),
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: libraryAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(child: Text('Error memuat library: $err')),
              data: (allManga) {
                final filtered = _applyFiltersAndSort(
                  allManga,
                  categoryId: activeCategory?.id,
                  settings: settings,
                );

                if (filtered.isEmpty) {
                  return _buildEmptyState(context, hasAnyManga: allManga.isNotEmpty);
                }

                return RefreshIndicator(
                  onRefresh: () async {
                    await ref
                        .read(libraryUpdateProvider.notifier)
                        .runUpdate(categoryId: activeCategory?.id);
                  },
                  child: _buildMangaCollection(context, filtered, settings),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Manga> _applyFiltersAndSort(
    List<Manga> items, {
    required int? categoryId,
    required AppSettings settings,
  }) {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = items.where((m) {
      if (categoryId != null && !m.categoryIds.contains(categoryId)) {
        return false;
      }
      if (q.isNotEmpty &&
          !m.title.toLowerCase().contains(q) &&
          !m.author.toLowerCase().contains(q)) {
        return false;
      }
      if (_filterUnread && m.unreadCount <= 0) return false;
      if (_filterDownloaded && m.downloadedCount <= 0) return false;
      if (_filterCompleted && m.status != MangaStatus.completed) return false;
      if (_filterStarted && m.lastReadAt <= 0) return false;
      return true;
    }).toList();

    filtered.sort((a, b) {
      int cmp;
      switch (settings.librarySortBy) {
        case LibrarySortBy.alphabetical:
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case LibrarySortBy.lastRead:
          cmp = b.lastReadAt.compareTo(a.lastReadAt);
        case LibrarySortBy.unreadCount:
          cmp = b.unreadCount.compareTo(a.unreadCount);
        case LibrarySortBy.dateAdded:
          cmp = b.addedAt.compareTo(a.addedAt);
        case LibrarySortBy.lastUpdated:
          cmp = b.lastUpdatedAt.compareTo(a.lastUpdatedAt);
      }
      return settings.librarySortAscending ? cmp : -cmp;
    });

    return filtered;
  }

  Widget _buildMangaCollection(
    BuildContext context,
    List<Manga> items,
    AppSettings settings,
  ) {
    final registry = ref.watch(sourceRegistryProvider);

    if (settings.libraryDisplayMode == LibraryDisplayMode.list) {
      return ListView.separated(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final manga = items[index];
          final headers = registry.getById(manga.sourceId)?.defaultHeaders ?? const {};
          return MangaCard(
            manga: manga,
            displayMode: LibraryDisplayMode.list,
            showChapterBadges: settings.showLibraryBadges,
            headers: headers,
            onTap: () => _openDetail(manga),
          );
        },
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final autoCols = (constraints.maxWidth / 150).floor().clamp(2, 8);
        final crossAxisCount =
            settings.gridColumns > 0 ? settings.gridColumns : autoCols;

        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 10,
            mainAxisSpacing: 12,
            childAspectRatio:
                settings.libraryDisplayMode == LibraryDisplayMode.compactGrid
                    ? 0.68
                    : 0.58,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final manga = items[index];
            final headers =
                registry.getById(manga.sourceId)?.defaultHeaders ?? const {};
            return MangaCard(
              manga: manga,
              displayMode: settings.libraryDisplayMode,
              showChapterBadges: settings.showLibraryBadges,
              headers: headers,
              onTap: () => _openDetail(manga),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context, {required bool hasAnyManga}) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasAnyManga
                  ? Icons.filter_alt_off_outlined
                  : Icons.collections_bookmark_outlined,
              size: 64,
              color: cs.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              hasAnyManga
                  ? 'Tidak ada judul yang cocok dengan filter.'
                  : 'Library kamu masih kosong',
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              hasAnyManga
                  ? 'Coba ubah filter atau kata kunci pencarian.'
                  : 'Jelajahi komik dari MangaDex, Local Source, atau pasang extension di tab Browse.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            if (!hasAnyManga && widget.onJumpToBrowse != null)
              FilledButton.icon(
                onPressed: widget.onJumpToBrowse,
                icon: const Icon(Icons.explore_outlined),
                label: const Text('Buka Browse'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDetail(Manga manga) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MangaDetailScreen(manga: manga),
      ),
    );
    ref.invalidate(libraryProvider);
    ref.invalidate(updatesProvider);
    ref.invalidate(historyProvider);
  }

  void _showFilterSortSheet(BuildContext context, AppSettings currentSettings) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final settings =
                ref.watch(settingsProvider).value ?? currentSettings;
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Filter', style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                          label: const Text('Belum Dibaca'),
                          selected: _filterUnread,
                          onSelected: (v) {
                            setState(() => _filterUnread = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: const Text('Terunduh'),
                          selected: _filterDownloaded,
                          onSelected: (v) {
                            setState(() => _filterDownloaded = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: const Text('Tamat'),
                          selected: _filterCompleted,
                          onSelected: (v) {
                            setState(() => _filterCompleted = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: const Text('Sudah Dimulai'),
                          selected: _filterStarted,
                          onSelected: (v) {
                            setState(() => _filterStarted = v);
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Sortir',
                            style: Theme.of(context).textTheme.titleSmall),
                        TextButton.icon(
                          icon: Icon(settings.librarySortAscending
                              ? Icons.arrow_upward
                              : Icons.arrow_downward),
                          label: Text(settings.librarySortAscending
                              ? 'Menaik'
                              : 'Menurun'),
                          onPressed: () {
                            ref.read(settingsProvider.notifier).updateSettings(
                                  (s) => s.copyWith(
                                    librarySortAscending:
                                        !s.librarySortAscending,
                                  ),
                                );
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: LibrarySortBy.values.map((sort) {
                        return ChoiceChip(
                          label: Text(sort.label),
                          selected: settings.librarySortBy == sort,
                          onSelected: (_) {
                            ref.read(settingsProvider.notifier).updateSettings(
                                  (s) => s.copyWith(librarySortBy: sort),
                                );
                            setSheetState(() {});
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Text('Tampilan',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: LibraryDisplayMode.values.map((mode) {
                        return ChoiceChip(
                          label: Text(mode.label),
                          selected: settings.libraryDisplayMode == mode,
                          onSelected: (_) {
                            ref.read(settingsProvider.notifier).updateSettings(
                                  (s) => s.copyWith(libraryDisplayMode: mode),
                                );
                            setSheetState(() {});
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text('Kolom Grid: '),
                        Text(
                          settings.gridColumns == 0
                              ? 'Otomatis'
                              : '${settings.gridColumns}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    Slider(
                      value: settings.gridColumns.toDouble(),
                      min: 0,
                      max: 7,
                      divisions: 7,
                      label: settings.gridColumns == 0
                          ? 'Auto'
                          : '${settings.gridColumns}',
                      onChanged: (v) {
                        ref.read(settingsProvider.notifier).updateSettings(
                              (s) => s.copyWith(gridColumns: v.round()),
                            );
                        setSheetState(() {});
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
