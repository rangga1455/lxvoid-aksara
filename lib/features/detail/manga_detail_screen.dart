import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/language_catalog.dart';
import '../../core/utils/manga_metadata_parser.dart';
import '../../core/utils/security_guard.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../core/widgets/category_picker_dialog.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/universal_image.dart';
import '../../extensions/engines/local_source.dart';
import '../../extensions/engines/native_mihon_source.dart';
import '../../extensions/manga_source.dart';
import '../../models/chapter.dart';
import '../../models/custom_tag.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../services/webview_platform_service.dart';
import '../../providers/app_providers.dart';
import '../browse/source_browse_screen.dart';
import '../library/widgets/manga_card.dart';
import '../more/secret_lab_screen.dart';
import '../reader/chapter_part_slicer.dart';
import '../reader/reader_screen.dart';
import 'manga_sources_screen.dart';
import '../../core/l10n/app_language.dart';
import '../../core/widgets/gated_network_thumbnail.dart';

enum _ChapterFilter { all, unread, downloaded, bookmarked }

enum _DetailViewMode { chapters, pagePreview, bookmarks }

class MangaDetailScreen extends ConsumerStatefulWidget {
  const MangaDetailScreen({super.key, required this.manga});

  final Manga manga;

  /// Returns IDs of all chapters that precede [anchor] in ascending reading
  /// order (excluding [anchor] itself).
  static List<String> previousChapterIds(
    List<Chapter> chapters,
    Chapter anchor, {
    String mangaTitle = '',
  }) {
    final ordered = ChapterOrdering.sortAscending(
      chapters,
      mangaTitle: mangaTitle,
    );
    final idx = ordered.indexWhere((c) => c.id == anchor.id);
    if (idx <= 0) return const [];
    return ordered.take(idx).map((c) => c.id).toList();
  }

  @override
  ConsumerState<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends ConsumerState<MangaDetailScreen> {
  static const double _sheetHeaderBaseHeight = 82.0;

  late Manga _manga;
  List<Chapter> _chapters = const [];
  bool _loading = true;
  String? _error;
  bool _synopsisExpanded = false;
  bool _showAllTags = false;
  bool _sortDescending = false;
  _ChapterFilter _filter = _ChapterFilter.all;
  _DetailViewMode _viewMode = _DetailViewMode.chapters;
  final Set<String> _selectedChapterIds = {};

  // Draggable / Minimizable bottom sheet state (closed/minimized by default)
  double _currentSheetFraction = 0.0;
  double _lastMinFraction = 0.11;
  bool _isDraggingSheet = false;

  // Page preview grid state
  String? _previewChapterId;
  final Map<String, List<PageItem>> _previewPagesCache = {};
  final Map<String, int> _previewPartIdxByChapter = {};
  bool _loadingPreviewPages = false;
  String? _previewPagesError;

  bool get _isSelecting => _selectedChapterIds.isNotEmpty;
  bool get _isSheetMinimized =>
      _currentSheetFraction <= _lastMinFraction + 0.015;

  @override
  void initState() {
    super.initState();
    _manga = widget.manga;
    _loadInitial();
  }

  void _animateSheetTo(double targetFraction) {
    if (!mounted) return;
    setState(() {
      _isDraggingSheet = false;
      _currentSheetFraction = targetFraction.clamp(_lastMinFraction, 0.92);
    });
  }

  void _toggleSheetMinimize(double minFraction) {
    if (_isSheetMinimized) {
      _animateSheetTo(0.50);
    } else {
      _animateSheetTo(minFraction);
    }
  }

  Future<void> _loadInitial() async {
    final db = ref.read(databaseProvider);
    final saved = await db.getMangaById(_manga.id);
    final cachedChapters = await db.getChaptersForManga(_manga.id);

    if (mounted && saved != null) {
      setState(() {
        _manga = saved;
        _chapters = cachedChapters;
        _loading = cachedChapters.isEmpty;
      });
    }

    if (cachedChapters.isEmpty ||
        _manga.description.isEmpty ||
        _manga.genres.isEmpty) {
      await _refreshFromSource();
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  /// Opens the list of every active source that has this comic. When the
  /// user migrates the Library entry there, reopen the detail page on the
  /// new source.
  Future<void> _openOtherSources(String originalTitle) async {
    final altTitles = originalTitle
        .split(RegExp(r'\s*[/;|]\s*'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    final migrated = await Navigator.of(context).push<Manga>(
      MaterialPageRoute<Manga>(
        builder: (_) => MangaSourcesScreen(
          manga: _manga,
          extraTitles: altTitles,
          currentChapterCount: _chapters.isEmpty ? null : _chapters.length,
        ),
      ),
    );
    if (migrated == null || !mounted) return;
    showAppSnackBar(context, tr('Dipindahkan ke source baru.', 'Moved to the new source.'));
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => MangaDetailScreen(manga: migrated),
      ),
    );
  }

  Future<void> _refreshFromSource({bool forceRefresh = false}) async {
    final source = ref.read(sourceRegistryProvider).getById(_manga.sourceId);
    if (source == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error =
              tr('Extension untuk source "${_manga.sourceId}" sedang tidak aktif.', 'The extension for source "${_manga.sourceId}" is disabled.');
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      final db = ref.read(databaseProvider);
      final details = source is NativeMihonSource
          ? await source.fetchMangaDetailsWithOptions(
              _manga,
              forceRefresh: forceRefresh,
            )
          : await source.fetchMangaDetails(_manga);
      final savedManga = await db.upsertManga(details);
      final fetchedChapters = source is NativeMihonSource
          ? await source.fetchChaptersWithOptions(
              savedManga,
              forceRefresh: forceRefresh,
            )
          : await source.fetchChapters(savedManga);
      final mergedChapters = fetchedChapters.isNotEmpty
          ? await db.upsertChapters(savedManga.id, fetchedChapters)
          : await db.getChaptersForManga(savedManga.id);
      final refreshedManga =
          (await db.getMangaById(savedManga.id)) ?? savedManga;

      if (!mounted) return;
      setState(() {
        _manga = refreshedManga;
        _chapters = mergedChapters;
        _loading = false;
      });
      ref.invalidate(libraryProvider);
      ref.invalidate(updatesProvider);

      if (_viewMode == _DetailViewMode.pagePreview) {
        final target = _resolvePreviewChapter();
        if (target != null) {
          _loadPreviewPagesFor(target, force: forceRefresh);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _reloadLocalOnly() async {
    final db = ref.read(databaseProvider);
    final saved = await db.getMangaById(_manga.id);
    final chapters = await db.getChaptersForManga(_manga.id);
    if (!mounted) return;
    setState(() {
      if (saved != null) _manga = saved;
      _chapters = chapters;
    });
    ref.invalidate(libraryProvider);
    ref.invalidate(updatesProvider);
    ref.invalidate(historyProvider);
  }

  List<Chapter> _chaptersInReadingOrder() {
    return ChapterOrdering.sortAscending(_chapters, mangaTitle: _manga.title);
  }

  Chapter? _resolvePreviewChapter() {
    if (_chapters.isEmpty) return null;
    if (_previewChapterId != null) {
      final found =
          _chapters.where((c) => c.id == _previewChapterId).firstOrNull;
      if (found != null) return found;
    }
    return _findResumeChapter() ?? _chaptersInReadingOrder().first;
  }

  Future<void> _loadPreviewPagesFor(
    Chapter chapter, {
    bool force = false,
  }) async {
    _previewChapterId = chapter.id;
    if (!force && _previewPagesCache.containsKey(chapter.id)) {
      setState(() {
        _loadingPreviewPages = false;
        _previewPagesError = null;
      });
      return;
    }

    setState(() {
      _loadingPreviewPages = true;
      _previewPagesError = null;
    });

    try {
      List<PageItem> pages;
      if (chapter.isDownloaded && chapter.downloadPath.isNotEmpty) {
        pages = await LocalSource.loadPagesFromLocalPath(chapter.downloadPath);
      } else {
        final source = ref.read(sourceRegistryProvider).getById(_manga.sourceId);
        if (source == null) {
          throw Exception(tr('Extension source tidak aktif.', 'Source extension is disabled.'));
        }
        pages = source is NativeMihonSource
            ? await source.fetchChapterPagesWithOptions(
                chapter,
                forceRefresh: force,
              )
            : await source.fetchChapterPages(chapter);
      }

      if (!mounted) return;
      setState(() {
        _previewPagesCache[chapter.id] = pages;
        _loadingPreviewPages = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPreviewPages = false;
        _previewPagesError = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _switchViewMode(_DetailViewMode mode) {
    setState(() {
      _viewMode = mode;
      _selectedChapterIds.clear();
    });
    if (_isSheetMinimized) {
      _animateSheetTo(0.55);
    }
    if (mode == _DetailViewMode.pagePreview) {
      final ch = _resolvePreviewChapter();
      if (ch != null) {
        _loadPreviewPagesFor(ch);
      }
    }
  }

  void _openSourceWithPreset(
    MangaSource? source, {
    SourceFilterPreset? preset,
    String? initialQuery,
  }) {
    if (source == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Extension source sedang tidak aktif.', 'The source extension is disabled.')),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SourceBrowseScreen(
          source: source,
          initialMode: initialQuery != null && initialQuery.isNotEmpty
              ? SourceBrowseMode.search
              : SourceBrowseMode.popular,
          initialQuery: initialQuery ?? '',
          initialFilterPreset: preset,
        ),
      ),
    );
  }

  Future<void> _toggleLibrary() async {
    final db = ref.read(databaseProvider);
    await db.upsertManga(_manga);
    if (_manga.inLibrary) {
      await db.setMangaInLibrary(_manga.id, false);
      await _reloadLocalOnly();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Dihapus dari Koleksi', 'Removed from library'))),
      );
      return;
    }

    final categories = await db.getCategories();
    if (!mounted) return;
    if (categories.length <= 1) {
      await db.setMangaInLibrary(_manga.id, true, categoryIds: [1]);
      await _reloadLocalOnly();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Ditambahkan ke Koleksi', 'Added to library'))),
      );
      return;
    }

    final chosen = await _pickCategoriesDialog(
      initialIds: _manga.categoryIds.isEmpty ? [1] : _manga.categoryIds,
    );
    if (chosen == null) return;
    await db.setMangaInLibrary(_manga.id, true, categoryIds: chosen);
    await _reloadLocalOnly();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Ditambahkan ke Koleksi', 'Added to library'))),
    );
  }

  Future<void> _editCategories() async {
    final db = ref.read(databaseProvider);
    await db.upsertManga(_manga);
    final chosen = await _pickCategoriesDialog(
      initialIds: _manga.categoryIds.isEmpty ? [1] : _manga.categoryIds,
    );
    if (chosen == null) return;
    if (!_manga.inLibrary) {
      await db.setMangaInLibrary(_manga.id, true, categoryIds: chosen);
    } else {
      await db.setMangaCategories(_manga.id, chosen);
    }
    await _reloadLocalOnly();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Kategori Koleksi diperbarui', 'Library categories updated'))),
    );
  }

  Future<List<int>?> _pickCategoriesDialog({
    required List<int> initialIds,
  }) async {
    final categories = await ref.read(databaseProvider).getCategories();
    if (!mounted) return null;
    final chosen = await showCategoryPickerDialog(
      context,
      ref,
      title: tr('Pilih Kategori', 'Choose category'),
      initialCategories: categories,
      initialSelectedIds: initialIds.toSet(),
    );
    return chosen?.toList();
  }

  Future<void> _pickReaderModeOverride() async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(tr('Mode Baca Khusus Judul Ini', 'Reading mode for this title')),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'default'),
            child: ListTile(
              dense: true,
              leading: Icon(
                _manga.readerModeOverride == null
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              title: Text(tr('Ikuti Pengaturan Default', 'Follow default setting')),
            ),
          ),
          ...ReaderMode.values.map(
            (mode) => SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, mode.code),
              child: ListTile(
                dense: true,
                leading: Icon(
                  _manga.readerModeOverride == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                title: Text(mode.label),
              ),
            ),
          ),
        ],
      ),
    );

