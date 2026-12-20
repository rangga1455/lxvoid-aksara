import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/utils/formatters.dart';
import '../../core/utils/language_catalog.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../extensions/manga_source.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../library/widgets/manga_card.dart';
import 'manga_detail_screen.dart';
import 'manga_sources_logic.dart';
import '../../core/l10n/app_language.dart';

enum _RowState { searching, loadingChapters, found, notFound, failed }

class _SourceRow {
  const _SourceRow({
    required this.source,
    required this.state,
    this.match,
    this.summary,
    this.error,
  });

  final MangaSource source;
  final _RowState state;
  final SourceMatch? match;
  final ChapterSummary? summary;
  final String? error;

  _SourceRow copyWith({
    _RowState? state,
    SourceMatch? match,
    ChapterSummary? summary,
    String? error,
  }) =>
      _SourceRow(
        source: source,
        state: state ?? this.state,
        match: match ?? this.match,
        summary: summary ?? this.summary,
        error: error ?? this.error,
      );
}

/// Lists every active source that has the same comic, with its chapter count
/// and newest chapter, so the reader can pick the most complete source.
///
/// Pops with the new [Manga] when the user migrates the Library entry.
class MangaSourcesScreen extends ConsumerStatefulWidget {
  const MangaSourcesScreen({
    super.key,
    required this.manga,
    this.extraTitles = const [],
    this.currentChapterCount,
  });

  final Manga manga;

  /// Alternative titles (for example the parsed original title).
  final List<String> extraTitles;

  /// Chapter count already known for the current source.
  final int? currentChapterCount;

  @override
  ConsumerState<MangaSourcesScreen> createState() => _MangaSourcesScreenState();
}

class _MangaSourcesScreenState extends ConsumerState<MangaSourcesScreen> {
  static const _maxParallel = 5;
  // A source that has not answered in 15 s almost never answers usefully;
  // waiting longer only keeps the "checking" state on screen.
  static const _requestTimeout = Duration(seconds: 15);

  final Map<String, _SourceRow> _rows = {};
  String? _languageFilter;
  bool _showMissing = false;
  bool _migrating = false;
  int _runToken = 0;

  late final List<String> _titles = searchTitlesFor(
    widget.manga,
    extra: widget.extraTitles,
  ).take(3).toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    final token = ++_runToken;
    final sources = ref
        .read(sourceRegistryProvider)
        .allSources
        .where((s) => !s.isLocal && s.id != widget.manga.sourceId)
        .toList();
    setState(() {
      _rows
        ..clear()
        ..addAll({
          for (final s in sources)
            s.id: _SourceRow(source: s, state: _RowState.searching),
        });
    });

