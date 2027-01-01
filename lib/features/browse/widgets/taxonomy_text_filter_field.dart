import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_language.dart';
import '../../../models/source_filter.dart';
import '../../../services/source_tag_suggestion_service.dart';

/// Interactive chip + live autocomplete + visual Popular/A-Z picker for
/// comma-separated taxonomy [TextSourceFilter] fields (such as Hitomi's
/// `Groups`, `Artists`, `Series`, `Characters`, `Male Tags`, `Female Tags`,
/// and `Tags`).
///
/// Keeps [filter.state] strictly synchronized in Hitomi's comma/dash format
/// (`tag1, -excluded, tag2`) so native extensions work without modification.
class TaxonomyTextFilterField extends StatefulWidget {
  const TaxonomyTextFilterField({
    super.key,
    required this.filter,
    required this.namespace,
    required this.useHitomiTagIndex,
    required this.localTags,
    required this.onChanged,
  });

  final TextSourceFilter filter;
  final SourceTagNamespace namespace;
  final bool useHitomiTagIndex;
  final List<String> localTags;
  final VoidCallback onChanged;

  @override
  State<TaxonomyTextFilterField> createState() =>
      _TaxonomyTextFilterFieldState();
}

class _TaxonomyTextFilterFieldState extends State<TaxonomyTextFilterField> {
  final TextEditingController _inputCtrl = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  late List<CommaTagToken> _tokens;
  List<SourceTagSuggestion> _suggestions = const [];
  bool _loading = false;
  bool _showSuggestions = false;
  Timer? _debounce;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _tokens = List<CommaTagToken>.of(CommaTagToken.parseAll(widget.filter.state));
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant TaxonomyTextFilterField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final combined = _combinedStateString();
    if (widget.filter.state != combined) {
      _tokens = List<CommaTagToken>.of(
        CommaTagToken.parseAll(widget.filter.state),
      );
      if (widget.filter.state.isEmpty && _inputCtrl.text.isNotEmpty) {
        _inputCtrl.clear();
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _inputCtrl.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    if (_focusNode.hasFocus) {
      setState(() => _showSuggestions = true);
      _querySuggestions(_inputCtrl.text, immediate: true);
    } else {
      // Commit any leftover typed token cleanly when leaving the input.
      if (_inputCtrl.text.trim().isNotEmpty) {
        _commitRawInput(_inputCtrl.text);
      }
      setState(() => _showSuggestions = false);
    }
  }

  String _combinedStateString() {
    final pending = CommaTagToken.parseAll(_inputCtrl.text);
    if (pending.isEmpty) return CommaTagToken.formatAll(_tokens);
    final merged = <CommaTagToken>[..._tokens];
    final existingKeys = _tokens.map((t) => t.normalizedKey).toSet();
    for (final p in pending) {
      if (existingKeys.add(p.normalizedKey)) {
        merged.add(p);
      }
    }
    return CommaTagToken.formatAll(merged);
  }

  void _syncToFilter() {
    widget.filter.state = _combinedStateString();
    widget.onChanged();
  }

  void _commitRawInput(String raw) {
    final parsed = CommaTagToken.parseAll(raw);
    if (parsed.isEmpty) {
      _inputCtrl.clear();
      _syncToFilter();
      return;
    }
    setState(() {
      for (final token in parsed) {
        _upsertToken(token.value, excluded: token.excluded);
      }
      _inputCtrl.clear();
    });
    _syncToFilter();
    if (_focusNode.hasFocus) {
      _querySuggestions('', immediate: true);
    }
  }

  void _upsertToken(String value, {required bool excluded}) {
    final cleaned = value.trim();
    if (cleaned.isEmpty) return;
    final key = cleaned.toLowerCase();
    final idx = _tokens.indexWhere((t) => t.normalizedKey == key);
    if (idx >= 0) {
      _tokens[idx] = CommaTagToken(value: cleaned, excluded: excluded);
    } else {
      _tokens.add(CommaTagToken(value: cleaned, excluded: excluded));
    }
  }

  void _toggleTokenExclude(int index) {
    if (index < 0 || index >= _tokens.length) return;
    setState(() {
      final cur = _tokens[index];
      _tokens[index] = cur.copyWith(excluded: !cur.excluded);
    });
    _syncToFilter();
  }

  void _removeToken(int index) {
    if (index < 0 || index >= _tokens.length) return;
    setState(() {
      _tokens.removeAt(index);
    });
    _syncToFilter();
  }

  void _applySuggestion(String value, {required bool excluded}) {
    setState(() {
      final key = value.trim().toLowerCase();
      final idx = _tokens.indexWhere((t) => t.normalizedKey == key);
      if (idx >= 0 && _tokens[idx].excluded == excluded) {
        _tokens.removeAt(idx);
      } else {
        _upsertToken(value, excluded: excluded);
      }
      _inputCtrl.clear();
    });
    _syncToFilter();
    if (_focusNode.hasFocus) {
      _querySuggestions('', immediate: true);
    }
  }

  void _onInputChanged(String text) {
    if (text.contains(',')) {
      final parts = text.split(',');
      final tail = parts.removeLast();
      final completed = parts.join(',');
      final parsed = CommaTagToken.parseAll(completed);
      if (parsed.isNotEmpty) {
        setState(() {
          for (final t in parsed) {
            _upsertToken(t.value, excluded: t.excluded);
          }
          _inputCtrl.value = TextEditingValue(
            text: tail.trimLeft(),
            selection: TextSelection.collapsed(offset: tail.trimLeft().length),
          );
        });
      }
    }
    _syncToFilter();
    if (!_showSuggestions) {
      setState(() => _showSuggestions = true);
    }
    _querySuggestions(_inputCtrl.text);
  }

  void _querySuggestions(String rawQuery, {bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) {
      _runSuggestionsFetch(rawQuery);
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 160),
      () => _runSuggestionsFetch(rawQuery),
    );
  }

