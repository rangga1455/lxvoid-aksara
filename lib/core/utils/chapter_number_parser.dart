/// Parses chapter numbers reliably from chapter titles across Mihon / Keiyoushi /
/// Indonesian / English / CJK manga & doujin sources, following Mihon's
/// `ChapterRecognition` rules so sources that omit `chapter_number` (`-1`) still
/// sort accurately in reading order.
class ChapterNumberParser {
  ChapterNumberParser._();

  static const String _numGroup = r'(\d+(?:[.,]\d+)?)';
  static const String _subGroup = r'(?:[._-](\d+)|([a-z]))?';

  static final RegExp _explicitChapterRegex = RegExp(
    r'(?:^|[\s\-–—:|/(\[])'
    r'(?:chapters?|ch\.?|chap\.?|bab|episodes?|ep\.?|eps\.?|bagian|part|#|c\.?\s*(?=\d))'
    r'\s*'
    '$_numGroup'
    '$_subGroup'
    r'(?=$|[\s\-–—:|/)\],])',
    caseSensitive: false,
  );

  static final RegExp _cjkChapterRegex = RegExp(
    r'(?:第|第\s*)'
    '$_numGroup'
    r'\s*(?:話|话|章|回|集)',
  );

  static final RegExp _cjkSuffixRegex = RegExp(
    '$_numGroup'
    r'\s*(?:話|话|章|回|화)',
  );

  static final RegExp _unwantedTagsRegex = RegExp(
    r'\b(?:v|ver|version|rev|r)\.?\s*\d+(?:\.\d+)*\b'
    r'|\b(?:19|20)\d{2}(?:[./-]\d{1,2}(?:[./-]\d{1,2})?)?\b'
    r'|\b\d{3,4}[px]\b'
    r'|\b(?:season|s)\.?\s*\d+\b'
    r'|\b(?:vol(?:ume)?|tankoubon|book|jilid)\.?\s*\d+(?:\.\d+)?\b',
    caseSensitive: false,
  );

  static final RegExp _bracketedMetaRegex = RegExp(
    r'\[[^\]]*\]|\([^)]*\)',
  );

  static final RegExp _bareNumberRegex = RegExp(
    r'(?:^|[\s\-–—:|/])'
    '$_numGroup'
    '$_subGroup'
    r'(?=$|[\s\-–—:|/])',
    caseSensitive: false,
  );

  static final RegExp _prologueRegex = RegExp(
    r'\b(?:prolog(?:ue)?|prequel|intro(?:duction)?)\b',
    caseSensitive: false,
  );

  static final RegExp _extraSuffixRegex = RegExp(
    r'\b(?:extra|omake|special|bonus|side\s*story)\b',
    caseSensitive: false,
  );

  /// Extracts a non-negative chapter number ONLY when [chapterName] contains an
  /// explicit chapter marker (`Chapter`, `Ch.`, `Bab`, `Ep.`, `#`, `第N話`, or
  /// `Prologue`). Safe to prioritize over stale synthetic numbers without
  /// misinterpreting story titles like `"100 Years Later"`.
  static double parseExplicit({
    String mangaTitle = '',
    required String chapterName,
  }) {
    final cleaned = _cleanTitle(mangaTitle: mangaTitle, chapterName: chapterName);
    if (cleaned.isEmpty) return -1.0;

    final explicit = _explicitChapterRegex.firstMatch(cleaned);
    if (explicit != null) {
      return _parseNumberMatch(explicit, cleaned);
    }

    final cjk = _cjkChapterRegex.firstMatch(cleaned) ??
        _cjkSuffixRegex.firstMatch(cleaned);
    if (cjk != null) {
      final base = _parseDouble(cjk.group(1));
      if (base != null) return base;
    }

    if (_prologueRegex.hasMatch(cleaned) && !_bareNumberRegex.hasMatch(cleaned)) {
      return 0.0;
    }

    return -1.0;
  }

  /// Extracts a non-negative chapter number from [chapterName], stripping
  /// [mangaTitle] first so numbers inside the comic's own title (e.g. `"86"` or
  /// `"3-goushitsu"`) are never mistaken for a chapter number.
  ///
  /// Returns `-1.0` when no reliable chapter number can be determined.
  static double parse({
    String mangaTitle = '',
    required String chapterName,
  }) {
    final explicit = parseExplicit(
      mangaTitle: mangaTitle,
      chapterName: chapterName,
    );
    if (explicit >= 0) return explicit;

    final cleaned = _cleanTitle(mangaTitle: mangaTitle, chapterName: chapterName);
    if (cleaned.isEmpty) return -1.0;

    // Fallback: strip volume/season/version/year/bracketed scanlator noise
    // and inspect the remaining standalone number.
    final stripped = cleaned
        .replaceAll(_bracketedMetaRegex, ' ')
        .replaceAll(_unwantedTagsRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (stripped.isEmpty) {
      return _prologueRegex.hasMatch(cleaned) ? 0.0 : -1.0;
    }

    final bare = _bareNumberRegex.firstMatch(stripped);
    if (bare != null) {
      final parsed = _parseNumberMatch(bare, stripped);
      if (parsed >= 0) return parsed;
    }

    if (_prologueRegex.hasMatch(stripped)) {
      return 0.0;
    }

    return -1.0;
  }

  static String _cleanTitle({
    required String mangaTitle,
    required String chapterName,
  }) {
    var cleaned = chapterName.trim();
    if (cleaned.isEmpty) return '';

    final titleTrimmed = mangaTitle.trim();
    if (titleTrimmed.length >= 2) {
      final escapedTitle = RegExp.escape(titleTrimmed);
      cleaned = cleaned
          .replaceFirst(
            RegExp('^$escapedTitle\\s*[-–—:|/]*\\s*', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(escapedTitle, caseSensitive: false), ' ')
          .trim();
    }
    return cleaned.isEmpty ? chapterName.trim() : cleaned;
  }

  static double _parseNumberMatch(RegExpMatch match, String context) {
    final base = _parseDouble(match.group(1));
    if (base == null || base < 0) return -1.0;

    // Already has a decimal part like 12.5
    if (base != base.truncateToDouble()) {
      return base;
    }

    final subDigits = match.groupCount >= 2 ? match.group(2) : null;
    if (subDigits != null && subDigits.isNotEmpty) {
      final frac = double.tryParse('0.$subDigits');
      if (frac != null) return base + frac;
    }

    final subLetter = match.groupCount >= 3 ? match.group(3) : null;
    if (subLetter != null && subLetter.length == 1) {
      final code = subLetter.toLowerCase().codeUnitAt(0) - 96; // a=1, b=2...
      if (code >= 1 && code <= 9) {
        return base + code / 10.0;
      }
    }

    if (_extraSuffixRegex.hasMatch(context)) {
      return base + 0.5;
    }

    return base;
  }

  static double? _parseDouble(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return double.tryParse(raw.replaceAll(',', '.'));
  }
}
