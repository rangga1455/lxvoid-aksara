import '../l10n/app_language.dart';

/// Centralized language code normalization, Indonesian-friendly display names,
/// and multi-select matching helpers for Extensions and Sources.
class LanguageCatalog {
  LanguageCatalog._();

  static const List<String> priorityOrder = [
    'id',
    'en',
    'all',
    'ja',
    'ko',
    'zh',
    'pt',
    'es',
    'fr',
    'de',
    'vi',
    'th',
    'ru',
    'ar',
    'it',
    'tr',
    'pl',
    'uk',
  ];

  static const Map<String, String> _names = {
    'all': 'Multi / Semua Bahasa',
    'multi': 'Multi / Semua Bahasa',
    'id': 'Bahasa Indonesia',
    'en': 'English',
    'ja': 'Jepang (日本語)',
    'ko': 'Korea (한국어)',
    'zh': 'Mandarin (中文)',
    'zh-hans': 'Mandarin Sederhana',
    'zh-hant': 'Mandarin Tradisional',
    'pt': 'Portugis (Português)',
    'pt-br': 'Portugis Brasil',
    'es': 'Spanyol (Español)',
    'es-419': 'Spanyol Amerika Latin',
    'fr': 'Prancis (Français)',
    'de': 'Jerman (Deutsch)',
    'ar': 'Arab (العربية)',
    'ru': 'Rusia (Русский)',
    'vi': 'Vietnam (Tiếng Việt)',
    'th': 'Thailand (ไทย)',
    'tr': 'Turki (Türkçe)',
    'it': 'Italia (Italiano)',
    'pl': 'Polandia (Polski)',
    'uk': 'Ukraina (Українська)',
    'nl': 'Belanda (Nederlands)',
    'cs': 'Ceko (Čeština)',
    'ca': 'Katalan (Català)',
    'bg': 'Bulgaria (Български)',
    'ro': 'Rumania (Română)',
    'hu': 'Hungaria (Magyar)',
    'hi': 'Hindi (हिन्दी)',
    'tl': 'Tagalog / Filipina',
    'fil': 'Filipina',
    'ms': 'Melayu',
    'my': 'Myanmar',
    'fa': 'Persia (فارسی)',
    'he': 'Ibrani (עברית)',
    'sv': 'Swedia (Svenska)',
    'da': 'Denmark (Dansk)',
    'fi': 'Finlandia (Suomi)',
    'no': 'Norwegia (Norsk)',
    'el': 'Yunani (Ελληνικά)',
    'bn': 'Bengali',
    'ta': 'Tamil',
    'jv': 'Jawa',
    'ceb': 'Cebuano',
    'eo': 'Esperanto',
    'et': 'Estonia',
    'lt': 'Lituania',
    'lv': 'Latvia',
    'sk': 'Slovakia',
    'sr': 'Serbia',
    'hr': 'Kroasia',
    'sl': 'Slovenia',
    'mn': 'Mongolia',
    'kk': 'Kazakh',
    'uz': 'Uzbek',
    'local': 'Lokal',
  };

  /// English display names, used when the app language is English.
  static const Map<String, String> _namesEn = {
    'all': 'Multi / All languages',
    'multi': 'Multi / All languages',
    'id': 'Indonesian (Bahasa Indonesia)',
    'en': 'English',
    'ja': 'Japanese (日本語)',
    'ko': 'Korean (한국어)',
    'zh': 'Chinese (中文)',
    'zh-hans': 'Chinese (Simplified)',
    'zh-hant': 'Chinese (Traditional)',
    'pt': 'Portuguese (Português)',
    'pt-br': 'Portuguese (Brazil)',
    'es': 'Spanish (Español)',
    'es-419': 'Spanish (Latin America)',
    'fr': 'French (Français)',
    'de': 'German (Deutsch)',
    'ar': 'Arabic (العربية)',
    'ru': 'Russian (Русский)',
    'vi': 'Vietnamese (Tiếng Việt)',
    'th': 'Thai (ไทย)',
    'tr': 'Turkish (Türkçe)',
    'it': 'Italian (Italiano)',
    'pl': 'Polish (Polski)',
    'uk': 'Ukrainian (Українська)',
    'nl': 'Dutch (Nederlands)',
    'cs': 'Czech (Čeština)',
    'ca': 'Catalan (Català)',
    'bg': 'Bulgarian (Български)',
    'ro': 'Romanian (Română)',
    'hu': 'Hungarian (Magyar)',
    'hi': 'Hindi (हिन्दी)',
    'tl': 'Tagalog / Filipino',
    'fil': 'Filipino',
    'ms': 'Malay',
    'my': 'Burmese',
    'fa': 'Persian (فارسی)',
    'he': 'Hebrew (עברית)',
    'sv': 'Swedish (Svenska)',
    'da': 'Danish (Dansk)',
    'fi': 'Finnish (Suomi)',
    'no': 'Norwegian (Norsk)',
    'el': 'Greek (Ελληνικά)',
    'bn': 'Bengali',
    'ta': 'Tamil',
    'jv': 'Javanese',
    'ceb': 'Cebuano',
    'eo': 'Esperanto',
    'et': 'Estonian',
    'lt': 'Lithuanian',
    'lv': 'Latvian',
    'sk': 'Slovak',
    'sr': 'Serbian',
    'hr': 'Croatian',
    'sl': 'Slovenian',
    'mn': 'Mongolian',
    'kk': 'Kazakh',
    'uz': 'Uzbek',
    'local': 'Local',
  };