  Future<void> _runSuggestionsFetch(String rawQuery) async {
    final reqId = ++_requestId;
    if (mounted) {
      setState(() => _loading = true);
    }
    final results = await SourceTagSuggestionService.instance.fetchSuggestions(
      namespace: widget.namespace,
      query: rawQuery,
      useHitomiTagIndex: widget.useHitomiTagIndex,
      localTags: widget.localTags,
      includeCuratedOnEmpty: true,
    );
    if (!mounted || reqId != _requestId) return;
    setState(() {
      _suggestions = results.take(12).toList();
      _loading = false;
    });
  }

  Future<void> _openBrowsePicker() async {
    _focusNode.unfocus();
    if (_inputCtrl.text.trim().isNotEmpty) {
      _commitRawInput(_inputCtrl.text);
    }
    final updated = await showTaxonomyTagPicker(
      context,
      title: widget.filter.name,
      namespace: widget.namespace,
      useHitomiTagIndex: widget.useHitomiTagIndex,
      localTags: widget.localTags,
      initialTokens: _tokens,
    );
    if (updated == null || !mounted) return;
    setState(() {
      _tokens = List<CommaTagToken>.of(updated);
      _inputCtrl.clear();
    });
    _syncToFilter();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final incCount = _tokens.where((t) => !t.excluded).length;
    final excCount = _tokens.where((t) => t.excluded).length;
    final hasAny = _tokens.isNotEmpty || _inputCtrl.text.trim().isNotEmpty;
    final typed = _inputCtrl.text.trim();
    final isNegTyped = typed.startsWith('-');

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header row: label + active counters + Browse button
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.filter.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: hasAny ? cs.primary : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (incCount > 0) ...[
                      const SizedBox(width: 6),
                      _countBadge(
                        '+$incCount',
                        bg: cs.primaryContainer,
                        fg: cs.onPrimaryContainer,
                      ),
                    ],
                    if (excCount > 0) ...[
                      const SizedBox(width: 4),
                      _countBadge(
                        '-$excCount',
                        bg: cs.errorContainer,
                        fg: cs.onErrorContainer,
                      ),
                    ],
                  ],
                ),
              ),
              TextButton.icon(
                key: ValueKey('taxonomy-browse-${widget.filter.id}'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _openBrowsePicker,
                icon: const Icon(Icons.list_alt_rounded, size: 16),
                label: Text(
                  tr('Pilih', 'Browse'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // Selected tag chips (tap to toggle Include/Exclude, X to remove)
          if (_tokens.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < _tokens.length; i++)
                  _buildSelectedChip(context, _tokens[i], i),
              ],
            ),
            const SizedBox(height: 8),
          ],

          // Autocomplete text input
          TextField(
            key: ValueKey('taxonomy-input-${widget.filter.id}'),
            controller: _inputCtrl,
            focusNode: _focusNode,
            textInputAction: TextInputAction.done,
            onSubmitted: _commitRawInput,
            onChanged: _onInputChanged,
            decoration: InputDecoration(
              hintText: tr(
                'Ketik sedikit untuk saran ${widget.filter.name}…',
                'Type for ${widget.filter.name} suggestions…',
              ),
              hintStyle: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  if (hasAny)
                    IconButton(
                      tooltip: tr('Hapus semua', 'Clear all'),
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        setState(() {
                          _tokens.clear();
                          _inputCtrl.clear();
                        });
                        _syncToFilter();
                      },
                    ),
                ],
              ),
              filled: true,
              fillColor: cs.surfaceContainerHigh.withValues(alpha: 0.65),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: hasAny
                      ? cs.primary.withValues(alpha: 0.45)
                      : cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: cs.primary.withValues(alpha: 0.8),
                  width: 1.4,
                ),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
            ),
          ),

          // Inline live suggestions / popular chips when focused
          if (_showSuggestions) ...[
            const SizedBox(height: 8),
            Material(
              color: cs.surfaceContainerHigh.withValues(alpha: 0.72),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.35),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          typed.isEmpty
                              ? Icons.local_fire_department_rounded
                              : Icons.auto_awesome_rounded,
                          size: 14,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            typed.isEmpty
                                ? tr(
                                    'Populer • ketuk untuk pilih, tekan − untuk kecualikan',
                                    'Popular • tap to include, tap − to exclude',
                                  )
                                : tr(
                                    'Saran untuk "$typed"',
                                    'Suggestions for "$typed"',
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_loading && _suggestions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              tr('Mencari saran…', 'Loading suggestions…'),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (_suggestions.isEmpty)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tr(
                                'Tidak ada saran cocok. Tekan Enter untuk memakai "$typed".',
                                'No suggestions found. Press Enter to use "$typed".',
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (typed.isNotEmpty)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _commitRawInput(typed),
                              child: Text(tr('Pakai', 'Use')),
                            ),
                        ],
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final s in _suggestions)
                            _buildSuggestionChip(
                              context,
                              s,
                              defaultExclude: isNegTyped,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSelectedChip(
    BuildContext context,
    CommaTagToken token,
    int index,
  ) {
    final cs = Theme.of(context).colorScheme;
    final bg = token.excluded ? cs.errorContainer : cs.primaryContainer;
    final fg = token.excluded ? cs.onErrorContainer : cs.onPrimaryContainer;
    return InputChip(
      avatar: Icon(
        token.excluded ? Icons.close_rounded : Icons.check_rounded,
        size: 15,
        color: fg,
      ),
      label: Text(
        token.value,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
      backgroundColor: bg,
      deleteIconColor: fg,
      tooltip: token.excluded
          ? tr('Ketuk untuk jadikan Sertakan (✓)', 'Tap to switch to Include (✓)')
          : tr('Ketuk untuk jadikan Kecualikan (✕)', 'Tap to switch to Exclude (✕)'),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      onPressed: () => _toggleTokenExclude(index),
      onDeleted: () => _removeToken(index),
    );
  }

  Widget _buildSuggestionChip(
    BuildContext context,
    SourceTagSuggestion suggestion, {
    required bool defaultExclude,
  }) {
    final cs = Theme.of(context).colorScheme;
    final existing = _tokens.where(
      (t) => t.normalizedKey == suggestion.normalizedKey,
    ).firstOrNull;
    final isInc = existing != null && !existing.excluded;
    final isExc = existing != null && existing.excluded;
    final countText = suggestion.formattedCount;

    final bg = isInc
        ? cs.primaryContainer
        : isExc
            ? cs.errorContainer
            : cs.surface;
    final fg = isInc
        ? cs.onPrimaryContainer
        : isExc
            ? cs.onErrorContainer
            : cs.onSurface;
    final border = isInc
        ? cs.primary.withValues(alpha: 0.6)
        : isExc
            ? cs.error.withValues(alpha: 0.6)
            : cs.outlineVariant.withValues(alpha: 0.45);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => _applySuggestion(
              suggestion.value,
              excluded: defaultExclude,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isInc) ...[
                    Icon(Icons.check_rounded, size: 13, color: fg),
                    const SizedBox(width: 4),
                  ] else if (isExc) ...[
                    Icon(Icons.close_rounded, size: 13, color: fg),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    suggestion.value,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: (isInc || isExc)
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                  if (countText.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Text(
                      countText,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: fg.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Container(
            width: 1,
            height: 18,
            color: border.withValues(alpha: 0.6),
          ),
          InkWell(
            onTap: () => _applySuggestion(suggestion.value, excluded: true),
            child: Tooltip(
              message: tr('Kecualikan tag ini', 'Exclude this tag'),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Icon(
                  Icons.remove_rounded,
                  size: 14,
                  color: isExc ? cs.onErrorContainer : cs.error,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _countBadge(String label, {required Color bg, required Color fg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

/// Visual multi-select browser for a single Hitomi taxonomy category
/// (Popular + A–Z letters + live autocomplete + Include/Exclude tri-state).
Future<List<CommaTagToken>?> showTaxonomyTagPicker(
  BuildContext context, {
  required String title,
  required SourceTagNamespace namespace,
  required bool useHitomiTagIndex,
  required List<String> localTags,
  required List<CommaTagToken> initialTokens,
}) {
  final isWide = MediaQuery.sizeOf(context).width >= 680;
  if (isWide) {
    return showDialog<List<CommaTagToken>>(
      context: context,
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
          child: _TaxonomyTagPickerContent(
            title: title,
            namespace: namespace,
            useHitomiTagIndex: useHitomiTagIndex,
            localTags: localTags,
            initialTokens: initialTokens,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<List<CommaTagToken>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final mq = MediaQuery.of(sheetCtx);
      final keyboardInset = mq.viewInsets.bottom;
      final usableHeight = (mq.size.height - mq.padding.top - keyboardInset)
          .clamp(240.0, mq.size.height);
      final sheetHeight = (usableHeight * 0.86).clamp(240.0, usableHeight);
      return Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: SizedBox(
          height: sheetHeight,
          child: _TaxonomyTagPickerContent(
            title: title,
            namespace: namespace,
            useHitomiTagIndex: useHitomiTagIndex,
            localTags: localTags,
            initialTokens: initialTokens,
            isBottomSheet: true,
          ),
        ),
      );
    },
  );
}

class _TaxonomyTagPickerContent extends StatefulWidget {
  const _TaxonomyTagPickerContent({
    required this.title,
    required this.namespace,
    required this.useHitomiTagIndex,
    required this.localTags,
    required this.initialTokens,
    this.isBottomSheet = false,
  });

  final String title;
  final SourceTagNamespace namespace;
  final bool useHitomiTagIndex;
  final List<String> localTags;
  final List<CommaTagToken> initialTokens;
  final bool isBottomSheet;

  @override
  State<_TaxonomyTagPickerContent> createState() =>
      _TaxonomyTagPickerContentState();
}

class _TaxonomyTagPickerContentState extends State<_TaxonomyTagPickerContent> {
  static const List<String> _letters = [
    'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
    'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
  ];

  final TextEditingController _searchCtrl = TextEditingController();
  late final List<CommaTagToken> _tokens = List.of(widget.initialTokens);

  String _selectedLetter = ''; // '' = Popular
  List<SourceTagSuggestion> _items = const [];
  bool _loading = true;
  Timer? _debounce;
  int _reqId = 0;

  @override
  void initState() {
    super.initState();
    _loadItems(immediate: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _loadItems({bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) {
      _runLoadItems();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 160), _runLoadItems);
  }

  Future<void> _runLoadItems() async {
    final id = ++_reqId;
    if (mounted) setState(() => _loading = true);

    final q = _searchCtrl.text.trim();
    final List<SourceTagSuggestion> fetched;
    if (q.isNotEmpty) {
      fetched = await SourceTagSuggestionService.instance.fetchSuggestions(
        namespace: widget.namespace,
        query: q,
        useHitomiTagIndex: widget.useHitomiTagIndex,
        localTags: widget.localTags,
        includeCuratedOnEmpty: true,
      );
    } else if (_selectedLetter.isNotEmpty) {
      fetched = await SourceTagSuggestionService.instance.fetchByLetter(
        namespace: widget.namespace,
        letter: _selectedLetter,
        useHitomiTagIndex: widget.useHitomiTagIndex,
        localTags: widget.localTags,
      );
    } else {
      fetched = await SourceTagSuggestionService.instance.fetchSuggestions(
        namespace: widget.namespace,
        query: '',
        useHitomiTagIndex: widget.useHitomiTagIndex,
        localTags: widget.localTags,
        includeCuratedOnEmpty: true,
      );
    }

    if (!mounted || id != _reqId) return;
    setState(() {
      _items = fetched;
      _loading = false;
    });
  }

  void _cycleTag(String value) {
    final cleaned = value.trim();
    if (cleaned.isEmpty) return;
    final key = cleaned.toLowerCase();
    final idx = _tokens.indexWhere((t) => t.normalizedKey == key);
    setState(() {
      if (idx < 0) {
        _tokens.add(CommaTagToken(value: cleaned, excluded: false));
      } else if (!_tokens[idx].excluded) {
        _tokens[idx] = _tokens[idx].copyWith(excluded: true);
      } else {
        _tokens.removeAt(idx);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final incCount = _tokens.where((t) => !t.excluded).length;
    final excCount = _tokens.where((t) => t.excluded).length;
    final q = _searchCtrl.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: widget.isBottomSheet ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            widget.isBottomSheet ? 2 : 14,
            10,
            10,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Pilih ${widget.title}', 'Browse ${widget.title}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _tokens.isEmpty
                          ? tr(
                              'Ketuk 1× = Sertakan (✓) • Ketuk 2× = Kecualikan (✕)',
                              'Tap once = include (✓) • Tap twice = exclude (✕)',
                            )
                          : tr(
                              'Dipilih: +$incCount sertakan, -$excCount kecualikan',
                              'Selected: +$incCount include, -$excCount exclude',
                            ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: _tokens.isEmpty
                            ? cs.onSurfaceVariant
                            : cs.primary,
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            key: const ValueKey('taxonomy-picker-search'),
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: tr(
                'Cari ${widget.title}…',
                'Search ${widget.title}…',
              ),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              suffixIcon: q.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _searchCtrl.clear();
                        _loadItems(immediate: true);
                      },
                    )
                  : null,
              filled: true,
              fillColor: cs.surfaceContainerHigh.withValues(alpha: 0.7),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (_) => _loadItems(),
          ),
        ),

        // Popular + A-Z horizontal filter strip
        if (q.isEmpty)
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                ChoiceChip(
                  label: Text(
                    tr('Populer', 'Popular'),
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _selectedLetter.isEmpty,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (_) {
                    setState(() => _selectedLetter = '');
                    _loadItems(immediate: true);
                  },
                ),
                const SizedBox(width: 6),
                for (final letter in _letters) ...[
                  ChoiceChip(
                    label: Text(letter, style: const TextStyle(fontSize: 12)),
                    selected: _selectedLetter == letter,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) {
                      setState(() => _selectedLetter = letter);
                      _loadItems(immediate: true);
                    },
                  ),
                  const SizedBox(width: 4),
                ],
              ],
            ),
          ),

        if (_tokens.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _tokens.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, index) {
                  final tok = _tokens[index];
                  final bg =
                      tok.excluded ? cs.errorContainer : cs.primaryContainer;
                  final fg = tok.excluded
                      ? cs.onErrorContainer
                      : cs.onPrimaryContainer;
                  return InputChip(
                    avatar: Icon(
                      tok.excluded ? Icons.close_rounded : Icons.check_rounded,
                      size: 14,
                      color: fg,
                    ),
                    label: Text(
                      tok.value,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                    backgroundColor: bg,
                    deleteIconColor: fg,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onPressed: () => setState(() {
                      _tokens[index] = tok.copyWith(excluded: !tok.excluded);
                    }),
                    onDeleted: () => setState(() => _tokens.removeAt(index)),
                  );
                },
              ),
            ),
          ),

        const SizedBox(height: 6),
        const Divider(height: 1),

        // Results area
        Expanded(
          child: _loading && _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 10),
                      Text(
                        tr('Memuat daftar ${widget.title}…',
                            'Loading ${widget.title}…'),
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                )
              : _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              tr(
                                'Tidak ditemukan saran untuk "$q".',
                                'No suggestions found for "$q".',
                              ),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                            if (q.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  final parsed = CommaTagToken.parseAll(q);
                                  setState(() {
                                    for (final t in parsed) {
                                      if (!_tokens.any(
                                        (e) =>
                                            e.normalizedKey == t.normalizedKey,
                                      )) {
                                        _tokens.add(t);
                                      }
                                    }
                                    _searchCtrl.clear();
                                  });
                                  _loadItems(immediate: true);
                                },
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: Text(
                                  tr('Tambahkan "$q" manual', 'Add "$q" manually'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            for (final item in _items)
                              _buildPickerTriChip(context, item),
                          ],
                        ),
                      ),
                    ),
        ),

        // Footer
        const Divider(height: 1),
        Material(
          color: cs.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
              child: SizedBox(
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
                      onPressed: _tokens.isEmpty
                          ? null
                          : () => setState(() => _tokens.clear()),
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
                            List<CommaTagToken>.of(_tokens),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(tr('Selesai', 'Done')),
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

  Widget _buildPickerTriChip(
    BuildContext context,
    SourceTagSuggestion item,
  ) {
    final cs = Theme.of(context).colorScheme;
    final existing = _tokens
        .where((t) => t.normalizedKey == item.normalizedKey)
        .firstOrNull;
    final isInc = existing != null && !existing.excluded;
    final isExc = existing != null && existing.excluded;
    final countText = item.formattedCount;

    final bg = isInc
        ? cs.primaryContainer
        : isExc
            ? cs.errorContainer
            : cs.surfaceContainerHigh.withValues(alpha: 0.7);
    final fg = isInc
        ? cs.onPrimaryContainer
        : isExc
            ? cs.onErrorContainer
            : cs.onSurface;
    final border = isInc
        ? cs.primary.withValues(alpha: 0.65)
        : isExc
            ? cs.error.withValues(alpha: 0.65)
            : cs.outlineVariant.withValues(alpha: 0.4);

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _cycleTag(item.value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isInc) ...[
                Icon(Icons.check_rounded, size: 14, color: fg),
                const SizedBox(width: 4),
              ] else if (isExc) ...[
                Icon(Icons.close_rounded, size: 14, color: fg),
                const SizedBox(width: 4),
              ],
              Text(
                item.value,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight:
                      (isInc || isExc) ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (countText.isNotEmpty) ...[
                const SizedBox(width: 5),
                Text(
                  countText,
                  style: TextStyle(
                    fontSize: 11,
                    color: fg.withValues(alpha: 0.65),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
