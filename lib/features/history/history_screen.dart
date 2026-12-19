import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/debouncer.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/empty_state.dart';
import '../../models/history_entry.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import '../reader/reader_screen.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final Debouncer _searchDebouncer = Debouncer();
  bool _searching = false;
  String _query = '';

  @override
  void dispose() {
    _searchDebouncer.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    if (value.isEmpty) {
      _searchDebouncer.cancel();
      if (_query.isNotEmpty) setState(() => _query = '');
      return;
    }
    _searchDebouncer.run(() {
      if (mounted && _query != value) {
        setState(() => _query = value);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(historyProvider);
    final registry = ref.watch(sourceRegistryProvider);

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Cari riwayat baca...',
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: _onQueryChanged,
              )
            : const Text('History'),
        actions: [
          IconButton(
            tooltip: _searching ? 'Tutup pencarian' : 'Cari Riwayat',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              _searchDebouncer.cancel();
              setState(() {
                _searching = !_searching;
                if (!_searching) _query = '';
              });
            },
          ),
          IconButton(
            tooltip: 'Bersihkan Semua Riwayat',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => _confirmClearHistory(context),
          ),
        ],
      ),
      body: historyAsync.when(
        loading: () => const LoadingStateView(message: 'Memuat riwayat...'),
        error: (err, _) => ErrorStateView(
          error: err,
          onRetry: () => ref.invalidate(historyProvider),
        ),
        data: (entries) {
          final q = _query.trim().toLowerCase();
          final filtered = q.isEmpty
              ? entries
              : entries
                  .where(
                    (e) =>
                        e.manga.title.toLowerCase().contains(q) ||
                        e.chapter.name.toLowerCase().contains(q),
                  )
                  .toList();

          if (filtered.isEmpty) {
            return EmptyStateView(
              icon: q.isEmpty ? Icons.history_rounded : Icons.search_off_rounded,
              title: q.isEmpty
                  ? 'Belum ada riwayat baca'
                  : 'Tidak ditemukan di riwayat',
              message: q.isEmpty
                  ? 'Chapter yang baru kamu baca akan muncul otomatis di sini.'
                  : 'Coba kata kunci lain atau hapus pencarian.',
              action: q.isNotEmpty
                  ? FilledButton.tonal(
                      onPressed: () => setState(() {
                        _searching = false;
                        _query = '';
                      }),
                      child: const Text('Hapus Pencarian'),
                    )
                  : null,
            );
          }

          final grouped = _groupByDate(filtered);
          return Align(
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

                  final entry = item as HistoryEntry;
                  final headers =
                      registry.getById(entry.manga.sourceId)?.defaultHeaders ??
                          const {};
                  final pageLabel = entry.totalPages > 0
                      ? 'Hal ${entry.lastPageRead + 1}/${entry.totalPages}'
                      : 'Hal ${entry.lastPageRead + 1}';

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
                          height: 58,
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
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${entry.chapter.name} • $pageLabel • ${Formatters.relativeTime(entry.readAt)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Hapus dari riwayat',
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () async {
                        await ref
                            .read(databaseProvider)
                            .deleteHistoryEntry(entry.id);
                        ref.invalidate(historyProvider);
                      },
                    ),
                    FilledButton.tonal(
                      onPressed: () => _resumeReading(entry),
                      child: const Text('Lanjut'),
                    ),
                  ],
                ),
                onTap: () => _resumeReading(entry),
              );
            },
          ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _resumeReading(HistoryEntry entry) async {
    final chapters =
        await ref.read(databaseProvider).getChaptersForManga(entry.manga.id);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          manga: entry.manga,
          chapters: chapters.isEmpty ? [entry.chapter] : chapters,
          initialChapter: entry.chapter,
          initialPage: entry.lastPageRead,
        ),
      ),
    );
    ref.invalidate(historyProvider);
    ref.invalidate(libraryProvider);
  }

  Future<void> _confirmClearHistory(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Bersihkan Riwayat?'),
        content: const Text(
          'Semua catatan riwayat baca akan dihapus. Status chapter di Library tidak berubah.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(databaseProvider).clearHistory();
      ref.invalidate(historyProvider);
    }
  }

  List<Object> _groupByDate(List<HistoryEntry> entries) {
    final result = <Object>[];
    String? lastHeader;
    for (final e in entries) {
      final header = Formatters.dateGroupHeader(e.readAt);
      if (header != lastHeader) {
        result.add(header);
        lastHeader = header;
      }
      result.add(e);
    }
    return result;
  }
}
