import 'package:material_ui/material_ui.dart';

import '../../../models/source_filter.dart';
import '../../../core/l10n/app_language.dart';

/// Opens a responsive source filter dialog (desktop) or modal sheet (mobile)
/// supporting include/exclude genres (tri-state), sort order, checkboxes,
/// dropdown selects, text inputs, and collapsible groups.
///
/// Returns the updated cloned filter list when applied, or `null` if cancelled.
Future<List<SourceFilter>?> showSourceFilterSheet(
  BuildContext context, {
  required String sourceName,
  required List<SourceFilter> filters,
}) async {
  final isWide = MediaQuery.sizeOf(context).width >= 680;
  final workingCopy = filters.deepClone();

  if (isWide) {
    return showDialog<List<SourceFilter>>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 680),
          child: _SourceFilterContent(
            sourceName: sourceName,
            initialFilters: workingCopy,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<List<SourceFilter>>(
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
            initialFilters: workingCopy,
            isBottomSheet: true,
          ),
        ),
      );
    },
  );
}

class _SourceFilterContent extends StatefulWidget {
  const _SourceFilterContent({
    required this.sourceName,
    required this.initialFilters,
    this.isBottomSheet = false,
  });

  final String sourceName;
  final List<SourceFilter> initialFilters;
  final bool isBottomSheet;

  @override
  State<_SourceFilterContent> createState() => _SourceFilterContentState();
}

class _SourceFilterContentState extends State<_SourceFilterContent> {
  late List<SourceFilter> _filters;
  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, String> _groupQueries = {};

  @override
  void initState() {
    super.initState();
    _filters = widget.initialFilters;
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

  void _resetAll() {
    setState(() {
      _filters = _filters.resetAll();
      _groupQueries.clear();
      for (final ctrl in _textControllers.values) {
        ctrl.dispose();
      }
      _textControllers.clear();
      _initTextControllers(_filters);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final activeCount = _filters.activeFilterCount;

    final listContent = _filters.isEmpty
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
              IconButton(
                tooltip: tr('Tutup', 'Close'),
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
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
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: activeCount > 0 ? _resetAll : null,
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
                          onPressed: () =>
                              Navigator.of(context).pop(_filters.deepClone()),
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
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (filter.name.trim().isNotEmpty)
                _fieldLabel(context, filter.name, modified: filter.isModified),
              DropdownButtonFormField<int>(
                initialValue:
                    filter.selectedIndex.clamp(0, filter.values.length - 1),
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
