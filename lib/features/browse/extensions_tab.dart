import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/language_catalog.dart';
import '../../extensions/extension_manager.dart';
import '../../models/extension_models.dart';
import '../../providers/app_providers.dart';
import 'widgets/extension_language_picker.dart';

class ExtensionsTab extends ConsumerStatefulWidget {
  const ExtensionsTab({super.key});

  @override
  ConsumerState<ExtensionsTab> createState() => _ExtensionsTabState();
}

class _ExtensionsTabState extends ConsumerState<ExtensionsTab> {
  static const String _repoAll = '__all__';
  static const String _repoLocalImport = '__local_import__';

  final TextEditingController _searchCtrl = TextEditingController();
  String _search = '';
  String _selectedRepoUrl = _repoAll;
  final Map<String, int> _repoVisibleLimits = {};
  final Set<String> _installingIds = {};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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

    final hasLocalImports = installedList.any(
      (e) => e.repoUrl.isEmpty || !repoMapByUrl.containsKey(e.repoUrl),
    );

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
    final languageCounts = _buildLanguageCountsForActiveScope(
      repoResultsList: repoResultsList,
      installedList: installedList,
      showNsfw: showNsfw,
    );

    return Column(
      children: [
        // ==================== UNIFIED TOOLBAR ====================
        _buildToolbar(
          context,
          enabledLanguages: enabledLanguages,
          showNsfw: showNsfw,
          languageCounts: languageCounts,
          selectedRepoObj: selectedRepoObj,
        ),
        // ==================== REPO MENU BAR ====================
        _buildRepoSelectorBar(
          context,
          repos: registeredRepos,
          fetchedByUrl: fetchedRepoByUrl,
          installedList: installedList,
          hasLocalImports: hasLocalImports,
        ),
        // ==================== ACTIVE LANGUAGE CHIPS (ONLY WHEN FILTERED) ====================
        if (enabledLanguages.isNotEmpty)
          _buildActiveLanguageStrip(
            context,
            enabledLanguages: enabledLanguages,
            languageCounts: languageCounts,
            selectedRepoObj: selectedRepoObj,
          ),
        // ==================== CONTENT LIST ====================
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
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 32),
                  children: [
                    if (selectedRepoObj != null)
                      _buildSelectedRepoHeaderCard(
                        context,
                        repo: selectedRepoObj,
                        installedCount: filteredInstalledGroups.length,
                        availableTotal: fetchedRepoByUrl[selectedRepoObj.url]
                            ?.extensions
                            .length,
                      ),
                    _sectionHeader(
                      context,
                      selectedRepoObj != null
                          ? 'Terpasang dari ${selectedRepoObj.shortDisplayName} (${filteredInstalledGroups.length})'
                          : _selectedRepoUrl == _repoLocalImport
                              ? 'Terpasang dari Impor Lokal (${filteredInstalledGroups.length})'
                              : 'Terpasang (${filteredInstalledGroups.length})',
                    ),
                    if (filteredInstalledGroups.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        child: Text(
                          selectedRepoObj != null
                              ? 'Belum ada extension terpasang dari repo ini.'
                              : 'Belum ada extension terpasang yang cocok dengan filter.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 13,
                          ),
                        ),
                      )
                    else
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: Column(
                          children: [
                            for (var i = 0;
                                i < filteredInstalledGroups.length;
                                i++) ...[
                              if (i > 0) const Divider(height: 1, indent: 68),
                              _buildInstalledGroupTile(
                                context,
                                filteredInstalledGroups[i],
                                repoName: _resolveRepoLabel(
                                  filteredInstalledGroups[i].repoUrl,
                                  repoMapByUrl,
                                ),
                                enabledLanguages: enabledLanguages,
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_selectedRepoUrl != _repoLocalImport) ...[
                      const SizedBox(height: 10),
                      availableAsync.when(
                        loading: () => const Padding(
                          padding: EdgeInsets.all(28),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(height: 12),
                                Text('Memuat daftar ekstensi dari repository...'),
                              ],
                            ),
                          ),
                        ),
                        error: (err, _) => Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text('Gagal memuat repo: $err'),
                          ),
                        ),
                        data: (repoResults) => _buildAvailableByRepo(
                          context,
                          repoResults: repoResults,
                          installedMap: installedMap,
                          installedByPkg: installedByPkg,
                          repoMapByUrl: repoMapByUrl,
                          enabledLanguages: enabledLanguages,
                          showNsfw: showNsfw,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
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

  Widget _buildToolbar(
    BuildContext context, {
    required List<String> enabledLanguages,
    required bool showNsfw,
    required Map<String, int> languageCounts,
    required ExtensionRepo? selectedRepoObj,
  }) {
    final cs = Theme.of(context).colorScheme;
    final hasLangFilter = enabledLanguages.isNotEmpty;
    final isCompact = MediaQuery.sizeOf(context).width < 680;

    final searchField = TextField(
      controller: _searchCtrl,
      decoration: InputDecoration(
        hintText: 'Cari extension (Komikcast, MangaDex, Doujindesu...)',
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        suffixIcon: _search.isNotEmpty
            ? IconButton(
                tooltip: 'Hapus pencarian',
                icon: const Icon(Icons.clear_rounded, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  setState(() => _search = '');
                },
              )
            : null,
        isDense: true,
      ),
      onChanged: (v) => setState(() => _search = v),
    );

    final languageButton = FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: hasLangFilter ? cs.primaryContainer : null,
        foregroundColor: hasLangFilter ? cs.onPrimaryContainer : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.translate_rounded, size: 18),
      label: Text(
        hasLangFilter
            ? LanguageCatalog.summaryLabel(enabledLanguages)
            : 'Bahasa',
        style: TextStyle(
          fontWeight: hasLangFilter ? FontWeight.w700 : FontWeight.w600,
          fontSize: 13,
        ),
      ),
      onPressed: () => showExtensionLanguagePicker(
        context,
        ref,
        languageCounts: languageCounts,
        scopeLabel: selectedRepoObj?.shortDisplayName,
      ),
    );

    final nsfwToggle = InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () {
        ref.read(settingsProvider.notifier).updateSettings(
              (s) => s.copyWith(showNsfwExtensions: !showNsfw),
            );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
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
    );

    final repoButton = FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        visualDensity: VisualDensity.compact,
      ),
      onPressed: () => _showManageReposDialog(context),
      icon: const Icon(Icons.link_rounded, size: 18),
      label: const Text('Repo'),
    );

    final importButton = IconButton.filledTonal(
      tooltip: 'Impor Extension JSON / JS Lokal',
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.file_open_outlined, size: 19),
      onPressed: _importExtensionFile,
    );

    if (isCompact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          children: [
            searchField,
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  languageButton,
                  const SizedBox(width: 8),
                  nsfwToggle,
                  const SizedBox(width: 8),
                  repoButton,
                  const SizedBox(width: 6),
                  importButton,
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: 8),
              languageButton,
              const SizedBox(width: 8),
              nsfwToggle,
              const SizedBox(width: 8),
              repoButton,
              const SizedBox(width: 6),
              importButton,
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
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.22),
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.3)),
        ),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                'Bahasa aktif:',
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
                '${LanguageCatalog.shortCode(code)} • ${LanguageCatalog.displayName(code).split(' (').first}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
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
            avatar: const Icon(Icons.add_rounded, size: 15),
            label: const Text('Ubah', style: TextStyle(fontSize: 11.5)),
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
            label: const Text('Semua Bahasa', style: TextStyle(fontSize: 11.5)),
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
    required List<InstalledExtension> installedList,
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
            label: 'Semua Repo',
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
              label: 'Impor Lokal',
              count: installedList
                  .where((e) =>
                      e.repoUrl.isEmpty ||
                      !repos.any((r) => r.url == e.repoUrl))
                  .length,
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
            child: Icon(_repoIcon(repo), color: cs.onPrimaryContainer, size: 20),
          ),
          title: Text(
            repo.name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${repo.url}\n$installedCount terpasang'
            '${availableTotal != null ? ' • ${LanguageCatalog.formatCount(availableTotal)} total di repo' : ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Muat ulang repo',
                icon: const Icon(Icons.refresh_rounded, size: 20),
                onPressed: () =>
                    ref.invalidate(availableRepoExtensionsProvider),
              ),
              if (!repo.isBuiltin)
                IconButton(
                  tooltip: 'Hapus Repo',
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

  Widget _buildAvailableByRepo(
    BuildContext context, {
    required List<RepoFetchResult> repoResults,
    required Map<String, InstalledExtension> installedMap,
    required Map<String, InstalledExtension> installedByPkg,
    required Map<String, ExtensionRepo> repoMapByUrl,
    required List<String> enabledLanguages,
    required bool showNsfw,
  }) {
    final activeResults = _selectedRepoUrl == _repoAll
        ? repoResults
        : repoResults.where((r) => r.repo.url == _selectedRepoUrl).toList();

    if (activeResults.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Text('Belum ada repository terdaftar.'),
      );
    }

    final sections = <Widget>[];
    final singleRepoMode = _selectedRepoUrl != _repoAll;
    final hasActiveFilter =
        _search.trim().isNotEmpty || enabledLanguages.isNotEmpty;

    for (final result in activeResults) {
      if (result.error != null) {
        sections.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Card(
              margin: EdgeInsets.zero,
              color: Theme.of(context)
                  .colorScheme
                  .errorContainer
                  .withValues(alpha: 0.4),
              child: ListTile(
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  result.repo.name,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(result.error!),
                ),
                trailing: result.repo.isBuiltin
                    ? null
                    : IconButton(
                        tooltip: 'Hapus Repo ini',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          if (_selectedRepoUrl == result.repo.url) {
                            setState(() => _selectedRepoUrl = _repoAll);
                          }
                          ref
                              .read(extensionReposProvider.notifier)
                              .deleteRepo(result.repo.id);
                        },
                      ),
              ),
            ),
          ),
        );
        continue;
      }

      final filtered = <ExtensionManifest>[];
      for (final m in result.extensions) {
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

      sections.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
          child: Row(
            children: [
              Icon(
                _repoIcon(result.repo),
                size: 16,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${result.repo.name} (${LanguageCatalog.formatCount(filtered.length)} tersedia)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              if (!singleRepoMode && filtered.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () =>
                      setState(() => _selectedRepoUrl = result.repo.url),
                  child: const Text('Fokus'),
                ),
            ],
          ),
        ),
      );

      if (visible.isEmpty) {
        sections.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Text(
              'Tidak ada ekstensi yang cocok dengan filter di repo ini.',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
        );
      } else {
        sections.add(
          Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: Column(
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 68),
                  _buildAvailableTile(
                    context,
                    manifest: visible[i],
                    repoUrl: result.repo.url,
                    installedMap: installedMap,
                    installedByPkg: installedByPkg,
                    repoMapByUrl: repoMapByUrl,
                  ),
                ],
                if (visible.length < filtered.length) ...[
                  const Divider(height: 1),
                  Padding(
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
                                      ? 'Muat +150 lagi (${LanguageCatalog.formatCount(rem)} tersisa)'
                                      : 'Tampilkan semua $rem tersisa';
                                }(),
                              ),
                            )
                          : OutlinedButton.icon(
                              onPressed: () => setState(() {
                                _selectedRepoUrl = result.repo.url;
                              }),
                              icon: const Icon(Icons.open_in_new_rounded, size: 18),
                              label: Text(
                                'Lihat semua ${LanguageCatalog.formatCount(filtered.length)} ekstensi dari ${result.repo.shortDisplayName}',
                              ),
                            ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }
    }

    if (sections.isEmpty) {
      return Card(
        margin: const EdgeInsets.only(top: 6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
          child: Column(
            children: [
              Icon(
                Icons.filter_alt_off_outlined,
                size: 42,
                color: Theme.of(context)
                    .colorScheme
                    .onSurfaceVariant
                    .withValues(alpha: 0.6),
              ),
              const SizedBox(height: 10),
              const Text(
                'Tidak ada ekstensi yang cocok',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Coba ubah filter bahasa, aktifkan 18+, atau periksa kata kunci pencarian.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (enabledLanguages.isNotEmpty) ...[
                const SizedBox(height: 12),
                FilledButton.tonal(
                  onPressed: () {
                    ref.read(settingsProvider.notifier).updateSettings(
                          (s) => s.copyWith(enabledExtensionLanguages: const []),
                        );
                  },
                  child: const Text('Tampilkan Semua Bahasa'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections,
    );
  }

  Widget _buildAvailableTile(
    BuildContext context, {
    required ExtensionManifest manifest,
    required String repoUrl,
    required Map<String, InstalledExtension> installedMap,
    required Map<String, InstalledExtension> installedByPkg,
    required Map<String, ExtensionRepo> repoMapByUrl,
  }) {
    final cs = Theme.of(context).colorScheme;
    final pkgName = (manifest.config['pkgName'] ?? '').toString().trim();
    final existingPkg = pkgName.isNotEmpty ? installedByPkg[pkgName] : null;
    final installedSameId = installedMap[manifest.id];
    final installedFromThisRepo =
        (existingPkg != null && existingPkg.repoUrl.trim() == repoUrl.trim()) ||
            installedSameId != null;
    final installedFromOtherRepo = existingPkg != null && !installedFromThisRepo;
    final otherRepoLabel = installedFromOtherRepo
        ? _resolveRepoLabel(existingPkg.repoUrl, repoMapByUrl)
        : null;
    final hasUpdate = installedFromThisRepo &&
        ((existingPkg != null && existingPkg.version != manifest.version) ||
            (installedSameId != null &&
                installedSameId.version != manifest.version));
    final isInstalling = _installingIds.contains(manifest.id);

    final buttonLabel = hasUpdate
        ? 'Update'
        : installedFromOtherRepo
            ? 'Ganti'
            : 'Install';

    return ListTile(
      key: ValueKey(manifest.id),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      leading: _buildExtAvatar(
        context,
        iconUrl: manifest.iconUrl,
        lang: manifest.lang,
        enabled: true,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              manifest.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 6),
          _buildLangTag(context, manifest.lang),
          if (manifest.nsfw) ...[
            const SizedBox(width: 6),
            _buildNsfwBadge(context),
          ],
        ],
      ),
      subtitle: Text(
        'v${manifest.version} • ${_engineLabel(manifest.engine)}'
        '${otherRepoLabel != null ? ' • Terpasang di $otherRepoLabel' : ''}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
      ),
      trailing: installedFromOtherRepo
          ? FilledButton.tonal(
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
      return 'Impor Lokal';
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
          content: Text('${manifest.name} v${manifest.version} terpasang!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memasang ${manifest.name}: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _installingIds.remove(manifest.id));
      }
    }
  }

  List<_InstalledExtensionGroup> _groupInstalledPackages(
    List<InstalledExtension> installedList,
  ) {
    final byKey = <String, List<InstalledExtension>>{};
    for (final ext in installedList) {
      final pkg = (ext.manifest.config['pkgName'] ?? '').toString().trim();
      final key = pkg.isNotEmpty ? 'pkg:$pkg' : 'id:${ext.id}';
      byKey.putIfAbsent(key, () => []).add(ext);
    }

    final groups = <_InstalledExtensionGroup>[];
    for (final entry in byKey.entries) {
      final items = List<InstalledExtension>.from(entry.value)
        ..sort((a, b) => LanguageCatalog.compareCodes(a.lang, b.lang));
      groups.add(_InstalledExtensionGroup(groupKey: entry.key, entries: items));
    }
    return groups;
  }

  Widget _buildInstalledGroupTile(
    BuildContext context,
    _InstalledExtensionGroup group, {
    required String repoName,
    required List<String> enabledLanguages,
  }) {
    final cs = Theme.of(context).colorScheme;
    final isMulti = group.isMultiLanguage;

    return ListTile(
      key: ValueKey('installed_${group.groupKey}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
      onTap: isMulti
          ? () => _showPackageLanguagesDialog(context, group)
          : null,
      leading: _buildExtAvatar(
        context,
        iconUrl: group.iconUrl,
        lang: group.lang,
        enabled: group.anyEnabled,
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              group.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 6),
          _buildLangTag(context, group.lang),
          if (group.isNsfw) ...[
            const SizedBox(width: 6),
            _buildNsfwBadge(context),
          ],
        ],
      ),
      subtitle: Text(
        isMulti
            ? 'v${group.version} • $repoName • ${group.enabledCount}/${group.entries.length} bahasa aktif'
            : 'v${group.version} • $repoName',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isMulti)
            IconButton(
              tooltip: 'Atur bahasa aktif (${group.displayName})',
              icon: const Icon(Icons.tune_rounded, size: 20),
              onPressed: () => _showPackageLanguagesDialog(context, group),
            ),
          Switch(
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
                ? 'Hapus seluruh paket ${group.displayName}'
                : 'Uninstall Extension',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () async {
              await ref
                  .read(installedExtensionsProvider.notifier)
                  .uninstall(group.primary.id);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('${group.displayName} dihapus')),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showPackageLanguagesDialog(
    BuildContext context,
    _InstalledExtensionGroup group,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _PackageLanguagesDialog(group: group),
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
      width: 42,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: enabled ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        short.length > 3 ? short.substring(0, 3) : short,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: enabled ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      ),
    );

    if (!iconUrl.startsWith('http')) return fallback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 42,
        height: 42,
        child: CachedNetworkImage(
          imageUrl: iconUrl,
          memCacheWidth: 96,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => fallback,
        ),
      ),
    );
  }

  Widget _buildLangTag(BuildContext context, String lang) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        LanguageCatalog.shortCode(lang),
        style: TextStyle(
          color: cs.onSurfaceVariant,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  String _engineLabel(String engine) {
    switch (engine.toLowerCase()) {
      case 'suwayomi_pkg':
      case 'suwayomi_source':
        return 'Mihon';
      case 'mangayomi_js':
        return 'Mangayomi JS';
      case 'mangadex_api':
        return 'MangaDex API';
      case 'html_css':
        return 'HTML CSS';
      case 'json_api':
        return 'JSON API';
      default:
        return engine;
    }
  }

  Widget _buildNsfwBadge(BuildContext context) {
    final err = Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: err.withValues(alpha: 0.16),
        border: Border.all(color: err.withValues(alpha: 0.7), width: 1),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        '18+',
        style: TextStyle(
          color: err,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.3,
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }

  bool _matchesSearchInstalledGroup(_InstalledExtensionGroup group) {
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
        dialogTitle: 'Pilih File Extension (.js / .json)',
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
              Text('$count extension berhasil dipasang dari ${picked.name}!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal impor extension: $e')),
      );
    }
  }

  void _showManageReposDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (_) => const _ManageReposDialog(),
    );
  }
}

