import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../core/database/app_database.dart';
import '../models/chapter.dart';
import '../models/enums.dart';
import '../models/manga.dart';

/// Parsed representation of a Mihon / Tachiyomi `.tachibk` / `.proto.gz` backup.
class TachibkBackup {
  const TachibkBackup({
    this.manga = const [],
    this.categories = const [],
    this.sources = const {},
  });

  final List<TachibkManga> manga;
  final List<TachibkCategory> categories;

  /// Map of numeric Mihon source ID -> source display name.
  final Map<int, String> sources;
}

class TachibkCategory {
  const TachibkCategory({
    required this.name,
    required this.order,
  });

  final String name;
  final int order;
}

class TachibkChapter {
  const TachibkChapter({
    required this.url,
    required this.name,
    this.scanlator = '',
    this.read = false,
    this.bookmark = false,
    this.lastPageRead = 0,
    this.dateFetch = 0,
    this.dateUpload = 0,
    this.chapterNumber = -1,
    this.sourceOrder = 0,
  });

  final String url;
  final String name;
  final String scanlator;
  final bool read;
  final bool bookmark;
  final int lastPageRead;
  final int dateFetch;
  final int dateUpload;
  final double chapterNumber;
  final int sourceOrder;
}

class TachibkHistory {
  const TachibkHistory({
    required this.chapterUrl,
    required this.lastReadMs,
  });

  final String chapterUrl;
  final int lastReadMs;
}

class TachibkManga {
  const TachibkManga({
    required this.sourceId,
    required this.url,
    required this.title,
    this.artist = '',
    this.author = '',
    this.description = '',
    this.genres = const [],
    this.status = 0,
    this.thumbnailUrl = '',
    this.dateAdded = 0,
    this.chapters = const [],
    this.categoryOrders = const [],
    this.history = const [],
  });

  final int sourceId;
  final String url;
  final String title;
  final String artist;
  final String author;
  final String description;
  final List<String> genres;
  final int status;
  final String thumbnailUrl;
  final int dateAdded;
  final List<TachibkChapter> chapters;
  final List<int> categoryOrders;
  final List<TachibkHistory> history;
}

class TachibkImportResult {
  const TachibkImportResult({
    required this.mangaCount,
    required this.categoryCount,
    required this.chapterCount,
    required this.historyCount,
    required this.matchedSourceCount,
  });

  final int mangaCount;
  final int categoryCount;
  final int chapterCount;
  final int historyCount;
  final int matchedSourceCount;
}

/// Pure-Dart wire decoder for Tachiyomi / Mihon `.tachibk` (gzipped protobuf)
/// backup files.
class TachibkDecoder {
  TachibkDecoder._();

  static TachibkBackup decode(Uint8List rawBytes) {
    if (rawBytes.isEmpty) {
      throw const FormatException('File backup kosong.');
    }

    Uint8List protoBytes = rawBytes;
    if (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b) {
      try {
        final decoded = const GZipDecoder().decodeBytes(rawBytes);
        protoBytes = Uint8List.fromList(decoded);
      } catch (e) {
        throw FormatException('File .tachibk tidak valid atau rusak: $e');
      }
    }

    final reader = _ProtoReader(protoBytes);
    final mangas = <TachibkManga>[];
    final categories = <TachibkCategory>[];
    final sources = <int, String>{};

    while (!reader.isAtEnd) {
      final tag = reader.readVarint();
      final field = tag >> 3;
      final wireType = tag & 0x07;
      if (field == 0) {
        throw const FormatException('Struktur protobuf backup tidak valid.');
      }

      if (wireType == 2) {
        final slice = reader.readBytes();
        switch (field) {
          case 1:
            final m = _parseManga(slice);
            if (m != null) mangas.add(m);
          case 2:
            final c = _parseCategory(slice);
            if (c != null) categories.add(c);
          case 101:
            final s = _parseSource(slice);
            if (s != null) sources[s.$1] = s.$2;
          default:
            break;
        }
      } else {
        reader.skip(wireType);
      }
    }

    if (mangas.isEmpty && categories.isEmpty && sources.isEmpty) {
      throw const FormatException(
        'File tidak mengandung data koleksi Mihon/Tachiyomi yang dikenali.',
      );
    }

    return TachibkBackup(
      manga: mangas,
      categories: categories,
      sources: sources,
    );
  }

