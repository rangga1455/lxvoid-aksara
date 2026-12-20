import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../models/source_filter.dart';
import '../manga_source.dart';

/// Built-in Local Source for reading local folders, .cbz, and .zip comic archives
/// on both Android and Windows — including Mihon-compatible `details.json`.
class LocalSource extends MangaSource {
  LocalSource({this.customRootPath = ''});

  final String customRootPath;

  static const Set<String> _imageExts = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.avif',
    '.gif',
    '.bmp',
  };

  static const Set<String> _archiveExts = {'.cbz', '.zip'};

  @override
  String get id => AppConstants.localSourceId;

  @override
  String get name => 'Local Source';

  @override
  String get lang => 'local';

  @override
  String get baseUrl => '';

  @override
  bool get isLocal => true;

  @override
  bool get supportsLatest => true;

  @override
  bool get supportsFilters => true;

  Future<Directory> resolveRootDirectory() async {
    if (customRootPath.trim().isNotEmpty) {
      final dir = Directory(customRootPath.trim());
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }

    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'KomiFlow', 'local'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  @override
  Future<PagedMangaResult> fetchPopular(int page) async {
    if (page > 1) return const PagedMangaResult(items: [], hasNextPage: false);
    final items = await _scanAllLocalManga();
    items.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return PagedMangaResult(items: items, hasNextPage: false);
  }

  @override
  Future<PagedMangaResult> fetchLatest(int page) async {
    if (page > 1) return const PagedMangaResult(items: [], hasNextPage: false);
    final items = await _scanAllLocalManga();
    items.sort((a, b) => b.lastUpdatedAt.compareTo(a.lastUpdatedAt));
    return PagedMangaResult(items: items, hasNextPage: false);
  }

  @override
  Future<PagedMangaResult> search(String query, int page) async {
    if (page > 1) return const PagedMangaResult(items: [], hasNextPage: false);
    final q = query.trim().toLowerCase();
    final items = await _scanAllLocalManga();
    final filtered = q.isEmpty
        ? items
        : items
            .where(
              (m) =>
                  m.title.toLowerCase().contains(q) ||
                  m.author.toLowerCase().contains(q),
            )
            .toList();
    return PagedMangaResult(items: filtered, hasNextPage: false);
  }

  @override
  Future<List<SourceFilter>> getFilters({bool forceRefresh = false}) async {
    final items = await _scanAllLocalManga();
    final genreSet = <String>{};
    for (final m in items) {
      for (final g in m.genres) {
        final trimmed = g.trim();
        if (trimmed.isNotEmpty) genreSet.add(trimmed);
      }
    }
    final sortedGenres = genreSet.toList()..sort();

    return [
      SortSourceFilter(
        id: 'local.sort',
        name: 'Urutkan',
        values: const ['Judul (A-Z)', 'Terakhir Diubah'],
        defaultSelection: const SourceSortSelection(index: 0, ascending: true),
      ),
      SelectSourceFilter(
        id: 'local.status',
        name: 'Status',
        values: const ['Semua', 'Berjalan', 'Tamat', 'Hiatus'],
        defaultIndex: 0,
      ),
      if (sortedGenres.isNotEmpty)
        GroupSourceFilter(
          id: 'local.genres',
          name: 'Genre',
          filters: sortedGenres
              .map(
                (g) => TriStateSourceFilter(
                  id: g.toLowerCase(),
                  name: g,
                ),
              )
              .toList(),
        ),
    ];
  }

  @override
  Future<PagedMangaResult> searchWithFilters(
    String query,
    int page,
    List<SourceFilter> filters,
  ) async {
    if (page > 1) return const PagedMangaResult(items: [], hasNextPage: false);
    final q = query.trim().toLowerCase();
    var items = await _scanAllLocalManga();

    SourceSortSelection sortSel =
        const SourceSortSelection(index: 0, ascending: true);
    var statusIndex = 0;
    final includedGenres = <String>{};
    final excludedGenres = <String>{};

    for (final f in filters) {
      if (f is SortSourceFilter && f.selection != null) {
        sortSel = f.selection!;
      } else if (f is SelectSourceFilter && f.id == 'local.status') {
        statusIndex = f.selectedIndex;
      } else if (f is GroupSourceFilter && f.id == 'local.genres') {
        for (final t in f.filters.whereType<TriStateSourceFilter>()) {
          if (t.state == FilterTriState.include) {
            includedGenres.add(t.name.toLowerCase());
          } else if (t.state == FilterTriState.exclude) {
            excludedGenres.add(t.name.toLowerCase());
          }
        }
      }
    }

    items = items.where((m) {
      if (q.isNotEmpty &&
          !m.title.toLowerCase().contains(q) &&
          !m.author.toLowerCase().contains(q)) {
        return false;
      }
      if (statusIndex == 1 && m.status != MangaStatus.ongoing) return false;
      if (statusIndex == 2 && m.status != MangaStatus.completed) return false;
      if (statusIndex == 3 && m.status != MangaStatus.hiatus) return false;

      final mGenres = m.genres.map((g) => g.trim().toLowerCase()).toSet();
      if (includedGenres.isNotEmpty &&
          !includedGenres.every(mGenres.contains)) {
        return false;
      }
      if (excludedGenres.any(mGenres.contains)) return false;
      return true;
    }).toList();

    items.sort((a, b) {
      final cmp = sortSel.index == 1
          ? a.lastUpdatedAt.compareTo(b.lastUpdatedAt)
          : a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return sortSel.ascending ? cmp : -cmp;
    });

    return PagedMangaResult(items: items, hasNextPage: false);
  }

  Future<List<Manga>> _scanAllLocalManga() async {
    final root = await resolveRootDirectory();
    if (!await root.exists()) return const [];

    final entries = await root.list(followLinks: false).toList();
    final result = <Manga>[];

    for (final entity in entries) {
      if (entity is Directory) {
        final manga = await _readMangaFromDirectory(entity);
        result.add(manga);
      } else if (entity is File &&
          _archiveExts.contains(p.extension(entity.path).toLowerCase())) {
        final stat = await entity.stat();
        final title = p.basenameWithoutExtension(entity.path);
        result.add(
          Manga(
            id: Manga.buildId(id, entity.path),
            sourceId: id,
            url: entity.path,
            title: title,
            description: 'Arsip komik lokal (${p.basename(entity.path)})',
            status: MangaStatus.completed,
            lastUpdatedAt: stat.modified.millisecondsSinceEpoch,
          ),
        );
      }
    }

    return result;
  }

  Future<Manga> _readMangaFromDirectory(Directory dir) async {
    final stat = await dir.stat();
    String title = p.basename(dir.path);
    String author = '';
    String artist = '';
    String description = 'Komik lokal dari folder ${dir.path}';
    List<String> genres = const ['Local'];
    MangaStatus status = MangaStatus.unknown;
    String coverPath = '';

    // Mihon-compatible details.json
    final detailsFile = File(p.join(dir.path, 'details.json'));
    if (await detailsFile.exists()) {
      try {
        final parsed = jsonDecode(await detailsFile.readAsString());
        if (parsed is Map) {
          title = (parsed['title']?.toString().trim().isNotEmpty ?? false)
              ? parsed['title'].toString().trim()
              : title;
          author = parsed['author']?.toString().trim() ?? '';
          artist = parsed['artist']?.toString().trim() ?? '';
          description = parsed['description']?.toString().trim() ?? description;
          if (parsed['genre'] is List) {
            genres = (parsed['genre'] as List).map((e) => e.toString()).toList();
          } else if (parsed['genres'] is List) {
            genres =
                (parsed['genres'] as List).map((e) => e.toString()).toList();
          }
          status = MangaStatus.fromString(parsed['status']?.toString());
        }
      } catch (_) {}
    }

    // Look for cover.jpg / cover.png / cover.webp
    for (final ext in _imageExts) {
      final candidate = File(p.join(dir.path, 'cover$ext'));
      if (await candidate.exists()) {
        coverPath = candidate.path;
        break;
      }
    }

    // Fallback: first image inside directory
    if (coverPath.isEmpty) {
      final children = await dir.list(followLinks: false).toList();
      for (final c in children) {
        if (c is File && _isImageFile(c.path)) {
          coverPath = c.path;
          break;
        }
      }
    }

    return Manga(
      id: Manga.buildId(id, dir.path),
      sourceId: id,
      url: dir.path,
      title: title,
      author: author,
      artist: artist,
      description: description,
      genres: genres,
      status: status,
      thumbnailUrl: coverPath,
      lastUpdatedAt: stat.modified.millisecondsSinceEpoch,
    );
  }

  @override
  Future<Manga> fetchMangaDetails(Manga manga) async {
    final dir = Directory(manga.url);
    if (await dir.exists()) {
      final refreshed = await _readMangaFromDirectory(dir);
      return manga.copyWith(
        title: refreshed.title,
        author: refreshed.author,
        artist: refreshed.artist,
        description: refreshed.description,
        genres: refreshed.genres,
        status: refreshed.status,
        thumbnailUrl: refreshed.thumbnailUrl,
      );
    }
    return manga;
  }

  @override
  Future<List<Chapter>> fetchChapters(Manga manga) async {
    final targetPath = manga.url;
    final file = File(targetPath);
    if (await file.exists() &&
        _archiveExts.contains(p.extension(targetPath).toLowerCase())) {
      final stat = await file.stat();
      return [
        Chapter(
          id: Chapter.buildId(manga.id, targetPath),
          mangaId: manga.id,
          url: targetPath,
          name: p.basenameWithoutExtension(targetPath),
          chapterNumber: 1,
          scanlator: 'Local Archive',
          uploadedAt: stat.modified.millisecondsSinceEpoch,
          isDownloaded: true,
          downloadPath: targetPath,
        ),
      ];
    }

    final dir = Directory(targetPath);
    if (!await dir.exists()) return const [];

    final children = await dir.list(followLinks: false).toList();
    final chapters = <Chapter>[];
    final directImages = <File>[];
    final numRegex = RegExp(r'(\d+(?:\.\d+)?)');

    for (final child in children) {
      if (child is Directory) {
        final name = p.basename(child.path);
        final stat = await child.stat();
        final match = numRegex.firstMatch(name);
        final double numVal =
            match != null ? (double.tryParse(match.group(1)!) ?? -1.0) : -1.0;
        chapters.add(
          Chapter(
            id: Chapter.buildId(manga.id, child.path),
            mangaId: manga.id,
            url: child.path,
            name: name,
            chapterNumber: numVal,
            scanlator: 'Local Folder',
            uploadedAt: stat.modified.millisecondsSinceEpoch,
            isDownloaded: true,
            downloadPath: child.path,
          ),
        );
      } else if (child is File) {
        final ext = p.extension(child.path).toLowerCase();
        if (_archiveExts.contains(ext)) {
          final name = p.basenameWithoutExtension(child.path);
          final stat = await child.stat();
          final match = numRegex.firstMatch(name);
          final double numVal =
              match != null ? (double.tryParse(match.group(1)!) ?? -1.0) : -1.0;
          chapters.add(
            Chapter(
              id: Chapter.buildId(manga.id, child.path),
              mangaId: manga.id,
              url: child.path,
              name: name,
              chapterNumber: numVal,
              scanlator: 'Local CBZ/ZIP',
              uploadedAt: stat.modified.millisecondsSinceEpoch,
              isDownloaded: true,
              downloadPath: child.path,
            ),
          );
        } else if (_isImageFile(child.path) &&
            !p.basenameWithoutExtension(child.path).toLowerCase().startsWith('cover')) {
          directImages.add(child);
        }
      }
    }

    if (chapters.isEmpty && directImages.isNotEmpty) {
      chapters.add(
        Chapter(
          id: Chapter.buildId(manga.id, dir.path),
          mangaId: manga.id,
          url: dir.path,
          name: 'Chapter 1',
          chapterNumber: 1,
          scanlator: 'Local Folder',
          totalPages: directImages.length,
          isDownloaded: true,
          downloadPath: dir.path,
        ),
      );
    }

    chapters.sort((a, b) {
      if (a.chapterNumber >= 0 && b.chapterNumber >= 0) {
        return b.chapterNumber.compareTo(a.chapterNumber);
      }
      return b.name.toLowerCase().compareTo(a.name.toLowerCase());
    });
    return chapters;
  }

  @override
  Future<List<PageItem>> fetchChapterPages(Chapter chapter) async {
    return loadPagesFromLocalPath(chapter.url);
  }

  static const int _maxArchiveFileBytes = 250 * 1024 * 1024; // 250 MB
  static const int _maxDecompressedTotalBytes = 250 * 1024 * 1024; // 250 MB
  static const int _maxSingleImageBytes = 25 * 1024 * 1024; // 25 MB
  static const int _maxPagesPerArchive = 500;
  static const int _maxCachedArchives = 8;

  /// Loads pages from either a local folder of images or a `.cbz` / `.zip` archive,
  /// streaming decompression inside a background [Isolate] to avoid UI freezes
  /// and high RAM peaks while enforcing strict zip-bomb caps.
  static Future<List<PageItem>> loadPagesFromLocalPath(String path) async {
    final file = File(path);
    if (await file.exists() &&
        _archiveExts.contains(p.extension(path).toLowerCase())) {
      final stat = await file.stat();
      if (stat.size > _maxArchiveFileBytes) {
        throw const FileSystemException(
          'Ukuran file arsip melebihi batas aman (250 MB)',
        );
      }

      final cacheKey = sha256
          .convert(
            utf8.encode(
              '${file.absolute.path}|${stat.size}|${stat.modified.millisecondsSinceEpoch}',
            ),
          )
          .toString()
          .substring(0, 20);
      final cacheRootPath = p.join(
        Directory.systemTemp.path,
        'lxvoid_cbz_cache',
      );
      final cacheDirPath = p.join(cacheRootPath, cacheKey);

      final extractedPaths = await Isolate.run(
        () => _extractArchiveToCacheSync(
          archivePath: file.absolute.path,
          cacheRootPath: cacheRootPath,
          cacheDirPath: cacheDirPath,
        ),
      );

      return [
        for (var i = 0; i < extractedPaths.length; i++)
          PageItem(index: i, localFilePath: extractedPaths[i]),
      ];
    }

    final dir = Directory(path);
    if (await dir.exists()) {
      final files = (await dir.list(followLinks: false).toList())
          .whereType<File>()
          .where((f) => _isImageFile(f.path))
          .toList()
        ..sort((a, b) => _naturalCompare(p.basename(a.path), p.basename(b.path)));

      return [
        for (var i = 0; i < files.length; i++)
          PageItem(index: i, localFilePath: files[i].path),
      ];
    }

    return const [];
  }

  static List<String> _extractArchiveToCacheSync({
    required String archivePath,
    required String cacheRootPath,
    required String cacheDirPath,
  }) {
    final cacheDir = Directory(cacheDirPath);
    final marker = File(p.join(cacheDirPath, '.complete'));

    // Fast path: reuse previously extracted pages for the exact same archive revision
    if (cacheDir.existsSync() && marker.existsSync()) {
      final cachedFiles = cacheDir
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => _isImageFile(f.path))
          .toList()
        ..sort((a, b) => _naturalCompare(p.basename(a.path), p.basename(b.path)));
      if (cachedFiles.isNotEmpty) {
        try {
          marker.setLastModifiedSync(DateTime.now());
        } catch (_) {}
        return cachedFiles.map((f) => f.path).toList(growable: false);
      }
    }

    if (cacheDir.existsSync()) {
      try {
        cacheDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    cacheDir.createSync(recursive: true);

    final extractedPaths = <String>[];
    final input = InputFileStream(archivePath, bufferSize: 64 * 1024);
    try {
      final archive = ZipDecoder().decodeStream(input);
      final imageEntries = archive.files
          .where((f) => f.isFile && _isImageFile(f.name))
          .toList()
        ..sort((a, b) => _naturalCompare(a.name, b.name));

      var totalDecodedBytes = 0;

      for (var i = 0;
          i < imageEntries.length && extractedPaths.length < _maxPagesPerArchive;
          i++) {
        final entry = imageEntries[i];
        // Guard against zip-bombs before decompressing
        if (entry.size > _maxSingleImageBytes) continue;
        if (totalDecodedBytes + entry.size > _maxDecompressedTotalBytes) {
          break;
        }

        final rawExt = p.extension(entry.name).toLowerCase();
        final ext = _imageExts.contains(rawExt) ? rawExt : '.jpg';
        // Sequential safe filename eliminates any possibility of Zip Slip traversal
        final outPath = p.join(
          cacheDirPath,
          '${(extractedPaths.length + 1).toString().padLeft(4, '0')}$ext',
        );

        final output = OutputFileStream(outPath, bufferSize: 64 * 1024);
        try {
          entry.writeContent(output, freeMemory: true);
        } finally {
          output.closeSync();
        }

        final outFile = File(outPath);
        final writtenLen = outFile.existsSync() ? outFile.lengthSync() : 0;
        if (writtenLen <= 0 || writtenLen > _maxSingleImageBytes) {
          try {
            if (outFile.existsSync()) outFile.deleteSync();
          } catch (_) {}
          continue;
        }

        totalDecodedBytes += writtenLen;
        if (totalDecodedBytes > _maxDecompressedTotalBytes) {
          try {
            if (outFile.existsSync()) outFile.deleteSync();
          } catch (_) {}
          break;
        }

        extractedPaths.add(outPath);
      }

      if (extractedPaths.isNotEmpty) {
        marker.writeAsStringSync('${extractedPaths.length}');
      }
    } finally {
      input.closeSync();
    }

    _pruneOldArchiveCachesSync(cacheRootPath, keepDirPath: cacheDirPath);
    return extractedPaths;
  }

  static void _pruneOldArchiveCachesSync(
    String cacheRootPath, {
    required String keepDirPath,
  }) {
    try {
      final root = Directory(cacheRootPath);
      if (!root.existsSync()) return;
      final dirs = root
          .listSync(followLinks: false)
          .whereType<Directory>()
          .toList();
      if (dirs.length <= _maxCachedArchives) return;

      dirs.sort((a, b) {
        final aTime = a.statSync().modified;
        final bTime = b.statSync().modified;
        return bTime.compareTo(aTime);
      });

      for (var i = _maxCachedArchives; i < dirs.length; i++) {
        if (p.equals(dirs[i].path, keepDirPath)) continue;
        try {
          dirs[i].deleteSync(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static bool _isImageFile(String path) {
    final name = p.basename(path);
    if (name.startsWith('.') || name.startsWith('__MACOSX')) return false;
    return _imageExts.contains(p.extension(path).toLowerCase());
  }

  static int _naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final aParts = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final bParts = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < minLen; i++) {
      final an = int.tryParse(aParts[i]);
      final bn = int.tryParse(bParts[i]);
      if (an != null && bn != null) {
        final cmp = an.compareTo(bn);
        if (cmp != 0) return cmp;
      } else {
        final cmp = aParts[i].compareTo(bParts[i]);
        if (cmp != 0) return cmp;
      }
    }
    return aParts.length.compareTo(bParts.length);
  }
}
