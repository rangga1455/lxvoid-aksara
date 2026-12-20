import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/empty_state.dart';
import '../../models/download_task.dart';
import '../../providers/app_providers.dart';
import '../../core/l10n/app_language.dart';

class DownloadQueueScreen extends ConsumerWidget {
  const DownloadQueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueAsync = ref.watch(downloadQueueProvider);
    final service = ref.read(downloadServiceProvider);
    final state = queueAsync.value ?? service.state;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Antrean Unduhan', 'Download queue')),
        actions: [
          if (state.tasks.isNotEmpty) ...[
            IconButton(
              tooltip: state.isPaused ? tr('Lanjutkan Semua', 'Resume all') : tr('Jeda Semua', 'Pause all'),
              icon: Icon(state.isPaused ? Icons.play_arrow : Icons.pause),
              onPressed: state.isPaused ? service.resumeAll : service.pauseAll,
            ),
            IconButton(
              tooltip: tr('Bersihkan yang selesai/gagal', 'Clear finished/failed'),
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: service.clearFinished,
            ),
          ],
        ],
      ),
      body: state.tasks.isEmpty
          ? EmptyStateView(
              icon: Icons.download_done_rounded,
              title: tr('Antrean unduhan kosong', 'Download queue is empty'),
              message:
                  tr('Chapter yang kamu unduh dari halaman detail komik akan diproses di sini.', 'Chapters you download from a comic detail page are processed here.'),
            )
          : ListView.separated(
              padding: EdgeInsets.only(
                bottom: 24 + MediaQuery.paddingOf(context).bottom,
              ),
              itemCount: state.tasks.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final task = state.tasks[index];
                return ListTile(
                  title: Text(
                    task.mangaTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${task.chapterName} • ${_statusText(task)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (task.status == DownloadStatus.downloading ||
                          task.status == DownloadStatus.queued)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: LinearProgressIndicator(
                            value: task.totalPages > 0 ? task.progress : null,
                          ),
                        ),
                      if (task.errorMessage != null)
                        Text(
                          task.errorMessage!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (task.status == DownloadStatus.failed ||
                          task.status == DownloadStatus.paused)
                        IconButton(
                          tooltip: tr('Coba lagi', 'Retry'),
                          icon: const Icon(Icons.refresh),
                          onPressed: () => service.retryTask(task.chapterId),
                        ),
                      if (task.status != DownloadStatus.completed)
                        IconButton(
                          tooltip: tr('Batalkan', 'Cancel'),
                          icon: const Icon(Icons.close),
                          onPressed: () => service.cancelTask(task.chapterId),
                        )
                      else
                        Icon(
                          Icons.check_circle,
                          color: Theme.of(context).colorScheme.tertiary,
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  String _statusText(DownloadTask task) {
    switch (task.status) {
      case DownloadStatus.queued:
        return tr('Dalam antrean', 'Queued');
      case DownloadStatus.downloading:
        return task.totalPages > 0
            ? tr('${task.downloadedPages}/${task.totalPages} hal', '${task.downloadedPages}/${task.totalPages} pages')
            : tr('Mengambil daftar halaman...', 'Fetching page list...');
      case DownloadStatus.paused:
        return tr('Dijeda', 'Paused');
      case DownloadStatus.completed:
        return tr('Selesai (${task.totalPages} hal)', 'Done (${task.totalPages} pages)');
      case DownloadStatus.failed:
        return tr('Gagal', 'Failed');
      case DownloadStatus.cancelled:
        return tr('Dibatalkan', 'Cancelled');
    }
  }
}
