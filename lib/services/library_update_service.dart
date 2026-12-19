import '../core/database/app_database.dart';
import '../extensions/source_registry.dart';
import '../models/enums.dart';
import '../models/manga.dart';

class LibraryUpdateProgress {
  const LibraryUpdateProgress({
    this.isRunning = false,
    this.current = 0,
    this.total = 0,
    this.currentTitle = '',
    this.newChaptersFound = 0,
    this.errors = 0,
    this.updatedTitles = const [],
  });

  final bool isRunning;
  final int current;
  final int total;
  final String currentTitle;
  final int newChaptersFound;
  final int errors;
  final List<String> updatedTitles;

  double get fraction => total > 0 ? (current / total).clamp(0.0, 1.0) : 0.0;
}

class LibraryUpdateService {
  LibraryUpdateService({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  final AppDatabase _db;

  Future<LibraryUpdateProgress> updateLibrary({
    required SourceRegistry registry,
    int? categoryId,
    required void Function(LibraryUpdateProgress) onProgress,
  }) async {
    final allLibrary = await _db.getLibraryManga();
    final settings = await _db.loadSettings();
    final targets = allLibrary.where((m) {
      if (categoryId != null && !m.categoryIds.contains(categoryId)) {
        return false;
      }
      if (settings.updateOnlyOngoing && m.status == MangaStatus.completed) {
        return false;
      }
      return true;
    }).toList();

    var newChapters = 0;
    var errors = 0;
    final updatedTitles = <String>[];

    onProgress(
      LibraryUpdateProgress(
        isRunning: true,
        current: 0,
        total: targets.length,
        currentTitle: targets.isNotEmpty ? targets.first.title : '',
      ),
    );

    for (var i = 0; i < targets.length; i++) {
      final manga = targets[i];
      onProgress(
        LibraryUpdateProgress(
          isRunning: true,
          current: i,
          total: targets.length,
          currentTitle: manga.title,
          newChaptersFound: newChapters,
          errors: errors,
          updatedTitles: List.unmodifiable(updatedTitles),
        ),
      );

      final source = registry.getById(manga.sourceId);
      if (source == null) continue;

      try {
        final existing = await _db.getChaptersForManga(manga.id);
        final existingIds = existing.map((c) => c.id).toSet();

        final fetched = await source.fetchChapters(manga);
        if (fetched.isNotEmpty) {
          final addedCount =
              fetched.where((c) => !existingIds.contains(c.id)).length;
          if (addedCount > 0) {
            newChapters += addedCount;
            updatedTitles.add(manga.title);
          }
          await _db.upsertChapters(manga.id, fetched);
        }
      } catch (_) {
        errors++;
      }
    }

    final finalState = LibraryUpdateProgress(
      isRunning: false,
      current: targets.length,
      total: targets.length,
      currentTitle: '',
      newChaptersFound: newChapters,
      errors: errors,
      updatedTitles: List.unmodifiable(updatedTitles),
    );
    onProgress(finalState);
    return finalState;
  }

  Future<Manga> refreshSingleManga({
    required Manga manga,
    required SourceRegistry registry,
  }) async {
    final source = registry.getById(manga.sourceId);
    if (source == null) return manga;
    final detailed = await source.fetchMangaDetails(manga);
    final saved = await _db.upsertManga(detailed);
    final chapters = await source.fetchChapters(saved);
    if (chapters.isNotEmpty) {
      await _db.upsertChapters(saved.id, chapters);
    }
    return (await _db.getMangaById(saved.id)) ?? saved;
  }
}
