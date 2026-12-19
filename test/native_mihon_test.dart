import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/utils/debouncer.dart';
import 'package:komiflow/extensions/engines/native_mihon_source.dart';
import 'package:komiflow/extensions/source_registry.dart';
import 'package:komiflow/models/extension_models.dart';
import 'package:komiflow/services/native_mihon_bridge_service.dart';

void main() {
  group('Debouncer', () {
    test('collapses rapid calls into a single trailing execution', () async {
      final debouncer = Debouncer(delay: const Duration(milliseconds: 40));
      final seen = <String>[];

      debouncer.run(() => seen.add('a'));
      debouncer.run(() => seen.add('ab'));
      debouncer.run(() => seen.add('abc'));

      expect(seen, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(seen, ['abc']);

      debouncer.dispose();
    });

    test('cancel prevents pending execution', () async {
      final debouncer = Debouncer(delay: const Duration(milliseconds: 40));
      var fired = false;

      debouncer.run(() => fired = true);
      debouncer.cancel();

      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(fired, isFalse);
      debouncer.dispose();
    });
  });

  group('NativeMihonBridgeService proxy URL helpers', () {
    test('extracts stable cache key independent of loopback port and token',
        () {
      final bridge = NativeMihonBridgeService.instance;
      const oldSessionUrl =
          'http://127.0.0.1:41234/mihon-proxy/abcdef123456/cover?sourceId=99&url=https%3A%2F%2Fexample.com%2F1.avif';
      const newSessionUrl =
          'http://127.0.0.1:52999/mihon-proxy/999888777666/cover?sourceId=99&url=https%3A%2F%2Fexample.com%2F1.avif';

      final key1 = bridge.stableCacheKeyForProxyUrl(oldSessionUrl);
      final key2 = bridge.stableCacheKeyForProxyUrl(newSessionUrl);

      expect(key1, isNotNull);
      expect(key1, equals(key2));
      expect(
        key1,
        'mihon_proxy:cover?sourceId=99&url=https%3A%2F%2Fexample.com%2F1.avif',
      );
    });

    test('ignores non-proxy external URLs', () {
      final bridge = NativeMihonBridgeService.instance;
      const external = 'https://uploads.mangadex.org/covers/abc/def.jpg';
      expect(bridge.stableCacheKeyForProxyUrl(external), isNull);
      expect(bridge.normalizeProxyUrl(external), external);
    });
  });

  group('NativeMihonSource & SourceRegistry', () {
    test('instantiates NativeMihonSource from manifest cleanly', () {
      const manifest = ExtensionManifest(
        id: 'mihon.src.123456789',
        name: 'Hitomi (ID)',
        version: '1.4.41',
        lang: 'id',
        engine: 'native_mihon',
        baseUrl: 'https://hitomi.la',
        nsfw: true,
        config: {
          'nativeSourceId': '123456789',
          'pkgName': 'eu.kanade.tachiyomi.extension.all.hitomi',
          'pkgDisplayName': 'Hitomi',
          'supportsLatest': true,
          'isConfigurable': false,
        },
      );

      final source = SourceRegistry.instantiate(manifest);
      expect(source, isA<NativeMihonSource>());
      final native = source! as NativeMihonSource;
      expect(native.nativeSourceId, '123456789');
      expect(
        native.packageGroupId,
        'pkg:eu.kanade.tachiyomi.extension.all.hitomi',
      );
      expect(native.packageDisplayName, 'Hitomi');
      expect(native.supportsLatest, isTrue);
      expect(native.supportsFilters, isTrue);
      expect(native.isConfigurable, isFalse);
      expect(native.isNsfw, isTrue);
    });
  });
}
