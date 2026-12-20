import '../core/l10n/app_language.dart';

class MangaCategory {
  const MangaCategory({
    required this.id,
    required this.name,
    required this.sortOrder,
    this.isDefault = false,
  });

  final int id;
  final String name;
  final int sortOrder;
  final bool isDefault;

  /// Localized label for built-in seeded categories while preserving custom
  /// user-created category names verbatim.
  String get displayName {
    switch (name.trim().toLowerCase()) {
      case 'sedang dibaca':
        return tr('Sedang Dibaca', 'Reading');
      case 'favorit':
        return tr('Favorit', 'Favorites');
      default:
        return name;
    }
  }

  MangaCategory copyWith({
    int? id,
    String? name,
    int? sortOrder,
    bool? isDefault,
  }) {
    return MangaCategory(
      id: id ?? this.id,
      name: name ?? this.name,
      sortOrder: sortOrder ?? this.sortOrder,
      isDefault: isDefault ?? this.isDefault,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'sort_order': sortOrder,
        'is_default': isDefault ? 1 : 0,
      };

  factory MangaCategory.fromMap(Map<String, dynamic> map) {
    return MangaCategory(
      id: map['id'] as int,
      name: map['name'] as String,
      sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      isDefault: (map['is_default'] as num?)?.toInt() == 1,
    );
  }
}
