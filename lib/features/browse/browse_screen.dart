import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/debouncer.dart';
import '../../core/utils/language_catalog.dart';
import '../../core/widgets/empty_state.dart';
import '../../extensions/engines/native_mihon_source.dart';
import '../../extensions/engines/suwayomi_source.dart';
import '../../extensions/manga_source.dart';
import '../../providers/app_providers.dart';
import '../../services/native_mihon_bridge_service.dart';
import 'extensions_tab.dart';
import 'global_search_screen.dart';
import 'migrate_tab.dart';
import 'source_browse_screen.dart';
import 'widgets/extension_language_picker.dart';
import 'widgets/source_preferences_sheet.dart';

class BrowseScreen extends ConsumerWidget {
  const BrowseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabledLangs =
        ref.watch(settingsProvider).value?.enabledExtensionLanguages ??
            const <String>[];

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Browse'),
          actions: [
            IconButton(
              tooltip:
                  'Atur Bahasa Extension (${LanguageCatalog.summaryLabel(enabledLangs)})',
              icon: Badge(
                isLabelVisible: enabledLangs.isNotEmpty,
                label: Text('${enabledLangs.length}'),
                child: const Icon(Icons.translate_rounded),
              ),
              onPressed: () => showExtensionLanguagePicker(context, ref),
            ),
            IconButton(
              tooltip: 'Global Search (Cari di semua source)',
              icon: const Icon(Icons.travel_explore_rounded),
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const GlobalSearchScreen(),
                  ),
                );
              },
            ),
            const SizedBox(width: 4),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Sources'),
              Tab(text: 'Extensions'),
              Tab(text: 'Migrate'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _SourcesTab(),
            ExtensionsTab(),
            MigrateTab(),
          ],
        ),
      ),
    );
  }
}

class _SourcePackageGroup {
  const _SourcePackageGroup({
    required this.groupId,
    required this.displayName,
    required this.sources,
  });

  final String groupId;
  final String displayName;
  final List<MangaSource> sources;

  bool get isMultiLanguage => sources.length > 1;
  bool get isNsfw => sources.any((s) => s.isNsfw);
  String get sectionLang =>
      isMultiLanguage ? 'all' : LanguageCatalog.normalize(sources.first.lang);

  MangaSource pickDefaultSource(List<String> preferredLangs) {
    if (sources.length == 1) return sources.first;
    // 1. Prefer user's active language filter order
    for (final pref in preferredLangs) {
      final hit = sources
          .where((s) => LanguageCatalog.matches(s.lang, [pref]))
          .firstOrNull;
      if (hit != null) return hit;
    }
    // 2. Otherwise prefer ID -> EN -> ALL -> first sorted
    for (final fallback in const ['id', 'en', 'all']) {
      final hit = sources
          .where((s) => LanguageCatalog.normalize(s.lang) == fallback)
          .firstOrNull;
      if (hit != null) return hit;
    }
    return sources.first;
  }
}

class _SourcesTab extends ConsumerStatefulWidget {
  const _SourcesTab();

  @override
  ConsumerState<_SourcesTab> createState() => _SourcesTabState();
}

