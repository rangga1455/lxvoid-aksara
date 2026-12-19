import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/database/app_database.dart';
import 'package:komiflow/features/browse/browse_screen.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/models/source_preference.dart';
import 'package:komiflow/providers/app_providers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('SourcePreference parsing', () {
    final raw = [
      {
        '__typename': 'ListPreference',
        'key': 'mirror',
        'title': 'Mirror',
        'summary': '%s',
        'visible': true,
        'enabled': true,
        'listValue': 'https://b.example',
        'listDefault': 'https://a.example',
        'entries': ['Mirror A', 'Mirror B'],
        'entryValues': ['https://a.example', 'https://b.example'],
      },
      {
        '__typename': 'SwitchPreference',
        'key': 'hq',
        'title': 'Gambar kualitas tinggi',
        'switchValue': null,
        'switchDefault': true,
      },
      {
        '__typename': 'MultiSelectListPreference',
        'key': 'langs',
        'title': 'Bahasa',
        'multiValue': ['en', 'id'],
        'entries': ['English', 'Indonesia', 'Japanese'],
        'entryValues': ['en', 'id', 'ja'],
      },
      {
        '__typename': 'EditTextPreference',
        'key': 'domain',
        'title': 'Domain kustom',
        'editTextValue': null,
        'text': 'example.org',
        'visible': false,
      },
      {'__typename': 'SomethingNew', 'key': 'x'},
      {
        '__typename': 'CheckBoxPreference',
        'key': 'nsfw',
        'title': '',
        'checkBoxValue': false,
      },
    ];

    test('keeps list positions and reads aliased current values', () {
      final prefs = SourcePreference.parseList(raw);
      expect(prefs, hasLength(6));
      expect(prefs.map((p) => p.position), [0, 1, 2, 3, 4, 5]);

      final mirror = prefs[0];
      expect(mirror.type, SourcePreferenceType.list);
      expect(mirror.stringValue, 'https://b.example');
      expect(mirror.selectedEntryLabel, 'Mirror B');

      // Null current value falls back to the default
      expect(prefs[1].type, SourcePreferenceType.switchToggle);
      expect(prefs[1].boolValue, isTrue);

      expect(prefs[2].selectedValues, {'en', 'id'});

      expect(prefs[3].type, SourcePreferenceType.editText);
      expect(prefs[3].stringValue, 'example.org');
      expect(prefs[3].visible, isFalse);

      expect(prefs[4].isSupported, isFalse);

      // Empty title falls back to the key
      expect(prefs[5].title, 'nsfw');
      expect(prefs[5].boolValue, isFalse);
    });

    test('builds updateSourcePreference change inputs per type', () {
      final prefs = SourcePreference.parseList(raw);
      expect(prefs[0].changeFor('https://a.example'), {
        'position': 0,
        'listState': 'https://a.example',
      });
      expect(prefs[1].changeFor(false), {
        'position': 1,
        'switchState': false,
      });
      expect(prefs[2].changeFor({'ja'}), {
        'position': 2,
        'multiSelectState': ['ja'],
      });
      expect(prefs[3].changeFor('new.example'), {
        'position': 3,
        'editTextState': 'new.example',
      });
      expect(prefs[5].changeFor(true), {
        'position': 5,
        'checkBoxState': true,
      });
      expect(() => prefs[4].changeFor(true), throwsUnsupportedError);
    });

    test('non-list payload yields no preferences', () {
      expect(SourcePreference.parseList(null), isEmpty);
      expect(SourcePreference.parseList({'a': 1}), isEmpty);
    });
  });

  group('Sources tab pinning', () {
    setUpAll(() async {
      await AppDatabase.instance.initForTesting();
    });

    tearDownAll(() async {
      await AppDatabase.instance.close();
    });

    testWidgets('pin moves a source into "Dipin" and shows settings gear',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.runAsync(() async {
        await AppDatabase.instance.upsertInstalledExtension(
          const InstalledExtension(
            manifest: ExtensionManifest(
              id: 'suwayomi.src.alpha_en',
              name: 'Alpha Scans',
              version: '1.0',
              lang: 'en',
              engine: 'suwayomi_source',
              baseUrl: 'http://127.0.0.1:4567',
              config: {
                'pkgName': 'eu.kanade.tachiyomi.extension.en.alpha',
                'suwayomiSourceId': '123456',
              },
            ),
            isEnabled: true,
          ),
        );
        await AppDatabase.instance.upsertInstalledExtension(
          const InstalledExtension(
            manifest: ExtensionManifest(
              id: 'json.beta',
              name: 'Beta Comics',
              version: '1.0',
              lang: 'en',
              engine: 'json_api',
              baseUrl: 'https://beta.example',
            ),
            isEnabled: true,
          ),
        );
      });

      final container = ProviderContainer(
        overrides: [
          availableRepoExtensionsProvider.overrideWith((_) async => const []),
        ],
      );
      addTearDown(container.dispose);
      await tester.runAsync(() async {
        await container.read(installedExtensionsProvider.future);
        await container.read(settingsProvider.future);
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: BrowseScreen()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Dipin'), findsNothing);
      // Gear only for the Suwayomi-backed source
      expect(find.byTooltip('Pengaturan Sumber'), findsOneWidget);
      expect(find.byTooltip('Pin ke atas'), findsNWidgets(2));

      final betaRow = find.ancestor(
        of: find.text('Beta Comics'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(of: betaRow, matching: find.byTooltip('Pin ke atas')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();

      expect(find.text('Dipin (1)'), findsOneWidget);
      expect(
        container.read(settingsProvider).value!.pinnedSourceGroups,
        ['json.beta'],
      );
      final pinnedCard = find.byKey(const ValueKey('pinned-sources-card'));
      expect(
        find.descendant(of: pinnedCard, matching: find.text('Beta Comics')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: pinnedCard, matching: find.text('Alpha Scans')),
        findsNothing,
      );

      // Unpin restores the normal list
      await tester.tap(find.byTooltip('Lepas Pin'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump();
      expect(find.textContaining('Dipin'), findsNothing);
    });
  });
}
