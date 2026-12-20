import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _resetDb() async {
  await AppDatabase.instance.initForTesting();
  final db = await AppDatabase.instance.database;
  await db.delete('app_settings');
}

void main() {
  tearDownAll(() async {
    await AppDatabase.instance.close();
  });

  test('bahasa HP: Indonesia -> id, bahasa lain -> en', () {
    expect(AppLanguage.forDeviceLanguage('id'), AppLanguage.id);
    expect(AppLanguage.forDeviceLanguage('in'), AppLanguage.id);
    expect(AppLanguage.forDeviceLanguage('en'), AppLanguage.en);
    expect(AppLanguage.forDeviceLanguage('ja'), AppLanguage.en);
  });

  testWidgets('install baru di HP berbahasa Inggris memakai English dan disimpan',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.runAsync(() async {
      await _resetDb();
      final first = await AppDatabase.instance.loadSettings();
      expect(first.appLanguage, 'en');
      // Stored right away, so a later launch keeps it even on another locale.
      tester.platformDispatcher.localeTestValue = const Locale('id', 'ID');
      final again = await AppDatabase.instance.loadSettings();
      expect(again.appLanguage, 'en');
    });
  });

  testWidgets('install baru di HP berbahasa Indonesia memakai Bahasa Indonesia',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('id', 'ID');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.runAsync(() async {
      await _resetDb();
      final s = await AppDatabase.instance.loadSettings();
      expect(s.appLanguage, 'id');
    });
  });

  testWidgets('pengguna lama yang update tetap Bahasa Indonesia', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    await tester.runAsync(() async {
      await _resetDb();
      final db = await AppDatabase.instance.database;
      // A v1.1.0 install: settings saved, but no app_language key yet.
      await db.insert('app_settings', {'key': 'theme_option', 'value': 'dark'});
      final s = await AppDatabase.instance.loadSettings();
      expect(s.appLanguage, 'id');
    });
  });
}