class _ManageReposDialog extends ConsumerStatefulWidget {
  const _ManageReposDialog();

  @override
  ConsumerState<_ManageReposDialog> createState() => _ManageReposDialogState();
}

class _ManageReposDialogState extends ConsumerState<_ManageReposDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repos = ref.watch(extensionReposProvider).value ?? const [];
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: const Text('Kelola Extension Repositories'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Mendukung repo Mihon / Yūzōnō / Keiyoushi / FelipeGFA (index.pb / index.min.json), Mangayomi JS (index.json), & Lxvoid Aksara JSON.',
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Repo (opsional)',
                  hintText: 'Contoh: Yūzōnō / FelipeGFA / Keiyoushi',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL Repo (index.pb / index.json)',
                  hintText:
                      'https://github.com/cuong-tran/manga-repo/raw/repo/index.pb',
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Tambah Repo'),
                  onPressed: () async {
                    final url = _urlCtrl.text.trim();
                    if (url.isEmpty) return;
                    await ref
                        .read(extensionReposProvider.notifier)
                        .addRepo(_nameCtrl.text.trim(), url);
                    _nameCtrl.clear();
                    _urlCtrl.clear();
                  },
                ),
              ),
              const Divider(height: 24),
              Text(
                'Repo Terdaftar (${repos.length})',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              ...repos.map(
                (r) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    r.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    r.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: r.isBuiltin
                      ? const Chip(label: Text('Bawaan'))
                      : IconButton(
                          tooltip: 'Hapus Repo',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () {
                            ref
                                .read(extensionReposProvider.notifier)
                                .deleteRepo(r.id);
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}

class _InstalledExtensionGroup {
  const _InstalledExtensionGroup({
    required this.groupKey,
    required this.entries,
  });

  final String groupKey;
  final List<InstalledExtension> entries;

  InstalledExtension get primary => entries.first;
  bool get isMultiLanguage => entries.length > 1;
  bool get anyEnabled => entries.any((e) => e.isEnabled);
  int get enabledCount => entries.where((e) => e.isEnabled).length;
  bool get isNsfw => entries.any((e) => e.nsfw);
  String get version => primary.version;
  String get repoUrl => primary.repoUrl;
  String get iconUrl => primary.iconUrl;
  String get lang => isMultiLanguage ? 'all' : primary.lang;

  String get displayName {
    final savedPkgTitle =
        (primary.manifest.config['pkgDisplayName'] ?? '').toString().trim();
    if (savedPkgTitle.isNotEmpty) return savedPkgTitle;
    if (!isMultiLanguage) return primary.name;
    // Strip trailing language suffix like "Hitomi (ALL)" -> "Hitomi"
    return primary.name.replaceFirst(RegExp(r'\s*\([A-Za-z0-9_-]{2,8}\)$'), '').trim();
  }
}

class _PackageLanguagesDialog extends ConsumerStatefulWidget {
  const _PackageLanguagesDialog({required this.group});

  final _InstalledExtensionGroup group;

  @override
  ConsumerState<_PackageLanguagesDialog> createState() =>
      _PackageLanguagesDialogState();
}

class _PackageLanguagesDialogState
    extends ConsumerState<_PackageLanguagesDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  late Map<String, bool> _states;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _states = {
      for (final e in widget.group.entries) e.id: e.isEnabled,
    };
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = widget.group.entries.where((e) {
      if (q.isEmpty) return true;
      return e.lang.toLowerCase().contains(q) ||
          LanguageCatalog.displayName(e.lang).toLowerCase().contains(q) ||
          e.name.toLowerCase().contains(q);
    }).toList();
    final activeCount = _states.values.where((v) => v).length;

    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Bahasa • ${widget.group.displayName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$activeCount dari ${widget.group.entries.length} bahasa aktif di tab Sources',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tutup',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: 'Cari bahasa...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  ActionChip(
                    label: const Text('Hanya ID & EN', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = const {'id', 'en'}
                              .contains(LanguageCatalog.normalize(e.lang));
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('Aktifkan Semua', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = true;
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('Matikan Semua', style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = false;
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                itemBuilder: (context, index) {
                  final ext = filtered[index];
                  final enabled = _states[ext.id] ?? false;
                  return SwitchListTile(
                    dense: true,
                    value: enabled,
                    title: Text(
                      LanguageCatalog.displayName(ext.lang),
                      style: TextStyle(
                        fontWeight:
                            enabled ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    subtitle: Text(
                      LanguageCatalog.shortCode(ext.lang),
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                    onChanged: (v) => setState(() => _states[ext.id] = v),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Container(
              color: cs.surfaceContainerLow,
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                children: [
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: cs.error),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Hapus Paket'),
                    onPressed: () async {
                      await ref
                          .read(installedExtensionsProvider.notifier)
                          .uninstall(widget.group.primary.id);
                      if (!context.mounted) return;
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('${widget.group.displayName} dihapus'),
                        ),
                      );
                    },
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Batal'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: () async {
                      await ref
                          .read(installedExtensionsProvider.notifier)
                          .setMultipleEnabled(_states);
                      if (!context.mounted) return;
                      Navigator.pop(context);
                    },
                    child: const Text('Simpan'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
