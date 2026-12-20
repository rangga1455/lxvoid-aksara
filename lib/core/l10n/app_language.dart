/// Lightweight two-language UI support (Bahasa Indonesia / English).
///
/// Strings are written inline at the call site as `tr('Indonesia', 'English')`
/// so a screen stays readable in either language without a key catalogue.
/// The active language is set from settings at the app root; changing it
/// rebuilds the whole widget tree (see `KomiFlowApp`).
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart' show WidgetsBinding;

enum AppLanguage {
  id('id', 'Bahasa Indonesia'),
  en('en', 'English');

  const AppLanguage(this.code, this.nativeName);

  final String code;
  final String nativeName;

  static AppLanguage fromCode(String? code) =>
      code == 'en' ? AppLanguage.en : AppLanguage.id;

  /// Language for a first install on a device whose system language is
  /// [languageCode]: Indonesian phones get Bahasa Indonesia, every other
  /// language gets English. (`in` is the legacy Android code for Indonesian.)
  static AppLanguage forDeviceLanguage(String languageCode) {
    final code = languageCode.toLowerCase();
    return code == 'id' || code == 'in' ? AppLanguage.id : AppLanguage.en;
  }

  /// [forDeviceLanguage] for the phone/PC this app is running on.
  static AppLanguage fromDevice() {
    // Through the binding when there is one, so widget tests can fake the
    // device locale; otherwise straight from the engine.
    PlatformDispatcher dispatcher;
    try {
      dispatcher = WidgetsBinding.instance.platformDispatcher;
    } catch (_) {
      dispatcher = PlatformDispatcher.instance;
    }
    return forDeviceLanguage(dispatcher.locale.languageCode);
  }
}

class AppLang {
  AppLang._();

  static AppLanguage current = AppLanguage.id;

  static bool get isEnglish => current == AppLanguage.en;
}

/// Returns [id] or [en] depending on the active app language.
String tr(String id, String en) => AppLang.isEnglish ? en : id;