  static TachibkCategory? _parseCategory(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var name = '';
    var order = 0;
    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      if (field == 1 && wire == 2) {
        name = r.readString();
      } else if (field == 2 && wire == 0) {
        order = r.readVarint();
      } else {
        r.skip(wire);
      }
    }
    if (name.trim().isEmpty) return null;
    return TachibkCategory(name: name.trim(), order: order);
  }

  static (int, String)? _parseSource(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var name = '';
    var id = 0;
    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      if (field == 1 && wire == 2) {
        name = r.readString();
      } else if (field == 2 && wire == 0) {
        id = r.readVarint();
      } else {
        r.skip(wire);
      }
    }
    if (id == 0) return null;
    return (id, name);
  }

  static TachibkManga? _parseManga(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var sourceId = 0;
    var url = '';
    var title = '';
    var artist = '';
    var author = '';
    var description = '';
    final genres = <String>[];
    var status = 0;
    var thumbnailUrl = '';
    var dateAdded = 0;
    final chapters = <TachibkChapter>[];
    final categoryOrders = <int>[];
    final history = <TachibkHistory>[];

    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      switch (field) {
        case 1 when wire == 0:
          sourceId = r.readVarint();
        case 2 when wire == 2:
          url = r.readString();
        case 3 when wire == 2:
          title = r.readString();
        case 4 when wire == 2:
          artist = r.readString();
        case 5 when wire == 2:
          author = r.readString();
        case 6 when wire == 2:
          description = r.readString();
        case 7 when wire == 2:
          final g = r.readString().trim();
          if (g.isNotEmpty) genres.add(g);
        case 8 when wire == 0:
          status = r.readVarint();
        case 9 when wire == 2:
          thumbnailUrl = r.readString();
        case 13 when wire == 0:
          dateAdded = r.readVarint();
        case 16 when wire == 2:
          final ch = _parseChapter(r.readBytes());
          if (ch != null) chapters.add(ch);
        case 17 when wire == 0:
          categoryOrders.add(r.readVarint());
        case 17 when wire == 2:
          // Packed repeated int64 categories
          final packed = _ProtoReader(r.readBytes());
          while (!packed.isAtEnd) {
            categoryOrders.add(packed.readVarint());
          }
        case 100 when wire == 2:
          final h = _parseHistory(r.readBytes());
          if (h != null) history.add(h);
        case 101 when wire == 2:
          final bh = _parseBrokenHistory(r.readBytes());
          if (bh != null) history.add(bh);
        default:
          r.skip(wire);
      }
    }

    if (url.trim().isEmpty || title.trim().isEmpty) return null;
    return TachibkManga(
      sourceId: sourceId,
      url: url.trim(),
      title: title.trim(),
      artist: artist.trim(),
      author: author.trim(),
      description: description.trim(),
      genres: genres,
      status: status,
      thumbnailUrl: thumbnailUrl.trim(),
      dateAdded: dateAdded,
      chapters: chapters,
      categoryOrders: categoryOrders,
      history: history,
    );
  }

  static TachibkChapter? _parseChapter(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var url = '';
    var name = '';
    var scanlator = '';
    var read = false;
    var bookmark = false;
    var lastPageRead = 0;
    var dateFetch = 0;
    var dateUpload = 0;
    var chapterNumber = -1.0;
    var sourceOrder = 0;

    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      switch (field) {
        case 1 when wire == 2:
          url = r.readString();
        case 2 when wire == 2:
          name = r.readString();
        case 3 when wire == 2:
          scanlator = r.readString();
        case 4 when wire == 0:
          read = r.readVarint() != 0;
        case 5 when wire == 0:
          bookmark = r.readVarint() != 0;
        case 6 when wire == 0:
          lastPageRead = r.readVarint();
        case 7 when wire == 0:
          dateFetch = r.readVarint();
        case 8 when wire == 0:
          dateUpload = r.readVarint();
        case 9 when wire == 5:
          chapterNumber = r.readFloat32();
        case 10 when wire == 0:
          sourceOrder = r.readVarint();
        default:
          r.skip(wire);
      }
    }
    if (url.trim().isEmpty) return null;
    return TachibkChapter(
      url: url.trim(),
      name: name.trim().isEmpty ? url.trim() : name.trim(),
      scanlator: scanlator.trim(),
      read: read,
      bookmark: bookmark,
      lastPageRead: lastPageRead,
      dateFetch: dateFetch,
      dateUpload: dateUpload,
      chapterNumber: chapterNumber,
      sourceOrder: sourceOrder,
    );
  }

  static TachibkHistory? _parseHistory(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var url = '';
    var lastRead = 0;
    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      if (field == 1 && wire == 2) {
        url = r.readString();
      } else if (field == 2 && wire == 0) {
        lastRead = r.readVarint();
      } else {
        r.skip(wire);
      }
    }
    if (url.trim().isEmpty) return null;
    return TachibkHistory(chapterUrl: url.trim(), lastReadMs: lastRead);
  }

  static TachibkHistory? _parseBrokenHistory(Uint8List bytes) {
    final r = _ProtoReader(bytes);
    var url = '';
    var lastRead = 0;
    while (!r.isAtEnd) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x07;
      if (field == 0 && wire == 2) {
        url = r.readString();
      } else if (field == 1 && wire == 0) {
        lastRead = r.readVarint();
      } else {
        r.skip(wire);
      }
    }
    if (url.trim().isEmpty) return null;
    return TachibkHistory(chapterUrl: url.trim(), lastReadMs: lastRead);
  }
}

