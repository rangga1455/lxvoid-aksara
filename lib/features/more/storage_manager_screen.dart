import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_language.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/memory_manager.dart';
import '../../core/widgets/empty_state.dart';
import '../../models/chapter.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';

class _MangaStorageEntry {
  const _MangaStorageEntry({
    required this.manga,
    required this.chapters,
    required this.bytes,
  });

  final Manga manga;
  final List<Chapter> chapters;
  final int bytes;
}

class StorageManagerScreen extends ConsumerStatefulWidget {
  const StorageManagerScreen({super.key});

  @override
  ConsumerState<StorageManagerScreen> createState() =>
      _StorageManagerScreenState();
}

class _StorageManagerScreenState extends ConsumerState<StorageManagerScreen> {
  bool _loading = true;
  List<_MangaStorageEntry> _entries = const [];
  int _totalDownloadBytes = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<int> _measurePath(String rawPath) async {
    if (rawPath.trim().isEmpty) return 0;
    try {
      final type = await FileSystemEntity.type(rawPath);
      if (type == FileSystemEntityType.file) {
        return await File(rawPath).length();
      }
      if (type == FileSystemEntityType.directory) {
        var total = 0;
        await for (final entity in Directory(rawPath).list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            total += await entity.length();
          }
        }
        return total;
      }
    } catch (_) {}
    return 0;
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final grouped =
        await ref.read(databaseProvider).getDownloadedChaptersByManga();
    final entries = <_MangaStorageEntry>[];
    var totalBytes = 0;

    for (final group in grouped) {
      var mangaBytes = 0;
      for (final ch in group.chapters) {
        mangaBytes += await _measurePath(ch.downloadPath);
      }
      totalBytes += mangaBytes;
      entries.add(
        _MangaStorageEntry(
          manga: group.manga,
          chapters: group.chapters,
          bytes: mangaBytes,
        ),
      );
    }
    entries.sort((a, b) => b.bytes.compareTo(a.bytes));

    if (!mounted) return;
    setState(() {
      _entries = entries;
      _totalDownloadBytes = totalBytes;
      _loading = false;
    });
  }

  Future<void> _deleteDownloadsFor(_MangaStorageEntry entry) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Hapus Unduhan Komik?', 'Delete comic downloads?')),
        content: Text(
          tr(
            'Hapus ${entry.chapters.length} chapter terunduh dari "${entry.manga.title}" (${Formatters.formatBytes(entry.bytes)})? Komik tetap ada di koleksi.',
            'Delete ${entry.chapters.length} downloaded chapters of "${entry.manga.title}" (${Formatters.formatBytes(entry.bytes)})? The comic stays in your library.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Hapus', 'Delete')),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    final downloader = ref.read(downloadServiceProvider);
    for (final ch in entry.chapters) {
      await downloader.deleteDownloadedChapter(ch);
    }
    ref.invalidate(libraryProvider);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr(
            'Unduhan "${entry.manga.title}" telah dihapus',
            'Downloads for "${entry.manga.title}" deleted',
          ),
        ),
      ),
    );
  }

  Future<void> _clearImageCache() async {
    await MemoryManager.clearAllCaches();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr('Cache gambar berhasil dibersihkan', 'Image cache cleared'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final totalChapters =
        _entries.fold<int>(0, (sum, e) => sum + e.chapters.length);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Manajemen Penyimpanan', 'Storage manager')),
        actions: [
          IconButton(
            tooltip: tr('Muat ulang', 'Reload'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? LoadingStateView(
              message: tr('Menghitung ukuran penyimpanan...', 'Calculating storage usage...'),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                14,
                12,
                14,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Material(
                  color: cs.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.image_outlined,
                          color: cs.primary,
                        ),
                        title: Text(
                          tr('Cache Gambar (RAM & Disk)', 'Image cache (RAM & disk)'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          tr(
                            'RAM saat ini: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} gambar)',
                            'RAM now: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} images)',
                          ),
                        ),
                        trailing: FilledButton.tonal(
                          onPressed: _clearImageCache,
                          child: Text(tr('Bersihkan', 'Clear')),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: Icon(
                          Icons.download_done_rounded,
                          color: cs.tertiary,
                        ),
                        title: Text(
                          tr('Total Unduhan Offline', 'Total offline downloads'),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          tr(
                            '${_entries.length} komik • $totalChapters chapter',
                            '${_entries.length} comics • $totalChapters chapters',
                          ),
                        ),
                        trailing: Text(
                          Formatters.formatBytes(_totalDownloadBytes),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: cs.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    tr('Unduhan per Komik', 'Downloads by comic'),
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: cs.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                const SizedBox(height: 8),
                if (_entries.isEmpty)
                  EmptyStateView(
                    icon: Icons.folder_off_outlined,
                    title: tr('Belum ada unduhan offline', 'No offline downloads yet'),
                    message: tr(
                      'Chapter yang kamu unduh untuk dibaca offline akan tampil di sini supaya mudah dihapus per judul.',
                      'Chapters downloaded for offline reading will appear here so you can manage storage per title.',
                    ),
                  )
                else
                  Material(
                    color: cs.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < _entries.length; i++) ...[
                          if (i > 0) const Divider(height: 1, indent: 56),
                          ListTile(
                            leading: CircleAvatar(
                              backgroundColor: cs.primaryContainer,
                              foregroundColor: cs.onPrimaryContainer,
                              child: const Icon(Icons.menu_book_rounded, size: 18),
                            ),
                            title: Text(
                              _entries[i].manga.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              tr(
                                '${_entries[i].chapters.length} chapter • ${Formatters.formatBytes(_entries[i].bytes)}',
                                '${_entries[i].chapters.length} chapters • ${Formatters.formatBytes(_entries[i].bytes)}',
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: tr('Hapus unduhan komik ini', 'Delete downloads for this comic'),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: cs.error,
                              ),
                              onPressed: () => _deleteDownloadsFor(_entries[i]),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
