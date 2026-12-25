import '../../models/manga.dart';
import '../../models/source_filter.dart';

/// Shared multi-tag strict-AND intersection helper used across Dart browse
/// screens (protecting Suwayomi/Windows, JSON API, HTML CSS, and JS sources
/// whose remote backends treat multiple selected tags as OR instead of AND).
class MultiTagFilterHelper {
  MultiTagFilterHelper._();

  static String normalizeTagKey(String raw) => raw
      .replaceAll(RegExp(r'[♀♂]'), '')
      .replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-]+'), '');

  /// Returns `true` if the user explicitly chose an `OR` / `Any` tag-matching
  /// condition inside [filters] (e.g. MangaDex or Madara genre condition).
  static bool isExplicitOrModeSelected(List<SourceFilter> filters) {
    bool scan(List<SourceFilter> list) {
      for (final f in list) {
        if (f is SelectSourceFilter) {
          final n = f.name.toLowerCase();
          if (n.contains('condition') ||
              n.contains('mode') ||
              n.contains('kecocokan') ||
              n.contains('operator')) {
            final chosen = (f.selectedIndex >= 0 &&
                    f.selectedIndex < f.values.length)
                ? f.values[f.selectedIndex].trim().toLowerCase()
                : '';
            if (chosen.startsWith('or') ||
                chosen.contains(' or ') ||
                chosen.contains('(or') ||
                chosen.contains('any') ||
                chosen.contains('salah satu')) {
              return true;
            }
          }
        } else if (f is GroupSourceFilter) {
          if (scan(f.filters)) return true;
        }
      }
      return false;
    }

    return scan(filters);
  }

  /// Extracts all selected included and excluded tag names from genre/tag groups
  /// in [filters].
  static ({Set<String> included, Set<String> excluded}) extractSelectedTags(
    List<SourceFilter> filters,
  ) {
    final included = <String>{};
    final excluded = <String>{};

    void scan(List<SourceFilter> list, {required bool insideTagGroup}) {
      for (final f in list) {
        if (f is GroupSourceFilter) {
          final n = f.name.toLowerCase();
          final isTag = insideTagGroup ||
              n.contains('genre') ||
              n.contains('tag') ||
              n.contains('tema') ||
              n.contains('theme') ||
              n.contains('categor') ||
              n.contains('kategori');
          scan(f.filters, insideTagGroup: isTag);
        } else if (insideTagGroup) {
          if (f is CheckBoxSourceFilter && f.state) {
            final k = normalizeTagKey(f.name);
            if (k.isNotEmpty) included.add(k);
          } else if (f is TriStateSourceFilter) {
            final k = normalizeTagKey(f.name);
            if (k.isNotEmpty) {
              if (f.state == FilterTriState.include) {
                included.add(k);
              } else if (f.state == FilterTriState.exclude) {
                excluded.add(k);
              }
            }
          }
        }
      }
    }

    scan(filters, insideTagGroup: false);
    return (included: included, excluded: excluded);
  }

  /// Enforces strict AND intersection over [items] when 2+ tags are selected in
  /// [filters] (and the user did NOT select OR mode), provided the returned
  /// items carry genre metadata matching the filter vocabulary.
  static List<Manga> enforceStrictAndIfApplicable(
    List<Manga> items,
    List<SourceFilter> filters,
  ) {
    if (items.isEmpty || isExplicitOrModeSelected(filters)) return items;
    final tags = extractSelectedTags(filters);
    if (tags.included.length < 2) return items;

    final itemTagSets = [
      for (final m in items)
        m.genres.map(normalizeTagKey).where((k) => k.isNotEmpty).toSet(),
    ];
    final populated = itemTagSets.where((s) => s.isNotEmpty).length;
    if (populated * 2 < items.length) {
      // Source omits genres on browse cards; keep remote results intact.
      return items;
    }

    final observedVocab = <String>{};
    for (final s in itemTagSets) {
      observedVocab.addAll(s);
    }
    final recognized = tags.included.where(observedVocab.contains).length;
    if (recognized < 2) return items;

    final out = <Manga>[];
    for (var i = 0; i < items.length; i++) {
      final s = itemTagSets[i];
      if (s.isEmpty) continue;
      if (!s.containsAll(tags.included)) continue;
      if (tags.excluded.any(s.contains)) continue;
      out.add(items[i]);
    }
    return out;
  }
}
