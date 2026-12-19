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

  static const Map<int, int> _cp1252Extras = {
    0x20AC: 0x80, // €
    0x201A: 0x82, // ‚
    0x0192: 0x83, // ƒ
    0x201E: 0x84, // „
    0x2026: 0x85, // …
    0x2020: 0x86, // †
    0x2021: 0x87, // ‡
    0x02C6: 0x88, // ˆ
    0x2030: 0x89, // ‰
    0x0160: 0x8A, // Š
    0x2039: 0x8B, // ‹
    0x0152: 0x8C, // Œ
    0x017D: 0x8E, // Ž
    0x2018: 0x91, // ‘
    0x2019: 0x92, // ’
    0x201C: 0x93, // “
    0x201D: 0x94, // ”
    0x2022: 0x95, // •
    0x2013: 0x96, // –
    0x2014: 0x97, // —
    0x02DC: 0x98, // ˜
    0x2122: 0x99, // ™
    0x0161: 0x9A, // š
    0x203A: 0x9B, // ›
    0x0153: 0x9C, // œ
    0x017E: 0x9E, // ž
    0x0178: 0x9F, // Ÿ
  };

  /// Typographic punctuation / quote code units that commonly appear next to
  /// accented European letters (e.g. `«café»`, `café’`, `café…`) and should
  /// not be misread as UTF-8 continuation bytes in ambiguous positions.
  static const Set<int> _typographicPunctuation = {
    0x2026, // …
    0x2018, // ‘
    0x2019, // ’
    0x201C, // “
    0x201D, // ”
    0x2013, // –
    0x2014, // —
    0x00AB, // «
    0x00BB, // »
  };

  static const Set<int> _closingPunctuation = {
    0x2026, // …
    0x2019, // ’
    0x201D, // ”
    0x00BB, // »
  };

  static int _toCp1252Byte(int codeUnit) {
    if (codeUnit <= 0xFF) return codeUnit;
    return _cp1252Extras[codeUnit] ?? -1;
  }

  static bool _isAsciiLetter(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);

  static bool _isTrailingA0Boundary(int codeUnit) =>
      codeUnit == 0x2C || // ,
      codeUnit == 0x3B || // ;
      codeUnit == 0x7C || // |
      codeUnit == 0x2A || // *
      codeUnit == 0x0A || // \n
      codeUnit == 0x0D; // \r

  static bool _isRawC1Control(int codeUnit) =>
      codeUnit >= 0x80 && codeUnit <= 0x9F;

  static bool _isContinuationByte(int b) => b >= 0x80 && b <= 0xBF;

  static int? _decodeUtf8TwoByte(int b0, int b1, {bool allowRawC1 = false}) {
    if (b0 < 0xC2 || b0 > 0xDF || !_isContinuationByte(b1)) return null;
    final rune = ((b0 & 0x1F) << 6) | (b1 & 0x3F);
    // Reject C1 control characters (U+0080..U+009F) unless the source code unit
    // was already a literal raw C1 control (double-encoded UTF-8, e.g. `Â\u0081`).
    if (rune < 0xA0 && !allowRawC1) return null;
    return rune;
  }

  static int? _decodeUtf8ThreeByte(int b0, int b1, int b2) {
    if (b0 < 0xE0 || b0 > 0xEF || !_isContinuationByte(b2)) return null;
    if (b0 == 0xE0) {
      if (b1 < 0xA0 || b1 > 0xBF) return null;
    } else if (b0 == 0xED) {
      if (b1 < 0x80 || b1 > 0x9F) return null;
    } else {
      if (!_isContinuationByte(b1)) return null;
    }
    return ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F);
  }

  static int? _decodeUtf8FourByte(int b0, int b1, int b2, int b3) {
    if (b0 < 0xF0 ||
        b0 > 0xF4 ||
        !_isContinuationByte(b2) ||
        !_isContinuationByte(b3)) {
      return null;
    }
    if (b0 == 0xF0) {
      if (b1 < 0x90 || b1 > 0xBF) return null;
    } else if (b0 == 0xF4) {
      if (b1 < 0x80 || b1 > 0x8F) return null;
    } else {
      if (!_isContinuationByte(b1)) return null;
    }
    return ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F);
  }

  /// Repairs UTF-8 text that was mistakenly decoded as Windows-1252 (CP1252)
  /// or ISO-8859-1 (Latin-1), e.g. `"ã\u0081Šå«\u0081..."` -> `"お嫁さんは魔王!?"`.
  ///
  /// Also recovers `0xA0` (NBSP) bytes that HTML parsers like Jsoup normalized
  /// into ASCII space (`0x20`) or trimmed at the end of a mojibake run, while
  /// leaving legitimate accented Latin, macron, CJK, Hangul, and symbol strings
  /// byte-for-byte unchanged.
  static String repairMojibake(String input) {
    if (input.isEmpty) return input;
    var current = input;
    // Allow up to 2 passes for double-encoded mojibake without looping.
    for (var pass = 0; pass < 2; pass++) {
      final next = _repairMojibakePass(current);
      if (next == current) break;
      current = next;
    }
    return current;
  }

  static String _repairMojibakePass(String input) {
    final len = input.length;
    var hasNonAscii = false;
    var hasRawC1 = false;
    for (var i = 0; i < len; i++) {
      final cu = input.codeUnitAt(i);
      if (cu >= 0x80) {
        hasNonAscii = true;
        if (_isRawC1Control(cu)) hasRawC1 = true;
      }
    }
    if (!hasNonAscii) return input;

    final bytes = List<int>.filled(len, -1);
    for (var i = 0; i < len; i++) {
      bytes[i] = _toCp1252Byte(input.codeUnitAt(i));
    }

    // Pass A: detect strict (no space substitution) mojibake evidence.
    var strict34Count = 0;
    var strict2StrongCount = 0;
    var strict2WeakCount = 0;
    for (var i = 0; i < len;) {
      final b0 = bytes[i];
      if (b0 < 0xC2) {
        i++;
        continue;
      }

      if (b0 >= 0xF0 && i + 3 < len) {
        if (_decodeUtf8FourByte(b0, bytes[i + 1], bytes[i + 2], bytes[i + 3]) !=
            null) {
          strict34Count++;
          i += 4;
          continue;
        }
      }

      if (b0 >= 0xE0 && b0 <= 0xEF && i + 2 < len) {
        final cu1 = input.codeUnitAt(i + 1);
        final cu2 = input.codeUnitAt(i + 2);
        final isAmbiguousEuroQuote = i > 0 &&
            _isAsciiLetter(input.codeUnitAt(i - 1)) &&
            b0 != 0xE2 &&
            _typographicPunctuation.contains(cu1) &&
            _typographicPunctuation.contains(cu2);
        if (!isAmbiguousEuroQuote &&
            _decodeUtf8ThreeByte(b0, bytes[i + 1], bytes[i + 2]) != null) {
          strict34Count++;
          i += 3;
          continue;
        }
      }

      if (b0 >= 0xC2 && b0 <= 0xDF && i + 1 < len) {
        final b1 = bytes[i + 1];
        final cu1 = input.codeUnitAt(i + 1);
        final rawC1 = _isRawC1Control(cu1);
        if (_decodeUtf8TwoByte(b0, b1, allowRawC1: rawC1) != null) {
          if (b0 == 0xC2 || b0 == 0xC3) {
            final isAmbiguousClose = i > 0 &&
                _isAsciiLetter(input.codeUnitAt(i - 1)) &&
                _closingPunctuation.contains(cu1);
            if (!isAmbiguousClose) {
              strict2StrongCount++;
              i += 2;
              continue;
            }
          } else if (rawC1) {
            strict2StrongCount++;
            i += 2;
            continue;
          } else if (!_closingPunctuation.contains(cu1)) {
            strict2WeakCount++;
            i += 2;
            continue;
          }
        }
      }

      i++;
    }

    final hasStrong34Evidence = strict34Count > 0 || hasRawC1;
    final hasMojibakeEvidence = hasStrong34Evidence ||
        strict2StrongCount > 0 ||
        strict2WeakCount >= 2;
    if (!hasMojibakeEvidence) return input;

    // Pass B: decode valid sequences while preserving untouched segments.
    final out = StringBuffer();
    var decodedAny = false;
    var prevWasDecoded = false;

    for (var i = 0; i < len;) {
      final b0 = bytes[i];
      if (b0 < 0xC2) {
        out.writeCharCode(input.codeUnitAt(i));
        prevWasDecoded = false;
        i++;
        continue;
      }

      // 1. 4-byte UTF-8 sequence (strict, or with 0x20->0xA0 recovery when
      //    strong 3/4-byte evidence is already present).
      if (b0 >= 0xF0 && b0 <= 0xF4 && i + 3 < len) {
        final rStrict = _decodeUtf8FourByte(
          b0,
          bytes[i + 1],
          bytes[i + 2],
          bytes[i + 3],
        );
        if (rStrict != null) {
          out.writeCharCode(rStrict);
          decodedAny = true;
          prevWasDecoded = true;
          i += 4;
          continue;
        }
        if (hasStrong34Evidence &&
            (i == 0 || !_isAsciiLetter(input.codeUnitAt(i - 1)))) {
          final b1 = bytes[i + 1] == 0x20 ? 0xA0 : bytes[i + 1];
          final b2 = bytes[i + 2] == 0x20 ? 0xA0 : bytes[i + 2];
          final b3 = bytes[i + 3] == 0x20 ? 0xA0 : bytes[i + 3];
          final rSpace = _decodeUtf8FourByte(b0, b1, b2, b3);
          if (rSpace != null) {
            out.writeCharCode(rSpace);
            decodedAny = true;
            prevWasDecoded = true;
            i += 4;
            continue;
          }
        }
      }

      // 2. 3-byte UTF-8 sequence.
      if (b0 >= 0xE0 && b0 <= 0xEF) {
        final precededByAsciiLetter =
            i > 0 && _isAsciiLetter(input.codeUnitAt(i - 1));

        if (i + 2 < len) {
          final b1 = bytes[i + 1];
          final b2 = bytes[i + 2];
          final cu1 = input.codeUnitAt(i + 1);
          final cu2 = input.codeUnitAt(i + 2);

          // 2a. Strict 3-byte decode.
          final isAmbiguousEuroQuote = precededByAsciiLetter &&
              b0 != 0xE2 &&
              _typographicPunctuation.contains(cu1) &&
              _typographicPunctuation.contains(cu2);
          if (!isAmbiguousEuroQuote) {
            final rStrict = _decodeUtf8ThreeByte(b0, b1, b2);
            if (rStrict != null) {
              out.writeCharCode(rStrict);
              decodedAny = true;
              prevWasDecoded = true;
              i += 3;
              continue;
            }
          }

          // 2b. Jsoup NBSP (0xA0) -> ASCII space (0x20) recovery in 3rd byte
          //     (e.g. `ム` = E3 83 A0 -> `ãƒ `, `だ` = E3 81 A0 -> `ã\u0081 `).
          if (hasStrong34Evidence &&
              _isContinuationByte(b1) &&
              b2 == 0x20 &&
              ((b0 >= 0xE3 && b0 <= 0xED) ||
                  (b0 == 0xEF && b1 >= 0xBC) ||
                  (b0 == 0xE2 && b1 == 0x80))) {
            final isEuroQuoteSpace =
                precededByAsciiLetter && _typographicPunctuation.contains(cu1);
            if (!isEuroQuoteSpace) {
              final rSpace3 = _decodeUtf8ThreeByte(b0, b1, 0xA0);
              if (rSpace3 != null) {
                out.writeCharCode(rSpace3);
                decodedAny = true;
                prevWasDecoded = true;
                i += 3;
                continue;
              }
            }
          }

          // 2c. Jsoup NBSP (0xA0) -> ASCII space (0x20) recovery in 2nd byte
          //     (e.g. `校` = E6 A0 A1 -> `æ ¡`, `堕` = E5 A0 95 -> `å •`).
          if (hasStrong34Evidence &&
              b1 == 0x20 &&
              _isContinuationByte(b2) &&
              b0 >= 0xE3 &&
              b0 <= 0xED &&
              !precededByAsciiLetter) {
            final nextIsLead = i + 3 < len && bytes[i + 3] >= 0xC2;
            final isAmbiguousPunct = _typographicPunctuation.contains(cu2) &&
                !prevWasDecoded &&
                !nextIsLead;
            if (!isAmbiguousPunct) {
              final rSpace2 = _decodeUtf8ThreeByte(b0, 0xA0, b2);
              if (rSpace2 != null) {
                out.writeCharCode(rSpace2);
                decodedAny = true;
                prevWasDecoded = true;
                i += 3;
                continue;
              }
            }
          }
        }

        // 2d. Trailing trimmed NBSP (0xA0) at end-of-string or before delimiter
        //     (e.g. `エルフハーレム` trimmed to `...ãƒ`, `催眠` trimmed to `å‚¬çœ`).
        if (hasStrong34Evidence &&
            i + 1 < len &&
            (i + 2 == len || _isTrailingA0Boundary(input.codeUnitAt(i + 2))) &&
            _isContinuationByte(bytes[i + 1]) &&
            ((b0 >= 0xE3 && b0 <= 0xED) ||
                (b0 == 0xEF && bytes[i + 1] >= 0xBC))) {
          final cu1 = input.codeUnitAt(i + 1);
          final isEuroQuoteEnd =
              precededByAsciiLetter && _typographicPunctuation.contains(cu1);
          if (!isEuroQuoteEnd) {
            final rTrimmed = _decodeUtf8ThreeByte(b0, bytes[i + 1], 0xA0);
            if (rTrimmed != null) {
              out.writeCharCode(rTrimmed);
              decodedAny = true;
              prevWasDecoded = true;
              i += 2;
              continue;
            }
          }
        }
      }

      // 3. 2-byte UTF-8 sequence.
      if (b0 >= 0xC2 && b0 <= 0xDF && i + 1 < len) {
        final b1 = bytes[i + 1];
        final cu1 = input.codeUnitAt(i + 1);
        final rawC1 = _isRawC1Control(cu1);
        final r2 = _decodeUtf8TwoByte(b0, b1, allowRawC1: rawC1);
        if (r2 != null) {
          final precededByAsciiLetter =
              i > 0 && _isAsciiLetter(input.codeUnitAt(i - 1));
          final allowTwoByte = (b0 == 0xC2 || b0 == 0xC3)
              ? !(precededByAsciiLetter && _closingPunctuation.contains(cu1))
              : (rawC1 ||
                  ((strict34Count > 0 ||
                          strict2StrongCount > 0 ||
                          strict2WeakCount >= 2) &&
                      !_closingPunctuation.contains(cu1)));
          if (allowTwoByte) {
            out.writeCharCode(r2);
            decodedAny = true;
            prevWasDecoded = true;
            i += 2;
            continue;
          }
        }
      }

      out.writeCharCode(input.codeUnitAt(i));
      prevWasDecoded = false;
      i++;
    }

    return decodedAny ? out.toString() : input;
  }

  static ParsedMangaMetadata parse(Manga manga) {
    final cleanPrimaryTitle = repairMojibake(manga.title.trim());
    var originalTitle = repairMojibake(manga.originalTitle.trim());
    var rating = repairMojibake(manga.rating.trim());
    final extraFields = <MapEntry<String, String>>[];
    final seenExtraKeys = <String>{};
    final synopsisLines = <String>[];

    final rawLines = manga.description.split(RegExp(r'\r?\n'));
    for (final line in rawLines) {
      final trimmed = repairMojibake(line.trim());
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
        final rawVal = repairMojibake(
          match
              .group(2)!
              .replaceAll(RegExp(r'^\*{1,2}|\*{1,2}$'), '')
              .trim(),
        );

        if (rawVal.isEmpty) continue;

        if (_altTitleKeys.contains(normKey)) {
          if (originalTitle.isEmpty) {
            originalTitle = pickBestOriginalTitle(
              rawVal,
              primaryTitle: cleanPrimaryTitle,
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
