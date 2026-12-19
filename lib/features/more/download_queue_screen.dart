import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/download_task.dart';
import '../../providers/app_providers.dart';

class DownloadQueueScreen extends ConsumerWidget {
  const DownloadQueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queueAsync = ref.watch(downloadQueueProvider);
    final service = ref.read(downloadServiceProvider);
    final state = queueAsync.value ?? service.state;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Antrean Unduhan'),
        actions: [
          if (state.tasks.isNotEmpty) ...[
            IconButton(
              tooltip: state.isPaused ? 'Lanjutkan Semua' : 'Jeda Semua',
              icon: Icon(state.isPaused ? Icons.play_arrow : Icons.pause),
              onPressed: state.isPaused ? service.resumeAll : service.pauseAll,
            ),
            IconButton(
              tooltip: 'Bersihkan yang selesai/gagal',
              icon: const Icon(Icons.cleaning_services_outlined),
              onPressed: service.clearFinished,
            ),
          ],
        ],
      ),
      body: state.tasks.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.download_done_rounded, size: 56),
                  SizedBox(height: 12),
                  Text('Antrean unduhan kosong'),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 24),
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
                          tooltip: 'Coba lagi',
                          icon: const Icon(Icons.refresh),
                          onPressed: () => service.retryTask(task.chapterId),
                        ),
                      if (task.status != DownloadStatus.completed)
                        IconButton(
                          tooltip: 'Batalkan',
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
        return 'Dalam antrean';
      case DownloadStatus.downloading:
        return task.totalPages > 0
            ? '${task.downloadedPages}/${task.totalPages} hal'
            : 'Mengambil daftar halaman...';
      case DownloadStatus.paused:
        return 'Dijeda';
      case DownloadStatus.completed:
        return 'Selesai (${task.totalPages} hal)';
      case DownloadStatus.failed:
        return 'Gagal';
      case DownloadStatus.cancelled:
        return 'Dibatalkan';
    }
  }
}