  static Map<String, String> get _activeNames =>
      AppLang.isEnglish ? _namesEn : _names;

  /// Normalizes a raw extension/source language tag into a consistent code.
  static String normalize(String raw) {
    final cleaned = raw.trim().toLowerCase().replaceAll('_', '-');
    if (cleaned.isEmpty) return 'all';
    if (cleaned == 'multi' || cleaned == 'other') return 'all';
    if (cleaned == 'in') return 'id';
    return cleaned;
  }

  /// Base ISO-639 code before regional subtags (e.g. `pt-br` -> `pt`).
  static String baseCode(String raw) {
    final norm = normalize(raw);
    final idx = norm.indexOf('-');
    return idx > 0 ? norm.substring(0, idx) : norm;
  }

  /// Uppercase short pill code (e.g. `ID`, `EN`, `ALL`, `PT`).
  static String shortCode(String raw) {
    final norm = normalize(raw);
    if (norm == 'all') return 'ALL';
    return norm.toUpperCase();
  }

  /// Human-readable display label for a language code.
  static String displayName(String raw) {
    final norm = normalize(raw);
    final names = _activeNames;
    if (names.containsKey(norm)) return names[norm]!;
    final base = baseCode(norm);
    if (names.containsKey(base)) {
      return '${names[base]} (${norm.toUpperCase()})';
    }
    return norm.toUpperCase();
  }

  /// Returns `true` when [itemLang] matches the user's [selectedLanguages].
  /// An empty [selectedLanguages] list means "All languages enabled".
  static bool matches(String itemLang, List<String> selectedLanguages) {
    if (selectedLanguages.isEmpty) return true;
    final normItem = normalize(itemLang);
    final baseItem = baseCode(normItem);

    for (final sel in selectedLanguages) {
      final normSel = normalize(sel);
      if (normSel == normItem) return true;
      // Regional variant compatibility: selecting `pt` matches `pt-br`,
      // selecting `es` matches `es-419`, selecting `zh` matches `zh-hans`.
      if (baseCode(normSel) == baseItem &&
          (!normSel.contains('-') || !normItem.contains('-'))) {
        return true;
      }
    }
    return false;
  }

  /// Concise label for toolbar buttons & badges.
  static String summaryLabel(List<String> selectedLanguages) {
    if (selectedLanguages.isEmpty) return tr('Semua Bahasa', 'All languages');
    final unique = normalizeList(selectedLanguages);
    if (unique.length == 1) {
      final code = unique.first;
      if (code == 'all') return 'Multi/All';
      return shortCode(code);
    }
    if (unique.length <= 3) {
      return unique.map(shortCode).join(', ');
    }
    return tr('${unique.length} Bahasa', '${unique.length} languages');
  }

  /// Deduplicates, normalizes, and sorts a list of language codes deterministically.
  static List<String> normalizeList(Iterable<String> rawList) {
    final set = <String>{};
    for (final item in rawList) {
      final trimmed = item.trim();
      if (trimmed.isEmpty) continue;
      set.add(normalize(trimmed));
    }
    final list = set.toList();
    list.sort(compareCodes);
    return list;
  }

  /// Compares two language codes using priority order first, then alphabetically.
  static int compareCodes(String a, String b) {
    final na = normalize(a);
    final nb = normalize(b);
    final pa = priorityOrder.indexOf(baseCode(na));
    final pb = priorityOrder.indexOf(baseCode(nb));
    if (pa != -1 && pb != -1 && pa != pb) return pa.compareTo(pb);
    if (pa != -1 && pb == -1) return -1;
    if (pa == -1 && pb != -1) return 1;
    return na.compareTo(nb);
  }

  /// Formats integer counts nicely with Indonesian thousands separator (e.g. `1.383`).
  static String formatCount(int count) {
    final s = count.toString();
    if (s.length <= 3) return s;
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final rem = s.length - i;
      if (i > 0 && rem % 3 == 0) buf.write('.');
      buf.write(s[i]);
    }
    return buf.toString();
  }
}