/// Imports a decoded Mihon / Tachiyomi backup into [AppDatabase] using safe
/// `_upsertRow`-backed database operations (preserving existing data).
class TachibkImporter {
  TachibkImporter._();

  static MangaStatus mapMihonStatus(int statusCode) {
    switch (statusCode) {
      case 1:
        return MangaStatus.ongoing;
      case 2:
      case 4:
        return MangaStatus.completed;
      case 5:
        return MangaStatus.cancelled;
      case 6:
        return MangaStatus.hiatus;
      default:
        return MangaStatus.unknown;
    }
  }

  static Future<TachibkImportResult> importBytes(
    Uint8List bytes, {
    required AppDatabase db,
  }) async {
    final backup = TachibkDecoder.decode(bytes);
    return importBackup(backup, db: db);
  }

  static Future<TachibkImportResult> importBackup(
    TachibkBackup backup, {
    required AppDatabase db,
  }) async {
    // 1. Build lookup from Mihon numeric source ID -> installed extension sourceId
    final installed = await db.getInstalledExtensions();
    final nativeSourceIdMap = <String, String>{};
    for (final ext in installed) {
      final nativeId = ext.manifest.config['nativeSourceId']?.toString().trim();
      if (nativeId != null && nativeId.isNotEmpty) {
        nativeSourceIdMap[nativeId] = ext.id;
      }
      final suwayomiId =
          ext.manifest.config['suwayomiSourceId']?.toString().trim();
      if (suwayomiId != null && suwayomiId.isNotEmpty) {
        nativeSourceIdMap.putIfAbsent(suwayomiId, () => ext.id);
      }
    }

    // 2. Ensure categories exist (reuse by name, create missing ones)
    final existingCats = await db.getCategories();
    final catByName = <String, int>{
      for (final c in existingCats) c.name.trim().toLowerCase(): c.id,
    };
    final orderToLocalCatId = <int, int>{};
    var createdCategories = 0;

    final sortedBackupCats = List<TachibkCategory>.from(backup.categories)
      ..sort((a, b) => a.order.compareTo(b.order));
    for (var i = 0; i < sortedBackupCats.length; i++) {
      final bc = sortedBackupCats[i];
      final key = bc.name.trim().toLowerCase();
      var localId = catByName[key];
      if (localId == null) {
        localId = await db.addCategory(bc.name.trim());
        catByName[key] = localId;
        createdCategories++;
      }
      final resolvedLocalId = localId;
      orderToLocalCatId[bc.order] = resolvedLocalId;
      // Mihon stores category references either by `order` or 0-based index
      orderToLocalCatId.putIfAbsent(i, () => resolvedLocalId);
    }

    // 3. Upsert library manga, chapters, category links, and reading history
    var importedManga = 0;
    var importedChapters = 0;
    var importedHistory = 0;
    final matchedSources = <String>{};

    for (final bm in backup.manga) {
      final rawSourceKey = bm.sourceId.toString();
      final mappedSourceId = nativeSourceIdMap[rawSourceKey];
      final sourceId = mappedSourceId ?? 'mihon.native.$rawSourceKey';
      if (mappedSourceId != null) {
        matchedSources.add(mappedSourceId);
      }

      final mangaId = Manga.buildId(sourceId, bm.url);
      final manga = Manga(
        id: mangaId,
        sourceId: sourceId,
        url: bm.url,
        title: bm.title,
        thumbnailUrl: bm.thumbnailUrl,
        author: bm.author,
        artist: bm.artist,
        description: bm.description,
        genres: bm.genres,
        status: mapMihonStatus(bm.status),
        inLibrary: true,
        addedAt: bm.dateAdded > 0
            ? bm.dateAdded
            : DateTime.now().millisecondsSinceEpoch,
      );
      await db.upsertManga(manga, preserveLibraryState: false);
      importedManga++;

      if (bm.categoryOrders.isNotEmpty) {
        final localCatIds = <int>{
          for (final order in bm.categoryOrders)
            if (orderToLocalCatId[order] != null) orderToLocalCatId[order]!,
        }.toList();
        if (localCatIds.isNotEmpty) {
          await db.setMangaCategories(mangaId, localCatIds);
        }
      }

      final chapterByUrl = <String, Chapter>{};
      if (bm.chapters.isNotEmpty) {
        final chapters = <Chapter>[];
        for (var idx = 0; idx < bm.chapters.length; idx++) {
          final bc = bm.chapters[idx];
          final chId = Chapter.buildId(mangaId, bc.url);
          final ch = Chapter(
            id: chId,
            mangaId: mangaId,
            url: bc.url,
            name: bc.name,
            chapterNumber: bc.chapterNumber,
            scanlator: bc.scanlator,
            uploadedAt: bc.dateUpload > 0 ? bc.dateUpload : 0,
            sourceOrder: bc.sourceOrder > 0 ? bc.sourceOrder : idx,
            isRead: bc.read,
            isBookmarked: bc.bookmark,
            lastPageRead: bc.lastPageRead,
          );
          chapterByUrl[bc.url] = ch;
          chapters.add(ch);
        }
        await db.upsertChapters(mangaId, chapters);
        final readIds = chapters.where((c) => c.isRead).map((c) => c.id).toList();
        if (readIds.isNotEmpty) {
          await db.markChaptersRead(readIds, true);
        }
        for (final ch in chapters) {
          if (ch.isBookmarked) {
            await db.toggleChapterBookmark(ch.id, true);
          }
          if (ch.lastPageRead > 0) {
            await db.updateChapterProgress(
              mangaId: mangaId,
              chapterId: ch.id,
              lastPageRead: ch.lastPageRead,
              totalPages: ch.lastPageRead + 1,
              markRead: ch.isRead,
              recordHistory: false,
            );
          }
        }
        importedChapters += chapters.length;
      }

      for (final hist in bm.history) {
        final ch = chapterByUrl[hist.chapterUrl];
        if (ch == null) continue;
        await db.updateChapterProgress(
          mangaId: mangaId,
          chapterId: ch.id,
          lastPageRead: ch.lastPageRead,
          totalPages: ch.lastPageRead + 1,
          markRead: ch.isRead,
          recordHistory: true,
        );
        importedHistory++;
      }
    }

    return TachibkImportResult(
      mangaCount: importedManga,
      categoryCount: createdCategories,
      chapterCount: importedChapters,
      historyCount: importedHistory,
      matchedSourceCount: matchedSources.length,
    );
  }
}

