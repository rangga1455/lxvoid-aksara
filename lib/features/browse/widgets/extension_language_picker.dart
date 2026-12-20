import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/language_catalog.dart';
import '../../../providers/app_providers.dart';
import '../../../core/l10n/app_language.dart';

/// Opens a responsive multi-select (or single-select) language picker for
/// Extensions and Sources, persisting the selection in [settingsProvider].
Future<void> showExtensionLanguagePicker(
  BuildContext context,
  WidgetRef ref, {
  Map<String, int>? languageCounts,
  String? scopeLabel,
}) async {
  final isWide = MediaQuery.sizeOf(context).width >= 640;

  if (isWide) {
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 660),
          child: _ExtensionLanguagePickerContent(
            providedCounts: languageCounts,
            scopeLabel: scopeLabel,
          ),
        ),
      ),
    );
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final mq = MediaQuery.of(sheetCtx);
      final keyboardInset = mq.viewInsets.bottom;
      final usableHeight = (mq.size.height - mq.padding.top - keyboardInset)
          .clamp(220.0, mq.size.height);
      final sheetHeight = (usableHeight * 0.84).clamp(220.0, usableHeight);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SizedBox(
          height: sheetHeight,
          child: _ExtensionLanguagePickerContent(
            providedCounts: languageCounts,
            scopeLabel: scopeLabel,
            isBottomSheet: true,
          ),
        ),
      );
    },
  );
}

class _ExtensionLanguagePickerContent extends ConsumerStatefulWidget {
  const _ExtensionLanguagePickerContent({
    this.providedCounts,
    this.scopeLabel,
    this.isBottomSheet = false,
  });

  final Map<String, int>? providedCounts;
  final String? scopeLabel;
  final bool isBottomSheet;

  @override
  ConsumerState<_ExtensionLanguagePickerContent> createState() =>
      _ExtensionLanguagePickerContentState();
}

