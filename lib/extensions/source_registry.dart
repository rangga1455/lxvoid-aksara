import '../core/constants.dart';
import '../models/extension_models.dart';
import 'engines/html_css_source.dart';
import 'engines/json_api_source.dart';
import 'engines/local_source.dart';
import 'engines/mangadex_source.dart';
import 'engines/mangayomi_js_source.dart';
import 'engines/native_mihon_source.dart';
import 'engines/suwayomi_source.dart';
import 'manga_source.dart';

class SourceRegistry {
  SourceRegistry({
    required List<InstalledExtension> installedExtensions,
    required String localSourcePath,
  }) : _sources = _buildSources(installedExtensions, localSourcePath);

  SourceRegistry.fromSources(Map<String, MangaSource> sources)
      : _sources = Map<String, MangaSource>.from(sources);

  final Map<String, MangaSource> _sources;

  static Map<String, MangaSource> _buildSources(
    List<InstalledExtension> installedExtensions,
    String localSourcePath,
  ) {
    final map = <String, MangaSource>{};
    final local = LocalSource(customRootPath: localSourcePath);
    map[local.id] = local;

    for (final ext in installedExtensions) {
      if (!ext.isEnabled) continue;
      final source = instantiate(ext.manifest);
      if (source != null) {
        map[source.id] = source;
      }
    }
    return map;
  }

  static MangaSource? instantiate(ExtensionManifest manifest) {
    switch (manifest.engine.toLowerCase()) {
      case 'mangadex_api':
        return MangaDexSource(manifest);
      case 'mangayomi_js':
        return MangayomiJsSource(manifest);
      case 'suwayomi_source':
        return SuwayomiSource(manifest);
      case 'native_mihon':
        return NativeMihonSource(manifest);
      case 'html_css':
        return HtmlCssSource(manifest);
      case 'json_api':
        return JsonApiSource(manifest);
      default:
        return null;
    }
  }

  List<MangaSource> get allSources => _sources.values.toList();

  List<MangaSource> get onlineSources =>
      _sources.values.where((s) => !s.isLocal).toList();

  LocalSource get localSource =>
      _sources[AppConstants.localSourceId]! as LocalSource;

  MangaSource? getById(String sourceId) => _sources[sourceId];

  void disposeAll() {
    for (final source in _sources.values) {
      try {
        source.dispose();
      } catch (_) {}
    }
  }
}
