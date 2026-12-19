import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../library/widgets/manga_card.dart';

class MigrateTab extends ConsumerWidget {
  const MigrateTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final libraryAsync = ref.watch(libraryProvider);
    final registry = ref.watch(sourceRegistryProvider);

    return libraryAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('Error: $err')),
      data: (library) {
        if (library.isEmpty) {
          final cs = Theme.of(context).colorScheme;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.swap_horiz_rounded,
                      size: 56,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.5),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Belum ada komik untuk dimigrasi',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tambahkan komik ke Library terlebih dahulu agar kamu bisa memindahkan judul antar source sambil mempertahankan progress baca.',
                      style: TextStyle(color: cs.onSurfaceVariant),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final grouped = <String, List<Manga>>{};
        for (final m in library) {
          grouped.putIfAbsent(m.sourceId, () => []).add(m);
        }

        final sourceIds = grouped.keys.toList();
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 28),
              itemCount: sourceIds.length,
              itemBuilder: (context, index) {
                final sid = sourceIds[index];
                final list = grouped[sid]!;
                final sourceName = registry.getById(sid)?.name ?? sid;

                return Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ExpansionTile(
                    shape: const Border(),
                    collapsedShape: const Border(),
                    leading: const Icon(Icons.swap_horiz_rounded),
                    title: Text(
                      sourceName,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text('${list.length} komik di Library'),
                    children: list.map((manga) {
                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 38,
                            height: 54,
                            child: MangaCoverImage(
                              thumbnailUrl: manga.thumbnailUrl,
                              memCacheWidth: 120,
                            ),
                          ),
                        ),
                        title: Text(
                          manga.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${manga.totalChapters} chapter'),
                        trailing: FilledButton.tonal(
                          onPressed: () =>
                              _openMigrateDialog(context, ref, manga),
                          child: const Text('Migrasi'),
                        ),
                      );
                    }).toList(),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  void _openMigrateDialog(BuildContext context, WidgetRef ref, Manga oldManga) {
    final targetSources = ref
        .read(sourceRegistryProvider)
        .allSources
        .where((s) => s.id != oldManga.sourceId)
        .toList();

    if (targetSources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pasang minimal 1 extension lain untuk memindahkan sumber komik ini.',
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _MigrateSearchSheet(oldManga: oldManga),
    );
  }
}

class _MigrateSearchSheet extends ConsumerStatefulWidget {
  const _MigrateSearchSheet({required this.oldManga});

  final Manga oldManga;

  @override
  ConsumerState<_MigrateSearchSheet> createState() => _MigrateSearchSheetState();
}

class _MigrateSearchSheetState extends ConsumerState<_MigrateSearchSheet> {
  final _queryCtrl = TextEditingController();
  bool _loading = false;
  bool _migrating = false;
  List<Manga> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _queryCtrl.text = widget.oldManga.title;
    _searchAll();
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchAll() async {
    setState(() => _loading = true);
    final targets = ref
        .read(sourceRegistryProvider)
        .allSources
        .where((s) => s.id != widget.oldManga.sourceId)
        .toList();

    final found = <Manga>[];
    await Future.wait(
      targets.map((s) async {
        try {
          final res = await s.search(_queryCtrl.text.trim(), 1);
          found.addAll(res.items.take(5));
        } catch (_) {}
      }),
    );

    if (!mounted) return;
    setState(() {
      _candidates = found;
      _loading = false;
    });
  }

  Future<void> _performMigrate(Manga target) async {
    setState(() => _migrating = true);
    try {
      final source = ref.read(sourceRegistryProvider).getById(target.sourceId);
      if (source == null) throw Exception('Source tujuan tidak aktif');

      final details = await source.fetchMangaDetails(target);
      final chapters = await source.fetchChapters(details);
      await ref.read(databaseProvider).migrateManga(
            oldManga: widget.oldManga,
            newManga: details,
            newChapters: chapters,
          );
      ref.invalidate(libraryProvider);
      ref.invalidate(updatesProvider);
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Berhasil migrasi "${widget.oldManga.title}" ke ${source.name}!',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _migrating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal migrasi: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final registry = ref.watch(sourceRegistryProvider);

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Migrasi: ${widget.oldManga.title}',
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _queryCtrl,
                          decoration: const InputDecoration(
                            hintText: 'Cari judul pengganti...',
                            isDense: true,
                          ),
                          onSubmitted: (_) => _searchAll(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _loading ? null : _searchAll,
                        child: const Text('Cari'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_migrating) const LinearProgressIndicator(),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _candidates.isEmpty
                      ? const Center(
                          child: Text('Tidak ditemukan judul pengganti.'),
                        )
                      : ListView.builder(
                          itemCount: _candidates.length,
                          itemBuilder: (context, idx) {
                            final item = _candidates[idx];
                            final sName =
                                registry.getById(item.sourceId)?.name ??
                                    item.sourceId;
                            return ListTile(
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 40,
                                  height: 56,
                                  child: MangaCoverImage(
                                    thumbnailUrl: item.thumbnailUrl,
                                    memCacheWidth: 120,
                                  ),
                                ),
                              ),
                              title: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(sName),
                              trailing: FilledButton.tonal(
                                onPressed: _migrating
                                    ? null
                                    : () => _performMigrate(item),
                                child: const Text('Pilih'),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
