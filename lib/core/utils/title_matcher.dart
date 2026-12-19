/// Fuzzy title comparison used to find the same comic on other sources.
class TitleMatcher {
  const TitleMatcher._();

  /// Minimum score for a search result to count as "the same comic".
  static const double minScore = 0.6;

  static final RegExp _bracketed = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final RegExp _nonWord = RegExp(r'[^a-z0-9\u00c0-\uffff]+');
  static final RegExp _spaces = RegExp(r'\s+');

  /// Lowercase, drop bracketed notes like "(Official)" or "[END]", drop
  /// punctuation and collapse spaces.
  static String normalize(String raw) {
    var s = raw.toLowerCase().replaceAll(_bracketed, ' ');
    s = s.replaceAll('&', ' and ').replaceAll('’', '').replaceAll("'", '');
    s = s.replaceAll(_nonWord, ' ').replaceAll(_spaces, ' ').trim();
    return s;
  }

  static Set<String> _tokens(String normalized) =>
      normalized.split(' ').where((t) => t.isNotEmpty).toSet();

  /// Similarity in [0, 1]. 1.0 for an exact normalized match.
  static double score(String a, String b) {
    final na = normalize(a);
    final nb = normalize(b);
    if (na.isEmpty || nb.isEmpty) return 0;
    if (na == nb) return 1;

    final compactA = na.replaceAll(' ', '');
    final compactB = nb.replaceAll(' ', '');
    if (compactA == compactB) return 0.98;

    final ta = _tokens(na);
    final tb = _tokens(nb);
    final inter = ta.intersection(tb).length;
    final union = ta.union(tb).length;
    final jaccard = union == 0 ? 0.0 : inter / union;

    // "Alice 19th" vs "Alice 19th: The Lotis Master" — one title fully
    // contained in the other is a strong hint, weighted by length ratio.
    var containment = 0.0;
    if (compactA.contains(compactB) || compactB.contains(compactA)) {
      final shorter = compactA.length < compactB.length ? compactA : compactB;
      final longer = compactA.length < compactB.length ? compactB : compactA;
      containment = 0.6 + 0.35 * (shorter.length / longer.length);
    }
    return jaccard > containment ? jaccard : containment;
  }

  /// Best score of [candidate] against any of [titles].
  static double bestScore(String candidate, Iterable<String> titles) {
    var best = 0.0;
    for (final t in titles) {
      final s = score(candidate, t);
      if (s > best) best = s;
      if (best >= 1) break;
    }
    return best;
  }
}
