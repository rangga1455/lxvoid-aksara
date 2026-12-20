import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/debouncer.dart';
import '../../core/utils/friendly_error.dart';
import '../../core/utils/language_catalog.dart';
import '../../core/widgets/empty_state.dart';
import '../../extensions/extension_manager.dart';
import '../../models/extension_models.dart';
import '../../providers/app_providers.dart';
import 'widgets/extension_dialogs.dart';
import 'widgets/extension_language_picker.dart';
import '../../core/l10n/app_language.dart';

class ExtensionsTab extends ConsumerStatefulWidget {
  const ExtensionsTab({super.key});

  @override
  ConsumerState<ExtensionsTab> createState() => _ExtensionsTabState();
}

class _ExtensionsTabState extends ConsumerState<ExtensionsTab> {
  static const String _repoAll = '__all__';
  static const String _repoLocalImport = '__local_import__';
  static const String _repoManageAction = '__manage_repos__';

  final TextEditingController _searchCtrl = TextEditingController();
  final Debouncer _searchDebouncer = Debouncer();
  String _search = '';
  String _selectedRepoUrl = _repoAll;
  final Map<String, int> _repoVisibleLimits = {};
  final Set<String> _installingIds = {};

  // Memoized language counts so typing in the search box never re-scans
  // 4,000+ catalog entries on every keystroke.
  List<RepoFetchResult>? _langCountReposRef;
  List<InstalledExtension>? _langCountInstalledRef;
  bool? _langCountShowNsfw;
  String? _langCountSelectedRepo;
  Map<String, int> _cachedLanguageCounts = const {};

