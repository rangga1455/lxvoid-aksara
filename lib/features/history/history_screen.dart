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
import '../../core/l10n/app_language.dart';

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
                decoration: InputDecoration(
                  hintText: tr('Cari riwayat baca...', 'Search reading history...'),
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: _onQueryChanged,
              )
            : Text(tr('Riwayat', 'History')),
        actions: [
          IconButton(
            tooltip: _searching ? tr('Tutup pencarian', 'Close search') : tr('Cari Riwayat', 'Search history'),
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
            tooltip: tr('Bersihkan Semua Riwayat', 'Clear all history'),
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () => _confirmClearHistory(context),
          ),
        ],
      ),
      body: historyAsync.when(
        loading: () => LoadingStateView(message: tr('Memuat riwayat...', 'Loading history...')),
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
                  ? tr('Belum ada riwayat baca', 'No reading history yet')
                  : tr('Tidak ditemukan di riwayat', 'Not found in history'),
              message: q.isEmpty
                  ? tr('Chapter yang baru kamu baca akan muncul otomatis di sini.', 'Chapters you read will show up here automatically.')
                  : tr('Coba kata kunci lain atau hapus pencarian.', 'Try another keyword or clear the search.'),
              action: q.isNotEmpty
                  ? FilledButton.tonal(
                      onPressed: () => setState(() {
                        _searching = false;
                        _query = '';
                      }),
                      child: Text(tr('Hapus Pencarian', 'Clear search')),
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
                      ? tr('Hal ${entry.lastPageRead + 1}/${entry.totalPages}', 'Page ${entry.lastPageRead + 1}/${entry.totalPages}')
                      : tr('Hal ${entry.lastPageRead + 1}', 'Page ${entry.lastPageRead + 1}');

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
                      tooltip: tr('Hapus dari riwayat', 'Remove from history'),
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
                      child: Text(tr('Lanjut', 'Continue')),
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
        title: Text(tr('Bersihkan Riwayat?', 'Clear history?')),
        content: Text(
          tr('Semua catatan riwayat baca akan dihapus. Status chapter di Koleksi tidak berubah.', 'All reading history will be deleted. Chapter status in your library stays the same.'),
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
