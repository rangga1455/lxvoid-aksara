import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'manga.dart';

/// Verifies the hidden settings-search unlock trigger without exposing the
/// plaintext phrase in UI strings or search indices.
class SecretLabUnlock {
  SecretLabUnlock._();

  static const String _defaultDigest =
      '4ba4c2df7524e44b2b208e0e74fda10aeabbd7076475a594d6ef0f2e85d0d85a';

  /// Optional test-only digest override so tests never store the real trigger
  /// phrase in plaintext inside the public repository.
  static String? debugDigestOverride;

  static bool matches(String rawInput) {
    final normalized = rawInput.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final digest = sha256.convert(utf8.encode(normalized)).toString();
    return digest == (debugDigestOverride ?? _defaultDigest);
  }
}

/// User-defined local tag with optional multilingual keyword rules and an
/// AI Vision prompt criterion. Stored locally in SQLite and included in
/// portable JSON backups.
class CustomTag {
  const CustomTag({
    this.id = 0,
    required this.name,
    this.colorValue = defaultColorValue,
    this.keywords = const [],
    this.aiPrompt = '',
    this.createdAt = 0,
  });

  static const int defaultColorValue = 0xFF7C4DFF;

  static const List<int> colorPresets = [
    0xFF7C4DFF, // Indigo / Ungu
    0xFFE91E63, // Pink / Magenta
    0xFF00BFA5, // Teal
    0xFFFF7043, // Coral
    0xFFFFB300, // Amber
    0xFF42A5F5, // Biru
    0xFF66BB6A, // Hijau
    0xFFAB47BC, // Violet
  ];

  final int id;
  final String name;
  final int colorValue;
  final List<String> keywords;
  final String aiPrompt;
  final int createdAt;

  bool get hasKeywordRules => keywords.isNotEmpty;
  bool get hasAiPrompt => aiPrompt.trim().isNotEmpty;

  CustomTag copyWith({
    int? id,
    String? name,
    int? colorValue,
    List<String>? keywords,
    String? aiPrompt,
    int? createdAt,
  }) {
    return CustomTag(
      id: id ?? this.id,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      keywords: keywords ?? this.keywords,
      aiPrompt: aiPrompt ?? this.aiPrompt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toDbMap() => {
        if (id > 0) 'id': id,
        'name': name.trim(),
        'color_value': colorValue,
        'keywords_json': jsonEncode(keywords),
        'ai_prompt': aiPrompt.trim(),
        'created_at':
            createdAt > 0 ? createdAt : DateTime.now().millisecondsSinceEpoch,
      };

  factory CustomTag.fromDbMap(Map<String, Object?> map) {
    return CustomTag(
      id: (map['id'] as num?)?.toInt() ?? 0,
      name: (map['name'] ?? '').toString(),
      colorValue: (map['color_value'] as num?)?.toInt() ?? defaultColorValue,
      keywords: decodeKeywordsJson(map['keywords_json']?.toString()),
      aiPrompt: (map['ai_prompt'] ?? '').toString(),
      createdAt: (map['created_at'] as num?)?.toInt() ?? 0,
    );
  }

  static List<String> parseKeywordInput(String raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final part in raw.split(RegExp(r'[,;\n]+'))) {
      final trimmed = part.trim();
      final lower = trimmed.toLowerCase();
      if (trimmed.isNotEmpty && seen.add(lower)) {
        out.add(trimmed);
      }
    }
    return List.unmodifiable(out);
  }

  static List<String> decodeKeywordsJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return List.unmodifiable(
          decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList(),
        );
      }
    } catch (_) {}
    return const [];
  }
}

/// Evaluates multilingual keyword rules (Latin, Indonesian, Cyrillic, CJK, etc.)
/// against a comic's title, original title, synopsis, and source tags.
class CustomTagMatcher {
  CustomTagMatcher._();

  static String _normTag(String s) => s
      .replaceAll(RegExp(r'[♀♂]'), '')
      .replaceAll(RegExp(r'\s*\(\d+\)\s*$'), '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[\s_\-]+'), '');

  static bool matchesKeywords(CustomTag tag, Manga manga) {
    if (tag.keywords.isEmpty) return false;

    final haystack = [
      manga.title,
      manga.originalTitle,
      manga.description,
      ...manga.genres,
    ].join('\n').toLowerCase();

    final genreKeys = manga.genres
        .map(_normTag)
        .where((k) => k.isNotEmpty)
        .toSet();

    for (final rawKw in tag.keywords) {
      final kw = rawKw.trim().toLowerCase();
      if (kw.isEmpty) continue;
      if (haystack.contains(kw)) return true;
      final normKw = _normTag(kw);
      if (normKw.isNotEmpty && genreKeys.contains(normKw)) return true;
    }
    return false;
  }

  static List<CustomTag> matchingTagsForManga(
    List<CustomTag> tags,
    Manga manga,
  ) {
    return [
      for (final tag in tags)
        if (matchesKeywords(tag, manga)) tag,
    ];
  }
}
