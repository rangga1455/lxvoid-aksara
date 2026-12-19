import 'chapter.dart';
import 'manga.dart';

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.manga,
    required this.chapter,
    required this.readAt,
    required this.lastPageRead,
    required this.totalPages,
  });

  final int id;
  final Manga manga;
  final Chapter chapter;
  final int readAt;
  final int lastPageRead;
  final int totalPages;
}

class UpdateEntry {
  const UpdateEntry({
    required this.manga,
    required this.chapter,
  });

  final Manga manga;
  final Chapter chapter;
}
