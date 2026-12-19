import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../extensions/manga_source.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../detail/manga_detail_screen.dart';
import '../library/widgets/manga_card.dart';
import 'source_browse_screen.dart';

class _SourceSearchResult {
  const _SourceSearchResult({
    required this.source,
    this.items = const [],
    this.isLoading = false,
    this.error,
  });

  final MangaSource source;
  final List<Manga> items;
  final bool isLoading;
  final String? error;
}

class GlobalSearchScreen extends ConsumerStatefulWidget {
  const GlobalSearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  ConsumerState<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends ConsumerState<GlobalSearchScreen> {
  final _controller = TextEditingController();
  final Map<String, _SourceSearchResult> _results = {};
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialQuery;
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runGlobalSearch(widget.initialQuery.trim());
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _runGlobalSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final sources = ref.read(sourceRegistryProvider).allSources;
    setState(() {
      _lastQuery = trimmed;
      _results.clear();
      for (final s in sources) {
        _results[s.id] = _SourceSearchResult(source: s, isLoading: true);
      }
    });

    await Future.wait(
      sources.map((source) async {
        try {
          final res = await source.search(trimmed, 1);
          if (!mounted || _lastQuery != trimmed) return;
          setState(() {
            _results[source.id] = _SourceSearchResult(
              source: source,
              items: res.items,
            );
          });
        } catch (e) {
          if (!mounted || _lastQuery != trimmed) return;
          setState(() {
            _results[source.id] = _SourceSearchResult(
              source: source,
              error: e.toString(),
            );
          });
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final libraryIds = (ref.watch(libraryProvider).value ?? const [])
        .map((m) => m.id)
        .toSet();
    final rows = _results.values.toList();

    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: widget.initialQuery.isEmpty,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: 'Cari judul di semua source aktif...',
            border: InputBorder.none,
            filled: false,
          ),
          onSubmitted: _runGlobalSearch,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () => _runGlobalSearch(_controller.text),
          ),
        ],
      ),
      body: rows.isEmpty
          ? const Center(
              child: Text(
                'Ketik judul komik lalu tekan Enter untuk mencari di semua extension aktif.',
                textAlign: TextAlign.center,
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final r = rows[index];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      title: Text(
                        r.source.name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(r.source.lang.toUpperCase()),
                      trailing: IconButton(
                        icon: const Icon(Icons.arrow_forward),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SourceBrowseScreen(
                                source: r.source,
                                initialMode: SourceBrowseMode.search,
                                initialQuery: _lastQuery,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (r.isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: LinearProgressIndicator(),
                      )
                    else if (r.error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text(
                          'Error: ${r.error}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      )
                    else if (r.items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: Text('Tidak ada hasil.'),
                      )
                    else
                      SizedBox(
                        height: 210,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: r.items.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (context, idx) {
                            final manga = r.items[idx].copyWith(
                              inLibrary: libraryIds.contains(r.items[idx].id),
                            );
                            return SizedBox(
                              width: 132,
                              child: MangaCard(
                                manga: manga,
                                displayMode: LibraryDisplayMode.compactGrid,
                                showInLibraryBadge: true,
                                showChapterBadges: false,
                                headers: r.source.defaultHeaders,
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          MangaDetailScreen(manga: manga),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    const Divider(height: 16),
                  ],
                );
              },
            ),
    );
  }
}
