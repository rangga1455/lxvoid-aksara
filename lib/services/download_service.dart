import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/database/app_database.dart';
import '../core/l10n/app_language.dart';
import '../core/utils/formatters.dart';
import '../core/utils/security_guard.dart';
import '../extensions/engines/native_mihon_source.dart';
import '../extensions/engines/suwayomi_source.dart';
import '../extensions/manga_source.dart';
import '../models/chapter.dart';
import '../models/download_task.dart';
import '../models/manga.dart';
import 'http_service.dart';
import 'native_mihon_bridge_service.dart';
import 'suwayomi_bridge_service.dart';

class DownloadQueueState {
  const DownloadQueueState({
    this.tasks = const [],
    this.isPaused = false,
  });

  final List<DownloadTask> tasks;
  final bool isPaused;

  int get activeCount => tasks
      .where(
        (t) =>
            t.status == DownloadStatus.queued ||
            t.status == DownloadStatus.downloading,
      )
      .length;

  DownloadQueueState copyWith({
    List<DownloadTask>? tasks,
    bool? isPaused,
  }) {
    return DownloadQueueState(
      tasks: tasks ?? this.tasks,
      isPaused: isPaused ?? this.isPaused,
    );
  }
}

class DownloadService {
  DownloadService({
    AppDatabase? db,
    Dio? dio,
  })  : _db = db ?? AppDatabase.instance,
        _dio = dio ?? HttpService.instance.dio;

  final AppDatabase _db;
  final Dio _dio;

  final _controller = StreamController<DownloadQueueState>.broadcast();
  Stream<DownloadQueueState> get stream => _controller.stream;

  DownloadQueueState _state = const DownloadQueueState();
  DownloadQueueState get state => _state;

  final Map<String, MangaSource> _taskSources = {};
  final Map<String, Chapter> _taskChapters = {};
  CancelToken? _currentCancelToken;
  bool _isWorkerRunning = false;

  void _emit(DownloadQueueState next) {
    _state = next;
    if (!_controller.isClosed) {
      _controller.add(next);
    }
  }