  @override
  void dispose() {
    _searchDebouncer.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchInputChanged(String value) {
    if (value.isEmpty) {
      _searchDebouncer.cancel();
      if (_search.isNotEmpty) {
        setState(() => _search = '');
      }
      return;
    }
    _searchDebouncer.run(() {
      if (!mounted) return;
      if (_search != value) {
        setState(() => _search = value);
      }
    });
  }

  void _clearSearch() {
    _searchDebouncer.cancel();
    _searchCtrl.clear();
    if (_search.isNotEmpty) {
      setState(() => _search = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final installedAsync = ref.watch(installedExtensionsProvider);
    final reposAsync = ref.watch(extensionReposProvider);
    final availableAsync = ref.watch(availableRepoExtensionsProvider);
    final settings = ref.watch(settingsProvider).value;
    final showNsfw = settings?.showNsfwExtensions ?? true;
    final enabledLanguages =
        settings?.enabledExtensionLanguages ?? const <String>[];
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 680;

    final installedList = installedAsync.value ?? const <InstalledExtension>[];
    final installedMap = {for (final e in installedList) e.id: e};
    final installedByPkg = <String, InstalledExtension>{};
    for (final e in installedList) {
      final pkg = (e.manifest.config['pkgName'] ?? '').toString().trim();
      if (pkg.isNotEmpty) {
        installedByPkg.putIfAbsent(pkg, () => e);
      }
    }

    // Prefer fresh repo metadata from fetch results (resolves real names like "Yūzōnō", "FelipeGFA")
    final repoResultsList = availableAsync.value ?? const <RepoFetchResult>[];
    final fetchedRepoByUrl = {
      for (final r in repoResultsList) r.repo.url: r,
    };
    final registeredRepos = (reposAsync.value ?? const <ExtensionRepo>[])
        .map((r) => fetchedRepoByUrl[r.url]?.repo ?? r)
        .toList();
    final repoMapByUrl = {for (final r in registeredRepos) r.url: r};

    final localImportCount = installedList
        .where(
          (e) => e.repoUrl.isEmpty || !repoMapByUrl.containsKey(e.repoUrl),
        )
        .length;
    final hasLocalImports = localImportCount > 0;

    if (_selectedRepoUrl != _repoAll &&
        _selectedRepoUrl != _repoLocalImport &&
        !repoMapByUrl.containsKey(_selectedRepoUrl)) {
      _selectedRepoUrl = _repoAll;
    }
    if (_selectedRepoUrl == _repoLocalImport && !hasLocalImports) {
      _selectedRepoUrl = _repoAll;
    }

    final installedGroups = _groupInstalledPackages(installedList);
    final filteredInstalledGroups = installedGroups.where((group) {
      if (!_matchesRepoForInstalled(group.primary, repoMapByUrl)) return false;
      final matchesLang = enabledLanguages.isEmpty ||
          group.entries
              .any((e) => LanguageCatalog.matches(e.lang, enabledLanguages));
      if (!matchesLang) return false;
      if (!_matchesSearchInstalledGroup(group)) return false;
      return true;
    }).toList();

    final selectedRepoObj = repoMapByUrl[_selectedRepoUrl];
    final languageCounts = _getMemoizedLanguageCounts(
      repoResultsList: repoResultsList,
      installedList: installedList,
      showNsfw: showNsfw,
    );

    // Collect available updates across active repos so they sit at the top
    // ("Pembaruan tersedia" -> "Terpasang" -> "Tersedia (per repo)")
    final updateCandidates = _collectUpdates(
      repoResults: repoResultsList,
      installedMap: installedMap,
      installedByPkg: installedByPkg,
      enabledLanguages: enabledLanguages,
      showNsfw: showNsfw,
    );
    final updateManifestIds = {for (final u in updateCandidates) u.manifest.id};

    return Column(
      children: [
        // ==================== TOP CONTROLS ====================
        if (isCompact)
          _buildCompactToolbar(
            context,
            repos: registeredRepos,
            fetchedByUrl: fetchedRepoByUrl,
            enabledLanguages: enabledLanguages,
            showNsfw: showNsfw,
            languageCounts: languageCounts,
            selectedRepoObj: selectedRepoObj,
            hasLocalImports: hasLocalImports,
            localImportCount: localImportCount,
          )
        else ...[
          _buildWideToolbar(
            context,
            enabledLanguages: enabledLanguages,
            showNsfw: showNsfw,
            languageCounts: languageCounts,
            selectedRepoObj: selectedRepoObj,
          ),
          _buildRepoSelectorBar(
            context,
            repos: registeredRepos,
            fetchedByUrl: fetchedRepoByUrl,
            localImportCount: localImportCount,
            hasLocalImports: hasLocalImports,
          ),
        ],
        // ==================== ACTIVE LANGUAGE CHIPS (SINGLE SCROLLABLE ROW) ====================
        if (enabledLanguages.isNotEmpty)
          _buildActiveLanguageStrip(
            context,
            enabledLanguages: enabledLanguages,
            languageCounts: languageCounts,
            selectedRepoObj: selectedRepoObj,
            isCompact: isCompact,
          ),
        // ==================== REPO REFRESH INDICATOR ====================
        if (availableAsync.isRefreshing)
          const LinearProgressIndicator(minHeight: 2),
        // ==================== CONTENT LIST (LAZY SLIVERS) ====================
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(extensionReposProvider);
              ref.invalidate(availableRepoExtensionsProvider);
              await ref.read(installedExtensionsProvider.notifier).refresh();
            },
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1040),
                child: CustomScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    if (!isCompact && selectedRepoObj != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        sliver: SliverToBoxAdapter(
                          child: _buildSelectedRepoHeaderCard(
                            context,
                            repo: selectedRepoObj,
                            installedCount: filteredInstalledGroups.length,
                            availableTotal:
                                fetchedRepoByUrl[selectedRepoObj.url]
                                    ?.extensions
                                    .length,
                          ),
                        ),
                      ),

                    // 1. Pembaruan tersedia
                    if (updateCandidates.isNotEmpty &&
                        _selectedRepoUrl != _repoLocalImport) ...[
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        sliver: SliverToBoxAdapter(
                          child: _sectionHeader(
                            context,
                            tr('Pembaruan tersedia (${updateCandidates.length})', 'Updates available (${updateCandidates.length})'),
                            icon: Icons.system_update_alt_rounded,
                          ),
                        ),
                      ),
                      ..._buildLazyCardSlivers(
                        context,
                        itemCount: updateCandidates.length,
                        itemBuilder: (ctx, i) => _buildAvailableTile(
                          ctx,
                          manifest: updateCandidates[i].manifest,
                          repoUrl: updateCandidates[i].repoUrl,
                          installedMap: installedMap,
                          installedByPkg: installedByPkg,
                          repoMapByUrl: repoMapByUrl,
                          forceUpdateBadge: true,
                        ),
                      ),
                    ],

                    // 2. Terpasang
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      sliver: SliverToBoxAdapter(
                        child: _sectionHeader(
                          context,
                          selectedRepoObj != null
                              ? tr('Terpasang • ${selectedRepoObj.shortDisplayName} (${filteredInstalledGroups.length})', 'Installed • ${selectedRepoObj.shortDisplayName} (${filteredInstalledGroups.length})')
                              : _selectedRepoUrl == _repoLocalImport
                                  ? tr('Terpasang • Impor Lokal (${filteredInstalledGroups.length})', 'Installed • Local import (${filteredInstalledGroups.length})')
                                  : tr('Terpasang (${filteredInstalledGroups.length})', 'Installed (${filteredInstalledGroups.length})'),
                          icon: Icons.check_circle_outline_rounded,
                        ),
                      ),
                    ),
                    if (filteredInstalledGroups.isEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
                        sliver: SliverToBoxAdapter(
                          child: Text(
                            selectedRepoObj != null
                                ? tr('Belum ada extension terpasang dari repo ini.', 'No extensions installed from this repo yet.')
                                : tr('Belum ada extension terpasang yang cocok dengan filter.', 'No installed extensions match the filter.'),
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )
                    else
                      ..._buildLazyCardSlivers(
                        context,
                        itemCount: filteredInstalledGroups.length,
                        itemBuilder: (ctx, i) => _buildInstalledGroupTile(
                          ctx,
                          filteredInstalledGroups[i],
                          repoName: _resolveRepoLabel(
                            filteredInstalledGroups[i].repoUrl,
                            repoMapByUrl,
                          ),
                          enabledLanguages: enabledLanguages,
                          isCompact: isCompact,
                        ),
                      ),

                    // 3. Tersedia (per repo)
                    if (_selectedRepoUrl != _repoLocalImport)
                      ...availableAsync.when(
                        loading: () => [
                          SliverPadding(
                            padding: EdgeInsets.symmetric(horizontal: 12),
                            sliver: SliverToBoxAdapter(
                              child: LoadingStateView(
                                message:
                                    tr('Memuat daftar ekstensi dari repository...', 'Loading extensions from repositories...'),
                              ),
                            ),
                          ),
                        ],
                        error: (err, _) => [
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            sliver: SliverToBoxAdapter(
                              child: Card(
                                child: ErrorStateView(
                                  error: err,
                                  compact: true,
                                  onRetry: () => ref.invalidate(
                                    availableRepoExtensionsProvider,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                        data: (repoResults) => _buildAvailableRepoSlivers(
                          context,
                          repoResults: repoResults,
                          installedMap: installedMap,
                          installedByPkg: installedByPkg,
                          repoMapByUrl: repoMapByUrl,
                          enabledLanguages: enabledLanguages,
                          showNsfw: showNsfw,
                          excludedIds: updateManifestIds,
                          hasOtherMatches: filteredInstalledGroups.isNotEmpty ||
                              updateCandidates.isNotEmpty,
                        ),
                      ),

                    const SliverToBoxAdapter(child: SizedBox(height: 32)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Map<String, int> _getMemoizedLanguageCounts({
    required List<RepoFetchResult> repoResultsList,
    required List<InstalledExtension> installedList,
    required bool showNsfw,
  }) {
    if (identical(_langCountReposRef, repoResultsList) &&
        identical(_langCountInstalledRef, installedList) &&
        _langCountShowNsfw == showNsfw &&
        _langCountSelectedRepo == _selectedRepoUrl) {
      return _cachedLanguageCounts;
    }
    _langCountReposRef = repoResultsList;
    _langCountInstalledRef = installedList;
    _langCountShowNsfw = showNsfw;
    _langCountSelectedRepo = _selectedRepoUrl;
    _cachedLanguageCounts = _buildLanguageCountsForActiveScope(
      repoResultsList: repoResultsList,
      installedList: installedList,
      showNsfw: showNsfw,
    );
    return _cachedLanguageCounts;
  }

  /// Renders a rounded card-styled section lazily using `SliverList.builder` so
  /// searching across thousands of extensions builds only the ~8–12 visible rows.
  List<Widget> _buildLazyCardSlivers(
    BuildContext context, {
    required int itemCount,
    required Widget Function(BuildContext context, int index) itemBuilder,
    Widget? footer,
  }) {
    final cs = Theme.of(context).colorScheme;
    final cardColor = Theme.of(context).cardTheme.color ?? cs.surfaceContainerLow;
    final totalRows = itemCount + (footer != null ? 1 : 0);
    const radius = Radius.circular(14);

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        sliver: SliverList.builder(
          itemCount: totalRows,
          itemBuilder: (ctx, index) {
            final isFirst = index == 0;
            final isLast = index == totalRows - 1;
            final isFooter = footer != null && index == itemCount;
            final shape = RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: isFirst ? radius : Radius.zero,
                bottom: isLast ? radius : Radius.zero,
              ),
            );
            return Material(
              color: cardColor,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (index > 0)
                    Divider(
                      height: 1,
                      indent: isFooter ? 0 : 68,
                    ),
                  if (isFooter) footer else itemBuilder(ctx, index),
                ],
              ),
            );
          },
        ),
      ),
    ];
  }

  List<_UpdateCandidate> _collectUpdates({
    required List<RepoFetchResult> repoResults,
    required Map<String, InstalledExtension> installedMap,
    required Map<String, InstalledExtension> installedByPkg,
    required List<String> enabledLanguages,
    required bool showNsfw,
  }) {
    final activeResults = _selectedRepoUrl == _repoAll
        ? repoResults
        : repoResults.where((r) => r.repo.url == _selectedRepoUrl).toList();
    final updates = <_UpdateCandidate>[];
    final seenIds = <String>{};

    for (final result in activeResults) {
      if (result.error != null) continue;
      for (final m in result.extensions) {
        if (m.nsfw && !showNsfw) continue;
        if (!LanguageCatalog.matches(m.lang, enabledLanguages)) continue;
        if (!_matchesSearchManifest(m)) continue;

        final pkgName = (m.config['pkgName'] ?? '').toString().trim();
        final existingPkg = pkgName.isNotEmpty ? installedByPkg[pkgName] : null;
        final installedSameId = installedMap[m.id];
        final installedFromThisRepo = (existingPkg != null &&
                existingPkg.repoUrl.trim() == result.repo.url.trim()) ||
            installedSameId != null;
        final hasUpdate = installedFromThisRepo &&
            ((existingPkg != null && existingPkg.version != m.version) ||
                (installedSameId != null &&
                    installedSameId.version != m.version));
        if (hasUpdate && seenIds.add(m.id)) {
          updates.add(_UpdateCandidate(manifest: m, repoUrl: result.repo.url));
        }
      }
    }
    return updates;
  }

  Map<String, int> _buildLanguageCountsForActiveScope({
    required List<RepoFetchResult> repoResultsList,
    required List<InstalledExtension> installedList,
    required bool showNsfw,
  }) {
    final counts = <String, int>{};
    final activeRepos = _selectedRepoUrl == _repoAll
        ? repoResultsList
        : repoResultsList
            .where((r) => r.repo.url == _selectedRepoUrl)
            .toList();

    for (final res in activeRepos) {
      for (final ext in res.extensions) {
        if (ext.nsfw && !showNsfw) continue;
        final norm = LanguageCatalog.normalize(ext.lang);
        counts[norm] = (counts[norm] ?? 0) + 1;
      }
    }
    for (final inst in installedList) {
      final norm = LanguageCatalog.normalize(inst.lang);
      counts.putIfAbsent(norm, () => 0);
    }
    return counts;
  }

  /// Single-row compact toolbar for mobile widths (`< 680 dp`):
  /// [Search field] [Repo ▾] [Filter (badge)]
  Widget _buildCompactToolbar(
    BuildContext context, {
    required List<ExtensionRepo> repos,
    required Map<String, RepoFetchResult> fetchedByUrl,
    required List<String> enabledLanguages,
    required bool showNsfw,
    required Map<String, int> languageCounts,
    required ExtensionRepo? selectedRepoObj,
    required bool hasLocalImports,
    required int localImportCount,
  }) {
    final cs = Theme.of(context).colorScheme;
    final repoLabel = selectedRepoObj != null
        ? selectedRepoObj.shortDisplayName
        : _selectedRepoUrl == _repoLocalImport
            ? tr('Lokal', 'Local')
            : tr('Semua', 'All');
    final filterBadgeCount = (enabledLanguages.isNotEmpty ? 1 : 0) +
        (!showNsfw ? 1 : 0) +
        (_selectedRepoUrl != _repoAll ? 1 : 0);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _searchCtrl,
              builder: (_, value, _) => TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: tr('Cari extension...', 'Search extensions...'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 19),
                  suffixIcon: value.text.isNotEmpty
                      ? IconButton(
                          tooltip: tr('Hapus pencarian', 'Clear search'),
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: _clearSearch,
                        )
                      : null,
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                ),
                onChanged: _onSearchInputChanged,
              ),
            ),
          ),
          const SizedBox(width: 6),
          PopupMenuButton<String>(
            tooltip: tr('Pilih Repository', 'Choose repository'),
            initialValue: _selectedRepoUrl,
            onSelected: (v) {
              if (v == _repoManageAction) {
                _showManageReposDialog(context);
                return;
              }
              setState(() => _selectedRepoUrl = v);
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: _repoAll,
                child: _repoMenuItemRow(
                  context,
                  label: tr('Semua Repo', 'All repos'),
                  icon: Icons.layers_outlined,
                  selected: _selectedRepoUrl == _repoAll,
                ),
              ),
              for (final repo in repos)
                PopupMenuItem<String>(
                  value: repo.url,
                  child: _repoMenuItemRow(
                    context,
                    label: repo.shortDisplayName,
                    icon: _repoIcon(repo),
                    count: fetchedByUrl[repo.url]?.extensions.length,
                    selected: _selectedRepoUrl == repo.url,
                  ),
                ),
              if (hasLocalImports)
                PopupMenuItem<String>(
                  value: _repoLocalImport,
                  child: _repoMenuItemRow(
                    context,
                    label: tr('Impor Lokal', 'Local import'),
                    icon: Icons.folder_open_outlined,
                    count: localImportCount,
                    selected: _selectedRepoUrl == _repoLocalImport,
                  ),
                ),
              const PopupMenuDivider(),
              PopupMenuItem<String>(
                value: _repoManageAction,
                child: _repoMenuItemRow(
                  context,
                  label: tr('Kelola / Tambah Repo…', 'Manage / add repos…'),
                  icon: Icons.add_link_rounded,
                  selected: false,
                ),
              ),
            ],
            child: Container(
              constraints: const BoxConstraints(maxWidth: 108),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              decoration: BoxDecoration(
                color: _selectedRepoUrl != _repoAll
                    ? cs.primaryContainer
                    : cs.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      repoLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _selectedRepoUrl != _repoAll
                            ? cs.onPrimaryContainer
                            : cs.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 18,
                    color: _selectedRepoUrl != _repoAll
                        ? cs.onPrimaryContainer
                        : cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton.filledTonal(
            tooltip: tr('Filter Bahasa, 18+ & Repositori', 'Language, 18+ & repository filter'),
            visualDensity: VisualDensity.compact,
            icon: Badge(
              isLabelVisible: filterBadgeCount > 0,
              label: Text('$filterBadgeCount'),
              child: const Icon(Icons.tune_rounded, size: 20),
            ),
            onPressed: () {
              showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                isScrollControlled: true,
                builder: (_) => ExtensionsFilterSheet(
                  repos: repos,
                  fetchedByUrl: fetchedByUrl,
                  selectedRepoUrl: _selectedRepoUrl,
                  repoAllKey: _repoAll,
                  repoLocalKey: _repoLocalImport,
                  hasLocalImports: hasLocalImports,
                  localImportCount: localImportCount,
                  enabledLanguages: enabledLanguages,
                  languageCounts: languageCounts,
                  onSelectRepo: (url) => setState(() => _selectedRepoUrl = url),
                  onOpenLanguagePicker: () => showExtensionLanguagePicker(
                    context,
                    ref,
                    languageCounts: languageCounts,
                    scopeLabel: selectedRepoObj?.shortDisplayName,
                  ),
                  onManageRepos: () => _showManageReposDialog(context),
                  onImportFile: _importExtensionFile,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _repoMenuItemRow(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool selected,
    int? count,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 17, color: selected ? cs.primary : cs.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            count != null
                ? '$label (${LanguageCatalog.formatCount(count)})'
                : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
            ),
          ),
        ),
        if (selected) Icon(Icons.check_rounded, size: 18, color: cs.primary),
      ],
    );
  }

  Widget _buildWideToolbar(
    BuildContext context, {
    required List<String> enabledLanguages,
    required bool showNsfw,
    required Map<String, int> languageCounts,
    required ExtensionRepo? selectedRepoObj,
  }) {
    final cs = Theme.of(context).colorScheme;
    final hasLangFilter = enabledLanguages.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _searchCtrl,
                  builder: (_, value, _) => TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText:
                          tr('Cari extension (Komikcast, MangaDex, Doujindesu...)', 'Search extensions (Komikcast, MangaDex, Doujindesu...)'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: value.text.isNotEmpty
                          ? IconButton(
                              tooltip: tr('Hapus pencarian', 'Clear search'),
                              icon: const Icon(Icons.clear_rounded, size: 18),
                              onPressed: _clearSearch,
                            )
                          : null,
                      isDense: true,
                    ),
                    onChanged: _onSearchInputChanged,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: hasLangFilter ? cs.primaryContainer : null,
                  foregroundColor: hasLangFilter ? cs.onPrimaryContainer : null,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.translate_rounded, size: 18),
                label: Text(
                  hasLangFilter
                      ? LanguageCatalog.summaryLabel(enabledLanguages)
                      : tr('Bahasa', 'Language'),
                  style: TextStyle(
                    fontWeight:
                        hasLangFilter ? FontWeight.w700 : FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                onPressed: () => showExtensionLanguagePicker(
                  context,
                  ref,
                  languageCounts: languageCounts,
                  scopeLabel: selectedRepoObj?.shortDisplayName,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () {
                  ref.read(settingsProvider.notifier).updateSettings(
                        (s) => s.copyWith(showNsfwExtensions: !showNsfw),
                      );
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: showNsfw
                        ? cs.error.withValues(alpha: 0.14)
                        : cs.surfaceContainerHighest.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: showNsfw
                          ? cs.error.withValues(alpha: 0.65)
                          : cs.outlineVariant.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    '18+',
                    style: TextStyle(
                      color: showNsfw ? cs.error : cs.onSurfaceVariant,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => _showManageReposDialog(context),
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text('Repo'),
              ),
              const SizedBox(width: 6),
              IconButton.filledTonal(
                tooltip: tr('Impor Extension JSON / JS Lokal', 'Import local JSON / JS extension'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.file_open_outlined, size: 19),
                onPressed: _importExtensionFile,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveLanguageStrip(
    BuildContext context, {
    required List<String> enabledLanguages,
    required Map<String, int> languageCounts,
    required ExtensionRepo? selectedRepoObj,
    required bool isCompact,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: isCompact ? 36 : 40,
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.18),
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.28)),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        children: [
          if (!isCompact)
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  tr('Bahasa aktif:', 'Active languages:'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          for (final code in enabledLanguages) ...[
            InputChip(
              label: Text(
                isCompact
                    ? LanguageCatalog.shortCode(code)
                    : '${LanguageCatalog.shortCode(code)} • ${LanguageCatalog.displayName(code).split(' (').first}',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onDeleted: () {
                final next = enabledLanguages.where((c) => c != code).toList();
                ref.read(settingsProvider.notifier).updateSettings(
                      (s) => s.copyWith(enabledExtensionLanguages: next),
                    );
              },
            ),
            const SizedBox(width: 6),
          ],
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 14),
            label: Text(tr('Ubah', 'Change'), style: TextStyle(fontSize: 11.5)),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: () => showExtensionLanguagePicker(
              context,
              ref,
              languageCounts: languageCounts,
              scopeLabel: selectedRepoObj?.shortDisplayName,
            ),
          ),
          const SizedBox(width: 6),
          ActionChip(
            label: Text(
              isCompact ? 'Reset' : tr('Semua Bahasa', 'All languages'),
              style: const TextStyle(fontSize: 11.5),
            ),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onPressed: () {
              ref.read(settingsProvider.notifier).updateSettings(
                    (s) => s.copyWith(enabledExtensionLanguages: const []),
                  );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRepoSelectorBar(
    BuildContext context, {
    required List<ExtensionRepo> repos,
    required Map<String, RepoFetchResult> fetchedByUrl,
    required int localImportCount,
    required bool hasLocalImports,
  }) {
    final cs = Theme.of(context).colorScheme;
    final totalAll = fetchedByUrl.values
        .fold<int>(0, (sum, r) => sum + r.extensions.length);

    return Container(
      height: 46,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        children: [
          _buildRepoMenuPill(
            context,
            label: tr('Semua Repo', 'All repos'),
            count: totalAll > 0 ? totalAll : null,
            icon: Icons.layers_outlined,
            selected: _selectedRepoUrl == _repoAll,
            onTap: () => setState(() => _selectedRepoUrl = _repoAll),
          ),
          for (final repo in repos) ...[
            const SizedBox(width: 8),
            _buildRepoMenuPill(
              context,
              label: repo.shortDisplayName,
              count: fetchedByUrl[repo.url]?.extensions.length,
              hasError: fetchedByUrl[repo.url]?.error != null,
              icon: _repoIcon(repo),
              selected: _selectedRepoUrl == repo.url,
              onTap: () => setState(() => _selectedRepoUrl = repo.url),
            ),
          ],
          if (hasLocalImports) ...[
            const SizedBox(width: 8),
            _buildRepoMenuPill(
              context,
              label: tr('Impor Lokal', 'Local import'),
              count: localImportCount,
              icon: Icons.folder_open_outlined,
              selected: _selectedRepoUrl == _repoLocalImport,
              onTap: () => setState(() => _selectedRepoUrl = _repoLocalImport),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRepoMenuPill(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    int? count,
    bool hasError = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final bg = selected
        ? cs.primaryContainer
        : cs.surfaceContainerHighest.withValues(alpha: 0.5);
    final fg = selected ? cs.onPrimaryContainer : cs.onSurface;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: hasError
                  ? cs.error.withValues(alpha: 0.7)
                  : selected
                      ? cs.primary.withValues(alpha: 0.75)
                      : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                hasError ? Icons.warning_amber_rounded : icon,
                size: 15,
                color: hasError ? cs.error : fg,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected
                        ? cs.primary.withValues(alpha: 0.2)
                        : cs.surface.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    LanguageCatalog.formatCount(count),
                    style: TextStyle(
                      color: fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  IconData _repoIcon(ExtensionRepo repo) {
    if (repo.isBuiltin) return Icons.verified_outlined;
    if (ExtensionManager.isMihonRepoUrl(repo.url)) {
      return Icons.hub_outlined;
    }
    return Icons.javascript_rounded;
  }

  Widget _buildSelectedRepoHeaderCard(
    BuildContext context, {
    required ExtensionRepo repo,
    required int installedCount,
    int? availableTotal,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        margin: EdgeInsets.zero,
        color: cs.surfaceContainerHigh,
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child:
                Icon(_repoIcon(repo), color: cs.onPrimaryContainer, size: 20),
          ),
          title: Text(
            repo.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${repo.url}\n${tr('$installedCount terpasang', '$installedCount installed')}'
            '${availableTotal != null ? tr(' • ${LanguageCatalog.formatCount(availableTotal)} total di repo', ' • ${LanguageCatalog.formatCount(availableTotal)} in repo') : ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: tr('Muat ulang repo', 'Reload repo'),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                onPressed: () =>
                    ref.invalidate(availableRepoExtensionsProvider),
              ),
              if (!repo.isBuiltin)
                IconButton(
                  tooltip: tr('Hapus Repo', 'Remove repo'),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  onPressed: () {
                    setState(() => _selectedRepoUrl = _repoAll);
                    ref
                        .read(extensionReposProvider.notifier)
                        .deleteRepo(repo.id);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildAvailableRepoSlivers(
    BuildContext context, {
    required List<RepoFetchResult> repoResults,
    required Map<String, InstalledExtension> installedMap,
    required Map<String, InstalledExtension> installedByPkg,
    required Map<String, ExtensionRepo> repoMapByUrl,
    required List<String> enabledLanguages,
    required bool showNsfw,
    required Set<String> excludedIds,
    bool hasOtherMatches = false,
  }) {
    final activeResults = _selectedRepoUrl == _repoAll
        ? repoResults
        : repoResults.where((r) => r.repo.url == _selectedRepoUrl).toList();

    if (activeResults.isEmpty) {
      return [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          sliver: SliverToBoxAdapter(
            child: Text(tr('Belum ada repository terdaftar.', 'No repositories added yet.')),
          ),
        ),
      ];
    }

    final slivers = <Widget>[];
    final singleRepoMode = _selectedRepoUrl != _repoAll;
    final hasActiveFilter =
        _search.trim().isNotEmpty || enabledLanguages.isNotEmpty;

    for (final result in activeResults) {
      if (result.error != null) {
        final errInfo = FriendlyError.describe(result.error!);
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            sliver: SliverToBoxAdapter(
              child: Card(
                margin: EdgeInsets.zero,
                color: Theme.of(context)
                    .colorScheme
                    .errorContainer
                    .withValues(alpha: 0.4),
                child: ListTile(
                  leading: Icon(
                    errInfo.icon,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(
                    result.repo.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${errInfo.title}. ${errInfo.message}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: tr('Lihat detail', 'View details'),
                        icon: const Icon(Icons.info_outline_rounded, size: 20),
                        onPressed: () => FriendlyError.showDetailDialog(
                          context,
                          title:
                              tr('Detail Error • ${result.repo.shortDisplayName}', 'Error details • ${result.repo.shortDisplayName}'),
                          technicalDetail: errInfo.technicalDetail,
                        ),
                      ),
                      if (!result.repo.isBuiltin)
                        IconButton(
                          tooltip: tr('Hapus Repo ini', 'Remove this repo'),
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () {
                            if (_selectedRepoUrl == result.repo.url) {
                              setState(() => _selectedRepoUrl = _repoAll);
                            }
                            ref
                                .read(extensionReposProvider.notifier)
                                .deleteRepo(result.repo.id);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        continue;
      }

      final filtered = <ExtensionManifest>[];
      for (final m in result.extensions) {
        if (excludedIds.contains(m.id)) continue;
        if (m.nsfw && !showNsfw) continue;
        if (!LanguageCatalog.matches(m.lang, enabledLanguages)) continue;
        if (!_matchesSearchManifest(m)) continue;

        final pkgName = (m.config['pkgName'] ?? '').toString().trim();
        final existingPkg = pkgName.isNotEmpty ? installedByPkg[pkgName] : null;
        final installedSameRepo = existingPkg != null &&
            existingPkg.repoUrl.trim() == result.repo.url.trim();
        final installedSameId = installedMap[m.id];

        if (installedSameRepo && existingPkg.version == m.version) {
          continue;
        }
        if (installedSameId != null && installedSameId.version == m.version) {
          continue;
        }
        filtered.add(m);
      }

      if (!singleRepoMode && filtered.isEmpty && hasActiveFilter) {
        continue;
      }

      final isSearching = _search.trim().isNotEmpty;
      final defaultLimit = isSearching ? 150 : (singleRepoMode ? 80 : 25);
      final currentLimit = _repoVisibleLimits[result.repo.url] ?? defaultLimit;
      final effectiveLimit =
          currentLimit < defaultLimit ? defaultLimit : currentLimit;
      final visible = filtered.length > effectiveLimit
          ? filtered.take(effectiveLimit).toList()
          : filtered;

      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          sliver: SliverToBoxAdapter(
            child: _sectionHeader(
              context,
              tr('Tersedia • ${result.repo.shortDisplayName} (${LanguageCatalog.formatCount(filtered.length)})', 'Available • ${result.repo.shortDisplayName} (${LanguageCatalog.formatCount(filtered.length)})'),
              icon: _repoIcon(result.repo),
              trailing: !singleRepoMode && filtered.isNotEmpty
                  ? TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () =>
                          setState(() => _selectedRepoUrl = result.repo.url),
                      child: Text(tr('Fokus', 'Focus')),
                    )
                  : null,
            ),
          ),
        ),
      );

      if (visible.isEmpty) {
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
            sliver: SliverToBoxAdapter(
              child: Text(
                tr('Tidak ada ekstensi yang cocok dengan filter di repo ini.', 'No extensions in this repo match the filter.'),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        );
      } else {
        final loadMoreFooter = visible.length < filtered.length
            ? Padding(
                padding: const EdgeInsets.all(10),
                child: SizedBox(
                  width: double.infinity,
                  child: singleRepoMode
                      ? OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _repoVisibleLimits[result.repo.url] =
                                visible.length + 150;
                          }),
                          icon: const Icon(Icons.expand_more),
                          label: Text(
                            () {
                              final rem = filtered.length - visible.length;
                              return rem > 150
                                  ? tr('Muat +150 lagi (${LanguageCatalog.formatCount(rem)} tersisa)', 'Load 150 more (${LanguageCatalog.formatCount(rem)} left)')
                                  : tr('Tampilkan semua $rem tersisa', 'Show all $rem remaining');
                            }(),
                          ),
                        )
                      : OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _selectedRepoUrl = result.repo.url;
                          }),
                          icon: const Icon(Icons.open_in_new_rounded, size: 18),
                          label: Text(
                            tr('Lihat semua ${LanguageCatalog.formatCount(filtered.length)} di ${result.repo.shortDisplayName}', 'See all ${LanguageCatalog.formatCount(filtered.length)} in ${result.repo.shortDisplayName}'),
                          ),
                        ),
                ),
              )
            : null;

        slivers.addAll(
          _buildLazyCardSlivers(
            context,
            itemCount: visible.length,
            itemBuilder: (ctx, i) => _buildAvailableTile(
              ctx,
              manifest: visible[i],
              repoUrl: result.repo.url,
              installedMap: installedMap,
              installedByPkg: installedByPkg,
              repoMapByUrl: repoMapByUrl,
            ),
            footer: loadMoreFooter,
          ),
        );
      }
    }

    if (slivers.isEmpty) {
      if (hasOtherMatches) return const [];
      return [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          sliver: SliverToBoxAdapter(
            child: Card(
              margin: EdgeInsets.zero,
              child: EmptyStateView(
                compact: true,
                icon: Icons.filter_alt_off_outlined,
                title: tr('Tidak ada ekstensi yang cocok', 'No matching extensions'),
                message:
                    tr('Coba ubah filter bahasa, aktifkan 18+, atau periksa kata kunci pencarian.', 'Try another language filter, enable 18+, or check the search keyword.'),
                action: enabledLanguages.isNotEmpty
                    ? FilledButton.tonal(
                        onPressed: () {
                          ref.read(settingsProvider.notifier).updateSettings(
                                (s) => s.copyWith(
                                  enabledExtensionLanguages: const [],
                                ),
                              );
                        },
                        child: Text(tr('Tampilkan Semua Bahasa', 'Show all languages')),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ];
    }

    return slivers;
  }

  Widget _buildAvailableTile(
    BuildContext context, {
    required ExtensionManifest manifest,
    required String repoUrl,
    required Map<String, InstalledExtension> installedMap,
    required Map<String, InstalledExtension> installedByPkg,
    required Map<String, ExtensionRepo> repoMapByUrl,
    bool forceUpdateBadge = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final pkgName = (manifest.config['pkgName'] ?? '').toString().trim();
    final existingPkg = pkgName.isNotEmpty ? installedByPkg[pkgName] : null;
    final installedSameId = installedMap[manifest.id];
    final installedFromThisRepo = (existingPkg != null &&
            existingPkg.repoUrl.trim() == repoUrl.trim()) ||
        installedSameId != null;
    final installedFromOtherRepo =
        existingPkg != null && !installedFromThisRepo;
    final otherRepoLabel = installedFromOtherRepo
        ? _resolveRepoLabel(existingPkg.repoUrl, repoMapByUrl)
        : null;
    final hasUpdate = forceUpdateBadge ||
        (installedFromThisRepo &&
            ((existingPkg != null && existingPkg.version != manifest.version) ||
                (installedSameId != null &&
                    installedSameId.version != manifest.version)));
    final isInstalling = _installingIds.contains(manifest.id);

    final buttonLabel = hasUpdate
        ? tr('Perbarui', 'Update')
        : installedFromOtherRepo
            ? tr('Ganti', 'Replace')
            : tr('Pasang', 'Install');

    final langShort = LanguageCatalog.shortCode(manifest.lang);

    return ListTile(
      key: ValueKey(manifest.id),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      leading: _buildExtAvatar(
        context,
        iconUrl: manifest.iconUrl,
        lang: manifest.lang,
        enabled: true,
      ),
      title: Text(
        manifest.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
      ),
      subtitle: Text.rich(
        TextSpan(
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          children: [
            TextSpan(text: '$langShort • v${manifest.version}'),
            if (manifest.nsfw)
              TextSpan(
                text: ' • 18+',
                style: TextStyle(
                  color: cs.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (otherRepoLabel != null)
              TextSpan(text: tr(' • Di $otherRepoLabel', ' • In $otherRepoLabel')),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: installedFromOtherRepo
          ? FilledButton.tonal(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              onPressed: isInstalling ? null : () => _installManifest(manifest),
              child: isInstalling
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(buttonLabel),
            )
          : FilledButton(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              ),
              onPressed: isInstalling ? null : () => _installManifest(manifest),
              child: isInstalling
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(buttonLabel),
            ),
    );
  }

  bool _matchesRepoForInstalled(
    InstalledExtension ext,
    Map<String, ExtensionRepo> repoMapByUrl,
  ) {
    if (_selectedRepoUrl == _repoAll) return true;
    if (_selectedRepoUrl == _repoLocalImport) {
      return ext.repoUrl.isEmpty || !repoMapByUrl.containsKey(ext.repoUrl);
    }
    return ext.repoUrl.trim() == _selectedRepoUrl.trim();
  }

  String _resolveRepoLabel(
    String repoUrl,
    Map<String, ExtensionRepo> repoMapByUrl,
  ) {
    final repo = repoMapByUrl[repoUrl];
    if (repo != null) return repo.shortDisplayName;
    if (repoUrl == 'local-js' || repoUrl == 'local-import' || repoUrl.isEmpty) {
      return tr('Impor Lokal', 'Local import');
    }
    return repoUrl;
  }

  Future<void> _installManifest(ExtensionManifest manifest) async {
    setState(() => _installingIds.add(manifest.id));
    try {
      await ref.read(installedExtensionsProvider.notifier).install(manifest);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('${manifest.name} v${manifest.version} terpasang!', '${manifest.name} v${manifest.version} installed!')),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final info = FriendlyError.describe(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Gagal memasang ${manifest.name}: ${info.title}', 'Failed to install ${manifest.name}: ${info.title}')),
          persist: false,
          showCloseIcon: true,
          action: SnackBarAction(
            label: tr('Lihat detail', 'View details'),
            onPressed: () => FriendlyError.showDetailDialog(
              context,
              title: tr('Detail Error Pemasangan', 'Install error details'),
              technicalDetail: info.technicalDetail,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _installingIds.remove(manifest.id));
      }
    }
  }

  List<InstalledExtensionGroup> _groupInstalledPackages(
    List<InstalledExtension> installedList,
  ) {
    final byKey = <String, List<InstalledExtension>>{};
    for (final ext in installedList) {
      final pkg = (ext.manifest.config['pkgName'] ?? '').toString().trim();
      final key = pkg.isNotEmpty ? 'pkg:$pkg' : 'id:${ext.id}';
      byKey.putIfAbsent(key, () => []).add(ext);
    }

    final groups = <InstalledExtensionGroup>[];
    for (final entry in byKey.entries) {
      final items = List<InstalledExtension>.from(entry.value)
        ..sort((a, b) => LanguageCatalog.compareCodes(a.lang, b.lang));
      groups.add(InstalledExtensionGroup(groupKey: entry.key, entries: items));
    }
    return groups;
  }

  Widget _buildInstalledGroupTile(
    BuildContext context,
    InstalledExtensionGroup group, {
    required String repoName,
    required List<String> enabledLanguages,
    required bool isCompact,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isMulti = group.isMultiLanguage;
    final langShort = LanguageCatalog.shortCode(group.lang);

    return ListTile(
      key: ValueKey('installed_${group.groupKey}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      onTap: isMulti ? () => _showPackageLanguagesDialog(context, group) : null,
      leading: _buildExtAvatar(
        context,
        iconUrl: group.iconUrl,
        lang: group.lang,
        enabled: group.anyEnabled,
      ),
      title: Text(
        group.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5),
      ),
      subtitle: Text.rich(
        TextSpan(
          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          children: [
            TextSpan(text: '$langShort • v${group.version}'),
            if (group.isNsfw)
              TextSpan(
                text: ' • 18+',
                style: TextStyle(
                  color: cs.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (isMulti)
              TextSpan(
                text:
                    tr(
                      ' • ${group.enabledCount}/${group.entries.length} bahasa aktif',
                      ' • ${group.enabledCount}/${group.entries.length} languages on',
                    ),
              )
            else if (!isCompact)
              TextSpan(text: ' • $repoName'),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isMulti && !isCompact)
            IconButton(
              tooltip: tr('Atur bahasa aktif (${group.displayName})', 'Set active languages (${group.displayName})'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: () => _showPackageLanguagesDialog(context, group),
            ),
          Switch.adaptive(
            value: group.anyEnabled,
            onChanged: (v) async {
              if (!isMulti) {
                await ref
                    .read(installedExtensionsProvider.notifier)
                    .setEnabled(group.primary.id, v);
                return;
              }
              final updates = <String, bool>{};
              if (!v) {
                for (final e in group.entries) {
                  updates[e.id] = false;
                }
              } else {
                // Re-enable languages matching active filter, or ID/EN/ALL
                for (final e in group.entries) {
                  final match = enabledLanguages.isNotEmpty
                      ? LanguageCatalog.matches(e.lang, enabledLanguages)
                      : const {'all', 'id', 'en'}
                          .contains(LanguageCatalog.normalize(e.lang));
                  updates[e.id] = match;
                }
                if (!updates.values.any((x) => x)) {
                  updates[group.entries.first.id] = true;
                }
              }
              await ref
                  .read(installedExtensionsProvider.notifier)
                  .setMultipleEnabled(updates);
            },
          ),
          IconButton(
            tooltip: isMulti
                ? tr('Hapus seluruh paket ${group.displayName}', 'Remove the whole ${group.displayName} package')
                : tr('Uninstall Extension', 'Uninstall extension'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: () async {
              await ref
                  .read(installedExtensionsProvider.notifier)
                  .uninstall(group.primary.id);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('${group.displayName} dihapus', '${group.displayName} removed'))),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showPackageLanguagesDialog(
    BuildContext context,
    InstalledExtensionGroup group,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => PackageLanguagesDialog(group: group),
    );
  }

  Widget _buildExtAvatar(
    BuildContext context, {
    required String iconUrl,
    required String lang,
    required bool enabled,
  }) {
    final cs = Theme.of(context).colorScheme;
    final short = LanguageCatalog.shortCode(lang);
    final fallback = Container(
      width: 40,
      height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: enabled ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        short.length > 3 ? short.substring(0, 3) : short,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: enabled ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      ),
    );

    if (!iconUrl.startsWith('http')) return fallback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 40,
        height: 40,
        child: CachedNetworkImage(
          imageUrl: iconUrl,
          memCacheWidth: 96,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => fallback,
        ),
      ),
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    String title, {
    IconData? icon,
    Widget? trailing,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: cs.primary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.bold,
                  ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  bool _matchesSearchInstalledGroup(InstalledExtensionGroup group) {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (group.displayName.toLowerCase().contains(q)) return true;
    return group.entries.any(
      (ext) =>
          ext.name.toLowerCase().contains(q) ||
          ext.lang.toLowerCase().contains(q) ||
          LanguageCatalog.displayName(ext.lang).toLowerCase().contains(q) ||
          ext.id.toLowerCase().contains(q),
    );
  }

  bool _matchesSearchManifest(ExtensionManifest m) {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return true;
    return m.name.toLowerCase().contains(q) ||
        m.lang.toLowerCase().contains(q) ||
        LanguageCatalog.displayName(m.lang).toLowerCase().contains(q) ||
        m.id.toLowerCase().contains(q);
  }

  Future<void> _importExtensionFile() async {
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: tr('Pilih File Extension (.js / .json)', 'Choose extension file (.js / .json)'),
        type: FileType.custom,
        allowedExtensions: const ['json', 'js'],
      );
      if (picked == null) return;
      final content = utf8.decode(await picked.readAsBytes());
      final count = await ref
          .read(installedExtensionsProvider.notifier)
          .importFile(content, fileName: picked.name);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(tr('$count extension berhasil dipasang dari ${picked.name}!', '$count extensions installed from ${picked.name}!')),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final info = FriendlyError.describe(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Gagal impor extension: ${info.title}', 'Extension import failed: ${info.title}')),
          persist: false,
          showCloseIcon: true,
          action: SnackBarAction(
            label: tr('Lihat detail', 'View details'),
            onPressed: () => FriendlyError.showDetailDialog(
              context,
              title: tr('Detail Error Impor', 'Import error details'),
              technicalDetail: info.technicalDetail,
            ),
          ),
        ),
      );
    }
  }

  void _showManageReposDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => const ManageReposDialog(),
    );
  }
}

class _UpdateCandidate {
  const _UpdateCandidate({
    required this.manifest,
    required this.repoUrl,
  });

  final ExtensionManifest manifest;
  final String repoUrl;
}