class _ProtoReader {
  _ProtoReader(this._bytes);

  final Uint8List _bytes;
  int _pos = 0;

  bool get isAtEnd => _pos >= _bytes.length;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (!isAtEnd) {
      final b = _bytes[_pos++];
      result |= (b & 0x7f) << shift;
      if ((b & 0x80) == 0) return result;
      shift += 7;
      if (shift > 63) {
        throw const FormatException('Varint overflow dalam file backup.');
      }
    }
    throw const FormatException('Akhir file tak terduga saat membaca varint.');
  }

  Uint8List readBytes() {
    final length = readVarint();
    if (length < 0 || _pos + length > _bytes.length) {
      throw const FormatException('Panjang field protobuf tidak valid.');
    }
    final slice = Uint8List.sublistView(_bytes, _pos, _pos + length);
    _pos += length;
    return slice;
  }

  String readString() => utf8.decode(readBytes(), allowMalformed: true);

  double readFloat32() {
    if (_pos + 4 > _bytes.length) {
      throw const FormatException('Akhir file tak terduga saat membaca float.');
    }
    final data = ByteData.sublistView(_bytes, _pos, _pos + 4);
    _pos += 4;
    return data.getFloat32(0, Endian.little);
  }

  void skip(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        _pos = (_pos + 8).clamp(0, _bytes.length);
      case 2:
        final len = readVarint();
        _pos = (_pos + len).clamp(0, _bytes.length);
      case 5:
        _pos = (_pos + 4).clamp(0, _bytes.length);
      default:
        throw FormatException('Wire type protobuf tidak dikenali: $wireType');
    }
  }
}