class _ExtensionLanguagePickerContentState
    extends ConsumerState<_ExtensionLanguagePickerContent> {
  final TextEditingController _searchCtrl = TextEditingController();
  late Set<String> _selected;
  late final Set<String> _initialPinned;
  String _query = '';

  @override
  void initState() {
    super.initState();
    final current =
        ref.read(settingsProvider).value?.enabledExtensionLanguages ?? const [];
    _selected = LanguageCatalog.normalizeList(current).toSet();
    _initialPinned = Set<String>.from(_selected);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Map<String, int> _computeLanguageCounts() {
    if (widget.providedCounts != null) {
      return widget.providedCounts!;
    }
    final counts = <String, int>{};
    final repoResults = ref.watch(availableRepoExtensionsProvider).value ?? const [];
    for (final result in repoResults) {
      for (final ext in result.extensions) {
        final code = LanguageCatalog.normalize(ext.lang);
        counts[code] = (counts[code] ?? 0) + 1;
      }
    }
    final installed = ref.watch(installedExtensionsProvider).value ?? const [];
    for (final ext in installed) {
      final code = LanguageCatalog.normalize(ext.lang);
      counts.putIfAbsent(code, () => 0);
    }
    return counts;
  }

  List<String> _buildSortedLanguages(Map<String, int> counts) {
    final allCodes = <String>{
      ...LanguageCatalog.priorityOrder.take(12),
      ...counts.keys,
      ..._selected,
    };

    final q = _query.trim().toLowerCase();
    final filtered = allCodes.where((code) {
      if (q.isEmpty) return true;
      final name = LanguageCatalog.displayName(code).toLowerCase();
      final short = LanguageCatalog.shortCode(code).toLowerCase();
      return code.contains(q) || name.contains(q) || short.contains(q);
    }).toList();

    filtered.sort((a, b) {
      // Pin initially-selected languages at the top when browsing without search
      if (q.isEmpty) {
        final aPinned = _initialPinned.contains(a);
        final bPinned = _initialPinned.contains(b);
        if (aPinned != bPinned) return aPinned ? -1 : 1;
      }
      final prioA = LanguageCatalog.priorityOrder.indexOf(
        LanguageCatalog.baseCode(a),
      );
      final prioB = LanguageCatalog.priorityOrder.indexOf(
        LanguageCatalog.baseCode(b),
      );
      if (prioA != -1 && prioB != -1 && prioA != prioB) {
        return prioA.compareTo(prioB);
      }
      if (prioA != -1 && prioB == -1) return -1;
      if (prioA == -1 && prioB != -1) return 1;

      final countCmp = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      if (countCmp != 0) return countCmp;
      return a.compareTo(b);
    });

    return filtered;
  }

  void _toggle(String code) {
    setState(() {
      if (_selected.contains(code)) {
        _selected.remove(code);
      } else {
        _selected.add(code);
      }
    });
  }

  void _selectOnly(String code) {
    setState(() {
      _selected = {code};
    });
  }

  void _applyAndClose() {
    final normalized = LanguageCatalog.normalizeList(_selected);
    ref.read(settingsProvider.notifier).updateSettings(
          (s) => s.copyWith(enabledExtensionLanguages: normalized),
        );
    Navigator.of(context).pop();
  }

  bool _matchesPreset(Set<String> preset) {
    return _selected.length == preset.length && _selected.containsAll(preset);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final counts = _computeLanguageCounts();
    final languages = _buildSortedLanguages(counts);
    final selectedSorted = LanguageCatalog.normalizeList(_selected);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ==================== HEADER ====================
        Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            widget.isBottomSheet ? 4 : 18,
            12,
            10,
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
                  Icons.translate_rounded,
                  color: cs.onPrimaryContainer,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Atur Bahasa Extension', 'Extension languages'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    Text(
                      widget.scopeLabel != null
                          ? tr('Centang banyak bahasa atau pilih 1 saja • ${widget.scopeLabel}', 'Tick several languages or pick just one • ${widget.scopeLabel}')
                          : tr('Centang beberapa bahasa sekaligus, pilih 1 saja, atau tampilkan semua.', 'Tick several languages, pick just one, or show all.'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: tr('Tutup', 'Close'),
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
        // ==================== SEARCH & PRESETS ====================
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: tr('Cari bahasa (Indonesia, English, PT, Jepang)...', 'Search languages (Indonesian, English, PT, Japanese)...'),
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      tooltip: tr('Hapus pencarian', 'Clear search'),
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
        const SizedBox(height: 10),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              _PresetChip(
                label: tr('Semua Bahasa', 'All languages'),
                selected: _selected.isEmpty,
                onTap: () => setState(() => _selected.clear()),
              ),
              const SizedBox(width: 6),
              _PresetChip(
                label: tr('ID saja', 'ID only'),
                selected: _matchesPreset({'id'}),
                onTap: () => setState(() => _selected = {'id'}),
              ),
              const SizedBox(width: 6),
              _PresetChip(
                label: tr('EN saja', 'EN only'),
                selected: _matchesPreset({'en'}),
                onTap: () => setState(() => _selected = {'en'}),
              ),
              const SizedBox(width: 6),
              _PresetChip(
                label: 'ID + EN',
                selected: _matchesPreset({'id', 'en'}),
                onTap: () => setState(() => _selected = {'id', 'en'}),
              ),
              const SizedBox(width: 6),
              _PresetChip(
                label: 'ID + EN + Multi',
                selected: _matchesPreset({'id', 'en', 'all'}),
                onTap: () => setState(() => _selected = {'id', 'en', 'all'}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        // ==================== LANGUAGE LIST ====================
        Expanded(
          child: languages.isEmpty
              ? Center(
                  child: Text(
                    tr('Bahasa "$_query" tidak ditemukan.', 'Language "$_query" not found.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: languages.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    indent: 60,
                    color: cs.outlineVariant.withValues(alpha: 0.25),
                  ),
                  itemBuilder: (context, index) {
                    final code = languages[index];
                    final isChecked = _selected.contains(code);
                    final count = counts[code] ?? 0;
                    final short = LanguageCatalog.shortCode(code);
                    final name = LanguageCatalog.displayName(code);

                    return InkWell(
                      onTap: () => _toggle(code),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: isChecked,
                              onChanged: (_) => _toggle(code),
                              visualDensity: VisualDensity.compact,
                            ),
                            Container(
                              width: 44,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: isChecked
                                    ? cs.primaryContainer
                                    : cs.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                short.length > 5
                                    ? short.substring(0, 5)
                                    : short,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: isChecked
                                      ? cs.onPrimaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: isChecked
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                  Text(
                                    count > 0
                                        ? tr('${LanguageCatalog.formatCount(count)} ekstensi', '${LanguageCatalog.formatCount(count)} extensions')
                                        : tr('0 ekstensi di repo saat ini', '0 extensions in current repos'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 11.5,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                              ),
                              onPressed: () => _selectOnly(code),
                              child: Text(
                                _matchesPreset({code}) ? tr('Terpilih', 'Selected') : tr('Hanya ini', 'Only this'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        // ==================== FOOTER ====================
        const Divider(height: 1),
        Material(
          color: cs.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Row(
                key: const ValueKey('language-picker-footer-row'),
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          selectedSorted.isEmpty
                              ? tr(
                                  'Semua bahasa ditampilkan',
                                  'All languages shown',
                                )
                              : tr(
                                  '${selectedSorted.length} bahasa dipilih',
                                  '${selectedSorted.length} languages selected',
                                ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                        if (selectedSorted.isNotEmpty)
                          Text(
                            selectedSorted
                                .map(LanguageCatalog.shortCode)
                                .join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: cs.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_selected.isNotEmpty)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => setState(() => _selected.clear()),
                      child: const Text('Reset'),
                    ),
                  const SizedBox(width: 4),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(tr('Batal', 'Cancel')),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _applyAndClose,
                    child: Text(tr('Terapkan', 'Apply')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}
