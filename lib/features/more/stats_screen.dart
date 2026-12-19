import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/formatters.dart';
import '../../models/enums.dart';
import '../../models/reading_stats.dart';
import '../../providers/app_providers.dart';

/// Reading statistics computed live from SQLite (Library, progress,
/// downloads, last read title and favourite genres).
class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(readingStatsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Statistik'),
        actions: [
          IconButton(
            tooltip: 'Muat ulang',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.invalidate(readingStatsProvider),
          ),
        ],
      ),
      body: statsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Gagal memuat statistik: $e')),
        data: (stats) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: RefreshIndicator(
              onRefresh: () async => ref.invalidate(readingStatsProvider),
              child: stats.libraryCount == 0 && stats.lastRead == null
                  ? _buildEmpty(context)
                  : _buildStats(context, stats),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 40),
        Icon(
          Icons.insights_rounded,
          size: 64,
          color: cs.onSurfaceVariant.withValues(alpha: 0.5),
        ),
        const SizedBox(height: 12),
        Text(
          'Belum ada data statistik',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'Tambahkan komik ke Library dan mulai membaca untuk melihat statistikmu.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildStats(BuildContext context, ReadingStats stats) {
    final cs = Theme.of(context).colorScheme;
    const statusOrder = [
      MangaStatus.ongoing,
      MangaStatus.completed,
      MangaStatus.hiatus,
      MangaStatus.cancelled,
      MangaStatus.unknown,
    ];
    final statusColors = {
      MangaStatus.ongoing: cs.primary,
      MangaStatus.completed: cs.tertiary,
      MangaStatus.hiatus: cs.secondary,
      MangaStatus.cancelled: cs.error,
      MangaStatus.unknown: cs.outline,
    };
    final maxGenre = stats.topGenres.isEmpty ? 1 : stats.topGenres.first.count;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // ==================== OVERVIEW TILES ====================
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 560 ? 4 : 2;
            final tileWidth = (constraints.maxWidth - (cols - 1) * 10) / cols;
            final tiles = [
              _StatTile(
                icon: Icons.collections_bookmark_outlined,
                label: 'Di Library',
                value: '${stats.libraryCount}',
              ),
              _StatTile(
                icon: Icons.menu_book_rounded,
                label: 'Chapter Dibaca',
                value: '${stats.readChapters}',
              ),
              _StatTile(
                icon: Icons.pie_chart_outline_rounded,
                label: 'Selesai',
                value: '${stats.readPercent}%',
              ),
              _StatTile(
                icon: Icons.download_done_rounded,
                label: 'Terunduh',
                value: '${stats.downloadedChapters}',
              ),
            ];
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final t in tiles) SizedBox(width: tileWidth, child: t),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // ==================== READING PROGRESS ====================
        _SectionCard(
          title: 'Progres Baca',
          icon: Icons.trending_up_rounded,
          children: [
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: stats.readFraction,
                      minHeight: 12,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${stats.readPercent}%',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${stats.readChapters} dari ${stats.totalChapters} chapter di Library sudah dibaca',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 4),
            Text(
              '${stats.startedManga} judul sudah dimulai • '
              '${stats.finishedManga} judul selesai dibaca • '
              '${stats.historyManga} judul di riwayat',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ],
        ),

        // ==================== STATUS ====================
        _SectionCard(
          title: 'Status Komik di Library',
          icon: Icons.flag_outlined,
          children: [
            for (final st in statusOrder)
              if (stats.countFor(st) > 0 || st != MangaStatus.unknown)
                _BarRow(
                  label: st == MangaStatus.ongoing ? 'Berjalan' : st.label,
                  count: stats.countFor(st),
                  fraction: stats.libraryCount == 0
                      ? 0
                      : stats.countFor(st) / stats.libraryCount,
                  color: statusColors[st]!,
                ),
          ],
        ),

        // ==================== LAST READ ====================
        if (stats.lastRead != null)
          _SectionCard(
            title: 'Terakhir Dibaca',
            icon: Icons.history_rounded,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: cs.primaryContainer,
                  child: Icon(
                    Icons.auto_stories_rounded,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                title: Text(
                  stats.lastRead!.mangaTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '${stats.lastRead!.chapterName} • '
                  '${Formatters.relativeTime(stats.lastRead!.readAt)}',
                ),
              ),
            ],
          ),

        // ==================== GENRES ====================
        _SectionCard(
          title: 'Genre & Tag Favorit',
          icon: Icons.local_offer_outlined,
          children: [
            if (stats.topGenres.isEmpty)
              Text(
                'Belum ada data genre. Buka halaman detail komik agar metadatanya tersimpan.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              )
            else
              for (final g in stats.topGenres)
                _BarRow(
                  label: g.name,
                  count: g.count,
                  fraction: g.count / maxGenre,
                  color: cs.primary,
                ),
          ],
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: cs.primary, size: 22),
            const SizedBox(height: 10),
            Text(
              value,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(
              label,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: cs.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Labelled horizontal bar: `label ███████░░░ count`.
class _BarRow extends StatelessWidget {
  const _BarRow({
    required this.label,
    required this.count,
    required this.fraction,
    required this.color,
  });

  final String label;
  final int count;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 10,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: cs.surfaceContainerHighest),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fraction.clamp(0.0, 1.0),
                      child: ColoredBox(color: color),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            width: 40,
            child: Text(
              '$count',
              textAlign: TextAlign.end,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
