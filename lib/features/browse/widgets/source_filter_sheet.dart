import 'package:material_ui/material_ui.dart';

import '../../../models/enums.dart';
import '../../../models/local_browse_filter.dart';
import '../../../models/source_filter.dart';
import '../../../core/l10n/app_language.dart';
import '../../../services/source_tag_suggestion_service.dart';
import 'taxonomy_text_filter_field.dart';

class SourceFilterSheetResult {
  const SourceFilterSheetResult({
    required this.filters,
    required this.localOptions,
  });

  final List<SourceFilter> filters;
  final LocalBrowseFilterOptions localOptions;
}

/// Opens a responsive source filter dialog (desktop) or modal sheet (mobile)
/// supporting include/exclude genres (tri-state), sort order, checkboxes,
/// dropdown selects, text inputs, collapsible groups, and optional client-side
/// extra filters for sources missing Sort, Status, or Multi-Tag natively.
Future<SourceFilterSheetResult?> showSourceFilterSheetWithLocal(
  BuildContext context, {
  required String sourceName,
  String sourceBaseUrl = '',
  required List<SourceFilter> filters,
  LocalBrowseFilterOptions localOptions = const LocalBrowseFilterOptions(),
  List<String> availableLocalTags = const [],
  Future<List<SourceFilter>> Function()? onRefreshFilters,
}) async {
  final isWide = MediaQuery.sizeOf(context).width >= 680;
  final workingCopy = filters.deepClone();

  if (isWide) {
    return showDialog<SourceFilterSheetResult>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 680),
          child: _SourceFilterContent(
            sourceName: sourceName,
            sourceBaseUrl: sourceBaseUrl,
            initialFilters: workingCopy,
            initialLocalOptions: localOptions,
            availableLocalTags: availableLocalTags,
            onRefreshFilters: onRefreshFilters,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<SourceFilterSheetResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final mq = MediaQuery.of(sheetCtx);
      final keyboardInset = mq.viewInsets.bottom;
      final usableHeight = (mq.size.height - mq.padding.top - keyboardInset)
          .clamp(220.0, mq.size.height);
      final sheetHeight = (usableHeight * 0.86).clamp(220.0, usableHeight);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SizedBox(
          height: sheetHeight,
          child: _SourceFilterContent(
            sourceName: sourceName,
            sourceBaseUrl: sourceBaseUrl,
            initialFilters: workingCopy,
            initialLocalOptions: localOptions,
            availableLocalTags: availableLocalTags,
            isBottomSheet: true,
            onRefreshFilters: onRefreshFilters,
          ),
        ),
      );
    },
  );
}

/// Opens a responsive source filter dialog (desktop) or modal sheet (mobile).
///
/// Returns the updated cloned filter list when applied, or `null` if cancelled.
Future<List<SourceFilter>?> showSourceFilterSheet(
  BuildContext context, {
  required String sourceName,
  String sourceBaseUrl = '',
  required List<SourceFilter> filters,
  Future<List<SourceFilter>> Function()? onRefreshFilters,
}) async {
  final res = await showSourceFilterSheetWithLocal(
    context,
    sourceName: sourceName,
    sourceBaseUrl: sourceBaseUrl,
    filters: filters,
    onRefreshFilters: onRefreshFilters,
  );
  return res?.filters;
}

class _SourceFilterContent extends StatefulWidget {
  const _SourceFilterContent({
    required this.sourceName,
    this.sourceBaseUrl = '',
    required this.initialFilters,
    this.initialLocalOptions = const LocalBrowseFilterOptions(),
    this.availableLocalTags = const [],
    this.isBottomSheet = false,
    this.onRefreshFilters,
  });

  final String sourceName;
  final String sourceBaseUrl;
  final List<SourceFilter> initialFilters;
  final LocalBrowseFilterOptions initialLocalOptions;
  final List<String> availableLocalTags;
  final bool isBottomSheet;
  final Future<List<SourceFilter>> Function()? onRefreshFilters;

  @override
  State<_SourceFilterContent> createState() => _SourceFilterContentState();
}

