import 'dart:convert';
import 'enums.dart';

class Manga {
  const Manga({
    required this.id,
    required this.sourceId,
    required this.url,
    required this.title,
    this.originalTitle = '',
    this.author = '',
    this.artist = '',
    this.description = '',
    this.genres = const [],
    this.status = MangaStatus.unknown,
    this.rating = '',
    this.thumbnailUrl = '',
    this.inLibrary = false,
    this.addedAt = 0,
    this.lastUpdatedAt = 0,
    this.lastReadAt = 0,
    this.readerModeOverride,
    this.unreadCount = 0,
    this.downloadedCount = 0,
    this.totalChapters = 0,
    this.categoryIds = const [],
  });

  final String id;
  final String sourceId;
  final String url;
  final String title;
  final String originalTitle;
  final String author;
  final String artist;
  final String description;
  final List<String> genres;
  final MangaStatus status;
  final String rating;
  final String thumbnailUrl;
  final bool inLibrary;
  final int addedAt;
  final int lastUpdatedAt;
  final int lastReadAt;
  final ReaderMode? readerModeOverride;

  // Computed / joined metadata
  final int unreadCount;
  final int downloadedCount;
  final int totalChapters;
  final List<int> categoryIds;

  static String buildId(String sourceId, String url) => '$sourceId::$url';

  Manga copyWith({
    String? id,
    String? sourceId,
    String? url,
    String? title,
    String? originalTitle,
    String? author,
    String? artist,
    String? description,
    List<String>? genres,
    MangaStatus? status,
    String? rating,
    String? thumbnailUrl,
    bool? inLibrary,
    int? addedAt,
    int? lastUpdatedAt,
    int? lastReadAt,
    ReaderMode? readerModeOverride,
    bool clearReaderModeOverride = false,
    int? unreadCount,
    int? downloadedCount,
    int? totalChapters,
    List<int>? categoryIds,
  }) {
    return Manga(
      id: id ?? this.id,
      sourceId: sourceId ?? this.sourceId,
      url: url ?? this.url,
      title: title ?? this.title,
      originalTitle: originalTitle ?? this.originalTitle,
      author: author ?? this.author,
      artist: artist ?? this.artist,
      description: description ?? this.description,
      genres: genres ?? this.genres,
      status: status ?? this.status,
      rating: rating ?? this.rating,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      inLibrary: inLibrary ?? this.inLibrary,
      addedAt: addedAt ?? this.addedAt,
      lastUpdatedAt: lastUpdatedAt ?? this.lastUpdatedAt,
      lastReadAt: lastReadAt ?? this.lastReadAt,
      readerModeOverride: clearReaderModeOverride
          ? null
          : (readerModeOverride ?? this.readerModeOverride),
      unreadCount: unreadCount ?? this.unreadCount,
      downloadedCount: downloadedCount ?? this.downloadedCount,
      totalChapters: totalChapters ?? this.totalChapters,
      categoryIds: categoryIds ?? this.categoryIds,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'source_id': sourceId,
        'url': url,
        'title': title,
        'original_title': originalTitle,
        'author': author,
        'artist': artist,
        'description': description,
        'genres_json': jsonEncode(genres),
        'status': status.code,
        'rating': rating,
        'thumbnail_url': thumbnailUrl,
        'in_library': inLibrary ? 1 : 0,
        'added_at': addedAt,
        'last_updated_at': lastUpdatedAt,
        'last_read_at': lastReadAt,
        'reader_mode_override': readerModeOverride?.code,
      };

  factory Manga.fromDbMap(
    Map<String, dynamic> map, {
    int unreadCount = 0,
    int downloadedCount = 0,
    int totalChapters = 0,
    List<int> categoryIds = const [],
  }) {
    List<String> parsedGenres = const [];
    final rawGenres = map['genres_json'] as String?;
    if (rawGenres != null && rawGenres.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawGenres);
        if (decoded is List) {
          parsedGenres = decoded.map((e) => e.toString()).toList();
        }
      } catch (_) {}
    }

    final overrideCode = map['reader_mode_override'] as String?;
    return Manga(
      id: map['id'] as String,
      sourceId: map['source_id'] as String,
      url: map['url'] as String,
      title: map['title'] as String,
      originalTitle: (map['original_title'] as String?) ?? '',
      author: (map['author'] as String?) ?? '',
      artist: (map['artist'] as String?) ?? '',
      description: (map['description'] as String?) ?? '',
      genres: parsedGenres,
      status: MangaStatus.fromString(map['status'] as String?),
      rating: (map['rating'] as String?) ?? '',
      thumbnailUrl: (map['thumbnail_url'] as String?) ?? '',
      inLibrary: (map['in_library'] as num?)?.toInt() == 1,
      addedAt: (map['added_at'] as num?)?.toInt() ?? 0,
      lastUpdatedAt: (map['last_updated_at'] as num?)?.toInt() ?? 0,
      lastReadAt: (map['last_read_at'] as num?)?.toInt() ?? 0,
      readerModeOverride:
          overrideCode != null && overrideCode.isNotEmpty
              ? ReaderMode.fromCode(overrideCode)
              : null,
      unreadCount: unreadCount,
      downloadedCount: downloadedCount,
      totalChapters: totalChapters,
      categoryIds: categoryIds,
    );
  }
}
