import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/debouncer.dart';
import '../../core/widgets/empty_state.dart';
import '../../models/app_settings.dart';
import '../../models/category.dart';
import '../../models/chapter.dart';
import '../../models/custom_tag.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../more/secret_lab_screen.dart';
import 'widgets/manga_card.dart';
import '../../core/l10n/app_language.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key, this.onJumpToBrowse});

  final VoidCallback? onJumpToBrowse;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final Debouncer _searchDebouncer = Debouncer();
  bool _searching = false;
  String _searchQuery = '';

  @override
  void dispose() {
    _searchDebouncer.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    if (value.isEmpty) {
      _searchDebouncer.cancel();
      if (_searchQuery.isNotEmpty) setState(() => _searchQuery = '');
      return;
    }
    _searchDebouncer.run(() {
      if (mounted && _searchQuery != value) {
        setState(() => _searchQuery = value);
      }
    });
  }
  bool _filterUnread = false;
  bool _filterDownloaded = false;
  bool _filterCompleted = false;
  bool _filterStarted = false;
  final Set<int> _includedCustomTagIds = {};
  final Set<int> _excludedCustomTagIds = {};
  int _selectedCategoryIndex = 0;

  // ==================== MULTI-SELECT ====================
  final Set<String> _selectedIds = {};
  bool _selectMode = false; // entered via the "Pilih" button (desktop)
  bool _batchBusy = false;
  List<Manga> _visibleManga = const [];

  bool get _selectionMode => _selectMode || _selectedIds.isNotEmpty;

  int _activeFilterCountFor({required bool labUnlocked}) =>
      (_filterUnread ? 1 : 0) +
      (_filterDownloaded ? 1 : 0) +
      (_filterCompleted ? 1 : 0) +
      (_filterStarted ? 1 : 0) +
      (labUnlocked
          ? _includedCustomTagIds.length + _excludedCustomTagIds.length
          : 0);

  int get _activeFilterCount => _activeFilterCountFor(
        labUnlocked:
            ref.read(settingsProvider).value?.secretLabEnabled == true,
      );

  void _resetFilters() {
    setState(() {
      _filterUnread = false;
      _filterDownloaded = false;
      _filterCompleted = false;
      _filterStarted = false;
      _includedCustomTagIds.clear();
      _excludedCustomTagIds.clear();
    });
  }

  void _toggleSelection(Manga manga) {
    setState(() {
      if (!_selectedIds.remove(manga.id)) _selectedIds.add(manga.id);
    });
  }

  void _exitSelection() {
    setState(() {
      _selectedIds.clear();
      _selectMode = false;
    });
  }

  void _selectAllVisible() {
    setState(() {
      _selectMode = true;
      _selectedIds.addAll(_visibleManga.map((m) => m.id));
    });
  }

  void _onCardTap(Manga manga) {
    if (_selectionMode) {
      _toggleSelection(manga);
    } else {
      _openDetail(manga);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) _exitSelection();
      },
      child: CallbackShortcuts(
        bindings: _selectionMode
            ? {
                const SingleActivator(LogicalKeyboardKey.keyA, control: true):
                    _selectAllVisible,
                const SingleActivator(LogicalKeyboardKey.escape):
                    _exitSelection,
              }
            : const {},
        child: Focus(
          autofocus: _selectionMode,
          child: _buildScaffold(context),
        ),
      ),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final libraryAsync = ref.watch(libraryProvider);
    final categoriesAsync = ref.watch(categoriesProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final updateProgress = ref.watch(libraryUpdateProvider);
    final labUnlocked = settings.secretLabEnabled;
    final mangaCustomTagMap = labUnlocked
        ? (ref.watch(mangaCustomTagMapProvider).value ??
            const <String, Set<int>>{})
        : const <String, Set<int>>{};
    final activeFilterCount = _activeFilterCountFor(labUnlocked: labUnlocked);

    final categories = categoriesAsync.value ??
        const [MangaCategory(id: 1, name: 'Default', sortOrder: 0, isDefault: true)];

    final allTabs = <MangaCategory?>[null, ...categories];
    if (_selectedCategoryIndex >= allTabs.length) {
      _selectedCategoryIndex = 0;
    }
    final activeCategory = allTabs[_selectedCategoryIndex];

    return Scaffold(
      bottomNavigationBar: _selectionMode ? _buildBatchActionBar(context) : null,
      appBar: _selectionMode
          ? _buildSelectionAppBar(context)
          : AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: InputDecoration(
                  hintText: tr('Cari di Koleksi...', 'Search library...'),
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: _onSearchChanged,
              )
            : Text(tr('Koleksi', 'Library')),
        actions: [
          if (MediaQuery.sizeOf(context).width >= 600)
            IconButton(
              tooltip: tr('Pilih Beberapa', 'Select multiple'),
              icon: const Icon(Icons.checklist_rounded),
              onPressed: () => setState(() => _selectMode = true),
            ),
          IconButton(
            tooltip: _searching ? tr('Tutup pencarian', 'Close search') : tr('Cari di Koleksi', 'Search library'),
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              _searchDebouncer.cancel();
              setState(() {
                _searching = !_searching;
                if (!_searching) _searchQuery = '';
              });
            },
          ),
          IconButton(
            tooltip: tr('Filter, Sortir & Tampilan', 'Filter, sort & display'),
            icon: Badge(
              isLabelVisible: activeFilterCount > 0,
              label: Text('$activeFilterCount'),
              child: const Icon(Icons.filter_list),
            ),
            onPressed: () => _showFilterSortSheet(context, settings),
          ),
          IconButton(
            tooltip: tr('Cek chapter baru', 'Check library for new chapters'),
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
                          tr(
                                'Update selesai: ${result.newChaptersFound} chapter baru',
                                'Update done: ${result.newChaptersFound} new chapters',
                              ) +
                              (result.errors > 0
                                  ? ' (${result.errors} error)'
                                  : ''),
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
                      '${tr('Memeriksa', 'Checking')} (${updateProgress.current + 1}/${updateProgress.total}): ${updateProgress.currentTitle}',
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
                    label: Text(
                      cat == null ? tr('Semua', 'All') : cat.displayName,
                    ),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _selectedCategoryIndex = index),
                  );
                },
              ),
            ),
          if (activeFilterCount > 0 && MediaQuery.sizeOf(context).width >= 600)
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                children: [
                  if (_filterUnread) ...[
                    InputChip(
                      label: Text(tr('Belum Dibaca', 'Unread'),
                          style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterUnread = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterDownloaded) ...[
                    InputChip(
                      label:
                          Text(tr('Terunduh', 'Downloaded'), style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () =>
                          setState(() => _filterDownloaded = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterCompleted) ...[
                    InputChip(
                      label:
                          Text(tr('Tamat', 'Completed'), style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterCompleted = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (_filterStarted) ...[
                    InputChip(
                      label: Text(tr('Sudah Dimulai', 'Started'),
                          style: TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      onDeleted: () => setState(() => _filterStarted = false),
                    ),
                    const SizedBox(width: 6),
                  ],
                  ActionChip(
                    label: Text(tr('Reset Filter', 'Reset filters'),
                        style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: _resetFilters,
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: libraryAsync.when(
              loading: () => LoadingStateView(message: tr('Memuat Library...', 'Loading library...')),
              error: (err, _) => ErrorStateView(
                error: err,
                onRetry: () => ref.invalidate(libraryProvider),
              ),
              data: (allManga) {
                final filtered = _applyFiltersAndSort(
                  allManga,
                  categoryId: activeCategory?.id,
                  settings: settings,
                  mangaCustomTagMap: mangaCustomTagMap,
                );
                _visibleManga = filtered;
                // Drop selections that vanished (removed from Library)
                final allIds = allManga.map((m) => m.id).toSet();
                _selectedIds.removeWhere((id) => !allIds.contains(id));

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
    Map<String, Set<int>> mangaCustomTagMap = const {},
  }) {
    final q = _searchQuery.trim().toLowerCase();
    final useCustomTags = settings.secretLabEnabled &&
        (_includedCustomTagIds.isNotEmpty || _excludedCustomTagIds.isNotEmpty);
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
      if (useCustomTags) {
        final tags = mangaCustomTagMap[m.id] ?? const <int>{};
        // Strict AND intersection for included custom tags.
        if (_includedCustomTagIds.isNotEmpty &&
            !tags.containsAll(_includedCustomTagIds)) {
          return false;
        }
        if (_excludedCustomTagIds.isNotEmpty &&
            _excludedCustomTagIds.any(tags.contains)) {
          return false;
        }
      }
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
            selected: _selectedIds.contains(manga.id),
            onTap: () => _onCardTap(manga),
            onLongPress: () => _toggleSelection(manga),
            onSecondaryTap: () => _toggleSelection(manga),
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
              selected: _selectedIds.contains(manga.id),
              onTap: () => _onCardTap(manga),
              onLongPress: () => _toggleSelection(manga),
              onSecondaryTap: () => _toggleSelection(manga),
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context, {required bool hasAnyManga}) {
    return EmptyStateView(
      icon: hasAnyManga
          ? Icons.filter_alt_off_outlined
          : Icons.collections_bookmark_outlined,
      title: hasAnyManga
          ? tr('Tidak ada judul yang cocok', 'No matching titles')
          : tr('Koleksi kamu masih kosong', 'Your library is empty'),
      message: hasAnyManga
          ? tr('Coba ubah filter atau kata kunci pencarian.', 'Try changing the filter or search keyword.')
          : tr('Cari komik di tab Jelajah, lalu tekan "Tambah ke Koleksi" supaya muncul di sini.', 'Find comics in the Browse tab, then tap "Add to Library" so they show up here.'),
      action: hasAnyManga && _activeFilterCount > 0
          ? FilledButton.tonal(
              onPressed: _resetFilters,
              child: Text(tr('Reset Filter', 'Reset filters')),
            )
          : (!hasAnyManga && widget.onJumpToBrowse != null
              ? FilledButton.icon(
                  onPressed: widget.onJumpToBrowse,
                  icon: const Icon(Icons.explore_outlined),
                  label: Text(tr('Buka Jelajah', 'Open Browse')),
                )
              : null),
    );
  }

  PreferredSizeWidget _buildSelectionAppBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AppBar(
      backgroundColor: cs.secondaryContainer,
      leading: IconButton(
        tooltip: tr('Batal Pilih (Esc)', 'Cancel selection (Esc)'),
        icon: const Icon(Icons.close_rounded),
        onPressed: _exitSelection,
      ),
      title: Text(tr('${_selectedIds.length} dipilih', '${_selectedIds.length} selected')),
      actions: [
        IconButton(
          tooltip: Platform.isWindows ? tr('Pilih Semua (Ctrl+A)', 'Select all (Ctrl+A)') : tr('Pilih Semua', 'Select all'),
          icon: const Icon(Icons.select_all_rounded),
          onPressed: _selectAllVisible,
        ),
        IconButton(
          tooltip: tr('Balik Pilihan', 'Invert selection'),
          icon: const Icon(Icons.flip_to_back_rounded),
          onPressed: () => setState(() {
            final visibleIds = _visibleManga.map((m) => m.id).toSet();
            final next = visibleIds.difference(_selectedIds);
            _selectedIds
              ..clear()
              ..addAll(next);
            _selectMode = true;
          }),
        ),
      ],
    );
  }

  Widget _buildBatchActionBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final enabled = _selectedIds.isNotEmpty && !_batchBusy;
    final labUnlocked =
        ref.watch(settingsProvider).value?.secretLabEnabled == true;

    Widget action(IconData icon, String label, VoidCallback onPressed) {
      return Expanded(
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    color: enabled ? cs.onSurface : cs.onSurface.withValues(alpha: 0.38),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: enabled
                          ? cs.onSurfaceVariant
                          : cs.onSurface.withValues(alpha: 0.38),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      key: const ValueKey('library-batch-bar'),
      color: cs.surfaceContainerHigh,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_batchBusy) const LinearProgressIndicator(minHeight: 2),
            Row(
              children: [
                action(Icons.label_outline_rounded, tr('Kategori', 'Category'), _batchMoveCategory),
                if (labUnlocked)
                  action(Icons.sell_outlined, tr('Tag', 'Tags'), _batchEditCustomTags),
                if (labUnlocked)
                  action(Icons.image_search_rounded, 'AI', _batchAiVisionScan),
                action(Icons.done_all_rounded, tr('Tandai Dibaca', 'Mark read'),
                    () => _batchMarkRead(true)),
                action(Icons.remove_done_rounded, tr('Belum Dibaca', 'Unread'),
                    () => _batchMarkRead(false)),
                action(Icons.download_rounded, tr('Unduh Unread', 'Download unread'),
                    _batchDownloadUnread),
                action(Icons.delete_outline_rounded, tr('Hapus', 'Remove'),
                    _batchRemoveFromLibrary),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runBatch(
    Future<String?> Function(List<Manga> selected) job,
  ) async {
    // Use every selected id, even titles hidden by the current filter
    final all = ref.read(libraryProvider).value ?? const <Manga>[];
    final selected = all.where((m) => _selectedIds.contains(m.id)).toList();
    if (selected.isEmpty) return;
    setState(() => _batchBusy = true);
    String? message;
    try {
      message = await job(selected);
    } catch (e) {
      message = tr('Gagal: $e', 'Failed: $e');
    }
    if (!mounted) return;
    setState(() => _batchBusy = false);
    if (message == null) return; // cancelled
    _exitSelection();
    ref.invalidate(libraryProvider);
    ref.invalidate(updatesProvider);
    ref.invalidate(historyProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _batchMoveCategory() => _runBatch((selected) async {
        final categories = await ref.read(categoriesProvider.future);
        if (!mounted) return null;
        // Pre-check categories shared by every selected title
        final common = selected
            .map((m) => m.categoryIds.toSet())
            .reduce((a, b) => a.intersection(b));
        final picked = await showDialog<Set<int>>(
          context: context,
          builder: (_) => _CategoryPickerDialog(
            categories: categories,
            initial: common,
            count: selected.length,
          ),
        );
        if (picked == null) return null;
        await ref.read(databaseProvider).setCategoriesForMangas(
              selected.map((m) => m.id).toList(),
              picked.toList(),
            );
        return tr('Kategori ${selected.length} judul diperbarui', 'Category updated for ${selected.length} titles');
      });

  Future<void> _batchEditCustomTags() => _runBatch((selected) async {
        final tagMap = await ref.read(mangaCustomTagMapProvider.future);
        if (!mounted) return null;
        final common = selected
            .map((m) => tagMap[m.id] ?? const <int>{})
            .reduce((a, b) => a.intersection(b));
        final picked = await showAssignCustomTagsDialog(
          context,
          ref,
          title: tr(
            'Tag Custom (${selected.length} judul)',
            'Custom Tags (${selected.length} titles)',
          ),
          initialTagIds: common,
        );
        if (picked == null) return null;
        final toAdd = picked.difference(common);
        final toRemove = common.difference(picked);
        await ref.read(databaseProvider).applyCustomTagsToMangas(
              selected.map((m) => m.id).toList(),
              addTagIds: toAdd,
              removeTagIds: toRemove,
            );
        ref.invalidate(mangaCustomTagMapProvider);
        return tr(
          'Tag Custom diperbarui untuk ${selected.length} judul',
          'Custom tags updated for ${selected.length} titles',
        );
      });

  Future<void> _batchAiVisionScan() => _runBatch((selected) async {
        return runBatchAiVisionScanDialog(context, ref, comics: selected);
      });

  Future<void> _batchMarkRead(bool isRead) => _runBatch((selected) async {
        if (!isRead) {
          final ok = await _confirm(
            title: tr('Tandai belum dibaca?', 'Mark as unread?'),
            message:
                tr('Semua chapter dari ${selected.length} judul ditandai belum dibaca dan progres halamannya direset.', 'All chapters of ${selected.length} titles will be marked unread and their page progress reset.'),
            confirmLabel: tr('Tandai', 'Mark'),
          );
          if (!ok) return null;
        }
        final changed = await ref
            .read(databaseProvider)
            .markAllChaptersReadForMangas(
              selected.map((m) => m.id).toList(),
              isRead,
            );
        return isRead
            ? tr('$changed chapter ditandai dibaca', '$changed chapters marked read')
            : tr('$changed chapter ditandai belum dibaca', '$changed chapters marked unread');
      });

  Future<void> _batchDownloadUnread() => _runBatch((selected) async {
        final db = ref.read(databaseProvider);
        final registry = ref.read(sourceRegistryProvider);
        final downloads = ref.read(downloadServiceProvider);
        var queued = 0;
        var skipped = 0;
        for (final manga in selected) {
          final source = registry.getById(manga.sourceId);
          if (source == null || source.isLocal) {
            skipped++;
            continue;
          }
          final chapters = (await db.getChaptersForManga(manga.id))
              .where((c) => !c.isRead && !c.isDownloaded)
              .toList()
            ..sort(_oldestFirst);
          for (final ch in chapters) {
            downloads.enqueueChapter(manga: manga, chapter: ch, source: source);
            queued++;
          }
        }
        if (queued == 0 && skipped == 0) {
          return tr('Tidak ada chapter belum dibaca yang perlu diunduh', 'No unread chapters to download');
        }
        return tr(
              '$queued chapter masuk antrean unduhan',
              '$queued chapters added to the download queue',
            ) +
            (skipped > 0
                ? tr(
                    ' ($skipped judul dilewati: lokal/sumber nonaktif)',
                    ' ($skipped titles skipped: local/disabled source)',
                  )
                : '');
      });

  Future<void> _batchRemoveFromLibrary() => _runBatch((selected) async {
        final ok = await _confirm(
          title: tr('Hapus dari Koleksi?', 'Remove from library?'),
          message:
              tr('${selected.length} judul dihapus dari Koleksi. Progres baca & riwayat tetap disimpan jika ditambahkan lagi.', '${selected.length} titles will be removed from the library. Reading progress & history are kept if you add them again.'),
          confirmLabel: tr('Hapus', 'Remove'),
        );
        if (!ok) return null;
        await ref
            .read(databaseProvider)
            .removeMangasFromLibrary(selected.map((m) => m.id).toList());
        return tr('${selected.length} judul dihapus dari Koleksi', '${selected.length} titles removed from library');
      });

  static int _oldestFirst(Chapter a, Chapter b) {
    if (a.chapterNumber >= 0 &&
        b.chapterNumber >= 0 &&
        a.chapterNumber != b.chapterNumber) {
      return a.chapterNumber.compareTo(b.chapterNumber);
    }
    return b.sourceOrder.compareTo(a.sourceOrder);
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result ?? false;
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
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Filter',
                            style: Theme.of(context).textTheme.titleSmall),
                        if (_activeFilterCount > 0)
                          TextButton(
                            onPressed: () {
                              _resetFilters();
                              setSheetState(() {});
                            },
                            child: Text('Reset'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                          label: Text(tr('Belum Dibaca', 'Unread')),
                          selected: _filterUnread,
                          onSelected: (v) {
                            setState(() => _filterUnread = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: Text(tr('Terunduh', 'Downloaded')),
                          selected: _filterDownloaded,
                          onSelected: (v) {
                            setState(() => _filterDownloaded = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: Text(tr('Tamat', 'Completed')),
                          selected: _filterCompleted,
                          onSelected: (v) {
                            setState(() => _filterCompleted = v);
                            setSheetState(() {});
                          },
                        ),
                        FilterChip(
                          label: Text(tr('Sudah Dimulai', 'Started')),
                          selected: _filterStarted,
                          onSelected: (v) {
                            setState(() => _filterStarted = v);
                            setSheetState(() {});
                          },
                        ),
                      ],
                    ),
                    if (settings.secretLabEnabled) ...[
                      const SizedBox(height: 16),
                      Builder(
                        builder: (ctx) {
                          final customTags =
                              ref.watch(customTagsProvider).value ??
                                  const <CustomTag>[];
                          final cs = Theme.of(ctx).colorScheme;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tr(
                                  'Tag Custom (1× sertakan AND, 2× kecualikan)',
                                  'Custom Tags (1× include AND, 2× exclude)',
                                ),
                                style: Theme.of(ctx).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 6),
                              if (customTags.isEmpty)
                                Text(
                                  tr(
                                    'Belum ada Tag Custom. Buat di Pengaturan → Tag Custom & Lab.',
                                    'No custom tags yet. Create them in Settings → Custom Tags & Lab.',
                                  ),
                                  style: Theme.of(ctx)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                )
                              else
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    for (final tag in customTags)
                                      FilterChip(
                                        showCheckmark: false,
                                        avatar: _includedCustomTagIds
                                                .contains(tag.id)
                                            ? Icon(
                                                Icons.check_rounded,
                                                size: 15,
                                                color: cs.onPrimaryContainer,
                                              )
                                            : _excludedCustomTagIds
                                                    .contains(tag.id)
                                                ? Icon(
                                                    Icons.close_rounded,
                                                    size: 15,
                                                    color: cs.onErrorContainer,
                                                  )
                                                : Container(
                                                    width: 9,
                                                    height: 9,
                                                    decoration: BoxDecoration(
                                                      color: Color(
                                                        tag.colorValue,
                                                      ),
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                        label: Text(tag.name),
                                        selected: _includedCustomTagIds
                                                .contains(tag.id) ||
                                            _excludedCustomTagIds
                                                .contains(tag.id),
                                        selectedColor: _excludedCustomTagIds
                                                .contains(tag.id)
                                            ? cs.errorContainer
                                            : cs.primaryContainer,
                                        onSelected: (_) {
                                          setState(() {
                                            if (_includedCustomTagIds
                                                .contains(tag.id)) {
                                              _includedCustomTagIds
                                                  .remove(tag.id);
                                              _excludedCustomTagIds.add(tag.id);
                                            } else if (_excludedCustomTagIds
                                                .contains(tag.id)) {
                                              _excludedCustomTagIds
                                                  .remove(tag.id);
                                            } else {
                                              _includedCustomTagIds.add(tag.id);
                                            }
                                          });
                                          setSheetState(() {});
                                        },
                                      ),
                                  ],
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tr('Sortir', 'Sort'),
                            style: Theme.of(context).textTheme.titleSmall),
                        TextButton.icon(
                          icon: Icon(settings.librarySortAscending
                              ? Icons.arrow_upward
                              : Icons.arrow_downward),
                          label: Text(settings.librarySortAscending
                              ? tr('Menaik', 'Ascending')
                              : tr('Menurun', 'Descending')),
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
                    Text(tr('Tampilan', 'Display'),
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
                        Text(tr('Kolom Grid: ', 'Grid columns: ')),
                        Text(
                          settings.gridColumns == 0
                              ? tr('Otomatis', 'Automatic')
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

class _CategoryPickerDialog extends StatefulWidget {
  const _CategoryPickerDialog({
    required this.categories,
    required this.initial,
    required this.count,
  });

  final List<MangaCategory> categories;
  final Set<int> initial;
  final int count;

  @override
  State<_CategoryPickerDialog> createState() => _CategoryPickerDialogState();
}

class _CategoryPickerDialogState extends State<_CategoryPickerDialog> {
  late final Set<int> _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Pindah Kategori (${widget.count} judul)', 'Move category (${widget.count} titles)')),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final cat in widget.categories)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(cat.displayName),
                value: _picked.contains(cat.id),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _picked.add(cat.id);
                  } else {
                    _picked.remove(cat.id);
                  }
                }),
              ),
            const SizedBox(height: 4),
            Text(
              tr('Tanpa pilihan = masuk kategori Default.', 'No selection = Default category.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _picked),
          child: Text(tr('Simpan', 'Save')),
        ),
      ],
    );
  }
}
