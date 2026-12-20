enum FilterTriState {
  ignore,
  include,
  exclude;

  FilterTriState next() {
    switch (this) {
      case FilterTriState.ignore:
        return FilterTriState.include;
      case FilterTriState.include:
        return FilterTriState.exclude;
      case FilterTriState.exclude:
        return FilterTriState.ignore;
    }
  }

  String get graphqlValue {
    switch (this) {
      case FilterTriState.ignore:
        return 'IGNORE';
      case FilterTriState.include:
        return 'INCLUDE';
      case FilterTriState.exclude:
        return 'EXCLUDE';
    }
  }

  static FilterTriState fromString(String? raw) {
    switch ((raw ?? '').trim().toUpperCase()) {
      case 'INCLUDE':
      case '1':
        return FilterTriState.include;
      case 'EXCLUDE':
      case '2':
        return FilterTriState.exclude;
      default:
        return FilterTriState.ignore;
    }
  }
}

class SourceSortSelection {
  const SourceSortSelection({
    required this.index,
    this.ascending = false,
  });

  final int index;
  final bool ascending;

  SourceSortSelection copyWith({int? index, bool? ascending}) {
    return SourceSortSelection(
      index: index ?? this.index,
      ascending: ascending ?? this.ascending,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SourceSortSelection &&
          other.index == index &&
          other.ascending == ascending;

  @override
  int get hashCode => Object.hash(index, ascending);
}

/// Universal filter descriptor used across Mihon/Suwayomi, MangaDex, and Local
/// sources so users can filter by include/exclude genres, sort order, status,
/// rating, text queries, and custom source groups.
sealed class SourceFilter {
  const SourceFilter({
    required this.id,
    required this.name,
    this.nativePosition,
  });

  final String id;
  final String name;

  /// Original index in the native/Suwayomi `FilterList`, preserved so skipping
  /// unsupported filter subclasses never shifts positions sent back to search.
  final int? nativePosition;

  bool get isModified;
  int get activeChangeCount => isModified ? 1 : 0;

  SourceFilter clone();
  SourceFilter reset();
}

class HeaderSourceFilter extends SourceFilter {
  const HeaderSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
  });

  @override
  bool get isModified => false;

  @override
  SourceFilter clone() => HeaderSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
      );

  @override
  SourceFilter reset() => clone();
}

class SeparatorSourceFilter extends SourceFilter {
  const SeparatorSourceFilter({
    required super.id,
    super.name = '',
    super.nativePosition,
  });

  @override
  bool get isModified => false;

  @override
  SourceFilter clone() => SeparatorSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
      );

  @override
  SourceFilter reset() => clone();
}

class TextSourceFilter extends SourceFilter {
  TextSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    this.defaultValue = '',
    String? state,
    this.hint = '',
  }) : state = state ?? defaultValue;

  final String defaultValue;
  final String hint;
  String state;

  @override
  bool get isModified => state.trim() != defaultValue.trim();

  @override
  TextSourceFilter clone() => TextSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: state,
        hint: hint,
      );

  @override
  TextSourceFilter reset() => TextSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: defaultValue,
        hint: hint,
      );
}

class CheckBoxSourceFilter extends SourceFilter {
  CheckBoxSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    this.defaultValue = false,
    bool? state,
  }) : state = state ?? defaultValue;

  final bool defaultValue;
  bool state;

  @override
  bool get isModified => state != defaultValue;

  @override
  CheckBoxSourceFilter clone() => CheckBoxSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: state,
      );

  @override
  CheckBoxSourceFilter reset() => CheckBoxSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: defaultValue,
      );
}

class TriStateSourceFilter extends SourceFilter {
  TriStateSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    this.defaultValue = FilterTriState.ignore,
    FilterTriState? state,
  }) : state = state ?? defaultValue;

  final FilterTriState defaultValue;
  FilterTriState state;

  @override
  bool get isModified => state != defaultValue;

  @override
  TriStateSourceFilter clone() => TriStateSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: state,
      );

  @override
  TriStateSourceFilter reset() => TriStateSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        defaultValue: defaultValue,
        state: defaultValue,
      );
}

