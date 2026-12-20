import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/changelog.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/core/theme/app_theme.dart';
import 'package:komiflow/core/utils/formatters.dart';
import 'package:komiflow/features/library/library_screen.dart';
import 'package:komiflow/features/more/more_screen.dart';
import 'package:komiflow/features/more/settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:komiflow/core/l10n/app_language.dart';
import 'package:komiflow/models/app_settings.dart';
import 'package:komiflow/models/category.dart';
import 'package:komiflow/models/enums.dart';

void main() {
  setUpAll(() async {
    await AppDatabase.instance.initForTesting();
  });
  tearDownAll(() async {
    await AppDatabase.instance.close();
  });
  tearDown(() => AppLang.current = AppLanguage.id);

  testWidgets('menu Lainnya dan Pengaturan tampil dalam bahasa Inggris',
      (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AppLang.current = AppLanguage.en;

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: MoreScreen())),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    expect(find.text('Download queue'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Pengaturan'), findsNothing);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: SettingsScreen())),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Security & privacy'), findsOneWidget);
  });

  test('waktu relatif ikut bahasa', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    AppLang.current = AppLanguage.id;
    expect(Formatters.dateGroupHeader(now), 'Hari Ini');
    AppLang.current = AppLanguage.en;
    expect(Formatters.dateGroupHeader(now), 'Today');
  });

  test('tr memilih teks sesuai bahasa aktif', () {
    AppLang.current = AppLanguage.id;
    expect(tr('Koleksi', 'Library'), 'Koleksi');
    AppLang.current = AppLanguage.en;
    expect(tr('Koleksi', 'Library'), 'Library');
  });

  test('label enum ikut bahasa aktif', () {
    AppLang.current = AppLanguage.id;
    expect(MangaStatus.completed.label, 'Tamat');
    expect(AppThemeOption.dark.label, 'Gelap');
    AppLang.current = AppLanguage.en;
    expect(MangaStatus.completed.label, 'Completed');
    expect(ReaderMode.mangaRtl.label, 'Manga (right to left)');
  });

  test('pengaturan bahasa & panduan tersimpan dan terbaca lagi', () {
    const fresh = AppSettings();
    expect(fresh.appLanguage, 'id');
    expect(fresh.onboardingDismissed, isFalse);

    final changed =
        fresh.copyWith(appLanguage: 'en', onboardingDismissed: true);
    final restored = AppSettings.fromKeyValues(changed.toKeyValues());
    expect(restored.appLanguage, 'en');
    expect(restored.onboardingDismissed, isTrue);

    // Unknown codes fall back to Indonesian.
    expect(AppSettings.fromKeyValues({'app_language': 'xx'}).appLanguage, 'id');
    expect(AppLanguage.fromCode('en'), AppLanguage.en);
    expect(AppLanguage.fromCode(null), AppLanguage.id);
  });

  test('kategori bawaan, DoH, dan changelog ikut berubah ke bahasa Inggris', () {
    const reading = MangaCategory(id: 2, name: 'Sedang Dibaca', sortOrder: 1);
    const fav = MangaCategory(id: 3, name: 'Favorit', sortOrder: 2);
    const custom = MangaCategory(id: 4, name: 'Manhwa Favoritku', sortOrder: 3);

    AppLang.current = AppLanguage.id;
    expect(reading.displayName, 'Sedang Dibaca');
    expect(fav.displayName, 'Favorit');
    expect(custom.displayName, 'Manhwa Favoritku');
    expect(DohProviderOption.none.label, 'Nonaktif (DNS Sistem)');
    expect(kChangelog.every((e) => e.sectionsEn != null), isTrue);
    expect(
      kChangelog.first.localizedSections.keys,
      equals(kChangelog.first.sections.keys),
    );

    AppLang.current = AppLanguage.en;
    expect(reading.displayName, 'Reading');
    expect(fav.displayName, 'Favorites');
    expect(custom.displayName, 'Manhwa Favoritku');
    expect(DohProviderOption.none.label, 'Off (System DNS)');
    expect(
      kChangelog.first.localizedSections.keys,
      equals(kChangelog.first.sectionsEn!.keys),
    );
  });

  testWidgets('chip kategori Library tampil dalam bahasa Inggris', (tester) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AppLang.current = AppLanguage.en;

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: LibraryScreen())),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump();

    expect(find.text('All'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('Sedang Dibaca'), findsNothing);
    expect(find.text('Favorit'), findsNothing);
  });

  test('systemOverlayStyleFor menyetel bar navigasi transparan edge-to-edge', () {
    final dark = AppTheme.systemOverlayStyleFor(Brightness.dark);
    expect(dark.statusBarColor, Colors.transparent);
    expect(dark.systemNavigationBarColor, Colors.transparent);
    expect(dark.systemNavigationBarContrastEnforced, isTrue);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);

    final light = AppTheme.systemOverlayStyleFor(Brightness.light);
    expect(light.systemNavigationBarColor, Colors.transparent);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
  });
}
