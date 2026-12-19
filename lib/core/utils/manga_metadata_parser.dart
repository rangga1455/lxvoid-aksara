import '../../models/manga.dart';

class ParsedMangaMetadata {
  const ParsedMangaMetadata({
    required this.originalTitle,
    required this.rating,
    required this.extraFields,
    required this.cleanSynopsis,
  });

  final String originalTitle;
  final String rating;

  /// Extracted structured metadata rows such as `Tipe`, `Group`, `Seri`,
  /// `Karakter`, `Publisher`, etc. so they can be rendered as clickable rows.
  final List<MapEntry<String, String>> extraFields;

  /// Remaining human-readable synopsis with raw `**Key:** Value` blocks removed.
  final String cleanSynopsis;
}

/// Extracts original (native/alternative) title, rating, and structured
/// metadata fields (e.g. `**Tipe:** Doujinshi`, `**Group:** ...`,
/// `**Judul Alternatif:** ...`) from manga descriptions across Mihon/Suwayomi
/// and MangaDex sources.
class MangaMetadataParser {
  MangaMetadataParser._();

  static final RegExp _keyValueLine = RegExp(
    r'^\s*(?:\*{1,2})?([A-Za-zÀ-ÿ0-9\s/_-]{2,28}?)(?:\*{1,2})?\s*[:：]\s*(?:\*{1,2})?\s*(.+?)\s*$',
  );

  static final RegExp _nonLatinScript = RegExp(
    r'[\u3040-\u30FF\u4E00-\u9FFF\uAC00-\uD7AF\u0600-\u06FF\u0400-\u04FF\u0E00-\u0E7F]',
  );

  static const Set<String> _altTitleKeys = {
    'judul alternatif',
    'judul asli',
    'judul lain',
    'alternative',
    'alternative title',
    'alternative titles',
    'alt title',
    'alt titles',
    'native',
    'native title',
    'original title',
    'synonyms',
    'synonym',
    'other name',
    'other names',
  };

  static const Set<String> _ratingKeys = {
    'rating',
    'score',
    'skor',
    'nilai',
    'mal score',
  };

  static const Map<String, String> _knownExtraLabels = {
    'tipe': 'Tipe',
    'type': 'Tipe',
    'format': 'Tipe',
    'group': 'Group',
    'grup': 'Group',
    'circle': 'Group',
    'seri': 'Seri',
    'series': 'Seri',
    'parody': 'Seri',
    'parodi': 'Seri',
    'karakter': 'Karakter',
    'character': 'Karakter',
    'characters': 'Karakter',
    'tahun': 'Tahun',
    'year': 'Tahun',
    'released': 'Tahun',
    'rilis': 'Tahun',
    'publisher': 'Penerbit',
    'penerbit': 'Penerbit',
  };

  static ParsedMangaMetadata parse(Manga manga) {
    var originalTitle = manga.originalTitle.trim();
    var rating = manga.rating.trim();
    final extraFields = <MapEntry<String, String>>[];
    final seenExtraKeys = <String>{};
    final synopsisLines = <String>[];

    final rawLines = manga.description.split(RegExp(r'\r?\n'));
    for (final line in rawLines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        if (synopsisLines.isNotEmpty && synopsisLines.last.isNotEmpty) {
          synopsisLines.add('');
        }
        continue;
      }

      final match = _keyValueLine.firstMatch(trimmed);
      if (match != null) {
        final rawKey = match.group(1)!.trim();
        final normKey = rawKey.toLowerCase();
        final rawVal = match
            .group(2)!
            .replaceAll(RegExp(r'^\*{1,2}|\*{1,2}$'), '')
            .trim();

        if (rawVal.isEmpty) continue;

        if (_altTitleKeys.contains(normKey)) {
          if (originalTitle.isEmpty) {
            originalTitle = pickBestOriginalTitle(
              rawVal,
              primaryTitle: manga.title,
            );
          }
          // Keep clean line in description without raw markdown asterisks
          synopsisLines.add('$rawKey: $rawVal');
          continue;
        }

        if (_ratingKeys.contains(normKey)) {
          if (rating.isEmpty) {
            rating = rawVal;
          }
          continue;
        }

        final mappedLabel = _knownExtraLabels[normKey];
        if (mappedLabel != null) {
          if (!seenExtraKeys.contains(mappedLabel)) {
            seenExtraKeys.add(mappedLabel);
            extraFields.add(MapEntry(mappedLabel, rawVal));
          }
          // Keep extra details (Tipe, Group, Karakter, Seri, etc.) in the description
          // cleanly formatted without raw `**` markdown.
          synopsisLines.add('$mappedLabel: $rawVal');
          continue;
        }
      }

      synopsisLines.add(trimmed.replaceAll('**', ''));
    }

    while (synopsisLines.isNotEmpty && synopsisLines.last.isEmpty) {
      synopsisLines.removeLast();
    }

    return ParsedMangaMetadata(
      originalTitle: originalTitle,
      rating: rating,
      extraFields: extraFields,
      cleanSynopsis: synopsisLines.join('\n').trim(),
    );
  }

  /// Picks the best native/original title from a comma/semicolon/slash separated
  /// alternative title string, preferring native scripts (Japanese/Korean/Chinese)
  /// that differ from [primaryTitle].
  static String pickBestOriginalTitle(
    String rawAltText, {
    required String primaryTitle,
  }) {
    final normPrimary = primaryTitle.trim().toLowerCase();
    final parts = rawAltText
        .split(RegExp(r'[,;；、\n|]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s.toLowerCase() != normPrimary)
        .toList();

    if (parts.isEmpty) return '';

    for (final part in parts) {
      if (_nonLatinScript.hasMatch(part)) {
        return part;
      }
    }
    return parts.first;
  }
}
