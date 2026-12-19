import 'dart:convert';

class ExtensionRepo {
  const ExtensionRepo({
    required this.id,
    required this.name,
    required this.url,
    this.addedAt = 0,
    this.lastFetchedAt = 0,
    this.isBuiltin = false,
  });

  final int id;
  final String name;
  final String url;
  final int addedAt;
  final int lastFetchedAt;
  final bool isBuiltin;

  ExtensionRepo copyWith({
    int? id,
    String? name,
    String? url,
    int? addedAt,
    int? lastFetchedAt,
    bool? isBuiltin,
  }) {
    return ExtensionRepo(
      id: id ?? this.id,
      name: name ?? this.name,
      url: url ?? this.url,
      addedAt: addedAt ?? this.addedAt,
      lastFetchedAt: lastFetchedAt ?? this.lastFetchedAt,
      isBuiltin: isBuiltin ?? this.isBuiltin,
    );
  }

  String get shortDisplayName {
    final trimmed = name.trim();
    if (isBuiltin || trimmed.toLowerCase().contains('official sample repo')) {
      return 'Lxvoid Official';
    }
    if (trimmed.isNotEmpty && trimmed.toLowerCase() != 'custom repo') {
      return trimmed.length > 26 ? '${trimmed.substring(0, 24)}…' : trimmed;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.length >= 2) {
      if (uri.host.contains('github')) {
        return '${uri.pathSegments[0]}/${uri.pathSegments[1]}';
      }
      return uri.host;
    }
    return trimmed.isNotEmpty ? trimmed : 'Repo';
  }

  Map<String, dynamic> toDbMap() => {
        if (id > 0) 'id': id,
        'name': name,
        'url': url,
        'added_at': addedAt,
        'last_fetched_at': lastFetchedAt,
        'is_builtin': isBuiltin ? 1 : 0,
      };

  factory ExtensionRepo.fromDbMap(Map<String, dynamic> map) {
    return ExtensionRepo(
      id: (map['id'] as num?)?.toInt() ?? 0,
      name: (map['name'] as String?) ?? 'Repo',
      url: (map['url'] as String?) ?? '',
      addedAt: (map['added_at'] as num?)?.toInt() ?? 0,
      lastFetchedAt: (map['last_fetched_at'] as num?)?.toInt() ?? 0,
      isBuiltin: (map['is_builtin'] as num?)?.toInt() == 1,
    );
  }
}

class ExtensionManifest {
  const ExtensionManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.lang,
    required this.engine,
    required this.baseUrl,
    this.iconUrl = '',
    this.nsfw = false,
    this.description = '',
    this.config = const {},
    this.repoUrl = '',
  });

  final String id;
  final String name;
  final String version;
  final String lang;
  final String engine; // mangadex_api | html_css | json_api
  final String baseUrl;
  final String iconUrl;
  final bool nsfw;
  final String description;
  final Map<String, dynamic> config;
  final String repoUrl;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'lang': lang,
        'engine': engine,
        'baseUrl': baseUrl,
        'iconUrl': iconUrl,
        'nsfw': nsfw,
        'description': description,
        'config': config,
      };

  factory ExtensionManifest.fromJson(
    Map<String, dynamic> json, {
    String repoUrl = '',
  }) {
    final rawConfig = json['config'];
    return ExtensionManifest(
      id: (json['id'] ?? '').toString().trim(),
      name: (json['name'] ?? 'Unknown Extension').toString().trim(),
      version: (json['version'] ?? '1.0.0').toString().trim(),
      lang: (json['lang'] ?? 'en').toString().trim().toLowerCase(),
      engine: (json['engine'] ?? 'html_css').toString().trim().toLowerCase(),
      baseUrl: (json['baseUrl'] ?? '').toString().trim(),
      iconUrl: (json['iconUrl'] ?? '').toString().trim(),
      nsfw: json['nsfw'] == true,
      description: (json['description'] ?? '').toString().trim(),
      config: rawConfig is Map<String, dynamic>
          ? rawConfig
          : (rawConfig is Map
              ? rawConfig.map((k, v) => MapEntry(k.toString(), v))
              : const {}),
      repoUrl: repoUrl,
    );
  }
}

class InstalledExtension {
  const InstalledExtension({
    required this.manifest,
    this.isEnabled = true,
    this.installedAt = 0,
    this.repoUrl = '',
  });

  final ExtensionManifest manifest;
  final bool isEnabled;
  final int installedAt;
  final String repoUrl;

  String get id => manifest.id;
  String get name => manifest.name;
  String get version => manifest.version;
  String get lang => manifest.lang;
  String get engine => manifest.engine;
  String get baseUrl => manifest.baseUrl;
  String get iconUrl => manifest.iconUrl;
  bool get nsfw => manifest.nsfw;

  InstalledExtension copyWith({
    ExtensionManifest? manifest,
    bool? isEnabled,
    int? installedAt,
    String? repoUrl,
  }) {
    return InstalledExtension(
      manifest: manifest ?? this.manifest,
      isEnabled: isEnabled ?? this.isEnabled,
      installedAt: installedAt ?? this.installedAt,
      repoUrl: repoUrl ?? this.repoUrl,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': manifest.id,
        'name': manifest.name,
        'version': manifest.version,
        'lang': manifest.lang,
        'engine': manifest.engine,
        'base_url': manifest.baseUrl,
        'icon_url': manifest.iconUrl,
        'nsfw': manifest.nsfw ? 1 : 0,
        'description': manifest.description,
        'definition_json': jsonEncode(manifest.toJson()),
        'repo_url': repoUrl,
        'is_enabled': isEnabled ? 1 : 0,
        'installed_at': installedAt,
      };

  factory InstalledExtension.fromDbMap(Map<String, dynamic> map) {
    final defJson = map['definition_json'] as String? ?? '{}';
    Map<String, dynamic> decoded = {};
    try {
      final parsed = jsonDecode(defJson);
      if (parsed is Map<String, dynamic>) {
        decoded = parsed;
      }
    } catch (_) {}

    final repoUrl = (map['repo_url'] as String?) ?? '';
    final manifest = ExtensionManifest.fromJson(
      {
        ...decoded,
        'id': map['id'] ?? decoded['id'],
        'name': map['name'] ?? decoded['name'],
        'version': map['version'] ?? decoded['version'],
        'lang': map['lang'] ?? decoded['lang'],
        'engine': map['engine'] ?? decoded['engine'],
        'baseUrl': map['base_url'] ?? decoded['baseUrl'],
        'iconUrl': map['icon_url'] ?? decoded['iconUrl'],
        'nsfw': (map['nsfw'] as num?)?.toInt() == 1,
        'description': map['description'] ?? decoded['description'],
      },
      repoUrl: repoUrl,
    );

    return InstalledExtension(
      manifest: manifest,
      isEnabled: (map['is_enabled'] as num?)?.toInt() != 0,
      installedAt: (map['installed_at'] as num?)?.toInt() ?? 0,
      repoUrl: repoUrl,
    );
  }
}