  Future<Directory> resolveDownloadsRoot() async {
    final settings = await _db.loadSettings();
    if (settings.downloadPath.trim().isNotEmpty) {
      final dir = Directory(settings.downloadPath.trim());
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    }

    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'KomiFlow', 'downloads'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  void enqueueChapter({
    required Manga manga,
    required Chapter chapter,
    required MangaSource source,
  }) {
    if (chapter.isDownloaded || source.isLocal) return;
    final alreadyExists = _state.tasks.any(
      (t) =>
          t.chapterId == chapter.id &&
          (t.status == DownloadStatus.queued ||
              t.status == DownloadStatus.downloading),
    );
    if (alreadyExists) return;

    _taskSources[chapter.id] = source;
    _taskChapters[chapter.id] = chapter;

    final task = DownloadTask(
      chapterId: chapter.id,
      mangaId: manga.id,
      sourceId: manga.sourceId,
      mangaTitle: manga.title,
      chapterName: chapter.name,
      chapterUrl: chapter.url,
      status: DownloadStatus.queued,
    );

    final updated = [
      ..._state.tasks.where((t) => t.chapterId != chapter.id),
      task,
    ];
    _emit(_state.copyWith(tasks: updated));
    _pumpQueue();
  }

  void pauseAll() {
    _emit(_state.copyWith(isPaused: true));
    _currentCancelToken?.cancel('Paused by user');
  }

  void resumeAll() {
    final updated = _state.tasks.map((t) {
      if (t.status == DownloadStatus.paused) {
        return t.copyWith(status: DownloadStatus.queued, clearError: true);
      }
      return t;
    }).toList();
    _emit(_state.copyWith(isPaused: false, tasks: updated));
    _pumpQueue();
  }

  void cancelTask(String chapterId) {
    final target = _state.tasks.where((t) => t.chapterId == chapterId).firstOrNull;
    if (target != null && target.status == DownloadStatus.downloading) {
      _currentCancelToken?.cancel('Cancelled by user');
    }
    _taskSources.remove(chapterId);
    _taskChapters.remove(chapterId);
    final updated =
        _state.tasks.where((t) => t.chapterId != chapterId).toList();
    _emit(_state.copyWith(tasks: updated));
  }

  void retryTask(String chapterId) {
    final updated = _state.tasks.map((t) {
      if (t.chapterId == chapterId &&
          (t.status == DownloadStatus.failed ||
              t.status == DownloadStatus.paused ||
              t.status == DownloadStatus.cancelled)) {
        return t.copyWith(
          status: DownloadStatus.queued,
          downloadedPages: 0,
          clearError: true,
        );
      }
      return t;
    }).toList();
    _emit(_state.copyWith(tasks: updated, isPaused: false));
    _pumpQueue();
  }

  void clearFinished() {
    final updated = _state.tasks
        .where(
          (t) =>
              t.status == DownloadStatus.queued ||
              t.status == DownloadStatus.downloading ||
              t.status == DownloadStatus.paused,
        )
        .toList();
    _emit(_state.copyWith(tasks: updated));
  }

  Future<void> deleteDownloadedChapter(Chapter chapter) async {
    if (chapter.downloadPath.isNotEmpty) {
      final root = await resolveDownloadsRoot();
      // Security: strictly refuse to delete anything outside the downloads root
      if (SecurityGuard.isStrictlyInsideDirectory(
        chapter.downloadPath,
        root.path,
      )) {
        if (isCbzPath(chapter.downloadPath)) {
          // Packed chapter: delete only the single .cbz file
          final file = File(chapter.downloadPath);
          if (await file.exists()) {
            await file.delete();
          }
        } else {
          final dir = Directory(chapter.downloadPath);
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        }
      }
    }
    await _db.updateChapterDownloadStatus(
      chapterId: chapter.id,
      isDownloaded: false,
      downloadPath: '',
    );
  }

  Future<void> _pumpQueue() async {
    if (_isWorkerRunning || _state.isPaused) return;
    _isWorkerRunning = true;

    try {
      while (!_state.isPaused) {
        final next = _state.tasks
            .where((t) => t.status == DownloadStatus.queued)
            .firstOrNull;
        if (next == null) break;

        await _processTask(next);
      }
    } finally {
      _isWorkerRunning = false;
      _currentCancelToken = null;
    }
  }

  Future<void> _processTask(DownloadTask task) async {
    final source = _taskSources[task.chapterId];
    final chapter = _taskChapters[task.chapterId];
    if (source == null || chapter == null) {
      _updateTask(
        task.chapterId,
        (t) => t.copyWith(
          status: DownloadStatus.failed,
          errorMessage: tr('Sumber tidak tersedia', 'Source unavailable'),
        ),
      );
      return;
    }

    final cancelToken = CancelToken();
    _currentCancelToken = cancelToken;

    _updateTask(
      task.chapterId,
      (t) => t.copyWith(status: DownloadStatus.downloading, clearError: true),
    );

    try {
      final pages = await source.fetchChapterPages(chapter);
      if (pages.isEmpty) {
        throw Exception(
          tr(
            'Chapter tidak memiliki halaman gambar',
            'Chapter has no image pages',
          ),
        );
      }

      _updateTask(
        task.chapterId,
        (t) => t.copyWith(totalPages: pages.length, downloadedPages: 0),
      );

      final root = await resolveDownloadsRoot();
      final targetDir = Directory(
        p.join(
          root.path,
          Formatters.sanitizePathSegment(task.sourceId),
          buildScopedDirectoryName(task.mangaTitle, task.mangaId),
          buildScopedDirectoryName(task.chapterName, task.chapterId),
        ),
      );
      if (!SecurityGuard.isStrictlyInsideDirectory(targetDir.path, root.path)) {
        throw const SecurityException(
          'Path target unduhan keluar dari folder unduhan',
        );
      }
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      final allowOrigin = source is SuwayomiSource
          ? SuwayomiBridgeService.instance.serverUrl
          : source is NativeMihonSource
              ? NativeMihonBridgeService.instance.proxyOrigin
              : null;

      var downloadedCount = 0;
      for (var i = 0; i < pages.length; i++) {
        if (cancelToken.isCancelled) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: ''),
            reason: _state.isPaused ? 'Paused' : 'Cancelled',
          );
        }

        final page = pages[i];
        final imageUrl = page.imageUrl;

        if (page.isMemory && page.memoryBytes != null) {
          final fileName = '${(i + 1).toString().padLeft(4, '0')}.jpg';
          final outPath = p.join(targetDir.path, fileName);
          await File(outPath).writeAsBytes(page.memoryBytes!, flush: true);
        } else if (page.isLocal && page.localFilePath != null) {
          final srcFile = File(page.localFilePath!);
          if (!await srcFile.exists()) {
            throw Exception(
              'File lokal untuk halaman ${i + 1} tidak ditemukan',
            );
          }
          final ext = _guessImageExtension(page.localFilePath!);
          final fileName = '${(i + 1).toString().padLeft(4, '0')}$ext';
          final outPath = p.join(targetDir.path, fileName);
          await srcFile.copy(outPath);
        } else if (imageUrl != null && imageUrl.isNotEmpty) {
          final normalizedImageUrl =
              NativeMihonBridgeService.instance.normalizeProxyUrl(imageUrl);
          SecurityGuard.validateExternalExtensionUrl(
            normalizedImageUrl,
            allowExactOrigin: allowOrigin,
          );

          final ext = _guessImageExtension(normalizedImageUrl);
          final fileName = '${(i + 1).toString().padLeft(4, '0')}$ext';
          final outPath = p.join(targetDir.path, fileName);

          await _dio.download(
            normalizedImageUrl,
            outPath,
            cancelToken: cancelToken,
            options: Options(headers: page.headers),
          );

          final downloadedFile = File(outPath);
          if (!await downloadedFile.exists() ||
              await downloadedFile.length() == 0) {
            throw Exception('Halaman ${i + 1} gagal disimpan (file kosong)');
          }
        } else {
          throw Exception(
            'Halaman ${i + 1} tidak memiliki URL atau data gambar yang valid',
          );
        }

        downloadedCount++;
        _updateTask(
          task.chapterId,
          (t) => t.copyWith(
            downloadedPages: downloadedCount,
            totalPages: pages.length,
          ),
        );
      }

