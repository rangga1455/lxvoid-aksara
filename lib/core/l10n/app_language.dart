/// Lightweight two-language UI support (Bahasa Indonesia / English).
///
/// Strings are written inline at the call site as `tr('Indonesia', 'English')`
/// so a screen stays readable in either language without a key catalogue.
/// The active language is set from settings at the app root; changing it
/// rebuilds the whole widget tree (see `KomiFlowApp`).
library;

enum AppLanguage {
  id('id', 'Bahasa Indonesia'),
  en('en', 'English');

  const AppLanguage(this.code, this.nativeName);

  final String code;
  final String nativeName;

  static AppLanguage fromCode(String? code) =>
      code == 'en' ? AppLanguage.en : AppLanguage.id;
}

class AppLang {
  AppLang._();

  static AppLanguage current = AppLanguage.id;

  static bool get isEnglish => current == AppLanguage.en;
}

/// Returns [id] or [en] depending on the active app language.
String tr(String id, String en) => AppLang.isEnglish ? en : id;