class _SourcesTabState extends ConsumerState<_SourcesTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Debouncer _searchDebouncer = Debouncer();
  final Map<String, String> _selectedSourceIdByGroup = {};
  String _search = '';
  bool _showHiddenLanguages = false;

  @override
  void dispose() {
    _searchDebouncer.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    if (value.isEmpty) {
      _searchDebouncer.cancel();
      if (_search.isNotEmpty) setState(() => _search = '');
      return;
    }
    _searchDebouncer.run(() {
      if (mounted && _search != value) {
        setState(() => _search = value);
      }
    });
  }

  List<_SourcePackageGroup> _groupOnlineSources(List<MangaSource> list) {
    final byGroup = <String, List<MangaSource>>{};
    for (final src in list) {
      byGroup.putIfAbsent(src.packageGroupId, () => []).add(src);
    }

    final groups = <_SourcePackageGroup>[];
    for (final entry in byGroup.entries) {
      final items = List<MangaSource>.from(entry.value)
        ..sort((a, b) => LanguageCatalog.compareCodes(a.lang, b.lang));
      final title = items.length > 1
          ? items.first.packageDisplayName
          : items.first.name;
      groups.add(
        _SourcePackageGroup(
          groupId: entry.key,
          displayName: title,
          sources: items,
        ),
      );
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final installedAsync = ref.watch(installedExtensionsProvider);
    final registry = ref.watch(sourceRegistryProvider);
    final enabledLangs =
        ref.watch(settingsProvider).value?.enabledExtensionLanguages ??
            const <String>[];
    final pinnedIds =
        (ref.watch(settingsProvider).value?.pinnedSourceGroups ?? const [])
            .toSet();
    final cs = Theme.of(context).colorScheme;

    return installedAsync.when(
      loading: () => const LoadingStateView(message: 'Memuat daftar source...'),
      error: (err, _) => ErrorStateView(
        error: err,
        onRetry: () => ref.invalidate(installedExtensionsProvider),
      ),
      data: (_) {
        final sources = registry.allSources;
        final allOnline = sources.where((s) => !s.isLocal).toList();
        final allOnlineGroups = _groupOnlineSources(allOnline);
        final local = registry.localSource;

        final langFilteredSources = (_showHiddenLanguages || enabledLangs.isEmpty)
            ? allOnline
            : allOnline
                .where((s) => LanguageCatalog.matches(s.lang, enabledLangs))
                .toList();
        final langFilteredGroups = _groupOnlineSources(langFilteredSources);
        final hiddenGroupCount =
            allOnlineGroups.length - langFilteredGroups.length;

        final q = _search.trim().toLowerCase();
        bool matchesSearch(_SourcePackageGroup g) {
          if (q.isEmpty) return true;
          if (g.displayName.toLowerCase().contains(q)) return true;
          return g.sources.any(
            (s) =>
                s.name.toLowerCase().contains(q) ||
                s.lang.toLowerCase().contains(q) ||
                LanguageCatalog.displayName(s.lang).toLowerCase().contains(q),
          );
        }

        // Pinned groups always show on top, even if the language filter hides
        // their language (only the search box narrows them down).
        final pinnedGroups = allOnlineGroups
            .where((g) => pinnedIds.contains(g.groupId) && matchesSearch(g))
            .toList()
          ..sort(
            (a, b) => a.displayName.toLowerCase().compareTo(
                  b.displayName.toLowerCase(),
                ),
          );

        final visibleGroups = langFilteredGroups
            .where((g) => !pinnedIds.contains(g.groupId) && matchesSearch(g))
            .toList();

        // Group packages by language section (multi-language packages sit cleanly under Multi / All ONCE!)
        final bySection = <String, List<_SourcePackageGroup>>{};
        for (final g in visibleGroups) {
          bySection.putIfAbsent(g.sectionLang, () => []).add(g);
        }
        final sortedLangKeys = bySection.keys.toList()
          ..sort(LanguageCatalog.compareCodes);

        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
              children: [
                if (allOnlineGroups.length > 3 || _search.isNotEmpty) ...[
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _searchCtrl,
                    builder: (_, value, _) => TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        hintText: 'Cari source terpasang...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: value.text.isNotEmpty
                            ? IconButton(
                                tooltip: 'Hapus',
                                icon: const Icon(Icons.clear_rounded, size: 18),
                                onPressed: () {
                                  _searchDebouncer.cancel();
                                  _searchCtrl.clear();
                                  if (_search.isNotEmpty) {
                                    setState(() => _search = '');
                                  }
                                },
                              )
                            : null,
                        isDense: true,
                      ),
                      onChanged: _onSearchChanged,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _sectionTitle(context, 'Penyimpanan Lokal'),
                Card(
                  margin: EdgeInsets.zero,
                  child: _SourceTile(source: local),
                ),
                const SizedBox(height: 16),
                if (pinnedGroups.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.push_pin_rounded, size: 16, color: cs.primary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _sectionTitle(
                          context,
                          'Dipin (${pinnedGroups.length})',
                          noBottomPadding: true,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Card(
                    key: const ValueKey('pinned-sources-card'),
                    margin: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      children: [
                        for (var i = 0; i < pinnedGroups.length; i++) ...[
                          if (i > 0) const Divider(height: 1, indent: 68),
                          _buildGroupTile(
                            context,
                            pinnedGroups[i],
                            enabledLangs: enabledLangs,
                            isPinned: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                Row(
                  children: [
                    Expanded(
                      child: _sectionTitle(
                        context,
                        'Source Aktif (${visibleGroups.length})',
                        noBottomPadding: true,
                      ),
                    ),
                    if (enabledLangs.isNotEmpty)
                      InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => showExtensionLanguagePicker(context, ref),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.translate_rounded,
                                size: 14,
                                color: cs.onPrimaryContainer,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                LanguageCatalog.summaryLabel(enabledLangs),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onPrimaryContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                if (hiddenGroupCount > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.filter_alt_outlined,
                          size: 18,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$hiddenGroupCount source bahasa lain disembunyikan oleh filter bahasa.',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () =>
                              setState(() => _showHiddenLanguages = true),
                          child: const Text('Tampilkan semua'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ] else if (_showHiddenLanguages && enabledLangs.isNotEmpty) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                      label: const Text('Terapkan kembali filter bahasa'),
                      onPressed: () =>
                          setState(() => _showHiddenLanguages = false),
                    ),
                  ),
                ],
                if (visibleGroups.isEmpty && pinnedGroups.isEmpty)
                  Card(
                    margin: EdgeInsets.zero,
                    child: EmptyStateView(
                      compact: true,
                      icon: allOnlineGroups.isEmpty
                          ? Icons.extension_off_outlined
                          : Icons.translate_rounded,
                      title: allOnlineGroups.isEmpty
                          ? 'Belum ada extension online aktif'
                          : 'Tidak ada source yang cocok',
                      message: allOnlineGroups.isEmpty
                          ? 'Buka tab Extensions untuk memasang MangaDex atau source dari repo Mihon.'
                          : 'Ubah filter bahasa atau kata kunci pencarian.',
                    ),
                  )
                else
                  for (final langKey in sortedLangKeys) ...[
                    if (sortedLangKeys.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
                        child: Text(
                          '${LanguageCatalog.displayName(langKey)} (${bySection[langKey]!.length})',
                          style:
                              Theme.of(context).textTheme.labelMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w700,
                                  ),
                        ),
                      ),
                    Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: Column(
                        children: [
                          for (var i = 0; i < bySection[langKey]!.length; i++) ...[
                            if (i > 0) const Divider(height: 1, indent: 68),
                            _buildGroupTile(
                              context,
                              bySection[langKey]![i],
                              enabledLangs: enabledLangs,
                              isPinned: false,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _togglePin(String groupId) async {
    await ref.read(settingsProvider.notifier).updateSettings((s) {
      final next = [...s.pinnedSourceGroups];
      if (!next.remove(groupId)) next.add(groupId);
      return s.copyWith(pinnedSourceGroups: next);
    });
  }

  void _openSourceSettings(MangaSource source) {
    if (source is SuwayomiSource && source.suwayomiSourceId.isNotEmpty) {
      showSourcePreferencesSheet(
        context,
        sourceId: source.suwayomiSourceId,
        sourceName:
            '${source.name} • ${LanguageCatalog.displayName(source.lang)}',
      );
      return;
    }
    if (source is NativeMihonSource &&
        source.isConfigurable &&
        source.nativeSourceId.isNotEmpty) {
      showSourcePreferencesSheet(
        context,
        sourceId: source.nativeSourceId,
        sourceName:
            '${source.name} • ${LanguageCatalog.displayName(source.lang)}',
        fetchPreferences:
            NativeMihonBridgeService.instance.fetchSourcePreferences,
        updatePreference:
            NativeMihonBridgeService.instance.updateSourcePreference,
      );
    }
  }

  Widget _buildGroupTile(
    BuildContext context,
    _SourcePackageGroup group, {
    required List<String> enabledLangs,
    required bool isPinned,
  }) {
    if (!group.isMultiLanguage) {
      return _SourceTile(
        source: group.sources.first,
        isPinned: isPinned,
        onTogglePin: () => _togglePin(group.groupId),
        onOpenSettings: _openSourceSettings,
      );
    }

    final savedId = _selectedSourceIdByGroup[group.groupId];
    final activeSource =
        group.sources.where((s) => s.id == savedId).firstOrNull ??
            group.pickDefaultSource(enabledLangs);

    return _MultiLangSourceTile(
      group: group,
      activeSource: activeSource,
      isPinned: isPinned,
      onTogglePin: () => _togglePin(group.groupId),
      onOpenSettings: _openSourceSettings,
      onLanguageChanged: (src) {
        setState(() {
          _selectedSourceIdByGroup[group.groupId] = src.id;
        });
      },
    );
  }

  Widget _sectionTitle(
    BuildContext context,
    String title, {
    bool noBottomPadding = false,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(4, 2, 4, noBottomPadding ? 0 : 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

class _MultiLangSourceTile extends StatelessWidget {
  const _MultiLangSourceTile({
    required this.group,
    required this.activeSource,
    required this.onLanguageChanged,
    required this.isPinned,
    required this.onTogglePin,
    required this.onOpenSettings,
  });

  final _SourcePackageGroup group;
  final MangaSource activeSource;
  final ValueChanged<MangaSource> onLanguageChanged;
  final bool isPinned;
  final VoidCallback onTogglePin;
  final ValueChanged<MangaSource> onOpenSettings;

  void _openSource(BuildContext context, SourceBrowseMode mode) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceBrowseScreen(
          source: activeSource,
          initialMode: mode,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isCompact = MediaQuery.sizeOf(context).width < 520;

    final fallback = Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.public_rounded,
        color: cs.onPrimaryContainer,
        size: 22,
      ),
    );

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: activeSource.iconUrl.startsWith('http')
          ? ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 42,
                height: 42,
                child: CachedNetworkImage(
                  imageUrl: activeSource.iconUrl,
                  memCacheWidth: 96,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => fallback,
                ),
              ),
            )
          : fallback,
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
          if (group.isNsfw) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: cs.error.withValues(alpha: 0.16),
                border: Border.all(
                  color: cs.error.withValues(alpha: 0.7),
                  width: 1,
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '18+',
                style: TextStyle(
                  color: cs.error,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        '${LanguageCatalog.displayName(activeSource.lang)} • ${group.sources.length} bahasa',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<MangaSource>(
            tooltip: 'Pilih bahasa untuk ${group.displayName}',
            initialValue: activeSource,
            onSelected: onLanguageChanged,
            itemBuilder: (_) => group.sources.map((src) {
              final selected = src.id == activeSource.id;
              return PopupMenuItem<MangaSource>(
                value: src,
                child: Row(
                  children: [
                    SizedBox(
                      width: 42,
                      child: Text(
                        LanguageCatalog.shortCode(src.lang),
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          color: selected ? cs.primary : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        LanguageCatalog.displayName(src.lang),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(Icons.check_rounded, size: 18, color: cs.primary),
                  ],
                ),
              );
            }).toList(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    LanguageCatalog.shortCode(activeSource.lang),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.arrow_drop_down_rounded, size: 16),
                ],
              ),
            ),
          ),
          if (isCompact)
            _buildSourceOverflowMenu(
              context,
              source: activeSource,
              isPinned: isPinned,
              onTogglePin: onTogglePin,
              onOpenSettings: onOpenSettings,
              onOpenLatest: activeSource.supportsLatest
                  ? () => _openSource(context, SourceBrowseMode.latest)
                  : null,
            )
          else ...[
            const SizedBox(width: 6),
            if (activeSource.supportsLatest)
              TextButton(
                onPressed: () => _openSource(context, SourceBrowseMode.latest),
                child: const Text('Terbaru'),
              ),
            ..._sourceActionButtons(
              context,
              source: activeSource,
              isPinned: isPinned,
              onTogglePin: onTogglePin,
              onOpenSettings: onOpenSettings,
            ),
            const SizedBox(width: 4),
            FilledButton.tonal(
              onPressed: () => _openSource(context, SourceBrowseMode.popular),
              child: const Text('Buka'),
            ),
          ],
        ],
      ),
      onTap: () => _openSource(context, SourceBrowseMode.popular),
      onLongPress: () => _showSourceActionsSheet(
        context,
        title: group.displayName,
        source: activeSource,
        isPinned: isPinned,
        onTogglePin: onTogglePin,
        onOpenSettings: onOpenSettings,
        onOpenLatest: activeSource.supportsLatest
            ? () => _openSource(context, SourceBrowseMode.latest)
            : null,
      ),
    );
  }
}

enum _SourceOverflowAction { latest, settings, pin }

Widget _buildSourceOverflowMenu(
  BuildContext context, {
  required MangaSource source,
  required bool isPinned,
  required VoidCallback onTogglePin,
  required ValueChanged<MangaSource> onOpenSettings,
  VoidCallback? onOpenLatest,
}) {
  final cs = Theme.of(context).colorScheme;
  return PopupMenuButton<_SourceOverflowAction>(
    tooltip: 'Opsi Source',
    icon: const Icon(Icons.more_vert_rounded, size: 20),
    padding: EdgeInsets.zero,
    onSelected: (action) {
      switch (action) {
        case _SourceOverflowAction.latest:
          onOpenLatest?.call();
        case _SourceOverflowAction.settings:
          onOpenSettings(source);
        case _SourceOverflowAction.pin:
          onTogglePin();
      }
    },
    itemBuilder: (_) => [
      PopupMenuItem<_SourceOverflowAction>(
        value: _SourceOverflowAction.pin,
        child: Row(
          children: [
            Icon(
              isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 18,
              color: isPinned ? cs.primary : null,
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                isPinned ? 'Lepas Pin' : 'Pin ke atas',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      if (_supportsSourceSettings(source))
        const PopupMenuItem<_SourceOverflowAction>(
          value: _SourceOverflowAction.settings,
          child: Row(
            children: [
              Icon(Icons.settings_outlined, size: 18),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Pengaturan Source',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      if (onOpenLatest != null)
        const PopupMenuItem<_SourceOverflowAction>(
          value: _SourceOverflowAction.latest,
          child: Row(
            children: [
              Icon(Icons.new_releases_outlined, size: 18),
              SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Buka Terbaru',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

void _showSourceActionsSheet(
  BuildContext context, {
  required String title,
  required MangaSource source,
  required bool isPinned,
  required VoidCallback onTogglePin,
  required ValueChanged<MangaSource> onOpenSettings,
  VoidCallback? onOpenLatest,
}) {
  final cs = Theme.of(context).colorScheme;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(sheetCtx)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: Icon(
              isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              color: isPinned ? cs.primary : null,
            ),
            title: Text(isPinned ? 'Lepas Pin' : 'Pin ke atas'),
            onTap: () {
              Navigator.pop(sheetCtx);
              onTogglePin();
            },
          ),
          if (_supportsSourceSettings(source))
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Pengaturan Source'),
              onTap: () {
                Navigator.pop(sheetCtx);
                onOpenSettings(source);
              },
            ),
          if (onOpenLatest != null)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const Icon(Icons.new_releases_outlined),
              title: const Text('Buka Terbaru'),
              onTap: () {
                Navigator.pop(sheetCtx);
                onOpenLatest();
              },
            ),
          const SizedBox(height: 10),
        ],
      ),
    ),
  );
}

bool _supportsSourceSettings(MangaSource source) =>
    source is SuwayomiSource ||
    (source is NativeMihonSource && source.isConfigurable);

/// Pin/unpin + (Suwayomi / Native Mihon) per-extension settings buttons.
List<Widget> _sourceActionButtons(
  BuildContext context, {
  required MangaSource source,
  required bool isPinned,
  required VoidCallback onTogglePin,
  required ValueChanged<MangaSource> onOpenSettings,
}) {
  final cs = Theme.of(context).colorScheme;
  return [
    if (_supportsSourceSettings(source))
      IconButton(
        tooltip: 'Pengaturan Source',
        visualDensity: VisualDensity.compact,
        icon: const Icon(Icons.settings_outlined, size: 20),
        onPressed: () => onOpenSettings(source),
      ),
    IconButton(
      tooltip: isPinned ? 'Lepas Pin' : 'Pin ke atas',
      visualDensity: VisualDensity.compact,
      icon: Icon(
        isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        size: 20,
        color: isPinned ? cs.primary : null,
      ),
      onPressed: onTogglePin,
    ),
  ];
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.source,
    this.isPinned = false,
    this.onTogglePin,
    this.onOpenSettings,
  });

  final MangaSource source;
  final bool isPinned;

  /// Null for the built-in local source (cannot be pinned).
  final VoidCallback? onTogglePin;
  final ValueChanged<MangaSource>? onOpenSettings;

  String _cleanSubtitle() {
    if (source.isLocal) return 'Folder lokal & arsip .cbz / .zip';
    final langLabel = LanguageCatalog.displayName(source.lang);
    final rawBase = source.baseUrl.trim();
    if (rawBase.isEmpty ||
        rawBase.contains('127.0.0.1') ||
        rawBase.contains('localhost')) {
      return '$langLabel • Mihon Source';
    }
    final uri = Uri.tryParse(rawBase);
    final host = (uri != null && uri.host.isNotEmpty) ? uri.host : rawBase;
    return '$langLabel • $host';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fallback = Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: source.isLocal ? cs.tertiaryContainer : cs.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        source.isLocal ? Icons.folder_zip_outlined : Icons.public_rounded,
        color:
            source.isLocal ? cs.onTertiaryContainer : cs.onPrimaryContainer,
        size: 22,
      ),
    );

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      leading: source.iconUrl.startsWith('http')
          ? ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 42,
                height: 42,
                child: CachedNetworkImage(
                  imageUrl: source.iconUrl,
                  memCacheWidth: 96,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => fallback,
                ),
              ),
            )
          : fallback,
      title: Row(
        children: [
          Flexible(
            child: Text(
              source.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (source.isNsfw) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: cs.error.withValues(alpha: 0.16),
                border: Border.all(
                  color: cs.error.withValues(alpha: 0.7),
                  width: 1,
                ),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                '18+',
                style: TextStyle(
                  color: cs.error,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        _cleanSubtitle(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
      ),
      trailing: () {
        final isCompact = MediaQuery.sizeOf(context).width < 520;
        if (isCompact) {
          if (onTogglePin != null) {
            return _buildSourceOverflowMenu(
              context,
              source: source,
              isPinned: isPinned,
              onTogglePin: onTogglePin!,
              onOpenSettings: onOpenSettings ?? (_) {},
              onOpenLatest: source.supportsLatest
                  ? () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SourceBrowseScreen(
                            source: source,
                            initialMode: SourceBrowseMode.latest,
                          ),
                        ),
                      );
                    }
                  : null,
            );
          }
          return Icon(
            Icons.chevron_right_rounded,
            color: cs.onSurfaceVariant,
          );
        }
        return Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (onTogglePin != null)
              ..._sourceActionButtons(
                context,
                source: source,
                isPinned: isPinned,
                onTogglePin: onTogglePin!,
                onOpenSettings: onOpenSettings ?? (_) {},
              ),
            if (source.supportsLatest)
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SourceBrowseScreen(
                        source: source,
                        initialMode: SourceBrowseMode.latest,
                      ),
                    ),
                  );
                },
                child: const Text('Terbaru'),
              ),
            FilledButton.tonal(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SourceBrowseScreen(
                      source: source,
                      initialMode: SourceBrowseMode.popular,
                    ),
                  ),
                );
              },
              child: const Text('Buka'),
            ),
          ],
        );
      }(),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SourceBrowseScreen(
              source: source,
              initialMode: SourceBrowseMode.popular,
            ),
          ),
        );
      },
      onLongPress: onTogglePin == null
          ? null
          : () => _showSourceActionsSheet(
                context,
                title: source.name,
                source: source,
                isPinned: isPinned,
                onTogglePin: onTogglePin!,
                onOpenSettings: onOpenSettings ?? (_) {},
                onOpenLatest: source.supportsLatest
                    ? () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => SourceBrowseScreen(
                              source: source,
                              initialMode: SourceBrowseMode.latest,
                            ),
                          ),
                        );
                      }
                    : null,
              ),
    );
  }
}