      if (downloadedCount != pages.length) {
        throw Exception(
          tr(
            'Unduhan tidak lengkap ($downloadedCount/${pages.length} halaman)',
            'Incomplete download ($downloadedCount/${pages.length} pages)',
          ),
        );
      }

      var finalPath = targetDir.path;
      final settings = await _db.loadSettings();
      if (settings.downloadAsCbz) {
        final cbzPath = '${targetDir.path}.cbz';
        if (!SecurityGuard.isStrictlyInsideDirectory(cbzPath, root.path)) {
          throw const SecurityException(
            'Path arsip .cbz keluar dari folder unduhan',
          );
        }
        await packDirectoryAsCbz(
          sourceDirPath: targetDir.path,
          cbzPath: cbzPath,
        );
        await targetDir.delete(recursive: true);
        finalPath = cbzPath;
      }

      await _db.updateChapterDownloadStatus(
        chapterId: task.chapterId,
        isDownloaded: true,
        downloadPath: finalPath,
        totalPages: downloadedCount,
      );

      _updateTask(
        task.chapterId,
        (t) => t.copyWith(
          status: DownloadStatus.completed,
          downloadedPages: downloadedCount,
          totalPages: pages.length,
        ),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        if (_state.isPaused) {
          _updateTask(
            task.chapterId,
            (t) => t.copyWith(status: DownloadStatus.paused),
          );
        }
      } else {
        _updateTask(
          task.chapterId,
          (t) => t.copyWith(
            status: DownloadStatus.failed,
            errorMessage: e.message ?? tr('Gagal mengunduh', 'Download failed'),
          ),
        );
      }
    } catch (e) {
      _updateTask(
        task.chapterId,
        (t) => t.copyWith(
          status: DownloadStatus.failed,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  static bool isCbzPath(String path) =>
      p.extension(path).toLowerCase() == '.cbz';

  /// Packs the downloaded page images of [sourceDirPath] into a `.cbz`
  /// (stored zip, images are already compressed) in a background isolate.
  /// Writes to a temp file first so a crash never leaves a half-written
  /// archive under the final name.
  static Future<void> packDirectoryAsCbz({
    required String sourceDirPath,
    required String cbzPath,
  }) {
    return Isolate.run(() {
      final files = Directory(sourceDirPath)
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) {
            final ext = p.extension(f.path).toLowerCase();
            return const {
              '.jpg',
              '.jpeg',
              '.png',
              '.webp',
              '.gif',
              '.avif',
              '.bmp',
            }.contains(ext);
          })
          .toList()
        ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));
      if (files.isEmpty) {
        throw const FileSystemException('Tidak ada halaman untuk dikemas');
      }

      final tmpPath = '$cbzPath.part';
      final encoder = ZipFileEncoder()
        ..create(tmpPath, level: ZipFileEncoder.store);
      try {
        for (final f in files) {
          encoder.addFileSync(f, p.basename(f.path));
        }
      } finally {
        encoder.closeSync();
      }
      final existing = File(cbzPath);
      if (existing.existsSync()) existing.deleteSync();
      File(tmpPath).renameSync(cbzPath);
    });
  }

  void _updateTask(
    String chapterId,
    DownloadTask Function(DownloadTask) transform,
  ) {
    final updated = _state.tasks
        .map((t) => t.chapterId == chapterId ? transform(t) : t)
        .toList();
    _emit(_state.copyWith(tasks: updated));
  }

  /// Builds a collision-free directory name combining the sanitized human label
  /// with an 8-character deterministic SHA-256 suffix derived from [uniqueId].
  static String buildScopedDirectoryName(String label, String uniqueId) {
    final safeLabel = Formatters.sanitizePathSegment(label);
    final shortHash = sha256
        .convert(utf8.encode(uniqueId))
        .toString()
        .substring(0, 8);
    return '${safeLabel}_$shortHash';
  }

  String _guessImageExtension(String url) {
    final pathOnly = Uri.tryParse(url)?.path ?? url;
    final ext = p.extension(pathOnly).toLowerCase();
    if (const {'.jpg', '.jpeg', '.png', '.webp', '.avif', '.gif'}
        .contains(ext)) {
      return ext;
    }
    return '.jpg';
  }

  void dispose() {
    _currentCancelToken?.cancel();
    _controller.close();
  }
}