class _SourceFilterContentState extends State<_SourceFilterContent> {
  late List<SourceFilter> _filters;
  late LocalBrowseFilterOptions _localOptions;
  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, String> _groupQueries = {};
  String _localTagQuery = '';
  bool _refreshing = false;
  String? _refreshError;

  @override
  void initState() {
    super.initState();
    _filters = widget.initialFilters;
    _localOptions = widget.initialLocalOptions;
    _initTextControllers(_filters);
  }

  void _initTextControllers(List<SourceFilter> list) {
    for (final f in list) {
      if (f is TextSourceFilter) {
        _textControllers[f.id] = TextEditingController(text: f.state);
      } else if (f is GroupSourceFilter) {
        _initTextControllers(f.filters);
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in _textControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _replaceFilters(List<SourceFilter> next) {
    _filters = next;
    _groupQueries.clear();
    for (final ctrl in _textControllers.values) {
      ctrl.dispose();
    }
    _textControllers.clear();
    _initTextControllers(_filters);
  }

  Future<void> _refreshFromSource() async {
    final refresher = widget.onRefreshFilters;
    if (refresher == null || _refreshing) return;
    setState(() {
      _refreshing = true;
      _refreshError = null;
    });
    try {
      final fresh = await refresher();
      if (!mounted) return;
      setState(() {
        _replaceFilters(fresh.deepClone());
        _refreshing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _refreshing = false;
        _refreshError = tr(
          'Gagal memuat ulang filter dari sumber.',
          'Failed to reload filters from source.',
        );
      });
    }
  }

  void _resetAll() {
    final totalActive = _filters.activeFilterCount + _localOptions.activeCount;
    if (totalActive == 0 &&
        _filters.looksIncomplete &&
        widget.onRefreshFilters != null) {
      // Matches Mihon's "Tap 'Reset' to load filters" only when filters look incomplete.
      _refreshFromSource();
      return;
    }
    setState(() {
      _refreshError = null;
      _localOptions = _localOptions.reset();
      _replaceFilters(_filters.resetAll());
    });
    if (_filters.looksIncomplete && widget.onRefreshFilters != null) {
      _refreshFromSource();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeCount = _filters.activeFilterCount + _localOptions.activeCount;
    final caps = SourceNativeFilterCapabilities.detect(_filters);
    final showLocalExtra = caps.needsLocalFallback &&
        (!caps.hasSort ||
            !caps.hasStatus ||
            (!caps.hasMultiTag && widget.availableLocalTags.isNotEmpty));

    final listContent = (_filters.isEmpty && !showLocalExtra)
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
            child: Center(
              child: Text(
                tr('Sumber ini tidak menyediakan filter tambahan.', 'This source has no extra filters.'),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          )
        : SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in _filters) _buildFilterItem(context, f),
                if (showLocalExtra)
                  _buildLocalExtraSection(context, caps),
              ],
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.isBottomSheet ? MainAxisSize.max : MainAxisSize.min,
      children: [
        // ==================== HEADER ====================
        Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            widget.isBottomSheet ? 4 : 16,
            12,
            14,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.tune_rounded,
                  color: cs.onPrimaryContainer,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Filter • ${widget.sourceName}', 'Filters • ${widget.sourceName}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      activeCount > 0
                          ? tr('$activeCount filter aktif dipilih', '$activeCount filters active')
                          : tr('Atur genre, kecualikan genre, urutan, status & lainnya', 'Set genres, exclude genres, sort, status & more'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: activeCount > 0
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              if (widget.onRefreshFilters != null)
                IconButton(
                  key: const ValueKey('source-filter-refresh-button'),
                  tooltip: tr('Muat ulang filter', 'Reload filters'),
                  icon: _refreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: _refreshing ? null : _refreshFromSource,
                ),
              IconButton(
                tooltip: tr('Tutup', 'Close'),
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        if (_refreshing) const LinearProgressIndicator(minHeight: 2),
        if (_refreshError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              _refreshError!,
              style: TextStyle(fontSize: 12, color: cs.error),
            ),
          ),
        const Divider(height: 1),

        // ==================== FILTER LIST ====================
        if (widget.isBottomSheet)
          Expanded(child: listContent)
        else
          Flexible(child: listContent),

        // ==================== FOOTER ====================
        const Divider(height: 1),
        Material(
          color: cs.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: SizedBox(
                key: const ValueKey('source-filter-footer-row'),
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('source-filter-reset-button'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: !_refreshing &&
                              (activeCount > 0 ||
                                  (_filters.looksIncomplete &&
                                      widget.onRefreshFilters != null))
                          ? _resetAll
                          : null,
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('Reset'),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(tr('Batal', 'Cancel')),
                        ),
                        const SizedBox(width: 6),
                        FilledButton.icon(
                          onPressed: () => Navigator.of(context).pop(
                            SourceFilterSheetResult(
                              filters: _filters.deepClone(),
                              localOptions: _localOptions,
                            ),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(tr('Terapkan', 'Apply')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLocalExtraSection(
    BuildContext context,
    SourceNativeFilterCapabilities caps,
  ) {
    final cs = Theme.of(context).colorScheme;
    final showTags = !caps.hasMultiTag && widget.availableLocalTags.isNotEmpty;
    final localActive = _localOptions.activeCount;
    final filteredTags = _localTagQuery.trim().isEmpty
        ? widget.availableLocalTags
        : widget.availableLocalTags
            .where(
              (t) => t.toLowerCase().contains(
                    _localTagQuery.trim().toLowerCase(),
                  ),
            )
            .toList();

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        key: const ValueKey('source-filter-local-extra'),
        color: cs.surfaceContainerHigh.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: localActive > 0
                ? cs.primary.withValues(alpha: 0.55)
                : cs.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: _filters.isEmpty || localActive > 0,
            leading: Icon(Icons.auto_awesome_outlined, size: 19, color: cs.primary),
            title: Text(
              localActive > 0
                  ? tr(
                      'Filter & Urutkan Tambahan ($localActive)',
                      'Extra filters & sort ($localActive)',
                    )
                  : tr('Filter & Urutkan Tambahan', 'Extra filters & sort'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
            ),
            subtitle: Text(
              tr(
                'Saring hasil saat sumber belum punya opsi lengkap',
                'Refine results when this source lacks built-in options',
              ),
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            children: [
              if (!caps.hasSort) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr('Urutkan Hasil', 'Sort results'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final opt in LocalBrowseSortOption.values)
                        ChoiceChip(
                          label: Text(opt.label),
                          selected: _localOptions.sort == opt,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(
                            () => _localOptions = _localOptions.copyWith(
                              sort: opt,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (!caps.hasStatus) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr('Status', 'Status'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: Text(tr('Semua', 'All')),
                        selected: _localOptions.status == null,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(
                          () => _localOptions = _localOptions.copyWith(
                            clearStatus: true,
                          ),
                        ),
                      ),
                      for (final st in const [
                        MangaStatus.ongoing,
                        MangaStatus.completed,
                        MangaStatus.hiatus,
                      ])
                        ChoiceChip(
                          label: Text(st.label),
                          selected: _localOptions.status == st,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setState(
                            () => _localOptions = _localOptions.copyWith(
                              status: st,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (showTags) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr(
                      'Multi-Tag (1x sertakan, 2x kecualikan)',
                      'Multi-tag (1x include, 2x exclude)',
                    ),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const SizedBox(height: 6),
                if (widget.availableLocalTags.length > 10) ...[
                  TextField(
                    decoration: _cleanFieldDecoration(
                      context,
                      hintText: tr('Cari tag...', 'Search tags...'),
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    ),
                    onChanged: (v) => setState(() => _localTagQuery = v),
                  ),
                  const SizedBox(height: 8),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in filteredTags.take(60))
                        _buildLocalTriTagChip(context, tag),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalTriTagChip(BuildContext context, String tag) {
    final cs = Theme.of(context).colorScheme;
    final isInc = _localOptions.includedTags.contains(tag);
    final isExc = _localOptions.excludedTags.contains(tag);
    return FilterChip(
      label: Text(tag, style: const TextStyle(fontSize: 12)),
      selected: isInc || isExc,
      showCheckmark: false,
      avatar: isInc
          ? Icon(Icons.check_rounded, size: 15, color: cs.onPrimaryContainer)
          : isExc
              ? Icon(Icons.close_rounded, size: 15, color: cs.onErrorContainer)
              : null,
      selectedColor: isExc ? cs.errorContainer : cs.primaryContainer,
      labelStyle: TextStyle(
        color: isExc
            ? cs.onErrorContainer
            : isInc
                ? cs.onPrimaryContainer
                : cs.onSurface,
        fontWeight: (isInc || isExc) ? FontWeight.w600 : FontWeight.normal,
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onSelected: (_) {
        final nextInc = Set<String>.from(_localOptions.includedTags);
        final nextExc = Set<String>.from(_localOptions.excludedTags);
        if (!isInc && !isExc) {
          nextInc.add(tag);
        } else if (isInc) {
          nextInc.remove(tag);
          nextExc.add(tag);
        } else {
          nextExc.remove(tag);
        }
        setState(() {
          _localOptions = _localOptions.copyWith(
            includedTags: nextInc,
            excludedTags: nextExc,
          );
        });
      },
    );
  }

  InputDecoration _cleanFieldDecoration(
    BuildContext context, {
    String? hintText,
    Widget? suffixIcon,
    Widget? prefixIcon,
  }) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      hintText: hintText,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: cs.surfaceContainerHigh.withValues(alpha: 0.65),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: cs.primary.withValues(alpha: 0.75),
          width: 1.4,
        ),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
          color: cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
    );
  }

  Widget _fieldLabel(BuildContext context, String text, {bool modified = false}) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 6),
      child: Row(
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: modified ? cs.primary : cs.onSurfaceVariant,
            ),
          ),
          if (modified) ...[
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: cs.primary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterItem(BuildContext context, SourceFilter filter) {
    final cs = Theme.of(context).colorScheme;

    switch (filter) {
      case HeaderSourceFilter():
        final text = filter.name.trim();
        if (text.isEmpty) return const SizedBox.shrink();
        // Long explanatory headers look much cleaner as a subtle info notice pill
        if (text.length > 26) {
          return Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: cs.primary.withValues(alpha: 0.25),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: cs.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 8),
          child: Text(
            text,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w700,
                ),
          ),
        );

      case SeparatorSourceFilter():
        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 14),
          child: Divider(
            height: 1,
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
        );

      case TextSourceFilter():
        final hitomiSource = SourceTagSuggestionService.isHitomiSource(
          sourceName: widget.sourceName,
          sourceBaseUrl: widget.sourceBaseUrl,
        );
        final usesCommaSyntax = hitomiSource ||
            _filters.whereType<HeaderSourceFilter>().any((h) {
              final hn = h.name.toLowerCase();
              return hn.contains('comma') || hn.contains('dash');
            });
        final ns = SourceTagSuggestionService.detectNamespace(
          filter.name,
          hitomiSource: hitomiSource,
        );
        if (ns != null && usesCommaSyntax) {
          return TaxonomyTextFilterField(
            key: ValueKey('taxonomy-field-${filter.id}'),
            filter: filter,
            namespace: ns,
            useHitomiTagIndex: hitomiSource,
            localTags: widget.availableLocalTags,
            onChanged: () => setState(() {}),
          );
        }
        final ctrl = _textControllers.putIfAbsent(
          filter.id,
          () => TextEditingController(text: filter.state),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (filter.name.trim().isNotEmpty)
                _fieldLabel(context, filter.name, modified: filter.isModified),
              TextField(
                controller: ctrl,
                decoration: _cleanFieldDecoration(
                  context,
                  hintText: filter.hint.isNotEmpty
                      ? filter.hint
                      : tr('Masukkan ${filter.name.toLowerCase()}...', 'Enter ${filter.name.toLowerCase()}...'),
                  suffixIcon: filter.state.isNotEmpty
                      ? IconButton(
                          tooltip: tr('Hapus', 'Clear'),
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            ctrl.clear();
                            setState(() => filter.state = '');
                          },
                        )
                      : null,
                ),
                onChanged: (v) => setState(() => filter.state = v),
              ),
            ],
          ),
        );

      case CheckBoxSourceFilter():
        return CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text(filter.name),
          value: filter.state,
          onChanged: (v) => setState(() => filter.state = v ?? false),
        );

      case TriStateSourceFilter():
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _buildTriStateChip(context, filter),
        );

      case SelectSourceFilter():
        if (filter.values.isEmpty) return const SizedBox.shrink();
        final currentIdx =
            filter.selectedIndex.clamp(0, filter.values.length - 1);
        if (filter.values.length > 14) {
          return _buildSearchableSelectField(context, filter, currentIdx);
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (filter.name.trim().isNotEmpty)
                _fieldLabel(context, filter.name, modified: filter.isModified),
              DropdownButtonFormField<int>(
                initialValue: currentIdx,
                isExpanded: true,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                decoration: _cleanFieldDecoration(context),
                items: [
                  for (var i = 0; i < filter.values.length; i++)
                    DropdownMenuItem<int>(
                      value: i,
                      child: Text(
                        filter.values[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => filter.selectedIndex = val);
                  }
                },
              ),
            ],
          ),
        );

      case SortSourceFilter():
        if (filter.values.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    filter.name,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: filter.isModified ? cs.primary : cs.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  if (filter.selection != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        filter.selection!.ascending
                            ? tr('Urutan: Naik ↑', 'Sort: ascending ↑')
                            : tr('Urutan: Turun ↓', 'Sort: descending ↓'),
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < filter.values.length; i++)
                    _buildSortChip(context, filter, i),
                ],
              ),
            ],
          ),
        );

      case GroupSourceFilter():
        return _buildGroupCard(context, filter);
    }
  }

  Widget _buildSortChip(
    BuildContext context,
    SortSourceFilter filter,
    int index,
  ) {
    final cs = Theme.of(context).colorScheme;
    final sel = filter.selection;
    final isSelected = sel != null && sel.index == index;
    final ascending = isSelected && sel.ascending;

    return FilterChip(
      selected: isSelected,
      showCheckmark: false,
      avatar: isSelected
          ? Icon(
              ascending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              size: 16,
              color: cs.onSecondaryContainer,
            )
          : null,
      label: Text(
        filter.values[index],
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      visualDensity: VisualDensity.compact,
      onSelected: (_) {
        setState(() {
          if (isSelected) {
            filter.selection = sel.copyWith(ascending: !sel.ascending);
          } else {
            filter.selection = SourceSortSelection(
              index: index,
              ascending: false,
            );
          }
        });
      },
    );
  }

  Widget _buildGroupCard(BuildContext context, GroupSourceFilter group) {
    final cs = Theme.of(context).colorScheme;
    final incCount = group.includedCount;
    final excCount = group.excludedCount;
    final totalActive = group.activeChangeCount;

    final allTriState = group.filters.isNotEmpty &&
        group.filters.every((f) => f is TriStateSourceFilter);
    final allCheckBox = group.filters.isNotEmpty &&
        group.filters.every((f) => f is CheckBoxSourceFilter);
    final hasTriState = group.filters.any((f) => f is TriStateSourceFilter);
    final query = (_groupQueries[group.id] ?? '').trim().toLowerCase();

    final visibleChildren = query.isEmpty
        ? group.filters
        : group.filters
            .where((f) => f.name.toLowerCase().contains(query))
            .toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: cs.surfaceContainerHigh.withValues(alpha: 0.65),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: totalActive > 0
                ? cs.primary.withValues(alpha: 0.5)
                : cs.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
          initiallyExpanded: allTriState || totalActive > 0,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          leading: Icon(
            Icons.category_outlined,
            size: 19,
            color: totalActive > 0 ? cs.primary : cs.onSurfaceVariant,
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  group.name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
              if (totalActive == 0 && group.filters.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${group.filters.length}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (incCount > 0) ...[
                _miniCounterPill(
                  context,
                  label: '+$incCount',
                  bg: cs.primaryContainer,
                  fg: cs.onPrimaryContainer,
                ),
                const SizedBox(width: 4),
              ],
              if (excCount > 0) ...[
                _miniCounterPill(
                  context,
                  label: '-$excCount',
                  bg: cs.errorContainer,
                  fg: cs.onErrorContainer,
                ),
                const SizedBox(width: 4),
              ],
              if (totalActive > 0 && incCount == 0 && excCount == 0)
                _miniCounterPill(
                  context,
                  label: '$totalActive',
                  bg: cs.primaryContainer,
                  fg: cs.onPrimaryContainer,
                ),
            ],
          ),
          children: [
            if (hasTriState)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Icon(
                      Icons.touch_app_outlined,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr('Ketuk 1× = Sertakan (✓)  •  Ketuk 2× = Kecualikan (✕)', 'Tap once = include (✓)  •  Tap twice = exclude (✕)'),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (group.filters.length > 14) ...[
              TextField(
                decoration: _cleanFieldDecoration(
                  context,
                  hintText: tr('Cari di ${group.name}...', 'Search ${group.name}...'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                ),
                onChanged: (v) => setState(() => _groupQueries[group.id] = v),
              ),
              const SizedBox(height: 10),
            ],
            if (visibleChildren.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  tr('Tidak ada item cocok dengan "$query".', 'No items match "$query".'),
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
              )
            else if (allTriState)
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: visibleChildren
                      .whereType<TriStateSourceFilter>()
                      .map((f) => _buildTriStateChip(context, f))
                      .toList(),
                ),
              )
            else if (allCheckBox)
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: visibleChildren
                      .whereType<CheckBoxSourceFilter>()
                      .map((f) {
                    return FilterChip(
                      label: Text(
                        f.name,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      selected: f.state,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) => setState(() => f.state = v),
                    );
                  }).toList(),
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: visibleChildren
                    .map((child) => _buildFilterItem(context, child))
                    .toList(),
              ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildTriStateChip(
    BuildContext context,
    TriStateSourceFilter filter,
  ) {
    final cs = Theme.of(context).colorScheme;
    final state = filter.state;

    Color bg;
    Color fg;
    Color border;
    IconData? icon;

    switch (state) {
      case FilterTriState.include:
        bg = cs.primaryContainer;
        fg = cs.onPrimaryContainer;
        border = cs.primary.withValues(alpha: 0.75);
        icon = Icons.check_rounded;
      case FilterTriState.exclude:
        bg = cs.errorContainer;
        fg = cs.onErrorContainer;
        border = cs.error.withValues(alpha: 0.75);
        icon = Icons.close_rounded;
      case FilterTriState.ignore:
        bg = cs.surface.withValues(alpha: 0.55);
        fg = cs.onSurface;
        border = cs.outlineVariant.withValues(alpha: 0.4);
        icon = null;
    }

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => filter.state = filter.state.next()),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 4),
              ],
              Text(
                filter.name,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: state == FilterTriState.ignore
                      ? FontWeight.w500
                      : FontWeight.w700,
                  decoration: state == FilterTriState.exclude
                      ? TextDecoration.lineThrough
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  int _uniqueSelectOptionCount(List<String> values) {
    final seen = <String>{};
    for (final v in values) {
      final k = v.trim().toLowerCase();
      if (k.isNotEmpty) seen.add(k);
    }
    return seen.length;
  }

  Widget _buildSearchableSelectField(
    BuildContext context,
    SelectSourceFilter filter,
    int currentIdx,
  ) {
    final cs = Theme.of(context).colorScheme;
    final currentLabel = filter.values[currentIdx];
    final uniqueCount = _uniqueSelectOptionCount(filter.values);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (filter.name.trim().isNotEmpty)
            _fieldLabel(context, filter.name, modified: filter.isModified),
          Material(
            color: cs.surfaceContainerHigh.withValues(alpha: 0.65),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: filter.isModified
                    ? cs.primary.withValues(alpha: 0.6)
                    : cs.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: ValueKey('searchable-select-${filter.id}'),
              onTap: () => _openSearchableSelectPicker(context, filter),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        currentLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: filter.isModified
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: filter.isModified
                              ? cs.primary
                              : cs.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest
                            .withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$uniqueCount',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (filter.isModified) ...[
                      const SizedBox(width: 2),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(
                          () => filter.selectedIndex = filter.defaultIndex,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.clear_rounded,
                            size: 17,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openSearchableSelectPicker(
    BuildContext context,
    SelectSourceFilter filter,
  ) async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetCtx) => _SearchableSelectSheet(
        title: filter.name.trim().isNotEmpty
            ? filter.name
            : tr('Pilih Opsi', 'Select option'),
        values: filter.values,
        selectedIndex: filter.selectedIndex.clamp(0, filter.values.length - 1),
      ),
    );
    if (picked != null && mounted) {
      setState(() => filter.selectedIndex = picked);
    }
  }

  Widget _miniCounterPill(
    BuildContext context, {
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _SearchableSelectSheet extends StatefulWidget {
  const _SearchableSelectSheet({
    required this.title,
    required this.values,
    required this.selectedIndex,
  });

  final String title;
  final List<String> values;
  final int selectedIndex;

  @override
  State<_SearchableSelectSheet> createState() => _SearchableSelectSheetState();
}

class _SearchableSelectSheetState extends State<_SearchableSelectSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mq = MediaQuery.of(context);
    final kb = mq.viewInsets.bottom;
    final usableHeight = (mq.size.height - mq.padding.top - kb)
        .clamp(240.0, mq.size.height);
    final sheetHeight = (usableHeight * 0.78).clamp(240.0, usableHeight);

    final q = _query.trim().toLowerCase();
    // Deduplicate identical labels (e.g. desktop + mobile menu items scraped
    // twice by an extension) while preserving the true native index of each item.
    final seenLabels = <String>{};
    final matchedIndices = <int>[];
    for (var i = 0; i < widget.values.length; i++) {
      final label = widget.values[i];
      final key = label.trim().toLowerCase();
      final isSelected = i == widget.selectedIndex;
      if (!isSelected && !seenLabels.add(key)) continue;
      if (isSelected) seenLabels.add(key);
      if (q.isEmpty || key.contains(q)) {
        matchedIndices.add(i);
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: kb),
      child: SizedBox(
        height: sheetHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  Text(
                    '${matchedIndices.length}',
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: tr('Tutup', 'Close'),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                key: const ValueKey('searchable-select-search-field'),
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: tr(
                    'Cari di ${widget.title}...',
                    'Search ${widget.title}...',
                  ),
                  prefixIcon: const Icon(Icons.search_rounded, size: 19),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: tr('Hapus', 'Clear'),
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: cs.surfaceContainerHigh.withValues(alpha: 0.65),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: matchedIndices.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          tr(
                            'Tidak ada opsi cocok dengan "$_query".',
                            'No options match "$_query".',
                          ),
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.only(
                        top: 4,
                        bottom: 16 + mq.padding.bottom,
                      ),
                      itemCount: matchedIndices.length,
                      itemBuilder: (context, pos) {
                        final idx = matchedIndices[pos];
                        final label = widget.values[idx];
                        final selected = idx == widget.selectedIndex;
                        return Material(
                          color: selected
                              ? cs.primaryContainer.withValues(alpha: 0.35)
                              : Colors.transparent,
                          child: ListTile(
                            dense: true,
                            title: Text(
                              label,
                              style: TextStyle(
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: selected ? cs.primary : cs.onSurface,
                              ),
                            ),
                            trailing: selected
                                ? Icon(
                                    Icons.check_rounded,
                                    color: cs.primary,
                                    size: 20,
                                  )
                                : null,
                            onTap: () => Navigator.of(context).pop(idx),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