class SelectSourceFilter extends SourceFilter {
  SelectSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    required this.values,
    this.defaultIndex = 0,
    int? selectedIndex,
  }) : selectedIndex = (selectedIndex ?? defaultIndex).clamp(
          0,
          values.isEmpty ? 0 : values.length - 1,
        );

  final List<String> values;
  final int defaultIndex;
  int selectedIndex;

  @override
  bool get isModified => selectedIndex != defaultIndex;

  @override
  SelectSourceFilter clone() => SelectSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        values: List<String>.from(values),
        defaultIndex: defaultIndex,
        selectedIndex: selectedIndex,
      );

  @override
  SelectSourceFilter reset() => SelectSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        values: List<String>.from(values),
        defaultIndex: defaultIndex,
        selectedIndex: defaultIndex,
      );
}

class SortSourceFilter extends SourceFilter {
  SortSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    required this.values,
    this.defaultSelection,
    SourceSortSelection? selection,
  }) : selection = selection ?? defaultSelection;

  final List<String> values;
  final SourceSortSelection? defaultSelection;
  SourceSortSelection? selection;

  @override
  bool get isModified => selection != defaultSelection;

  @override
  SortSourceFilter clone() => SortSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        values: List<String>.from(values),
        defaultSelection: defaultSelection,
        selection: selection,
      );

  @override
  SortSourceFilter reset() => SortSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        values: List<String>.from(values),
        defaultSelection: defaultSelection,
        selection: defaultSelection,
      );
}

class GroupSourceFilter extends SourceFilter {
  GroupSourceFilter({
    required super.id,
    required super.name,
    super.nativePosition,
    required this.filters,
  });

  final List<SourceFilter> filters;

  @override
  bool get isModified => filters.any((f) => f.isModified);

  @override
  int get activeChangeCount =>
      filters.fold<int>(0, (sum, f) => sum + f.activeChangeCount);

  int get includedCount => filters
      .whereType<TriStateSourceFilter>()
      .where((f) => f.state == FilterTriState.include)
      .length;

  int get excludedCount => filters
      .whereType<TriStateSourceFilter>()
      .where((f) => f.state == FilterTriState.exclude)
      .length;

  @override
  GroupSourceFilter clone() => GroupSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        filters: filters.map((f) => f.clone()).toList(),
      );

  @override
  GroupSourceFilter reset() => GroupSourceFilter(
        id: id,
        name: name,
        nativePosition: nativePosition,
        filters: filters.map((f) => f.reset()).toList(),
      );
}

extension SourceFilterListExt on List<SourceFilter> {
  bool get hasActiveFilters => any((f) => f.isModified);

  int get activeFilterCount =>
      fold<int>(0, (sum, f) => sum + f.activeChangeCount);

  /// Returns `true` when this filter list looks like a temporary placeholder
  /// from an async-fetching extension (e.g. KeiSource / Madara returning
  /// "Tap 'Reset' to load filters" before its background fetch finishes) and
  /// should therefore NOT be permanently cached.
  bool get looksIncomplete {
    if (isEmpty) return true;
    final interactive =
        where((f) => f is! HeaderSourceFilter && f is! SeparatorSourceFilter)
            .toList();
    if (interactive.isEmpty) return true;

    final hasResetHint = whereType<HeaderSourceFilter>().any((h) {
      final t = h.name.toLowerCase();
      return t.contains('reset') ||
          t.contains('load filter') ||
          t.contains('load genre') ||
          t.contains('attempt') ||
          t.contains('muat');
    });
    if (hasResetHint) {
      final hasPopulatedTaxonomy = interactive.any((f) {
        if (f is GroupSourceFilter) return f.filters.isNotEmpty;
        if (f is SelectSourceFilter) return f.values.length > 1;
        return false;
      });
      if (!hasPopulatedTaxonomy) return true;
    }

    return interactive.whereType<GroupSourceFilter>().any((g) {
      final n = g.name.toLowerCase();
      return (n.contains('genre') ||
              n.contains('tag') ||
              n.contains('categor') ||
              n.contains('kategori')) &&
          g.filters.isEmpty;
    });
  }

  List<SourceFilter> deepClone() => map((f) => f.clone()).toList();

  List<SourceFilter> resetAll() => map((f) => f.reset()).toList();
}
