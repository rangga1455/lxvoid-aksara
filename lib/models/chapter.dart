class Chapter {
  const Chapter({
    required this.id,
    required this.mangaId,
    required this.url,
    required this.name,
    this.chapterNumber = -1,
    this.scanlator = '',
    this.uploadedAt = 0,
    this.fetchedAt = 0,
    this.isRead = false,
    this.isBookmarked = false,
    this.lastPageRead = 0,
    this.totalPages = 0,
    this.isDownloaded = false,
    this.downloadPath = '',
    this.sourceOrder = 0,
  });

  final String id;
  final String mangaId;
  final String url;
  final String name;
  final double chapterNumber;
  final String scanlator;
  final int uploadedAt;
  final int fetchedAt;
  final bool isRead;
  final bool isBookmarked;
  final int lastPageRead;
  final int totalPages;
  final bool isDownloaded;
  final String downloadPath;
  final int sourceOrder;

  static String buildId(String mangaId, String chapterUrl) =>
      '$mangaId::ch::$chapterUrl';

  Chapter copyWith({
    String? id,
    String? mangaId,
    String? url,
    String? name,
    double? chapterNumber,
    String? scanlator,
    int? uploadedAt,
    int? fetchedAt,
    bool? isRead,
    bool? isBookmarked,
    int? lastPageRead,
    int? totalPages,
    bool? isDownloaded,
    String? downloadPath,
    int? sourceOrder,
  }) {
    return Chapter(
      id: id ?? this.id,
      mangaId: mangaId ?? this.mangaId,
      url: url ?? this.url,
      name: name ?? this.name,
      chapterNumber: chapterNumber ?? this.chapterNumber,
      scanlator: scanlator ?? this.scanlator,
      uploadedAt: uploadedAt ?? this.uploadedAt,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      isRead: isRead ?? this.isRead,
      isBookmarked: isBookmarked ?? this.isBookmarked,
      lastPageRead: lastPageRead ?? this.lastPageRead,
      totalPages: totalPages ?? this.totalPages,
      isDownloaded: isDownloaded ?? this.isDownloaded,
      downloadPath: downloadPath ?? this.downloadPath,
      sourceOrder: sourceOrder ?? this.sourceOrder,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'id': id,
        'manga_id': mangaId,
        'url': url,
        'name': name,
        'chapter_number': chapterNumber,
        'scanlator': scanlator,
        'uploaded_at': uploadedAt,
        'fetched_at': fetchedAt,
        'is_read': isRead ? 1 : 0,
        'is_bookmarked': isBookmarked ? 1 : 0,
        'last_page_read': lastPageRead,
        'total_pages': totalPages,
        'is_downloaded': isDownloaded ? 1 : 0,
        'download_path': downloadPath,
        'source_order': sourceOrder,
      };

  factory Chapter.fromDbMap(Map<String, dynamic> map) {
    return Chapter(
      id: map['id'] as String,
      mangaId: map['manga_id'] as String,
      url: map['url'] as String,
      name: map['name'] as String,
      chapterNumber: (map['chapter_number'] as num?)?.toDouble() ?? -1,
      scanlator: (map['scanlator'] as String?) ?? '',
      uploadedAt: (map['uploaded_at'] as num?)?.toInt() ?? 0,
      fetchedAt: (map['fetched_at'] as num?)?.toInt() ?? 0,
      isRead: (map['is_read'] as num?)?.toInt() == 1,
      isBookmarked: (map['is_bookmarked'] as num?)?.toInt() == 1,
      lastPageRead: (map['last_page_read'] as num?)?.toInt() ?? 0,
      totalPages: (map['total_pages'] as num?)?.toInt() ?? 0,
      isDownloaded: (map['is_downloaded'] as num?)?.toInt() == 1,
      downloadPath: (map['download_path'] as String?) ?? '',
      sourceOrder: (map['source_order'] as num?)?.toInt() ?? 0,
    );
  }
}