    if (chosen == null) return;
    final db = ref.read(databaseProvider);
    await db.upsertManga(_manga);
    await db.setMangaReaderModeOverride(
      _manga.id,
      chosen == 'default' ? null : ReaderMode.fromCode(chosen),
    );
    await _reloadLocalOnly();
  }

  String _resolveShareUrl(MangaSource? source) {
    final url = _manga.url.trim();
    if (SecurityGuard.safeLaunchableHttpUri(url) != null) return url;
    if (_manga.sourceId.startsWith('org.mangadex')) {
      return 'https://mangadex.org/title/${Uri.encodeComponent(_manga.url)}';
    }
    if (source != null) {
      final base = source.baseUrl.trim();
      final baseUri = SecurityGuard.safeLaunchableHttpUri(base);
      if (baseUri != null) {
        if (url.isNotEmpty) {
          final joined = url.startsWith('/')
              ? '${base.replaceFirst(RegExp(r'/+$'), '')}$url'
              : '${base.replaceFirst(RegExp(r'/+$'), '')}/$url';
          if (SecurityGuard.safeLaunchableHttpUri(joined) != null) {
            return joined;
          }
        }
        return base;
      }
    }
    return '';
  }

  Future<String> _resolveWebViewUrl(MangaSource? source) async {
    if (source is NativeMihonSource) {
      final nativeUrl = await source.resolveMangaWebUrl(_manga);
      if (SecurityGuard.safeLaunchableHttpUri(nativeUrl) != null) {
        return nativeUrl;
      }
    }
    return _resolveShareUrl(source);
  }

  Future<void> _shareManga(MangaSource? source) async {
    final url = await _resolveWebViewUrl(source);
    final text = url.isNotEmpty ? '${_manga.title}\n$url' : _manga.title;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          url.isNotEmpty
              ? tr('Judul & tautan disalin ke clipboard', 'Title & link copied')
              : tr('Judul "${_manga.title}" disalin ke clipboard', 'Title "${_manga.title}" copied'),
        ),
      ),
    );
  }

  Future<void> _openWebViewUrl() async {
    final source = ref.read(sourceRegistryProvider).getById(_manga.sourceId);
    final url = await _resolveWebViewUrl(source);
    if (url.isEmpty) return;
    final uri = SecurityGuard.safeLaunchableHttpUri(url);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openInternalWebView() async {
    final source = ref.read(sourceRegistryProvider).getById(_manga.sourceId);
    final url = await _resolveWebViewUrl(source);
    if (url.isEmpty) return;
    final ua = ref.read(settingsProvider).value?.customUserAgent ?? '';
    final opened = await WebViewPlatformService.openWebView(
      url: url,
      title: _manga.title,
      userAgent: ua,
    );
    if (opened && mounted) {
      if (source is NativeMihonSource) {
        await source.clearHttpCache();
      }
      await _refreshFromSource(forceRefresh: true);
    } else if (!opened) {
      await _openWebViewUrl();
    }
  }

  Future<void> _openReader(Chapter chapter, {int? initialPage}) async {
    await ref.read(databaseProvider).upsertManga(_manga);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          manga: _manga,
          chapters: _chapters,
          initialChapter: chapter,
          initialPage: initialPage ?? (chapter.isRead ? 0 : chapter.lastPageRead),
        ),
      ),
    );
    await _reloadLocalOnly();
  }

  Chapter? _findResumeChapter() {
    if (_chapters.isEmpty) return null;
    final ordered = _chaptersInReadingOrder();
    final unread = ordered.where((c) => !c.isRead).toList();
    if (unread.isNotEmpty) {
      return unread.first;
    }
    return ordered.last;
  }

  List<Chapter> get _displayedChapters {
    final filtered = _chapters.where((c) {
      if (_viewMode == _DetailViewMode.bookmarks) {
        return c.isBookmarked;
      }
      switch (_filter) {
        case _ChapterFilter.all:
          return true;
        case _ChapterFilter.unread:
          return !c.isRead;
        case _ChapterFilter.downloaded:
          return c.isDownloaded;
        case _ChapterFilter.bookmarked:
          return c.isBookmarked;
      }
    }).toList();

    return ChapterOrdering.sortForDisplay(
      filtered,
      descending: _sortDescending,
      mangaTitle: _manga.title,
    );
  }

  void _enqueueQuickDownload(MangaSource source, int count) {
    final unread = _chaptersInReadingOrder()
        .where((c) => !c.isRead && !c.isDownloaded)
        .toList();
    final targets = count < 0 ? unread : unread.take(count).toList();
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Semua chapter belum dibaca sudah terunduh.', 'All unread chapters are already downloaded.')),
        ),
      );
      return;
    }
    final dl = ref.read(downloadServiceProvider);
    for (final ch in targets) {
      dl.enqueueChapter(manga: _manga, chapter: ch, source: source);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('${targets.length} chapter masuk antrean unduhan', '${targets.length} chapters added to download queue')),
      ),
    );
  }

  Future<void> _showCoverLightbox(Map<String, String> headers) async {
    if (_manga.thumbnailUrl.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(24),
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: MangaCoverImage(
                thumbnailUrl: _manga.thumbnailUrl,
                headers: headers,
                memCacheWidth: 900,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickPreviewChapterDialog() async {
    final ordered = _chaptersInReadingOrder();
    if (ordered.isEmpty) return;
    final current = _resolvePreviewChapter();

    final picked = await showDialog<Chapter>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Pilih Chapter untuk Preview', 'Choose a chapter to preview')),
        content: SizedBox(
          width: 420,
          height: 440,
          child: ListView.separated(
            itemCount: ordered.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, idx) {
              final ch = ordered[idx];
              final isCurrent = current?.id == ch.id;
              return ListTile(
                dense: true,
                selected: isCurrent,
                leading: Icon(
                  isCurrent
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 18,
                ),
                title: Text(
                  ch.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: ch.totalPages > 0 ? Text(tr('${ch.totalPages} hal', '${ch.totalPages} pages')) : null,
                onTap: () => Navigator.pop(ctx, ch),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Tutup', 'Close')),
          ),
        ],
      ),
    );

    if (picked != null && mounted) {
      await _loadPreviewPagesFor(picked);
    }
  }

  String _resolveTranslationLabel(MangaSource? source) {
    // Check if chapters carry explicit language tags like "[ID]" / "[EN]" (MangaDex)
    final foundLangs = <String>{};
    final tagRegex = RegExp(r'^\[([A-Za-z-]{2,6})\]');
    for (final ch in _chapters.take(25)) {
      final m = tagRegex.firstMatch(ch.scanlator.trim());
      if (m != null) {
        foundLangs.add(LanguageCatalog.normalize(m.group(1)!));
      }
    }
    if (foundLangs.length == 1) {
      final code = foundLangs.first;
      return LanguageCatalog.displayName(code);
    }
    if (foundLangs.length > 1) {
      return foundLangs.map(LanguageCatalog.shortCode).join(', ');
    }
    if (source != null) {
      return LanguageCatalog.displayName(source.lang);
    }
    return tr('Tidak diketahui', 'Unknown');
  }

  String _resolveRatingLabel(
    ParsedMangaMetadata meta,
    MangaSource? source,
  ) {
    if (meta.rating.isNotEmpty) return meta.rating;
    if (source != null && source.isNsfw) return tr('18+ (Dewasa)', '18+ (Adult)');
    return tr('Belum ada rating', 'No rating yet');
  }

  @override
  Widget build(BuildContext context) {
    final registry = ref.watch(sourceRegistryProvider);
    final source = registry.getById(_manga.sourceId);
    final headers = source?.defaultHeaders ?? const {};
    final chaptersToShow = _displayedChapters;
    final resumeChapter = _findResumeChapter();
    final parsedMeta = MangaMetadataParser.parse(_manga);
    final cs = Theme.of(context).colorScheme;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    if (_isSelecting) {
      return Scaffold(
        appBar: _buildSelectionAppBar(chaptersToShow, source),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: ListView.separated(
              itemCount: chaptersToShow.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) =>
                  _buildChapterTile(context, chaptersToShow[index], source),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewportHeight =
              constraints.maxHeight > 0 ? constraints.maxHeight : 720.0;
          final collapsedHeight = _sheetHeaderBaseHeight + bottomSafe;
          final minFraction =
              (collapsedHeight / viewportHeight).clamp(0.08, 0.25);
          _lastMinFraction = minFraction;
          final effectiveFraction =
              _currentSheetFraction.clamp(minFraction, 0.92);
          final sheetHeight = _isSheetMinimized
              ? collapsedHeight
              : (viewportHeight * effectiveFraction)
                  .clamp(collapsedHeight, viewportHeight * 0.92);

          return Stack(
            children: [
              // ==================== LAYER 1: HERO + FULL METADATA ====================
              Positioned.fill(
                child: RefreshIndicator(
                  onRefresh: () => _refreshFromSource(forceRefresh: true),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.only(bottom: collapsedHeight + 28),
                    child: _buildHeroAndMetadata(
                      context,
                      source: source,
                      headers: headers,
                      parsedMeta: parsedMeta,
                    ),
                  ),
                ),
              ),

              // ==================== LAYER 2: MINIMIZABLE DRAGGABLE SHEET ====================
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1040),
                    child: AnimatedContainer(
                      duration: _isDraggingSheet
                          ? Duration.zero
                          : const Duration(milliseconds: 240),
                      curve: Curves.easeOutCubic,
                      height: sheetHeight,
                      child: Material(
                        color: cs.surfaceContainerLow,
                        elevation: 10,
                        shadowColor: Colors.black.withValues(alpha: 0.45),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            // Interactive drag + tap header (tap middle handle to minimize/expand!)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragStart: (_) {
                                setState(() => _isDraggingSheet = true);
                              },
                              onVerticalDragUpdate: (details) {
                                final deltaFrac =
                                    details.delta.dy / viewportHeight;
                                setState(() {
                                  _isDraggingSheet = true;
                                  _currentSheetFraction =
                                      (_currentSheetFraction - deltaFrac)
                                          .clamp(minFraction, 0.92);
                                });
                              },
                              onVerticalDragEnd: (details) {
                                final vel = details.primaryVelocity ?? 0;
                                final cur = _currentSheetFraction;
                                double target;
                                if (vel > 300) {
                                  target = cur > 0.65 ? 0.50 : minFraction;
                                } else if (vel < -300) {
                                  target = cur < 0.35 ? 0.50 : 0.92;
                                } else {
                                  final stops = [minFraction, 0.50, 0.92];
                                  target = stops.reduce(
                                    (a, b) =>
                                        (cur - a).abs() < (cur - b).abs()
                                            ? a
                                            : b,
                                  );
                                }
                                _animateSheetTo(target);
                              },
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Tappable centered handle bar ("pencet yang tengah untuk minimize")
                                  InkWell(
                                    onTap: () =>
                                        _toggleSheetMinimize(minFraction),
                                    child: Container(
                                      width: double.infinity,
                                      height: 24,
                                      alignment: Alignment.center,
                                      child: Tooltip(
                                        message: _isSheetMinimized
                                            ? tr('Buka panel chapter & preview', 'Open chapter panel')
                                            : tr('Minimize panel ke bawah', 'Minimise panel'),
                                        child: Container(
                                          width: 44,
                                          height: 4.5,
                                          decoration: BoxDecoration(
                                            color: cs.onSurfaceVariant
                                                .withValues(alpha: 0.45),
                                            borderRadius:
                                                BorderRadius.circular(3),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  _buildSheetActionBar(
                                    context,
                                    resumeChapter,
                                    source,
                                  ),
                                  SizedBox(
                                    height:
                                        10 + (_isSheetMinimized ? bottomSafe : 0),
                                  ),
                                ],
                              ),
                            ),

                            // Sheet Body — strictly unrendered when minimized so ZERO
                            // preview image or chapter pixels can ever peek out!
                            if (!_isSheetMinimized)
                              Expanded(
                                child: ClipRect(
                                  child: CustomScrollView(
                                    slivers: _buildSheetSlivers(
                                      context,
                                      source: source,
                                      headers: headers,
                                      chaptersToShow: chaptersToShow,
                                      bottomSafe: bottomSafe,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  PreferredSizeWidget _buildSelectionAppBar(
    List<Chapter> chaptersToShow,
    MangaSource? source,
  ) {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        onPressed: () => setState(() => _selectedChapterIds.clear()),
      ),
      title: Text(tr('${_selectedChapterIds.length} dipilih', '${_selectedChapterIds.length} selected')),
      actions: [
        IconButton(
          tooltip: tr('Pilih Semua', 'Select all'),
          icon: const Icon(Icons.select_all),
          onPressed: () {
            setState(() {
              _selectedChapterIds.addAll(chaptersToShow.map((c) => c.id));
            });
          },
        ),
        IconButton(
          tooltip: tr('Tandai Sudah Dibaca', 'Mark read'),
          icon: const Icon(Icons.done_all),
          onPressed: () async {
            await ref
                .read(databaseProvider)
                .markChaptersRead(_selectedChapterIds.toList(), true);
            setState(() => _selectedChapterIds.clear());
            await _reloadLocalOnly();
          },
        ),
        IconButton(
          tooltip: tr('Tandai Belum Dibaca', 'Mark unread'),
          icon: const Icon(Icons.remove_done),
          onPressed: () async {
            await ref
                .read(databaseProvider)
                .markChaptersRead(_selectedChapterIds.toList(), false);
            setState(() => _selectedChapterIds.clear());
            await _reloadLocalOnly();
          },
        ),
        if (source != null && !source.isLocal)
          IconButton(
            tooltip: tr('Unduh Terpilih', 'Download selected'),
            icon: const Icon(Icons.download_outlined),
            onPressed: () {
              final dl = ref.read(downloadServiceProvider);
              final selectedList = _chapters
                  .where((c) => _selectedChapterIds.contains(c.id))
                  .toList();
              for (final ch in selectedList) {
                dl.enqueueChapter(manga: _manga, chapter: ch, source: source);
              }
              setState(() => _selectedChapterIds.clear());
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    tr('${selectedList.length} chapter masuk antrean unduhan', '${selectedList.length} chapters added to download queue'),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildHeroAndMetadata(
    BuildContext context, {
    required MangaSource? source,
    required Map<String, String> headers,
    required ParsedMangaMetadata parsedMeta,
  }) {
    final cs = Theme.of(context).colorScheme;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sourceName = source?.name ?? _manga.sourceId;
    final translationLabel = _resolveTranslationLabel(source);
    final ratingLabel = _resolveRatingLabel(parsedMeta, source);
    final unreadCount = _chapters.where((c) => !c.isRead).length;
    final chapterCountLabel = _chapters.isEmpty
        ? (_loading ? tr('Memuat...', 'Loading...') : tr('0 Bab', '0 chapters'))
        : tr('${_chapters.length} Bab', '${_chapters.length} chapters') +
            (unreadCount > 0 && unreadCount < _chapters.length
                ? tr(' • $unreadCount belum dibaca', ' • $unreadCount unread')
                : '');

    final allGenres = _manga.genres;
    final visibleGenres =
        _showAllTags || allGenres.length <= 20 ? allGenres : allGenres.take(20).toList();

    return Stack(
      children: [
        // Blurred cover background banner
        Positioned.fill(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_manga.thumbnailUrl.isNotEmpty)
                  ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: Opacity(
                      opacity: isDark ? 0.42 : 0.25,
                      child: MangaCoverImage(
                        thumbnailUrl: _manga.thumbnailUrl,
                        headers: headers,
                        memCacheWidth: 220,
                      ),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        scaffoldBg.withValues(alpha: isDark ? 0.35 : 0.45),
                        scaffoldBg.withValues(alpha: isDark ? 0.85 : 0.9),
                        scaffoldBg,
                      ],
                      stops: const [0.0, 0.58, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Transparent Top Bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: tr('Kembali', 'Back'),
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: tr('Bagikan / Salin tautan', 'Share / copy link'),
                          icon: const Icon(Icons.share_outlined),
                          onPressed: () => _shareManga(source),
                        ),
                        if (source != null && !source.isLocal)
                          PopupMenuButton<int>(
                            tooltip: tr('Unduh Chapter', 'Download chapters'),
                            icon: const Icon(Icons.download_outlined),
                            onSelected: (count) =>
                                _enqueueQuickDownload(source, count),
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 1,
                                child: Text(tr('Unduh 1 chapter berikutnya', 'Download next chapter')),
                              ),
                              PopupMenuItem(
                                value: 5,
                                child: Text(tr('Unduh 5 chapter berikutnya', 'Download next 5 chapters')),
                              ),
                              PopupMenuItem(
                                value: 10,
                                child: Text(tr('Unduh 10 chapter berikutnya', 'Download next 10 chapters')),
                              ),
                              PopupMenuItem(
                                value: -1,
                                child: Text(tr('Unduh semua belum dibaca', 'Download all unread')),
                              ),
                            ],
                          ),
                        PopupMenuButton<String>(
                          tooltip: tr('Menu lainnya', 'More options'),
                          icon: const Icon(Icons.more_vert_rounded),
                          onSelected: (action) async {
                            switch (action) {
                              case 'refresh':
                                await _refreshFromSource(forceRefresh: true);
                              case 'reader_mode':
                                await _pickReaderModeOverride();
                              case 'webview':
                                await _openInternalWebView();
                              case 'browser':
                                await _openWebViewUrl();
                              case 'mark_all_read':
                                await ref
                                    .read(databaseProvider)
                                    .markChaptersRead(
                                      _chapters.map((c) => c.id).toList(),
                                      true,
                                    );
                                await _reloadLocalOnly();
                              case 'mark_all_unread':
                                await ref
                                    .read(databaseProvider)
                                    .markChaptersRead(
                                      _chapters.map((c) => c.id).toList(),
                                      false,
                                    );
                                await _reloadLocalOnly();
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'refresh',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Icons.refresh_rounded),
                                title: Text(tr('Refresh dari Source', 'Refresh from source')),
                              ),
                            ),
                            PopupMenuItem(
                              value: 'reader_mode',
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading:
                                    Icon(Icons.chrome_reader_mode_outlined),
                                title: Text(tr('Mode Baca Khusus', 'Reading mode override')),
                              ),
                            ),
                            if (source != null && !source.isLocal) ...[
                              if (WebViewPlatformService.supportsInternalWebView)
                                PopupMenuItem(
                                  value: 'webview',
                                  child: ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.public_rounded),
                                    title: Text(tr('Buka di WebView', 'Open in WebView')),
                                  ),
                                ),
                              PopupMenuItem(
                                value: 'browser',
                                child: ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.open_in_new_rounded),
                                  title: Text(tr('Buka di Browser', 'Open in browser')),
                                ),
                              ),
                            ],
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'mark_all_read',
                              child: Text(tr('Tandai semua sudah dibaca', 'Mark all read')),
                            ),
                            PopupMenuItem(
                              value: 'mark_all_unread',
                              child: Text(tr('Tandai semua belum dibaca', 'Mark all unread')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Hero Cover + Title + Original Title + Split Favorite Button
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          onTap: () => _showCoverLightbox(headers),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.35),
                                  blurRadius: 14,
                                  offset: const Offset(0, 6),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: SizedBox(
                                width: 116,
                                height: 166,
                                child: MangaCoverImage(
                                  thumbnailUrl: _manga.thumbnailUrl,
                                  headers: headers,
                                  memCacheWidth: 420,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 2),
                              InkWell(
                                borderRadius: BorderRadius.circular(6),
                                onLongPress: () async {
                                  await Clipboard.setData(
                                    ClipboardData(text: _manga.title),
                                  );
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(tr('Judul disalin', 'Title copied')),
                                    ),
                                  );
                                },
                                child: Text(
                                  _manga.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        height: 1.2,
                                        fontSize: 21,
                                      ),
                                ),
                              ),
                              // Original / Native Title directly below main title
                              if (parsedMeta.originalTitle.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                InkWell(
                                  borderRadius: BorderRadius.circular(6),
                                  onTap: () async {
                                    await Clipboard.setData(
                                      ClipboardData(
                                        text: parsedMeta.originalTitle,
                                      ),
                                    );
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          tr('Judul ori disalin: ${parsedMeta.originalTitle}', 'Original title copied: ${parsedMeta.originalTitle}'),
                                        ),
                                        persist: false,
                                        showCloseIcon: true,
                                        action: source != null
                                            ? SnackBarAction(
                                                label: tr('Cari', 'Search'),
                                                onPressed: () =>
                                                    _openSourceWithPreset(
                                                  source,
                                                  initialQuery:
                                                      parsedMeta.originalTitle,
                                                ),
                                              )
                                            : null,
                                      ),
                                    );
                                  },
                                  child: Text(
                                    parsedMeta.originalTitle,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: cs.onSurfaceVariant,
                                          fontSize: 13,
                                          height: 1.3,
                                        ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              _buildSplitFavoriteButton(context),
                              if (source != null && !source.isLocal) ...[
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  key: const ValueKey('detail-other-sources'),
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.travel_explore_rounded,
                                    size: 18,
                                  ),
                                  label: Text(tr('Sumber Lain', 'Other sources')),
                                  onPressed: () => _openOtherSources(
                                    parsedMeta.originalTitle,
                                  ),
                                ),
                              ],
                              if (_manga.readerModeOverride != null) ...[
                                const SizedBox(height: 8),
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.chrome_reader_mode_outlined,
                                    size: 14,
                                  ),
                                  label: Text(
                                    _manga.readerModeOverride!.label,
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (!_loading &&
                      _error != null &&
                      _chapters.isEmpty &&
                      source != null &&
                      !source.isLocal)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Material(
                        color: cs.errorContainer.withValues(alpha: 0.35),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: ErrorStateView(
                          error: _error!,
                          compact: true,
                          onRetry: () => _refreshFromSource(forceRefresh: true),
                          onOpenWebView: _openInternalWebView,
                        ),
                      ),
                    )
                  else if (!_loading &&
                      _error == null &&
                      _chapters.isEmpty &&
                      source != null &&
                      !source.isLocal)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: _NoChaptersNotice(
                        onSearchOtherSources: () =>
                            _openOtherSources(parsedMeta.originalTitle),
                        onOpenWebView: _openInternalWebView,
                      ),
                    ),

                  // ==================== INTERACTIVE METADATA INFO CARD ====================
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHigh.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.25),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1. Sumber (Source) -> Tap opens SourceBrowseScreen
                          _buildInteractiveMetaRow(
                            context,
                            label: tr('Sumber', 'Source'),
                            onTap: () => _openSourceWithPreset(source),
                            valueWidget: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (source != null &&
                                    source.iconUrl.startsWith('http')) ...[
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: CachedNetworkImage(
                                      imageUrl: source.iconUrl,
                                      width: 18,
                                      height: 18,
                                      memCacheWidth: 48,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) => const Icon(
                                        Icons.public_rounded,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    sourceName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // 2. Pengarang -> Tap searches/filters by Author
                          _buildInteractiveMetaRow(
                            context,
                            label: tr('Pengarang', 'Author'),
                            onTap: _manga.author.trim().isNotEmpty
                                ? () => _openSourceWithPreset(
                                      source,
                                      preset: SourceFilterPreset(
                                        author: _manga.author
                                            .split(',')
                                            .first
                                            .trim(),
                                      ),
                                    )
                                : null,
                            valueWidget: Text(
                              _manga.author.trim().isNotEmpty
                                  ? _manga.author
                                  : '?',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: _manga.author.trim().isNotEmpty
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                                color: _manga.author.trim().isNotEmpty
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                          ),
                          // 3. Terjemahan (Language)
                          _buildInteractiveMetaRow(
                            context,
                            label: tr('Terjemahan', 'Translation'),
                            onTap: () => _openSourceWithPreset(source),
                            valueWidget: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    LanguageCatalog.shortCode(
                                      source?.lang ?? 'all',
                                    ),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: cs.onPrimaryContainer,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    translationLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // 4. Status -> Tap filters source by Status
                          _buildInteractiveMetaRow(
                            context,
                            label: 'Status',
                            onTap: _manga.status != MangaStatus.unknown
                                ? () => _openSourceWithPreset(
                                      source,
                                      preset: SourceFilterPreset(
                                        status: _manga.status,
                                      ),
                                    )
                                : null,
                            valueWidget: Text(
                              _manga.status.label,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _manga.status != MangaStatus.unknown
                                    ? cs.primary
                                    : cs.onSurface,
                              ),
                            ),
                          ),
                          // 5. Rating -> Tap opens source sorted by Rating/Popular
                          _buildInteractiveMetaRow(
                            context,
                            label: 'Rating',
                            onTap: () => _openSourceWithPreset(
                              source,
                              preset:
                                  const SourceFilterPreset(sortByRating: true),
                            ),
                            valueWidget: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  source?.isNsfw == true &&
                                          parsedMeta.rating.isEmpty
                                      ? Icons.warning_amber_rounded
                                      : Icons.star_rounded,
                                  size: 16,
                                  color: source?.isNsfw == true &&
                                          parsedMeta.rating.isEmpty
                                      ? cs.error
                                      : Colors.amber,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    ratingLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // 6. Bab (Total Chapters) -> Tap expands chapter list sheet
                          _buildInteractiveMetaRow(
                            context,
                            label: tr('Bab', 'Chapters'),
                            onTap: () {
                              setState(() {
                                _viewMode = _DetailViewMode.chapters;
                              });
                              _animateSheetTo(0.85);
                            },
                            valueWidget: Text(
                              chapterCountLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: cs.primary,
                              ),
                            ),
                          ),

                          // Clean Synopsis (keeps Tipe, Group, Karakter, Seri, etc. inside Deskripsi)
                          if (parsedMeta.cleanSynopsis.isNotEmpty) ...[
                            const Divider(height: 18),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: GestureDetector(
                                onTap: () => setState(
                                  () => _synopsisExpanded = !_synopsisExpanded,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      parsedMeta.cleanSynopsis,
                                      maxLines: _synopsisExpanded ? 40 : 4,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: cs.onSurfaceVariant,
                                            height: 1.45,
                                          ),
                                    ),
                                    if (parsedMeta.cleanSynopsis.length > 140 ||
                                        parsedMeta.cleanSynopsis.contains('\n'))
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          _synopsisExpanded
                                              ? tr('Tutup deskripsi', 'Collapse description')
                                              : tr('Lihat selengkapnya', 'Read more'),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: cs.primary,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],

                          // Clickable Genre / Tag Chips
                          if (allGenres.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (final tag in visibleGenres)
                                    Material(
                                      color: cs.surfaceContainerHighest
                                          .withValues(alpha: 0.72),
                                      borderRadius: BorderRadius.circular(9),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(9),
                                        onTap: () => _openSourceWithPreset(
                                          source,
                                          preset:
                                              SourceFilterPreset(genre: tag),
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            borderRadius:
                                                BorderRadius.circular(9),
                                            border: Border.all(
                                              color: cs.outlineVariant
                                                  .withValues(alpha: 0.35),
                                            ),
                                          ),
                                          child: Text(
                                            tag,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: cs.onSurface,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (allGenres.length > 20)
                                    ActionChip(
                                      label: Text(
                                        _showAllTags
                                            ? tr('Lebih sedikit', 'Show less')
                                            : tr('+${allGenres.length - 20} tag lainnya', '+${allGenres.length - 20} more tags'),
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      onPressed: () => setState(
                                        () => _showAllTags = !_showAllTags,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],

                          // Hidden Custom Tags & AI Vision controls (ONLY rendered
                          // when unlocked via the secret settings search code).
                          if (ref.watch(
                                settingsProvider.select(
                                  (s) => s.value?.secretLabEnabled,
                                ),
                              ) ==
                              true)
                            _buildSecretCustomTagsSection(context),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSecretCustomTagsSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final allTags = ref.watch(customTagsProvider).value ?? const <CustomTag>[];
    final tagMap =
        ref.watch(mangaCustomTagMapProvider).value ?? const <String, Set<int>>{};
    final assignedIds = tagMap[_manga.id] ?? const <int>{};
    final assignedTags =
        allTags.where((t) => assignedIds.contains(t.id)).toList();
    final hasKeywordRules = allTags.any((t) => t.hasKeywordRules);

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 14),
          Row(
            children: [
              Icon(Icons.science_outlined, size: 15, color: cs.primary),
              const SizedBox(width: 6),
              Text(
                tr('Tag Custom', 'Custom Tags'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in assignedTags)
                Material(
                  color: Color(tag.colorValue).withValues(alpha: 0.22),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                    side: BorderSide(
                      color: Color(tag.colorValue).withValues(alpha: 0.65),
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => _editCustomTags(assignedIds),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: Color(tag.colorValue),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            tag.name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ActionChip(
                avatar: const Icon(Icons.add_rounded, size: 16),
                label: Text(
                  tr('Atur Tag', 'Edit tags'),
                  style: const TextStyle(fontSize: 11.5),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => _editCustomTags(assignedIds),
              ),
              if (hasKeywordRules)
                ActionChip(
                  avatar: const Icon(Icons.auto_fix_high_rounded, size: 15),
                  label: Text(
                    tr('Auto Kata Kunci', 'Auto keywords'),
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: () => _runKeywordAutoTag(allTags),
                ),
              ActionChip(
                avatar: const Icon(Icons.image_search_rounded, size: 15),
                label: Text(
                  tr('Pindai AI', 'AI scan'),
                  style: const TextStyle(fontSize: 11.5),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => runSingleMangaAiVisionScanDialog(
                  context,
                  ref,
                  manga: _manga,
                  chapters: _chapters,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _editCustomTags(Set<int> currentIds) async {
    final picked = await showAssignCustomTagsDialog(
      context,
      ref,
      title: tr('Tag Custom • ${_manga.title}', 'Custom Tags • ${_manga.title}'),
      initialTagIds: currentIds,
    );
    if (picked == null || !mounted) return;
    final db = ref.read(databaseProvider);
    await db.upsertManga(_manga);
    await db.setCustomTagsForManga(_manga.id, picked);
    ref.invalidate(mangaCustomTagMapProvider);
  }

  Future<void> _runKeywordAutoTag(List<CustomTag> allTags) async {
    final matched = CustomTagMatcher.matchingTagsForManga(allTags, _manga);
    if (matched.isEmpty) {
      showAppSnackBar(
        context,
        tr(
          'Tidak ada aturan kata kunci yang cocok pada judul/sinopsis/tag komik ini.',
          'No keyword rules matched this comic\'s title, synopsis, or tags.',
        ),
      );
      return;
    }
    final db = ref.read(databaseProvider);
    await db.upsertManga(_manga);
    await db.addCustomTagsToManga(
      _manga.id,
      {for (final t in matched) t.id: ''},
      assignedBy: 'keyword',
    );
    ref.invalidate(mangaCustomTagMapProvider);
    if (!mounted) return;
    showAppSnackBar(
      context,
      tr(
        'Tag cocok: ${matched.map((t) => t.name).join(', ')}',
        'Matched tags: ${matched.map((t) => t.name).join(', ')}',
      ),
    );
  }

  Widget _buildInteractiveMetaRow(
    BuildContext context, {
    required String label,
    required Widget valueWidget,
    VoidCallback? onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: valueWidget),
          if (onTap != null) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: cs.onSurfaceVariant.withValues(alpha: 0.55),
            ),
          ],
        ],
      ),
    );

    if (onTap == null) return rowContent;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: rowContent,
      ),
    );
  }

  Widget _buildSplitFavoriteButton(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inLib = _manga.inLibrary;
    final bg = inLib
        ? cs.primaryContainer
        : cs.surfaceContainerHighest.withValues(alpha: 0.7);
    final fg = inLib ? cs.onPrimaryContainer : cs.onSurface;
    final border = inLib
        ? cs.primary.withValues(alpha: 0.6)
        : cs.outlineVariant.withValues(alpha: 0.5);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: InkWell(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(12),
                  ),
                  onTap: _toggleLibrary,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          inLib
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 18,
                          color: inLib ? cs.primary : fg,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            inLib ? tr('Di Koleksi', 'In Library') : tr('Tambah ke Koleksi', 'Add to Library'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: fg,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              VerticalDivider(width: 1, thickness: 1, color: border),
              InkWell(
                borderRadius: const BorderRadius.horizontal(
                  right: Radius.circular(12),
                ),
                onTap: _editCategories,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  child: Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 20,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSheetActionBar(
    BuildContext context,
    Chapter? resumeChapter,
    MangaSource? source,
  ) {
    final cs = Theme.of(context).colorScheme;
    final hasBookmarks = _chapters.any((c) => c.isBookmarked);

    Widget modeButton({
      required _DetailViewMode mode,
      required IconData icon,
      required String tooltip,
      required String label,
      bool showDot = false,
    }) {
      final active = !_isSheetMinimized && _viewMode == mode;
      final color = active ? cs.onSurface : cs.onSurfaceVariant;
      return Tooltip(
        message: tooltip,
        child: Material(
          color: active ? cs.surfaceContainerHighest : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _switchViewMode(mode),
            child: Container(
              constraints: const BoxConstraints(minWidth: 52),
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: active
                    ? Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.65),
                      )
                    : null,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Badge(
                    isLabelVisible: showDot && !active,
                    smallSize: 7,
                    child: Icon(icon, size: 20, color: color),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final firstChapter =
        _chapters.isEmpty ? null : _chaptersInReadingOrder().first;
    final readLabel = resumeChapter != null && resumeChapter.lastPageRead > 0
        ? tr('Lanjut', 'Continue')
        : tr('Baca', 'Read');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // The labelled mode buttons shrink to fit on narrow phones instead
          // of pushing the Read button off screen.
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
          modeButton(
            mode: _DetailViewMode.chapters,
            icon: Icons.format_list_bulleted_rounded,
            tooltip: tr('Daftar Chapter', 'Chapter list'),
            label: tr('Chapter', 'Chapters'),
          ),
          const SizedBox(width: 4),
          modeButton(
            mode: _DetailViewMode.pagePreview,
            icon: Icons.grid_view_rounded,
            tooltip: tr('Preview Halaman Chapter (Grid)', 'Page preview (grid)'),
            label: tr('Halaman', 'Pages'),
          ),
          const SizedBox(width: 4),
          modeButton(
            mode: _DetailViewMode.bookmarks,
            icon: hasBookmarks
                ? Icons.bookmark_rounded
                : Icons.bookmark_border_rounded,
            tooltip: tr('Chapter Di-bookmark', 'Bookmarked chapters'),
            label: tr('Bookmark', 'Bookmarks'),
            showDot: hasBookmarks,
          ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: resumeChapter != null
                ? cs.primaryContainer
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(24),
            child: IntrinsicHeight(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InkWell(
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(24),
                    ),
                    onTap: resumeChapter == null
                        ? null
                        : () => _openReader(resumeChapter),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 11,
                      ),
                      child: Text(
                        readLabel,
                        style: TextStyle(
                          color: resumeChapter != null
                              ? cs.onPrimaryContainer
                              : cs.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: cs.surface.withValues(alpha: 0.45),
                  ),
                  PopupMenuButton<String>(
                    tooltip: tr('Opsi Baca', 'Reading options'),
                    enabled: _chapters.isNotEmpty,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(24),
                    ),
                    onSelected: (val) {
                      if (val == 'first' && firstChapter != null) {
                        _openReader(firstChapter, initialPage: 0);
                      } else if (val == 'latest' && _chapters.isNotEmpty) {
                        _openReader(
                          _chaptersInReadingOrder().last,
                          initialPage: 0,
                        );
                      } else if (val == 'mode') {
                        _pickReaderModeOverride();
                      } else if (val == 'preview') {
                        _switchViewMode(_DetailViewMode.pagePreview);
                      }
                    },
                    itemBuilder: (_) => [
                      if (firstChapter != null)
                        PopupMenuItem(
                          value: 'first',
                          child: Text(tr('Mulai dari ${firstChapter.name}', 'Start from ${firstChapter.name}')),
                        ),
                      if (_chapters.isNotEmpty)
                        PopupMenuItem(
                          value: 'latest',
                          child: Text(
                            tr('Buka terbaru (${_chaptersInReadingOrder().last.name})', 'Open latest (${_chaptersInReadingOrder().last.name})'),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'preview',
                        child: Text(tr('Preview halaman grid', 'Page preview grid')),
                      ),
                      PopupMenuItem(
                        value: 'mode',
                        child: Text(tr('Ubah mode baca (Webtoon/RTL/LTR)', 'Change reading mode (Webtoon/RTL/LTR)')),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: resumeChapter != null
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSheetSlivers(
    BuildContext context, {
    required MangaSource? source,
    required Map<String, String> headers,
    required List<Chapter> chaptersToShow,
    required double bottomSafe,
  }) {
    final cs = Theme.of(context).colorScheme;

    if (_loading && _chapters.isEmpty) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }

    if (_error != null && _chapters.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: ErrorStateView(
            error: _error!,
            compact: true,
            onRetry: () => _refreshFromSource(forceRefresh: true),
            onOpenWebView: source != null && !source.isLocal
                ? _openInternalWebView
                : null,
          ),
        ),
      ];
    }

    // ==================== PAGE PREVIEW GRID MODE ====================
    if (_viewMode == _DetailViewMode.pagePreview) {
      return _buildPagePreviewSlivers(
        context,
        headers: headers,
        bottomSafe: bottomSafe,
      );
    }

    // ==================== CHAPTER LIST / BOOKMARKS MODE ====================
    return [
      SliverToBoxAdapter(
        child: _buildChapterToolbar(context, chaptersToShow.length),
      ),
      if (chaptersToShow.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _viewMode == _DetailViewMode.bookmarks
                        ? Icons.bookmark_border_rounded
                        : Icons.menu_book_outlined,
                    size: 42,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.55),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _viewMode == _DetailViewMode.bookmarks
                        ? tr(
                            'Belum ada chapter yang di-bookmark',
                            'No bookmarked chapters yet',
                          )
                        : _chapters.isEmpty
                            ? tr(
                                'Sumber ini belum punya chapter untuk komik ini.',
                                'This source has no chapters for this comic.',
                              )
                            : tr(
                                'Tidak ada chapter yang cocok dengan filter.',
                                'No chapters match the filter.',
                              ),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    textAlign: TextAlign.center,
                  ),
                  if (_viewMode != _DetailViewMode.bookmarks &&
                      _chapters.isEmpty &&
                      source != null &&
                      !source.isLocal) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          icon: const Icon(Icons.travel_explore_rounded, size: 18),
                          label: Text(
                            tr('Cari di sumber lain', 'Search other sources'),
                          ),
                          onPressed: () => _openOtherSources(
                            MangaMetadataParser.parse(_manga).originalTitle,
                          ),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.public_rounded, size: 18),
                          label: Text(tr('Buka di WebView', 'Open in WebView')),
                          onPressed: _openInternalWebView,
                        ),
                      ],
                    ),
                  ] else if (_viewMode != _DetailViewMode.bookmarks &&
                      _chapters.isNotEmpty &&
                      _filter != _ChapterFilter.all) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () =>
                          setState(() => _filter = _ChapterFilter.all),
                      child: Text(tr('Tampilkan semua chapter', 'Show all chapters')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        )
      else
        SliverList.separated(
          itemCount: chaptersToShow.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) =>
              _buildChapterTile(context, chaptersToShow[index], source),
        ),
      SliverToBoxAdapter(child: SizedBox(height: 24 + bottomSafe)),
    ];
  }

  List<Widget> _buildPagePreviewSlivers(
    BuildContext context, {
    required Map<String, String> headers,
    required double bottomSafe,
  }) {
    final cs = Theme.of(context).colorScheme;
    final ordered = _chaptersInReadingOrder();
    final activeChapter = _resolvePreviewChapter();

    if (activeChapter == null) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: Text(tr('Belum ada chapter untuk di-preview.', 'No chapters to preview yet.'))),
        ),
      ];
    }

    final idx = ordered.indexWhere((c) => c.id == activeChapter.id);
    final prevChapter = idx > 0 ? ordered[idx - 1] : null;
    final nextChapter =
        (idx >= 0 && idx < ordered.length - 1) ? ordered[idx + 1] : null;
    final pages = _previewPagesCache[activeChapter.id];
    final splitSize =
        ref.watch(settingsProvider).value?.chapterSplitSize ??
            ChapterPartSlicer.defaultChunkSize;
    final previewParts = pages == null
        ? const <ChapterPart>[]
        : ChapterPartSlicer.buildParts(pages.length, chunkSize: splitSize);
    final hasPreviewParts = previewParts.length > 1;
    final activePreviewPartIdx = hasPreviewParts
        ? (_previewPartIdxByChapter[activeChapter.id] ??
                ChapterPartSlicer.partIndexForGlobalPage(
                  previewParts,
                  activeChapter.lastPageRead,
                ))
            .clamp(0, previewParts.length - 1)
        : 0;
    final activePreviewPart =
        previewParts.isNotEmpty ? previewParts[activePreviewPartIdx] : null;
    final visiblePages = (pages != null && activePreviewPart != null)
        ? pages.sublist(activePreviewPart.startPage, activePreviewPart.endPage)
        : pages;
    final previewStartOffset = activePreviewPart?.startPage ?? 0;

    return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: _pickPreviewChapterDialog,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              activeChapter.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.unfold_more_rounded,
                            size: 18,
                            color: cs.onSurfaceVariant,
                          ),
                          if (pages != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              tr('${pages.length} hal', '${pages.length} pages'),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: tr('Chapter sebelumnya', 'Previous chapter'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: prevChapter == null
                      ? null
                      : () => _loadPreviewPagesFor(prevChapter),
                ),
                IconButton(
                  tooltip: tr('Chapter berikutnya', 'Next chapter'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: nextChapter == null
                      ? null
                      : () => _loadPreviewPagesFor(nextChapter),
                ),
              ],
            ),
          ),
        ),
        if (_loadingPreviewPages)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 10),
                  Text(tr('Memuat preview halaman chapter...', 'Loading page preview...')),
                ],
              ),
            ),
          )
        else if (_previewPagesError != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: ErrorStateView(
              error: _previewPagesError!,
              compact: true,
              onRetry: () => _loadPreviewPagesFor(activeChapter, force: true),
              onOpenWebView: _openInternalWebView,
            ),
          )
        else if (visiblePages == null || visiblePages.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                tr('Tidak ada halaman tersedia untuk chapter ini.', 'No pages available for this chapter.'),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          )
        else ...[
          if (hasPreviewParts)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: previewParts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, pIdx) {
                    final part = previewParts[pIdx];
                    return ChoiceChip(
                      key: ValueKey('detail-preview-part-$pIdx'),
                      label: Text(
                        part.shortLabel(),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: pIdx == activePreviewPartIdx,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() {
                        _previewPartIdxByChapter[activeChapter.id] = pIdx;
                      }),
                    );
                  },
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + bottomSafe),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.crossAxisExtent < 520
                    ? 5
                    : (constraints.crossAxisExtent / 115).floor().clamp(5, 8);
                // Decode thumbnails at the tile's real pixel size instead of a
                // fixed width, and cap the height so long webtoon strips don't
                // turn into giant textures (the main source of jank here).
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final tileWidth =
                    (constraints.crossAxisExtent - 8 * (cols - 1)) / cols;
                final decodeWidth = (tileWidth * dpr).ceil().clamp(64, 360);
                final decodeHeight = decodeWidth * 8;
                return SliverGrid.builder(
                  addAutomaticKeepAlives: false,
                  itemCount: visiblePages.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 10,
                    childAspectRatio: 0.66,
                  ),
                  itemBuilder: (context, localIdx) {
                    final page = visiblePages[localIdx];
                    final globalIdx = previewStartOffset + localIdx;
                    final isLastRead = activeChapter.lastPageRead == globalIdx &&
                        activeChapter.lastPageRead > 0;
                    return _buildPagePreviewTile(
                      context,
                      chapter: activeChapter,
                      page: page,
                      displayNumber: globalIdx + 1,
                      isLastRead: isLastRead,
                      defaultHeaders: headers,
                      decodeWidth: decodeWidth,
                      decodeHeight: decodeHeight,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ];
  }

  Widget _buildPagePreviewTile(
    BuildContext context, {
    required Chapter chapter,
    required PageItem page,
    required int displayNumber,
    required bool isLastRead,
    required Map<String, String> defaultHeaders,
    required int decodeWidth,
    required int decodeHeight,
  }) {
    final cs = Theme.of(context).colorScheme;
    final reqHeaders = page.headers.isNotEmpty ? page.headers : defaultHeaders;

    Widget imageWidget;
    if (page.memoryBytes != null) {
      imageWidget = UniversalImage.memory(
        page.memoryBytes!,
        fit: BoxFit.cover,
        memCacheWidth: decodeWidth,
        memCacheHeight: decodeHeight,
        errorBuilder: (_) => _pageErrorBox(cs),
      );
    } else if (page.localFilePath != null && page.localFilePath!.isNotEmpty) {
      imageWidget = UniversalImage.file(
        File(page.localFilePath!),
        fit: BoxFit.cover,
        memCacheWidth: decodeWidth,
        memCacheHeight: decodeHeight,
        errorBuilder: (_) => _pageErrorBox(cs),
      );
    } else if (page.imageUrl != null && page.imageUrl!.startsWith('http')) {
      // Loaded a few at a time (see ThumbnailLoadPool) so a 40-page chapter
      // doesn't download and decode everything in the same instant.
      imageWidget = GatedNetworkThumbnail(
        key: ValueKey(page.imageUrl),
        url: page.imageUrl!,
        headers: reqHeaders,
        decodeWidth: decodeWidth,
        decodeHeight: decodeHeight,
        placeholder: (_) => Container(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        ),
        errorBuilder: (_) => _pageErrorBox(cs),
      );
    } else {
      imageWidget = _pageErrorBox(cs);
    }

    return Material(
      color: cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openReader(chapter, initialPage: page.index),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Each tile repaints on its own when its image arrives, instead of
            // dragging the whole grid into the repaint.
            RepaintBoundary(child: imageWidget),
            if (isLastRead)
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.primary, width: 2.2),
                ),
              ),
            Positioned(
              right: 5,
              bottom: 5,
              child: Container(
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  shape: displayNumber < 100
                      ? BoxShape.circle
                      : BoxShape.rectangle,
                  borderRadius:
                      displayNumber < 100 ? null : BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  '$displayNumber',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageErrorBox(ColorScheme cs) {
    return Container(
      color: cs.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.broken_image_outlined,
        size: 20,
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
    );
  }

  Widget _buildChapterToolbar(BuildContext context, int count) {
    final isBookmarks = _viewMode == _DetailViewMode.bookmarks;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
      child: Row(
        children: [
          Text(
            isBookmarks ? tr('$count Bookmark', '$count bookmarks') : tr('$count Chapter', '$count chapters'),
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const Spacer(),
          if (!isBookmarks)
            PopupMenuButton<_ChapterFilter>(
              tooltip: tr('Filter Chapter', 'Filter chapters'),
              initialValue: _filter,
              icon: Badge(
                isLabelVisible: _filter != _ChapterFilter.all,
                child: const Icon(Icons.filter_list_rounded, size: 20),
              ),
              onSelected: (f) => setState(() => _filter = f),
              itemBuilder: (_) => [
                PopupMenuItem(value: _ChapterFilter.all, child: Text(tr('Semua', 'All'))),
                PopupMenuItem(
                  value: _ChapterFilter.unread,
                  child: Text(tr('Belum Dibaca', 'Unread')),
                ),
                PopupMenuItem(
                  value: _ChapterFilter.downloaded,
                  child: Text(tr('Terunduh', 'Downloaded')),
                ),
                PopupMenuItem(
                  value: _ChapterFilter.bookmarked,
                  child: Text(tr('Di-bookmark', 'Bookmarked')),
                ),
              ],
            ),
          IconButton(
            tooltip:
                _sortDescending ? tr('Urutkan Terlama dulu', 'Sort oldest first') : tr('Urutkan Terbaru dulu', 'Sort newest first'),
            icon: Icon(
              _sortDescending
                  ? Icons.arrow_downward_rounded
                  : Icons.arrow_upward_rounded,
              size: 20,
            ),
            onPressed: () =>
                setState(() => _sortDescending = !_sortDescending),
          ),
        ],
      ),
    );
  }

  Widget _buildChapterTile(
    BuildContext context,
    Chapter ch,
    MangaSource? source,
  ) {
    final cs = Theme.of(context).colorScheme;
    final selected = _selectedChapterIds.contains(ch.id);
    final isRead = ch.isRead;
    final knownPages = _previewPagesCache[ch.id]?.length ?? ch.totalPages;
    final splitSize =
        ref.watch(settingsProvider).value?.chapterSplitSize ??
            ChapterPartSlicer.defaultChunkSize;
    final parts = ChapterPartSlicer.buildParts(
      knownPages,
      chunkSize: splitSize,
    );
    final showPartChips = parts.length > 1 && !_isSelecting;

    final subtitleParts = <String>[
      if (ch.uploadedAt > 0) Formatters.relativeTime(ch.uploadedAt),
      if (knownPages > 0) tr('$knownPages hal', '$knownPages pages'),
      if (ch.lastPageRead > 0 && !isRead) tr('Hal ${ch.lastPageRead + 1}', 'Page ${ch.lastPageRead + 1}'),
      if (ch.scanlator.isNotEmpty) ch.scanlator,
    ];

    final tile = ListTile(
      selected: selected,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.35),
      onLongPress: () {
        setState(() {
          if (selected) {
            _selectedChapterIds.remove(ch.id);
          } else {
            _selectedChapterIds.add(ch.id);
          }
        });
      },
      onTap: () {
        if (_isSelecting) {
          setState(() {
            if (selected) {
              _selectedChapterIds.remove(ch.id);
            } else {
              _selectedChapterIds.add(ch.id);
            }
          });
        } else {
          _openReader(ch);
        }
      },
      leading: ch.isBookmarked
          ? Icon(Icons.bookmark_rounded, color: cs.primary)
          : null,
      title: Text(
        ch.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: isRead ? FontWeight.normal : FontWeight.w600,
          color: isRead ? cs.onSurface.withValues(alpha: 0.45) : null,
        ),
      ),
      subtitle: subtitleParts.isNotEmpty
          ? Text(
              subtitleParts.join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isRead
                    ? cs.onSurfaceVariant.withValues(alpha: 0.5)
                    : cs.onSurfaceVariant,
              ),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (source != null && !source.isLocal)
            ch.isDownloaded
                ? IconButton(
                    tooltip: tr('Hapus Unduhan', 'Delete download'),
                    icon: Icon(Icons.download_done_rounded, color: cs.tertiary),
                    onPressed: () async {
                      await ref
                          .read(downloadServiceProvider)
                          .deleteDownloadedChapter(ch);
                      await _reloadLocalOnly();
                    },
                  )
                : IconButton(
                    tooltip: tr('Unduh Offline', 'Download for offline'),
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () {
                      ref.read(downloadServiceProvider).enqueueChapter(
                            manga: _manga,
                            chapter: ch,
                            source: source,
                          );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            tr('Mengunduh ${ch.name}...', 'Downloading ${ch.name}...'),
                          ),
                        ),
                      );
                    },
                  ),
          PopupMenuButton<String>(
            tooltip: tr('Opsi chapter', 'Chapter options'),
            icon: const Icon(Icons.more_vert_rounded, size: 20),
            onSelected: (action) async {
              if (action == 'preview') {
                setState(() {
                  _previewChapterId = ch.id;
                  _viewMode = _DetailViewMode.pagePreview;
                });
                if (_isSheetMinimized) {
                  _animateSheetTo(0.60);
                }
                _loadPreviewPagesFor(ch);
              } else if (action == 'bookmark') {
                await ref
                    .read(databaseProvider)
                    .toggleChapterBookmark(ch.id, !ch.isBookmarked);
                await _reloadLocalOnly();
              } else if (action == 'mark_prev_read') {
                final messenger = ScaffoldMessenger.of(context);
                final prevIds = MangaDetailScreen.previousChapterIds(
                  _chapters,
                  ch,
                  mangaTitle: _manga.title,
                );
                if (prevIds.isNotEmpty) {
                  await ref
                      .read(databaseProvider)
                      .markChaptersRead(prevIds, true);
                  await _reloadLocalOnly();
                }
                if (mounted) {
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        prevIds.isEmpty
                            ? tr('Tidak ada chapter sebelumnya.', 'No previous chapters.')
                            : tr(
                                '${prevIds.length} chapter sebelumnya ditandai sudah dibaca',
                                '${prevIds.length} previous chapters marked as read',
                              ),
                      ),
                    ),
                  );
                }
              } else if (action == 'select') {
                setState(() => _selectedChapterIds.add(ch.id));
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'preview',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.grid_view_rounded),
                  title: Text(tr('Lihat halaman (preview)', 'Preview pages')),
                ),
              ),
              PopupMenuItem(
                value: 'bookmark',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    ch.isBookmarked
                        ? Icons.bookmark_remove_outlined
                        : Icons.bookmark_add_outlined,
                  ),
                  title: Text(
                    ch.isBookmarked
                        ? tr('Hapus bookmark', 'Remove bookmark')
                        : tr('Bookmark chapter ini', 'Bookmark this chapter'),
                  ),
                ),
              ),
              PopupMenuItem(
                value: 'mark_prev_read',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.done_all_rounded),
                  title: Text(
                    tr(
                      'Tandai chapter sebelumnya dibaca',
                      'Mark previous chapters as read',
                    ),
                  ),
                ),
              ),
              PopupMenuItem(
                value: 'select',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.checklist_rounded),
                  title: Text(tr('Pilih beberapa chapter', 'Select chapters')),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (!showPartChips) return tile;

    final currentPartIdx = ch.lastPageRead > 0
        ? ChapterPartSlicer.partIndexForGlobalPage(parts, ch.lastPageRead)
        : -1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        tile,
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            itemCount: parts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, pIdx) {
              final part = parts[pIdx];
              final isCurrent = pIdx == currentPartIdx && !isRead;
              return ActionChip(
                key: ValueKey('detail-chapter-part-${ch.id}-$pIdx'),
                label: Text(
                  part.shortLabel(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                    color: isCurrent ? cs.onPrimaryContainer : cs.onSurface,
                  ),
                ),
                backgroundColor: isCurrent ? cs.primaryContainer : null,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onPressed: () => _openReader(ch, initialPage: part.startPage),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Shown under the cover when the current source returned no chapters
/// (e.g. licensed titles removed from MangaDex), so the reader isn't left at
/// a dead end and gets a one-tap way to find the comic elsewhere.
class _NoChaptersNotice extends StatelessWidget {
  const _NoChaptersNotice({
    required this.onSearchOtherSources,
    this.onOpenWebView,
  });

  final VoidCallback onSearchOtherSources;
  final VoidCallback? onOpenWebView;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('detail-no-chapters-notice'),
      color: cs.errorContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 20, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      'Sumber ini belum punya chapter untuk komik ini',
                      'This source has no chapters for this comic',
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tr(
                'Bisa karena perlu login/verifikasi di WebView, atau chapternya belum tersedia. Coba buka di WebView atau cari di sumber lain.',
                'It may need login or verification in WebView, or chapters are unavailable here. Try opening WebView or searching another source.',
              ),
              style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.travel_explore_rounded, size: 18),
                  label: Text(tr('Cari di sumber lain', 'Search other sources')),
                  onPressed: onSearchOtherSources,
                ),
                if (onOpenWebView != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.public_rounded, size: 18),
                    label: Text(tr('Buka di WebView', 'Open in WebView')),
                    onPressed: onOpenWebView,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
