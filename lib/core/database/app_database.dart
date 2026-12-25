import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../models/app_settings.dart';
import '../../models/category.dart';
import '../../models/chapter.dart';
import '../../models/custom_tag.dart';
import '../../models/enums.dart';
import '../../models/extension_models.dart';
import '../../models/history_entry.dart';
import '../../models/manga.dart';
import '../../models/reading_stats.dart';
import '../constants.dart';
import '../utils/security_guard.dart';
import '../l10n/app_language.dart';

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database {
    if (_db != null) return Future.value(_db!);
    _opening ??= _open().then((db) {
      _db = db;
      return db;
    });
    return _opening!;
  }

  Future<Database> _open({String? customPath}) async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dbPath = customPath ?? await _defaultDbPath();
    final dir = Directory(p.dirname(dbPath));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    return openDatabase(
      dbPath,
      version: 3,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<String> _defaultDbPath() async {
    final supportDir = await getApplicationSupportDirectory();
    return p.join(supportDir.path, 'komiflow.db');
  }

  /// For unit testing with an in-memory SQLite database.
  Future<void> initForTesting() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    _opening = null;
    _db = await openDatabase(
      inMemoryDatabasePath,
      version: 3,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute(
          "ALTER TABLE manga ADD COLUMN original_title TEXT NOT NULL DEFAULT ''",
        );
      } catch (_) {}
      try {
        await db.execute(
          "ALTER TABLE manga ADD COLUMN rating TEXT NOT NULL DEFAULT ''",
        );
      } catch (_) {}
    }
    if (oldVersion < 3) {
      await _createCustomTagTables(db);
    }
  }

  Future<void> _createCustomTagTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS custom_tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        color_value INTEGER NOT NULL DEFAULT 4286336255,
        keywords_json TEXT NOT NULL DEFAULT '[]',
        ai_prompt TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS manga_custom_tags (
        manga_id TEXT NOT NULL,
        tag_id INTEGER NOT NULL,
        assigned_by TEXT NOT NULL DEFAULT 'manual',
        note TEXT NOT NULL DEFAULT '',
        assigned_at INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (manga_id, tag_id),
        FOREIGN KEY (manga_id) REFERENCES manga(id) ON DELETE CASCADE,
        FOREIGN KEY (tag_id) REFERENCES custom_tags(id) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_manga_custom_tags_tag_id ON manga_custom_tags(tag_id)',
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
    _opening = null;
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        sort_order INTEGER NOT NULL DEFAULT 0,
        is_default INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE manga (
        id TEXT PRIMARY KEY,
        source_id TEXT NOT NULL,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        original_title TEXT NOT NULL DEFAULT '',
        author TEXT NOT NULL DEFAULT '',
        artist TEXT NOT NULL DEFAULT '',
        description TEXT NOT NULL DEFAULT '',
        genres_json TEXT NOT NULL DEFAULT '[]',
        status TEXT NOT NULL DEFAULT 'unknown',
        rating TEXT NOT NULL DEFAULT '',
        thumbnail_url TEXT NOT NULL DEFAULT '',
        in_library INTEGER NOT NULL DEFAULT 0,
        added_at INTEGER NOT NULL DEFAULT 0,
        last_updated_at INTEGER NOT NULL DEFAULT 0,
        last_read_at INTEGER NOT NULL DEFAULT 0,
        reader_mode_override TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE manga_categories (
        manga_id TEXT NOT NULL,
        category_id INTEGER NOT NULL,
        PRIMARY KEY (manga_id, category_id),
        FOREIGN KEY (manga_id) REFERENCES manga(id) ON DELETE CASCADE,
        FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE chapters (
        id TEXT PRIMARY KEY,
        manga_id TEXT NOT NULL,
        url TEXT NOT NULL,
        name TEXT NOT NULL,
        chapter_number REAL NOT NULL DEFAULT -1,
        scanlator TEXT NOT NULL DEFAULT '',
        uploaded_at INTEGER NOT NULL DEFAULT 0,
        fetched_at INTEGER NOT NULL DEFAULT 0,
        is_read INTEGER NOT NULL DEFAULT 0,
        is_bookmarked INTEGER NOT NULL DEFAULT 0,
        last_page_read INTEGER NOT NULL DEFAULT 0,
        total_pages INTEGER NOT NULL DEFAULT 0,
        is_downloaded INTEGER NOT NULL DEFAULT 0,
        download_path TEXT NOT NULL DEFAULT '',
        source_order INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (manga_id) REFERENCES manga(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        manga_id TEXT NOT NULL,
        chapter_id TEXT NOT NULL UNIQUE,
        read_at INTEGER NOT NULL,
        last_page_read INTEGER NOT NULL DEFAULT 0,
        total_pages INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (manga_id) REFERENCES manga(id) ON DELETE CASCADE,
        FOREIGN KEY (chapter_id) REFERENCES chapters(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE extension_repos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        url TEXT NOT NULL UNIQUE,
        added_at INTEGER NOT NULL DEFAULT 0,
        last_fetched_at INTEGER NOT NULL DEFAULT 0,
        is_builtin INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE installed_extensions (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        version TEXT NOT NULL DEFAULT '1.0.0',
        lang TEXT NOT NULL DEFAULT 'en',
        engine TEXT NOT NULL DEFAULT 'html_css',
        base_url TEXT NOT NULL DEFAULT '',
        icon_url TEXT NOT NULL DEFAULT '',
        nsfw INTEGER NOT NULL DEFAULT 0,
        description TEXT NOT NULL DEFAULT '',
        definition_json TEXT NOT NULL,
        repo_url TEXT NOT NULL DEFAULT '',
        is_enabled INTEGER NOT NULL DEFAULT 1,
        installed_at INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await _createCustomTagTables(db);

    await db.execute(
      'CREATE INDEX idx_chapters_manga_id ON chapters(manga_id)',
    );
    await db.execute(
      'CREATE INDEX idx_history_read_at ON history(read_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_manga_library ON manga(in_library)',
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('categories', {
      'name': 'Default',
      'sort_order': 0,
      'is_default': 1,
    });
    await db.insert('categories', {
      'name': 'Sedang Dibaca',
      'sort_order': 1,
      'is_default': 0,
    });
    await db.insert('categories', {
      'name': 'Favorit',
      'sort_order': 2,
      'is_default': 0,
    });

    await db.insert('extension_repos', {
      'name': 'Lxvoid Aksara Official Sample Repo',
      'url': AppConstants.bundledSampleRepoUrl,
      'added_at': now,
      'last_fetched_at': 0,
      'is_builtin': 1,
    });
  }

  // ==================== SETTINGS ====================

  Future<AppSettings> loadSettings() async {
    final db = await database;
    final rows = await db.query('app_settings');
    final map = <String, String>{};
    for (final row in rows) {
      map[row['key'] as String] = row['value'] as String;
    }
    if (!map.containsKey('app_language')) {
      // Decide the UI language once and store it. A fresh install follows
      // the device language; someone updating from a version without this
      // setting keeps Bahasa Indonesia, which is what they already used.
      final isFreshInstall = map.isEmpty &&
          (await db.rawQuery('SELECT 1 FROM manga LIMIT 1')).isEmpty;
      final language =
          isFreshInstall ? AppLanguage.fromDevice() : AppLanguage.id;
      map['app_language'] = language.code;
      await db.insert(
        'app_settings',
        {'key': 'app_language', 'value': language.code},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    return AppSettings.fromKeyValues(map);
  }

  /// True when this database was used before: any saved setting or any
  /// manga row. Used to tell an update apart from a fresh install.
  Future<bool> hasExistingUserData() async {
    final db = await database;
    Future<bool> hasRows(String table) async {
      final rows = await db.rawQuery('SELECT 1 FROM $table LIMIT 1');
      return rows.isNotEmpty;
    }

    return await hasRows('app_settings') || await hasRows('manga');
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await database;
    final kv = settings.toKeyValues();
    await db.transaction((txn) async {
      for (final entry in kv.entries) {
        await txn.insert(
          'app_settings',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  // ==================== CATEGORIES ====================

  Future<List<MangaCategory>> getCategories() async {
    final db = await database;
    final rows = await db.query('categories', orderBy: 'sort_order ASC, id ASC');
    return rows.map(MangaCategory.fromMap).toList();
  }

  Future<int> addCategory(String name) async {
    final db = await database;
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Nama kategori tidak boleh kosong');
    }
    final countResult = await db.rawQuery(
      'SELECT COALESCE(MAX(sort_order), 0) AS max_order FROM categories',
    );
    final nextOrder = ((countResult.first['max_order'] as num?)?.toInt() ?? 0) + 1;
    return db.insert('categories', {
      'name': trimmed,
      'sort_order': nextOrder,
      'is_default': 0,
    });
  }

  Future<void> renameCategory(int id, String newName) async {
    final db = await database;
    await db.update(
      'categories',
      {'name': newName.trim()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteCategory(int id) async {
    final db = await database;
    await db.delete(
      'categories',
      where: 'id = ? AND is_default = 0',
      whereArgs: [id],
    );
  }

  // ==================== MANGA & LIBRARY ====================

  Future<void> _upsertRow(
    DatabaseExecutor exec,
    String table,
    Map<String, Object?> row, {
    required String conflictColumn,
  }) async {
    if (row.isEmpty) return;
    final cols = row.keys.toList(growable: false);
    final placeholders = List.filled(cols.length, '?').join(', ');
    final updateCols =
        cols.where((c) => c != conflictColumn).toList(growable: false);
    final values = cols.map((c) => row[c]).toList(growable: false);

    if (updateCols.isEmpty) {
      await exec.rawInsert(
        'INSERT OR IGNORE INTO $table (${cols.join(', ')}) VALUES ($placeholders)',
        values,
      );
      return;
    }

    final updates = updateCols.map((c) => '$c = excluded.$c').join(', ');
    await exec.rawInsert(
      'INSERT INTO $table (${cols.join(', ')}) VALUES ($placeholders) '
      'ON CONFLICT($conflictColumn) DO UPDATE SET $updates',
      values,
    );
  }

  Future<Manga> upsertManga(Manga manga, {bool preserveLibraryState = true}) async {
    final db = await database;
    final existingRows = await db.query(
      'manga',
      where: 'id = ?',
      whereArgs: [manga.id],
      limit: 1,
    );

    if (existingRows.isEmpty) {
      await _upsertRow(
        db,
        'manga',
        manga.toDbMap(),
        conflictColumn: 'id',
      );
      return manga;
    }

    final existing = Manga.fromDbMap(existingRows.first);
    final merged = manga.copyWith(
      originalTitle: manga.originalTitle.isNotEmpty
          ? manga.originalTitle
          : existing.originalTitle,
      author: manga.author.isNotEmpty ? manga.author : existing.author,
      artist: manga.artist.isNotEmpty ? manga.artist : existing.artist,
      description:
          manga.description.isNotEmpty ? manga.description : existing.description,
      genres: manga.genres.isNotEmpty ? manga.genres : existing.genres,
      status: manga.status != MangaStatus.unknown ? manga.status : existing.status,
      rating: manga.rating.isNotEmpty ? manga.rating : existing.rating,
      thumbnailUrl: manga.thumbnailUrl.isNotEmpty
          ? manga.thumbnailUrl
          : existing.thumbnailUrl,
      inLibrary: preserveLibraryState ? existing.inLibrary : manga.inLibrary,
      addedAt: preserveLibraryState ? existing.addedAt : manga.addedAt,
      lastReadAt:
          manga.lastReadAt > existing.lastReadAt ? manga.lastReadAt : existing.lastReadAt,
      readerModeOverride:
          manga.readerModeOverride ?? existing.readerModeOverride,
    );

    await db.update(
      'manga',
      merged.toDbMap(),
      where: 'id = ?',
      whereArgs: [merged.id],
    );
    return (await getMangaById(merged.id)) ?? merged;
  }

  Future<Manga?> getMangaById(String mangaId) async {
    final db = await database;
    final rows = await db.query(
      'manga',
      where: 'id = ?',
      whereArgs: [mangaId],
      limit: 1,
    );
    if (rows.isEmpty) return null;

    final stats = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_chapters,
        SUM(CASE WHEN is_read = 0 THEN 1 ELSE 0 END) AS unread_count,
        SUM(CASE WHEN is_downloaded = 1 THEN 1 ELSE 0 END) AS downloaded_count
      FROM chapters
      WHERE manga_id = ?
    ''', [mangaId]);

    final catRows = await db.query(
      'manga_categories',
      columns: ['category_id'],
      where: 'manga_id = ?',
      whereArgs: [mangaId],
    );

    final s = stats.first;
    return Manga.fromDbMap(
      rows.first,
      totalChapters: (s['total_chapters'] as num?)?.toInt() ?? 0,
      unreadCount: (s['unread_count'] as num?)?.toInt() ?? 0,
      downloadedCount: (s['downloaded_count'] as num?)?.toInt() ?? 0,
      categoryIds: catRows.map((r) => (r['category_id'] as num).toInt()).toList(),
    );
  }

  Future<List<Manga>> getLibraryManga() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        m.*,
        COALESCE(c.total_chapters, 0) AS total_chapters,
        COALESCE(c.unread_count, 0) AS unread_count,
        COALESCE(c.downloaded_count, 0) AS downloaded_count
      FROM manga m
      LEFT JOIN (
        SELECT
          manga_id,
          COUNT(*) AS total_chapters,
          SUM(CASE WHEN is_read = 0 THEN 1 ELSE 0 END) AS unread_count,
          SUM(CASE WHEN is_downloaded = 1 THEN 1 ELSE 0 END) AS downloaded_count
        FROM chapters
        GROUP BY manga_id
      ) c ON c.manga_id = m.id
      WHERE m.in_library = 1
      ORDER BY m.title COLLATE NOCASE ASC
    ''');

    final catLinks = await db.query('manga_categories');
    final catsByManga = <String, List<int>>{};
    for (final link in catLinks) {
      final mid = link['manga_id'] as String;
      final cid = (link['category_id'] as num).toInt();
      catsByManga.putIfAbsent(mid, () => []).add(cid);
    }

    return rows.map((row) {
      final id = row['id'] as String;
      return Manga.fromDbMap(
        row,
        totalChapters: (row['total_chapters'] as num?)?.toInt() ?? 0,
        unreadCount: (row['unread_count'] as num?)?.toInt() ?? 0,
        downloadedCount: (row['downloaded_count'] as num?)?.toInt() ?? 0,
        categoryIds: catsByManga[id] ?? const [1],
      );
    }).toList();
  }

  Future<void> setMangaInLibrary(
    String mangaId,
    bool inLibrary, {
    List<int>? categoryIds,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update(
        'manga',
        {
          'in_library': inLibrary ? 1 : 0,
          if (inLibrary) 'added_at': now,
        },
        where: 'id = ?',
        whereArgs: [mangaId],
      );

      if (inLibrary) {
        final targetCats =
            (categoryIds != null && categoryIds.isNotEmpty) ? categoryIds : [1];
        await txn.delete(
          'manga_categories',
          where: 'manga_id = ?',
          whereArgs: [mangaId],
        );
        for (final cid in targetCats) {
          await txn.insert(
            'manga_categories',
            {'manga_id': mangaId, 'category_id': cid},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      } else {
        await txn.delete(
          'manga_categories',
          where: 'manga_id = ?',
          whereArgs: [mangaId],
        );
      }
    });
  }

  // ==================== STATISTICS ====================

  /// Aggregated reading statistics for the Statistics page.
  Future<ReadingStats> getReadingStats({int genreLimit = 10}) async {
    final db = await database;

    final statusRows = await db.rawQuery('''
      SELECT status, COUNT(*) AS cnt FROM manga
      WHERE in_library = 1
      GROUP BY status
    ''');
    final statusCounts = <MangaStatus, int>{};
    var libraryCount = 0;
    for (final row in statusRows) {
      final st = MangaStatus.fromString(row['status'] as String?);
      final cnt = (row['cnt'] as num?)?.toInt() ?? 0;
      statusCounts[st] = (statusCounts[st] ?? 0) + cnt;
      libraryCount += cnt;
    }

    final perManga = await db.rawQuery('''
      SELECT
        m.id,
        COUNT(c.id) AS total,
        COALESCE(SUM(CASE WHEN c.is_read = 1 THEN 1 ELSE 0 END), 0) AS read_cnt
      FROM manga m
      LEFT JOIN chapters c ON c.manga_id = m.id
      WHERE m.in_library = 1
      GROUP BY m.id
    ''');
    var totalChapters = 0;
    var readChapters = 0;
    var started = 0;
    var finished = 0;
    for (final row in perManga) {
      final total = (row['total'] as num?)?.toInt() ?? 0;
      final read = (row['read_cnt'] as num?)?.toInt() ?? 0;
      totalChapters += total;
      readChapters += read;
      if (read > 0) started++;
      if (total > 0 && read >= total) finished++;
    }

    final dlRow = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM chapters WHERE is_downloaded = 1',
    );
    final historyRow = await db.rawQuery(
      'SELECT COUNT(DISTINCT manga_id) AS cnt FROM history',
    );

    final lastRows = await db.rawQuery('''
      SELECT h.read_at, m.id AS manga_id, m.title, c.name AS chapter_name
      FROM history h
      INNER JOIN manga m ON m.id = h.manga_id
      INNER JOIN chapters c ON c.id = h.chapter_id
      ORDER BY h.read_at DESC
      LIMIT 1
    ''');
    final lastRead = lastRows.isEmpty
        ? null
        : LastReadInfo(
            mangaId: lastRows.first['manga_id'] as String,
            mangaTitle: (lastRows.first['title'] ?? '').toString(),
            chapterName: (lastRows.first['chapter_name'] ?? '').toString(),
            readAt: (lastRows.first['read_at'] as num?)?.toInt() ?? 0,
          );

    final genreRows = await db.query(
      'manga',
      columns: ['genres_json'],
      where: 'in_library = 1',
    );
    final genreLists = genreRows.map((row) {
      try {
        final decoded = jsonDecode((row['genres_json'] ?? '[]').toString());
        if (decoded is List) return decoded.map((e) => e.toString()).toList();
      } catch (_) {
        // Malformed genre JSON: ignore this title's genres
      }
      return const <String>[];
    });

    return ReadingStats(
      libraryCount: libraryCount,
      statusCounts: statusCounts,
      totalChapters: totalChapters,
      readChapters: readChapters,
      startedManga: started,
      finishedManga: finished,
      downloadedChapters: (dlRow.first['cnt'] as num?)?.toInt() ?? 0,
      historyManga: (historyRow.first['cnt'] as num?)?.toInt() ?? 0,
      lastRead: lastRead,
      topGenres: ReadingStats.rankGenres(genreLists, limit: genreLimit),
    );
  }

  // ==================== BATCH LIBRARY ACTIONS ====================

  /// Replaces the categories of every manga in [mangaIds] in one transaction.
  Future<void> setCategoriesForMangas(
    List<String> mangaIds,
    List<int> categoryIds,
  ) async {
    if (mangaIds.isEmpty) return;
    final db = await database;
    final targetCats = categoryIds.isNotEmpty ? categoryIds : const [1];
    await db.transaction((txn) async {
      for (final mangaId in mangaIds) {
        await txn.delete(
          'manga_categories',
          where: 'manga_id = ?',
          whereArgs: [mangaId],
        );
        for (final cid in targetCats) {
          await txn.insert(
            'manga_categories',
            {'manga_id': mangaId, 'category_id': cid},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
    });
  }

  /// Marks every chapter of [mangaIds] as read/unread. Uses plain UPDATEs (no
  /// REPLACE) so reading history is never cascade-deleted. Returns the number
  /// of chapters changed.
  Future<int> markAllChaptersReadForMangas(
    List<String> mangaIds,
    bool isRead,
  ) async {
    if (mangaIds.isEmpty) return 0;
    final db = await database;
    var changed = 0;
    await db.transaction((txn) async {
      // Stay well below SQLite's bound-parameter limit
      for (var i = 0; i < mangaIds.length; i += 400) {
        final chunk = mangaIds.sublist(
          i,
          (i + 400).clamp(0, mangaIds.length),
        );
        final placeholders = List.filled(chunk.length, '?').join(',');
        changed += await txn.rawUpdate(
          'UPDATE chapters SET is_read = ?'
          '${isRead ? '' : ', last_page_read = 0'} '
          'WHERE manga_id IN ($placeholders) AND is_read != ?',
          [isRead ? 1 : 0, ...chunk, isRead ? 1 : 0],
        );
      }
    });
    return changed;
  }

  /// Removes several manga from the Library (chapters, progress & history are
  /// kept so re-adding later restores everything).
  Future<void> removeMangasFromLibrary(List<String> mangaIds) async {
    if (mangaIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final mangaId in mangaIds) {
        await txn.update(
          'manga',
          {'in_library': 0},
          where: 'id = ?',
          whereArgs: [mangaId],
        );
        await txn.delete(
          'manga_categories',
          where: 'manga_id = ?',
          whereArgs: [mangaId],
        );
      }
    });
  }

  Future<void> setMangaCategories(String mangaId, List<int> categoryIds) async {
    final db = await database;
    final targetCats = categoryIds.isEmpty ? [1] : categoryIds;
    await db.transaction((txn) async {
      await txn.delete(
        'manga_categories',
        where: 'manga_id = ?',
        whereArgs: [mangaId],
      );
      for (final cid in targetCats) {
        await txn.insert(
          'manga_categories',
          {'manga_id': mangaId, 'category_id': cid},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  Future<void> setMangaReaderModeOverride(
    String mangaId,
    ReaderMode? mode,
  ) async {
    final db = await database;
    await db.update(
      'manga',
      {'reader_mode_override': mode?.code},
      where: 'id = ?',
      whereArgs: [mangaId],
    );
  }

  // ==================== CHAPTERS ====================

  Future<List<Chapter>> upsertChapters(
    String mangaId,
    List<Chapter> fetchedChapters,
  ) async {
    final db = await database;
    final existingRows = await db.query(
      'chapters',
      where: 'manga_id = ?',
      whereArgs: [mangaId],
    );
    final existingMap = {
      for (final r in existingRows) r['id'] as String: Chapter.fromDbMap(r),
    };

    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      for (var i = 0; i < fetchedChapters.length; i++) {
        final incoming = fetchedChapters[i];
        final prev = existingMap[incoming.id];
        final merged = incoming.copyWith(
          sourceOrder: i,
          fetchedAt: prev != null && prev.fetchedAt > 0 ? prev.fetchedAt : now,
          isRead: prev?.isRead ?? incoming.isRead,
          isBookmarked: prev?.isBookmarked ?? incoming.isBookmarked,
          lastPageRead: prev?.lastPageRead ?? incoming.lastPageRead,
          totalPages:
              prev != null && prev.totalPages > 0 ? prev.totalPages : incoming.totalPages,
          isDownloaded: prev?.isDownloaded ?? incoming.isDownloaded,
          downloadPath: prev?.downloadPath ?? incoming.downloadPath,
        );

        await _upsertRow(
          txn,
          'chapters',
          merged.toDbMap(),
          conflictColumn: 'id',
        );
      }

      await txn.update(
        'manga',
        {'last_updated_at': now},
        where: 'id = ?',
        whereArgs: [mangaId],
      );
    });

    return getChaptersForManga(mangaId);
  }

  Future<List<Chapter>> getChaptersForManga(String mangaId) async {
    final db = await database;
    final rows = await db.query(
      'chapters',
      where: 'manga_id = ?',
      whereArgs: [mangaId],
      orderBy: 'source_order ASC, chapter_number DESC',
    );
    return rows.map(Chapter.fromDbMap).toList();
  }

  Future<Chapter?> getChapterById(String chapterId) async {
    final db = await database;
    final rows = await db.query(
      'chapters',
      where: 'id = ?',
      whereArgs: [chapterId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Chapter.fromDbMap(rows.first);
  }

  Future<void> updateChapterProgress({
    required String mangaId,
    required String chapterId,
    required int lastPageRead,
    required int totalPages,
    required bool markRead,
    required bool recordHistory,
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.update(
        'chapters',
        {
          'last_page_read': lastPageRead,
          'total_pages': totalPages,
          if (markRead) 'is_read': 1,
        },
        where: 'id = ?',
        whereArgs: [chapterId],
      );

      if (recordHistory) {
        await txn.update(
          'manga',
          {'last_read_at': now},
          where: 'id = ?',
          whereArgs: [mangaId],
        );

        await txn.insert(
          'history',
          {
            'manga_id': mangaId,
            'chapter_id': chapterId,
            'read_at': now,
            'last_page_read': lastPageRead,
            'total_pages': totalPages,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<void> markChaptersRead(List<String> chapterIds, bool isRead) async {
    if (chapterIds.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      for (final cid in chapterIds) {
        await txn.update(
          'chapters',
          {
            'is_read': isRead ? 1 : 0,
            if (!isRead) 'last_page_read': 0,
          },
          where: 'id = ?',
          whereArgs: [cid],
        );
      }
    });
  }

  Future<void> toggleChapterBookmark(String chapterId, bool isBookmarked) async {
    final db = await database;
    await db.update(
      'chapters',
      {'is_bookmarked': isBookmarked ? 1 : 0},
      where: 'id = ?',
      whereArgs: [chapterId],
    );
  }

  Future<void> updateChapterDownloadStatus({
    required String chapterId,
    required bool isDownloaded,
    required String downloadPath,
    int? totalPages,
  }) async {
    final db = await database;
    await db.update(
      'chapters',
      {
        'is_downloaded': isDownloaded ? 1 : 0,
        'download_path': downloadPath,
        'total_pages': ?totalPages,
      },
      where: 'id = ?',
      whereArgs: [chapterId],
    );
  }

  /// Returns distinct genres/tags already seen in cached manga for [sourceId].
  Future<List<String>> getKnownGenresForSource(String sourceId) async {
    final db = await database;
    final rows = await db.query(
      'manga',
      columns: ['genres'],
      where: 'source_id = ? AND genres != ""',
      whereArgs: [sourceId],
    );
    final seen = <String, String>{};
    for (final row in rows) {
      final raw = row['genres']?.toString() ?? '';
      if (raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final g in decoded) {
            final label = g.toString().trim();
            if (label.isEmpty) continue;
            seen.putIfAbsent(label.toLowerCase(), () => label);
          }
        }
      } catch (_) {
        for (final part in raw.split(',')) {
          final label = part.trim();
          if (label.isEmpty) continue;
          seen.putIfAbsent(label.toLowerCase(), () => label);
        }
      }
    }
    final out = seen.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  /// Returns all manga that currently have at least one downloaded chapter,
  /// grouped with their downloaded chapters for the Storage Manager.
  Future<List<({Manga manga, List<Chapter> chapters})>>
  getDownloadedChaptersByManga() async {
    final db = await database;
    final chRows = await db.query(
      'chapters',
      where: 'is_downloaded = 1 AND download_path != ""',
      orderBy: 'manga_id ASC, source_order ASC',
    );
    if (chRows.isEmpty) return const [];
    final grouped = <String, List<Chapter>>{};
    for (final row in chRows) {
      final ch = Chapter.fromDbMap(row);
      grouped.putIfAbsent(ch.mangaId, () => []).add(ch);
    }
    final mangaIds = grouped.keys.toList();
    final placeholders = List.filled(mangaIds.length, '?').join(',');
    final mangaRows = await db.query(
      'manga',
      where: 'id IN ($placeholders)',
      whereArgs: mangaIds,
    );
    final mangaById = {
      for (final row in mangaRows)
        row['id'].toString(): Manga.fromDbMap(row),
    };
    final out = <({Manga manga, List<Chapter> chapters})>[];
    for (final entry in grouped.entries) {
      final m = mangaById[entry.key];
      if (m != null) {
        out.add((manga: m, chapters: entry.value));
      }
    }
    out.sort(
      (a, b) => a.manga.title.toLowerCase().compareTo(
        b.manga.title.toLowerCase(),
      ),
    );
    return out;
  }

  // ==================== MIGRATION ====================

  Future<void> migrateManga({
    required Manga oldManga,
    required Manga newManga,
    required List<Chapter> newChapters,
  }) async {
    final db = await database;
    final oldChapters = await getChaptersForManga(oldManga.id);
    final maxReadChapterNumber = oldChapters
        .where((c) => c.isRead && c.chapterNumber >= 0)
        .fold<double>(-1, (prev, c) => c.chapterNumber > prev ? c.chapterNumber : prev);

    final oldCats = await db.query(
      'manga_categories',
      columns: ['category_id'],
      where: 'manga_id = ?',
      whereArgs: [oldManga.id],
    );
    final categoryIds =
        oldCats.map((e) => (e['category_id'] as num).toInt()).toList();

    final savedNew = await upsertManga(
      newManga.copyWith(
        inLibrary: true,
        addedAt: oldManga.addedAt > 0
            ? oldManga.addedAt
            : DateTime.now().millisecondsSinceEpoch,
        readerModeOverride: oldManga.readerModeOverride,
      ),
      preserveLibraryState: false,
    );

    await setMangaCategories(savedNew.id, categoryIds);

    final adjustedChapters = newChapters.map((c) {
      final shouldMarkRead =
          maxReadChapterNumber >= 0 && c.chapterNumber >= 0 && c.chapterNumber <= maxReadChapterNumber;
      return c.copyWith(isRead: shouldMarkRead);
    }).toList();

    await upsertChapters(savedNew.id, adjustedChapters);
    await setMangaInLibrary(oldManga.id, false);
  }

  // ==================== UPDATES & HISTORY ====================

  Future<List<UpdateEntry>> getRecentUpdates({int limit = 120}) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        c.id AS ch_id,
        c.manga_id AS ch_manga_id,
        c.url AS ch_url,
        c.name AS ch_name,
        c.chapter_number AS ch_number,
        c.scanlator AS ch_scanlator,
        c.uploaded_at AS ch_uploaded_at,
        c.fetched_at AS ch_fetched_at,
        c.is_read AS ch_is_read,
        c.is_bookmarked AS ch_is_bookmarked,
        c.last_page_read AS ch_last_page_read,
        c.total_pages AS ch_total_pages,
        c.is_downloaded AS ch_is_downloaded,
        c.download_path AS ch_download_path,
        c.source_order AS ch_source_order,
        m.*
      FROM chapters c
      INNER JOIN manga m ON m.id = c.manga_id
      WHERE m.in_library = 1
      ORDER BY
        CASE WHEN c.uploaded_at > 0 THEN c.uploaded_at ELSE c.fetched_at END DESC,
        c.chapter_number DESC
      LIMIT ?
    ''', [limit]);

    return rows.map((row) {
      final manga = Manga.fromDbMap(row);
      final chapter = Chapter(
        id: row['ch_id'] as String,
        mangaId: row['ch_manga_id'] as String,
        url: row['ch_url'] as String,
        name: row['ch_name'] as String,
        chapterNumber: (row['ch_number'] as num?)?.toDouble() ?? -1,
        scanlator: (row['ch_scanlator'] as String?) ?? '',
        uploadedAt: (row['ch_uploaded_at'] as num?)?.toInt() ?? 0,
        fetchedAt: (row['ch_fetched_at'] as num?)?.toInt() ?? 0,
        isRead: (row['ch_is_read'] as num?)?.toInt() == 1,
        isBookmarked: (row['ch_is_bookmarked'] as num?)?.toInt() == 1,
        lastPageRead: (row['ch_last_page_read'] as num?)?.toInt() ?? 0,
        totalPages: (row['ch_total_pages'] as num?)?.toInt() ?? 0,
        isDownloaded: (row['ch_is_downloaded'] as num?)?.toInt() == 1,
        downloadPath: (row['ch_download_path'] as String?) ?? '',
        sourceOrder: (row['ch_source_order'] as num?)?.toInt() ?? 0,
      );
      return UpdateEntry(manga: manga, chapter: chapter);
    }).toList();
  }

  Future<List<HistoryEntry>> getHistoryEntries({int limit = 150}) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        h.id AS hist_id,
        h.read_at AS hist_read_at,
        h.last_page_read AS hist_last_page_read,
        h.total_pages AS hist_total_pages,
        c.id AS ch_id,
        c.manga_id AS ch_manga_id,
        c.url AS ch_url,
        c.name AS ch_name,
        c.chapter_number AS ch_number,
        c.scanlator AS ch_scanlator,
        c.uploaded_at AS ch_uploaded_at,
        c.fetched_at AS ch_fetched_at,
        c.is_read AS ch_is_read,
        c.is_bookmarked AS ch_is_bookmarked,
        c.last_page_read AS ch_last_page_read,
        c.total_pages AS ch_total_pages,
        c.is_downloaded AS ch_is_downloaded,
        c.download_path AS ch_download_path,
        c.source_order AS ch_source_order,
        m.*
      FROM history h
      INNER JOIN chapters c ON c.id = h.chapter_id
      INNER JOIN manga m ON m.id = h.manga_id
      ORDER BY h.read_at DESC
      LIMIT ?
    ''', [limit]);

    return rows.map((row) {
      final manga = Manga.fromDbMap(row);
      final chapter = Chapter(
        id: row['ch_id'] as String,
        mangaId: row['ch_manga_id'] as String,
        url: row['ch_url'] as String,
        name: row['ch_name'] as String,
        chapterNumber: (row['ch_number'] as num?)?.toDouble() ?? -1,
        scanlator: (row['ch_scanlator'] as String?) ?? '',
        uploadedAt: (row['ch_uploaded_at'] as num?)?.toInt() ?? 0,
        fetchedAt: (row['ch_fetched_at'] as num?)?.toInt() ?? 0,
        isRead: (row['ch_is_read'] as num?)?.toInt() == 1,
        isBookmarked: (row['ch_is_bookmarked'] as num?)?.toInt() == 1,
        lastPageRead: (row['ch_last_page_read'] as num?)?.toInt() ?? 0,
        totalPages: (row['ch_total_pages'] as num?)?.toInt() ?? 0,
        isDownloaded: (row['ch_is_downloaded'] as num?)?.toInt() == 1,
        downloadPath: (row['ch_download_path'] as String?) ?? '',
        sourceOrder: (row['ch_source_order'] as num?)?.toInt() ?? 0,
      );
      return HistoryEntry(
        id: (row['hist_id'] as num).toInt(),
        manga: manga,
        chapter: chapter,
        readAt: (row['hist_read_at'] as num).toInt(),
        lastPageRead: (row['hist_last_page_read'] as num?)?.toInt() ?? 0,
        totalPages: (row['hist_total_pages'] as num?)?.toInt() ?? 0,
      );
    }).toList();
  }

  Future<void> deleteHistoryEntry(int historyId) async {
    final db = await database;
    await db.delete('history', where: 'id = ?', whereArgs: [historyId]);
  }

  Future<void> clearHistory() async {
    final db = await database;
    await db.delete('history');
  }

  // ==================== EXTENSIONS & REPOS ====================

  Future<List<ExtensionRepo>> getExtensionRepos() async {
    final db = await database;
    final rows = await db.query('extension_repos', orderBy: 'is_builtin DESC, id ASC');
    return rows.map(ExtensionRepo.fromDbMap).toList();
  }

  Future<int> addExtensionRepo(String name, String url) async {
    final db = await database;
    final trimmedUrl = url.trim();
    final existing = await db.query(
      'extension_repos',
      where: 'LOWER(url) = LOWER(?)',
      whereArgs: [trimmedUrl],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      throw FormatException(
        tr(
          'Repositori ini sudah terdaftar.',
          'This repository is already added.',
        ),
      );
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return db.insert(
      'extension_repos',
      {
        'name': name.trim().isEmpty ? 'Custom Repo' : name.trim(),
        'url': trimmedUrl,
        'added_at': now,
        'last_fetched_at': 0,
        'is_builtin': 0,
      },
    );
  }

  Future<void> deleteExtensionRepo(int id) async {
    final db = await database;
    await db.delete(
      'extension_repos',
      where: 'id = ? AND is_builtin = 0',
      whereArgs: [id],
    );
  }

  Future<void> markRepoFetched(String url, {String? name}) async {
    final db = await database;
    await db.update(
      'extension_repos',
      {
        'last_fetched_at': DateTime.now().millisecondsSinceEpoch,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      },
      where: 'url = ?',
      whereArgs: [url],
    );
  }

  Future<List<InstalledExtension>> getInstalledExtensions() async {
    final db = await database;
    final rows = await db.query(
      'installed_extensions',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(InstalledExtension.fromDbMap).toList();
  }

  Future<void> upsertInstalledExtension(InstalledExtension ext) async {
    final db = await database;
    await db.insert(
      'installed_extensions',
      ext.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> setExtensionEnabled(String id, bool enabled) async {
    final db = await database;
    await db.update(
      'installed_extensions',
      {'is_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> uninstallExtension(String id) async {
    final db = await database;
    await db.delete('installed_extensions', where: 'id = ?', whereArgs: [id]);
  }

  // ==================== CUSTOM TAGS (LOCAL / LAB) ====================

  Future<List<CustomTag>> getCustomTags() async {
    final db = await database;
    final rows = await db.query('custom_tags', orderBy: 'name COLLATE NOCASE ASC');
    return rows.map(CustomTag.fromDbMap).toList();
  }

  Future<CustomTag> upsertCustomTag(CustomTag tag) async {
    final db = await database;
    final trimmedName = tag.name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError('Custom tag name cannot be empty');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = {
      'name': trimmedName,
      'color_value': tag.colorValue,
      'keywords_json': jsonEncode(tag.keywords),
      'ai_prompt': tag.aiPrompt.trim(),
      'created_at': tag.createdAt > 0 ? tag.createdAt : now,
    };

    if (tag.id > 0) {
      final updated = await db.update(
        'custom_tags',
        payload,
        where: 'id = ?',
        whereArgs: [tag.id],
      );
      if (updated > 0) {
        return tag.copyWith(
          name: trimmedName,
          aiPrompt: tag.aiPrompt.trim(),
          createdAt: payload['created_at'] as int,
        );
      }
    }

    final existing = await db.query(
      'custom_tags',
      where: 'LOWER(name) = LOWER(?)',
      whereArgs: [trimmedName],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final existingId = (existing.first['id'] as num).toInt();
      await db.update(
        'custom_tags',
        payload,
        where: 'id = ?',
        whereArgs: [existingId],
      );
      return tag.copyWith(
        id: existingId,
        name: trimmedName,
        aiPrompt: tag.aiPrompt.trim(),
        createdAt: payload['created_at'] as int,
      );
    }

    final insertedId = await db.insert('custom_tags', payload);
    return tag.copyWith(
      id: insertedId,
      name: trimmedName,
      aiPrompt: tag.aiPrompt.trim(),
      createdAt: payload['created_at'] as int,
    );
  }

  Future<void> deleteCustomTag(int tagId) async {
    final db = await database;
    await db.delete('custom_tags', where: 'id = ?', whereArgs: [tagId]);
  }

  Future<Set<int>> getCustomTagIdsForManga(String mangaId) async {
    final db = await database;
    final rows = await db.query(
      'manga_custom_tags',
      columns: ['tag_id'],
      where: 'manga_id = ?',
      whereArgs: [mangaId],
    );
    return rows.map((r) => (r['tag_id'] as num).toInt()).toSet();
  }

  Future<Map<String, Set<int>>> getAllMangaCustomTagMap() async {
    final db = await database;
    final rows = await db.query(
      'manga_custom_tags',
      columns: ['manga_id', 'tag_id'],
    );
    final map = <String, Set<int>>{};
    for (final row in rows) {
      final mid = (row['manga_id'] ?? '').toString();
      final tid = (row['tag_id'] as num?)?.toInt();
      if (mid.isNotEmpty && tid != null) {
        map.putIfAbsent(mid, () => <int>{}).add(tid);
      }
    }
    return map;
  }

  Future<void> setCustomTagsForManga(
    String mangaId,
    Set<int> tagIds, {
    String assignedBy = 'manual',
  }) async {
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      await txn.delete(
        'manga_custom_tags',
        where: 'manga_id = ?',
        whereArgs: [mangaId],
      );
      for (final tagId in tagIds) {
        await txn.insert(
          'manga_custom_tags',
          {
            'manga_id': mangaId,
            'tag_id': tagId,
            'assigned_by': assignedBy,
            'note': '',
            'assigned_at': now,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    });
  }

  Future<int> addCustomTagsToManga(
    String mangaId,
    Map<int, String> tagIdToReason, {
    required String assignedBy,
  }) async {
    if (tagIdToReason.isEmpty) return 0;
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    var added = 0;
    await db.transaction((txn) async {
      for (final entry in tagIdToReason.entries) {
        final existing = await txn.query(
          'manga_custom_tags',
          columns: ['tag_id'],
          where: 'manga_id = ? AND tag_id = ?',
          whereArgs: [mangaId, entry.key],
          limit: 1,
        );
        if (existing.isEmpty) {
          await txn.insert(
            'manga_custom_tags',
            {
              'manga_id': mangaId,
              'tag_id': entry.key,
              'assigned_by': assignedBy,
              'note': entry.value,
              'assigned_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          added++;
        } else if (entry.value.isNotEmpty) {
          await txn.update(
            'manga_custom_tags',
            {'note': entry.value, 'assigned_at': now},
            where: 'manga_id = ? AND tag_id = ?',
            whereArgs: [mangaId, entry.key],
          );
        }
      }
    });
    return added;
  }

  Future<void> applyCustomTagsToMangas(
    List<String> mangaIds, {
    Set<int> addTagIds = const {},
    Set<int> removeTagIds = const {},
  }) async {
    if (mangaIds.isEmpty || (addTagIds.isEmpty && removeTagIds.isEmpty)) return;
    final db = await database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      for (final mangaId in mangaIds) {
        for (final tid in removeTagIds) {
          await txn.delete(
            'manga_custom_tags',
            where: 'manga_id = ? AND tag_id = ?',
            whereArgs: [mangaId, tid],
          );
        }
        for (final tid in addTagIds) {
          await txn.insert(
            'manga_custom_tags',
            {
              'manga_id': mangaId,
              'tag_id': tid,
              'assigned_by': 'manual',
              'note': '',
              'assigned_at': now,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
    });
  }

  // ==================== BACKUP & RESTORE ====================

  static const Set<String> _sensitiveSettingKeys = {
    'app_lock_enabled',
    'app_lock_pin_hash',
    'suwayomi_server_url',
    'download_path',
    'local_source_path',
    'sync_folder_path',
    'secret_lab_enabled',
    'ai_vision_base_url',
    'ai_vision_api_key',
    'ai_vision_model',
  };

  static const Map<String, Set<String>> _allowedBackupColumns = {
    'categories': {'id', 'name', 'sort_order', 'is_default'},
    'custom_tags': {
      'id',
      'name',
      'color_value',
      'keywords_json',
      'ai_prompt',
      'created_at',
    },
    'manga_custom_tags': {
      'manga_id',
      'tag_id',
      'assigned_by',
      'note',
      'assigned_at',
    },
    'extension_repos': {'id', 'name', 'url', 'added_at', 'last_fetched_at', 'is_builtin'},
    'installed_extensions': {
      'id',
      'name',
      'version',
      'lang',
      'engine',
      'base_url',
      'icon_url',
      'nsfw',
      'description',
      'definition_json',
      'repo_url',
      'is_enabled',
      'installed_at',
    },
    'manga': {
      'id',
      'source_id',
      'url',
      'title',
      'original_title',
      'author',
      'artist',
      'description',
      'genres_json',
      'status',
      'rating',
      'thumbnail_url',
      'in_library',
      'added_at',
      'last_updated_at',
      'last_read_at',
      'reader_mode_override',
    },
    'manga_categories': {'manga_id', 'category_id'},
    'chapters': {
      'id',
      'manga_id',
      'url',
      'name',
      'chapter_number',
      'scanlator',
      'uploaded_at',
      'fetched_at',
      'is_read',
      'is_bookmarked',
      'last_page_read',
      'total_pages',
      'is_downloaded',
      'download_path',
      'source_order',
    },
    'history': {'id', 'manga_id', 'chapter_id', 'read_at', 'last_page_read', 'total_pages'},
    'app_settings': {'key', 'value'},
  };

  Future<Map<String, dynamic>> exportBackupData() async {
    final db = await database;
    final allSettings = await db.query('app_settings');
    final safeSettings = allSettings
        .where((row) => !_sensitiveSettingKeys.contains(row['key']))
        .toList();

    final rawChapters = await db.rawQuery('''
      SELECT c.* FROM chapters c
      INNER JOIN manga m ON m.id = c.manga_id
      WHERE m.in_library = 1
    ''');
    // Strip device-local filesystem paths from portable backups
    final safeChapters = rawChapters
        .map((row) => {...row, 'is_downloaded': 0, 'download_path': ''})
        .toList();

    return {
      'schemaVersion': 1,
      'app': AppConstants.appName,
      'exportedAt': DateTime.now().toIso8601String(),
      'categories': await db.query('categories'),
      'custom_tags': await db.query('custom_tags'),
      'manga': await db.query('manga', where: 'in_library = 1'),
      'manga_categories': await db.query('manga_categories'),
      'manga_custom_tags': await db.rawQuery('''
        SELECT mct.* FROM manga_custom_tags mct
        INNER JOIN manga m ON m.id = mct.manga_id
        WHERE m.in_library = 1
      '''),
      'chapters': safeChapters,
      'history': await db.query('history'),
      'extension_repos': await db.query('extension_repos'),
      'installed_extensions': await db.query('installed_extensions'),
      'app_settings': safeSettings,
    };
  }

  Future<void> importBackupData(Map<String, dynamic> data) async {
    final db = await database;
    await db.transaction((txn) async {
      Future<void> restoreTable(
        String table,
        List<dynamic>? rows, {
        String? upsertConflictColumn,
        Map<String, Object?>? Function(Map<String, Object?> row)? sanitizeRow,
      }) async {
        if (rows == null) return;
        final allowedCols = _allowedBackupColumns[table];
        if (allowedCols == null) return;

        for (final item in rows) {
          if (item is! Map) continue;
          // Strictly filter columns against allowlist to prevent SQL injection via JSON keys
          final filtered = <String, Object?>{};
          for (final entry in item.entries) {
            final col = entry.key.toString();
            if (!allowedCols.contains(col)) continue;
            final val = entry.value;
            if (val == null || val is num || val is String) {
              filtered[col] = val;
            }
          }
          if (filtered.isEmpty) continue;

          final cleanRow = sanitizeRow != null ? sanitizeRow(filtered) : filtered;
          if (cleanRow == null || cleanRow.isEmpty) continue;

          if (table == 'categories') {
            // Avoid DELETE+INSERT replace that would CASCADE delete manga_categories
            final catId = cleanRow['id'];
            final catName = cleanRow['name']?.toString();
            if (catId != null) {
              final existingById = await txn.query(
                'categories',
                columns: ['id'],
                where: 'id = ?',
                whereArgs: [catId],
                limit: 1,
              );
              if (existingById.isNotEmpty) {
                final updateMap = Map<String, Object?>.from(cleanRow)..remove('id');
                if (catName != null) {
                  final nameConflict = await txn.query(
                    'categories',
                    columns: ['id'],
                    where: 'name = ? AND id != ?',
                    whereArgs: [catName, catId],
                    limit: 1,
                  );
                  if (nameConflict.isNotEmpty) {
                    updateMap.remove('name');
                  }
                }
                if (updateMap.isNotEmpty) {
                  await txn.update(
                    'categories',
                    updateMap,
                    where: 'id = ?',
                    whereArgs: [catId],
                  );
                }
                continue;
              }
            }
            if (catName != null) {
              final existingByName = await txn.query(
                'categories',
                columns: ['id'],
                where: 'name = ?',
                whereArgs: [catName],
                limit: 1,
              );
              if (existingByName.isNotEmpty) {
                final updateMap = Map<String, Object?>.from(cleanRow)
                  ..remove('id')
                  ..remove('name');
                if (updateMap.isNotEmpty) {
                  await txn.update(
                    'categories',
                    updateMap,
                    where: 'name = ?',
                    whereArgs: [catName],
                  );
                }
                continue;
              }
            }
            await txn.insert(
              'categories',
              cleanRow,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            continue;
          }

          if (upsertConflictColumn != null &&
              cleanRow.containsKey(upsertConflictColumn)) {
            await _upsertRow(
              txn,
              table,
              cleanRow,
              conflictColumn: upsertConflictColumn,
            );
          } else {
            await txn.insert(
              table,
              cleanRow,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      await restoreTable('categories', data['categories'] as List?);
      // Restore custom_tags safely without triggering UNIQUE(name) failures or
      // CASCADE deletes on manga_custom_tags, mapping old backup tag IDs to
      // live tag IDs so manga_custom_tags links always stay valid.
      final remappedTagIds = <int, int>{};
      final rawCustomTags = data['custom_tags'] as List?;
      if (rawCustomTags != null) {
        for (final item in rawCustomTags) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final backupId = (item['id'] as num?)?.toInt();
          final colorVal = (item['color_value'] as num?)?.toInt() ??
              CustomTag.defaultColorValue;
          final kwJson = (item['keywords_json'] ?? '[]').toString();
          final aiPrompt = (item['ai_prompt'] ?? '').toString();
          final createdAt = (item['created_at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch;
          final payload = <String, Object?>{
            'name': name,
            'color_value': colorVal,
            'keywords_json': kwJson,
            'ai_prompt': aiPrompt,
            'created_at': createdAt,
          };

          final byName = await txn.query(
            'custom_tags',
            columns: ['id'],
            where: 'LOWER(name) = LOWER(?)',
            whereArgs: [name],
            limit: 1,
          );
          if (byName.isNotEmpty) {
            final liveId = (byName.first['id'] as num).toInt();
            await txn.update(
              'custom_tags',
              payload,
              where: 'id = ?',
              whereArgs: [liveId],
            );
            if (backupId != null) remappedTagIds[backupId] = liveId;
          } else {
            final rowToInsert = Map<String, Object?>.from(payload);
            if (backupId != null) {
              final byId = await txn.query(
                'custom_tags',
                columns: ['id'],
                where: 'id = ?',
                whereArgs: [backupId],
                limit: 1,
              );
              if (byId.isEmpty) {
                rowToInsert['id'] = backupId;
              }
            }
            final liveId = await txn.insert(
              'custom_tags',
              rowToInsert,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            if (backupId != null && liveId > 0) {
              remappedTagIds[backupId] = liveId;
            }
          }
        }
      }
      await restoreTable(
        'extension_repos',
        data['extension_repos'] as List?,
        upsertConflictColumn: 'url',
        sanitizeRow: (row) {
          final url = (row['url'] ?? '').toString().trim();
          final lower = url.toLowerCase();
          if (!(lower.startsWith('https://') ||
              lower.startsWith('http://') ||
              lower.startsWith('asset://'))) {
            return null;
          }
          row.remove('id');
          return row;
        },
      );
      await restoreTable(
        'installed_extensions',
        data['installed_extensions'] as List?,
        upsertConflictColumn: 'id',
        sanitizeRow: (row) {
          final base = (row['base_url'] ?? '').toString().trim();
          if (base.isNotEmpty && SecurityGuard.safeLaunchableHttpUri(base) == null) {
            row['base_url'] = '';
          }
          return row;
        },
      );
      await restoreTable(
        'manga',
        data['manga'] as List?,
        upsertConflictColumn: 'id',
      );
      await restoreTable('manga_categories', data['manga_categories'] as List?);
      final rawMangaTags = data['manga_custom_tags'] as List?;
      if (rawMangaTags != null) {
        for (final item in rawMangaTags) {
          if (item is! Map) continue;
          final mangaId = (item['manga_id'] ?? '').toString().trim();
          final rawTagId = (item['tag_id'] as num?)?.toInt();
          if (mangaId.isEmpty || rawTagId == null) continue;
          final liveTagId = remappedTagIds[rawTagId] ?? rawTagId;
          try {
            await txn.insert(
              'manga_custom_tags',
              {
                'manga_id': mangaId,
                'tag_id': liveTagId,
                'assigned_by': (item['assigned_by'] ?? 'manual').toString(),
                'note': (item['note'] ?? '').toString(),
                'assigned_at': (item['assigned_at'] as num?)?.toInt() ?? 0,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          } catch (_) {
            // Skip orphan rows if manga or tag doesn't exist.
          }
        }
      }
      await restoreTable(
        'chapters',
        data['chapters'] as List?,
        upsertConflictColumn: 'id',
        sanitizeRow: (row) {
          // NEVER trust download_path from imported backups — prevents arbitrary directory deletion!
          row['is_downloaded'] = 0;
          row['download_path'] = '';
          return row;
        },
      );
      await restoreTable(
        'history',
        data['history'] as List?,
        upsertConflictColumn: 'chapter_id',
        sanitizeRow: (row) {
          row.remove('id');
          return row;
        },
      );
      await restoreTable(
        'app_settings',
        data['app_settings'] as List?,
        sanitizeRow: (row) {
          final key = (row['key'] ?? '').toString();
          if (_sensitiveSettingKeys.contains(key)) return null;
          return row;
        },
      );
    });
  }
}
