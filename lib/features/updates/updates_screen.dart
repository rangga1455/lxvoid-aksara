import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../core/widgets/empty_state.dart';
import '../../models/history_entry.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import '../reader/reader_screen.dart';
import '../../core/l10n/app_language.dart';

class UpdatesScreen extends ConsumerWidget {
  const UpdatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updatesAsync = ref.watch(updatesProvider);
    final updateProgress = ref.watch(libraryUpdateProvider);
    final registry = ref.watch(sourceRegistryProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Update', 'Updates')),
        actions: [
          IconButton(
            tooltip: tr('Periksa Chapter Baru', 'Check for new chapters'),
            icon: updateProgress.isRunning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            onPressed: updateProgress.isRunning
                ? null
                : () async {
                    final result = await ref
                        .read(libraryUpdateProvider.notifier)
                        .runUpdate();
                    if (!context.mounted) return;
                    showAppSnackBar(
                      context,
                      tr('Pembaruan selesai: ${result.newChaptersFound} chapter baru', 'Update done: ${result.newChaptersFound} new chapters'),
                    );
                  },
          ),
        ],
      ),
      body: updatesAsync.when(
        loading: () => LoadingStateView(message: tr('Memuat pembaruan...', 'Loading updates...')),
        error: (err, _) => ErrorStateView(
          error: err,
          onRetry: () => ref.invalidate(updatesProvider),
        ),
        data: (entries) {
          if (entries.isEmpty) {
            return EmptyStateView(
              icon: Icons.new_releases_outlined,
              title: tr('Belum ada pembaruan chapter', 'No chapter updates yet'),
              message:
                  tr('Tambahkan komik ke Koleksi lalu periksa pembaruan untuk melihat chapter terbaru.', 'Add comics to your library, then check for updates to see new chapters.'),
              action: FilledButton.tonalIcon(
                onPressed: updateProgress.isRunning
                    ? null
                    : () => ref.read(libraryUpdateProvider.notifier).runUpdate(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(tr('Periksa Sekarang', 'Check now')),
              ),
            );
          }

          final grouped = _groupByDate(entries);
          return RefreshIndicator(
            onRefresh: () async {
              await ref.read(libraryUpdateProvider.notifier).runUpdate();
            },
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 28),
                  itemCount: grouped.length,
                  itemBuilder: (context, index) {
                    final item = grouped[index];
                    if (item is String) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                        child: Text(
                          item,
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                color: Theme.of(context).colorScheme.primary,
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      );
                    }

                    final entry = item as UpdateEntry;
                    final source = registry.getById(entry.manga.sourceId);
                    final headers = source?.defaultHeaders ?? const {};
                    final isRead = entry.chapter.isRead;

                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      minVerticalPadding: 8,
                      leading: GestureDetector(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  MangaDetailScreen(manga: entry.manga),
                            ),
                          );
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 42,
                            height: 56,
                            child: MangaCoverImage(
                              thumbnailUrl: entry.manga.thumbnailUrl,
                              headers: headers,
                              memCacheWidth: 160,
                            ),
                          ),
                        ),
                      ),
                  title: Text(
                    entry.manga.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: isRead
                          ? Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.5)
                          : null,
                    ),
                  ),
                  subtitle: Text(
                    '${entry.chapter.name}'
                    '${entry.chapter.scanlator.isNotEmpty ? ' • ${entry.chapter.scanlator}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: entry.chapter.isDownloaded
                      ? Icon(
                          Icons.download_done_rounded,
                          color: Theme.of(context).colorScheme.tertiary,
                        )
                      : IconButton(
                          tooltip: tr('Unduh Chapter', 'Download chapter'),
                          icon: const Icon(Icons.download_outlined),
                          onPressed: source == null || source.isLocal
                              ? null
                              : () {
                                  ref
                                      .read(downloadServiceProvider)
                                      .enqueueChapter(
                                        manga: entry.manga,
                                        chapter: entry.chapter,
                                        source: source,
                                      );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        tr('Ditambahkan ke antrean unduhan: ${entry.chapter.name}', 'Added to download queue: ${entry.chapter.name}'),
                                      ),
                                    ),
                                  );
                                },
                        ),
                  onTap: () async {
                    final chapters = await ref
                        .read(databaseProvider)
                        .getChaptersForManga(entry.manga.id);
                    if (!context.mounted) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ReaderScreen(
                          manga: entry.manga,
                          chapters: chapters.isEmpty ? [entry.chapter] : chapters,
                          initialChapter: entry.chapter,
                        ),
                      ),
                    );
                    ref.invalidate(updatesProvider);
                    ref.invalidate(libraryProvider);
                    ref.invalidate(historyProvider);
                  },
                );
              },
            ),
              ),
            ),
          );
        },
      ),
    );
  }

  List<Object> _groupByDate(List<UpdateEntry> entries) {
    final result = <Object>[];
    String? lastHeader;
    for (final e in entries) {
      final ts =
          e.chapter.uploadedAt > 0 ? e.chapter.uploadedAt : e.chapter.fetchedAt;
      final header = Formatters.dateGroupHeader(ts);
      if (header != lastHeader) {
        result.add(header);
        lastHeader = header;
      }
      result.add(e);
    }
    return result;
  }
}