    // Small worker pool so dozens of sources don't all hit the network at once.
    final queue = List<MangaSource>.from(sources);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!mounted || token != _runToken) return;
        final source = queue.removeAt(0);
        await _checkSource(source, token);
      }
    }

    await Future.wait(List.generate(_maxParallel, (_) => worker()));
  }

  void _update(String id, _SourceRow row, int token) {
    if (!mounted || token != _runToken) return;
    setState(() => _rows[id] = row);
  }

  Future<void> _checkSource(MangaSource source, int token) async {
    var row = _rows[source.id]!;
    try {
      SourceMatch? match;
      for (final title in _titles) {
        final res = await source.search(title, 1).timeout(_requestTimeout);
        match = pickBestMatch(res.items, _titles);
        if (match != null) break;
      }
      if (match == null) {
        _update(source.id, row.copyWith(state: _RowState.notFound), token);
        return;
      }
      row = row.copyWith(state: _RowState.loadingChapters, match: match);
      _update(source.id, row, token);

      final chapters =
          await source.fetchChapters(match.manga).timeout(_requestTimeout);
      _update(
        source.id,
        row.copyWith(
          state: _RowState.found,
          summary: summarizeChapters(chapters),
        ),
        token,
      );
    } catch (e) {
      // A match without chapters is still useful; a failed search is not.
      _update(
        source.id,
        row.match != null
            ? row.copyWith(state: _RowState.found, error: e.toString())
            : row.copyWith(state: _RowState.failed, error: e.toString()),
        token,
      );
    }
  }

  Future<void> _openMatch(_SourceRow row) async {
    final match = row.match;
    if (match == null) return;
    final libraryIds = (ref.read(libraryProvider).value ?? const [])
        .map((m) => m.id)
        .toSet();
    final manga = match.manga.copyWith(
      inLibrary: libraryIds.contains(match.manga.id),
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MangaDetailScreen(manga: manga)),
    );
  }

  Future<void> _migrateTo(_SourceRow row) async {
    final match = row.match;
    if (match == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Pindahkan ke sumber ini?', 'Move to this source?')),
        content: Text(
          tr(
            '"${widget.manga.title}" di Koleksi akan dipindah ke ${row.source.name}. Kategori dan progres baca ikut dipindah.',
            '"${widget.manga.title}" in your library will move to ${row.source.name}. Categories and reading progress move too.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Pindahkan', 'Move')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _migrating = true);
    try {
      final details = await row.source.fetchMangaDetails(match.manga);
      final chapters = await row.source.fetchChapters(details);
      await ref.read(databaseProvider).migrateManga(
            oldManga: widget.manga,
            newManga: details,
            newChapters: chapters,
          );
      ref.invalidate(libraryProvider);
      ref.invalidate(updatesProvider);
      if (!mounted) return;
      Navigator.of(context).pop(details.copyWith(inLibrary: true));
    } catch (e) {
      if (!mounted) return;
      setState(() => _migrating = false);
      showAppSnackBar(context, tr('Gagal memindahkan: $e', 'Move failed: $e'));
    }
  }

  int _compareFound(_SourceRow a, _SourceRow b) {
    final ca = a.summary?.count ?? -1;
    final cb = b.summary?.count ?? -1;
    if (ca != cb) return cb.compareTo(ca);
    final ua = a.summary?.latestUploadedAt ?? 0;
    final ub = b.summary?.latestUploadedAt ?? 0;
    if (ua != ub) return ub.compareTo(ua);
    return (b.match?.score ?? 0).compareTo(a.match?.score ?? 0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final registry = ref.watch(sourceRegistryProvider);
    final currentSource = registry.getById(widget.manga.sourceId);

    final all = _rows.values.toList();
    final found = all
        .where(
          (r) =>
              (r.state == _RowState.found ||
                  r.state == _RowState.loadingChapters) &&
              (_languageFilter == null ||
                  LanguageCatalog.normalize(r.source.lang) == _languageFilter),
        )
        .toList()
      ..sort(_compareFound);
    final pending = all.where((r) => r.state == _RowState.searching).length;
    final missing = all
        .where(
          (r) => r.state == _RowState.notFound || r.state == _RowState.failed,
        )
        .toList()
      ..sort((a, b) => a.source.name.compareTo(b.source.name));
    final languages = all
        .where((r) => r.match != null)
        .map((r) => LanguageCatalog.normalize(r.source.lang))
        .toSet()
        .toList()
      ..sort(LanguageCatalog.compareCodes);
    final totalFound = all.where((r) => r.match != null).length;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Sumber ${totalFound + 1}', 'Sources ${totalFound + 1}')),
            Text(
              widget.manga.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: tr('Cari ulang', 'Search again'),
            onPressed: pending > 0 ? null : _start,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: pending > 0 || _migrating
            ? const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              )
            : null,
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          12,
          8,
          12,
          32 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          if (pending > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                tr('Memeriksa ${_rows.length} sumber... $pending tersisa', 'Checking ${_rows.length} sources... $pending left'),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          if (languages.length > 1)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  ChoiceChip(
                    label: Text(tr('Semua', 'All')),
                    selected: _languageFilter == null,
                    onSelected: (_) => setState(() => _languageFilter = null),
                  ),
                  for (final l in languages) ...[
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: Text(LanguageCatalog.displayName(l)),
                      selected: _languageFilter == l,
                      onSelected: (_) => setState(() => _languageFilter = l),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 4),
          _SourceTile(
            sourceName: currentSource?.name ?? widget.manga.sourceId,
            lang: currentSource?.lang ?? '',
            manga: widget.manga,
            headers: currentSource?.defaultHeaders ?? const {},
            badge: tr('Sedang dibuka', 'Currently open'),
            chapterLine: widget.currentChapterCount != null
                ? tr('${widget.currentChapterCount} chapter', '${widget.currentChapterCount} chapters')
                : null,
            onTap: () => Navigator.of(context).maybePop(),
          ),
          for (final r in found)
            _SourceTile(
              sourceName: r.source.name,
              lang: r.source.lang,
              manga: r.match!.manga,
              headers: r.source.defaultHeaders,
              loadingChapters: r.state == _RowState.loadingChapters,
              chapterLine: _chapterLine(r),
              latestLine: _latestLine(r),
              onTap: _migrating ? null : () => _openMatch(r),
              onMigrate: widget.manga.inLibrary && !_migrating
                  ? () => _migrateTo(r)
                  : null,
            ),
          if (pending == 0 && found.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Text(
                tr('Komik ini tidak ditemukan di sumber aktif lain.', 'This comic was not found in your other active sources.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
          if (missing.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => setState(() => _showMissing = !_showMissing),
              icon: Icon(
                _showMissing
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              label: Text(tr('Tidak ditemukan di ${missing.length} sumber', 'Not found in ${missing.length} sources')),
            ),
            if (_showMissing)
              for (final r in missing)
                ListTile(
                  dense: true,
                  leading: Icon(
                    r.state == _RowState.failed
                        ? Icons.error_outline_rounded
                        : Icons.search_off_rounded,
                    color: r.state == _RowState.failed
                        ? cs.error
                        : cs.onSurfaceVariant,
                  ),
                  title: Text(r.source.name),
                  subtitle: Text(
                    r.state == _RowState.failed
                        ? '${tr('Gagal', 'Failed')}: ${r.error ?? '-'}'
                        : tr('Judul tidak cocok', 'Title does not match'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(r.source.lang.toUpperCase()),
                ),
          ],
        ],
      ),
    );
  }

  String? _chapterLine(_SourceRow r) {
    final parts = <String>[];
    final status = r.match?.manga.status ?? MangaStatus.unknown;
    if (status != MangaStatus.unknown) parts.add(status.label.toUpperCase());
    if (r.summary != null) {
      parts.add(tr('${r.summary!.count} chapter', '${r.summary!.count} chapters'));
    } else if (r.error != null && r.state == _RowState.found) {
      parts.add(tr('Chapter gagal dimuat', 'Chapters failed to load'));
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  String? _latestLine(_SourceRow r) {
    final s = r.summary;
    if (s == null || s.count == 0) return null;
    final name = s.latestName.trim().isNotEmpty
        ? s.latestName.trim()
        : 'Chapter ${Formatters.chapterNumber(s.latestNumber)}';
    return s.latestUploadedAt > 0
        ? '$name · ${Formatters.relativeTime(s.latestUploadedAt)}'
        : name;
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.sourceName,
    required this.lang,
    required this.manga,
    required this.headers,
    this.badge,
    this.chapterLine,
    this.latestLine,
    this.loadingChapters = false,
    this.onTap,
    this.onMigrate,
  });

  final String sourceName;
  final String lang;
  final Manga manga;
  final Map<String, String> headers;
  final String? badge;
  final String? chapterLine;
  final String? latestLine;
  final bool loadingChapters;
  final VoidCallback? onTap;
  final VoidCallback? onMigrate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: badge != null
            ? cs.primaryContainer.withValues(alpha: 0.45)
            : cs.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _Tag(text: sourceName, color: cs.secondaryContainer),
                          if (lang.isNotEmpty)
                            _Tag(
                              text: lang.toUpperCase(),
                              color: cs.tertiaryContainer,
                            ),
                          if (badge != null)
                            _Tag(text: badge!, color: cs.primary, onPrimary: true),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        manga.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 4),
                      if (loadingChapters)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: SizedBox(
                            width: 120,
                            child: LinearProgressIndicator(),
                          ),
                        )
                      else if (chapterLine != null)
                        Text(
                          chapterLine!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      if (latestLine != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          latestLine!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (onMigrate != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                            ),
                            onPressed: onMigrate,
                            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                            label: Text(tr('Pindahkan Koleksi ke sini', 'Move library entry here')),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 64,
                    height: 90,
                    child: MangaCoverImage(
                      thumbnailUrl: manga.thumbnailUrl,
                      headers: headers,
                      memCacheWidth: 200,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color, this.onPrimary = false});

  final String text;
  final Color color;
  final bool onPrimary;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: onPrimary ? cs.onPrimary : cs.onSurface,
              ),
        ),
      ),
    );
  }
}
