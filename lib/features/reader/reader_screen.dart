import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/utils/chapter_ordering.dart';
import '../../core/utils/security_guard.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/universal_image.dart';
import '../../extensions/engines/local_source.dart';
import '../../extensions/engines/native_mihon_source.dart';
import '../../extensions/manga_source.dart';
import '../../models/app_settings.dart';
import '../../models/chapter.dart';
import '../../models/enums.dart';
import '../../models/manga.dart';
import '../../models/page_item.dart';
import '../../providers/app_providers.dart';
import '../../services/reader_platform_service.dart';
import '../../services/webview_platform_service.dart';
import 'chapter_part_slicer.dart';
import 'reader_paging.dart';
import '../../core/l10n/app_language.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.manga,
    required this.chapters,
    required this.initialChapter,
    this.initialPage = 0,
  });

  final Manga manga;
  final List<Chapter> chapters;
  final Chapter initialChapter;
  final int initialPage;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen>
    with SingleTickerProviderStateMixin {
  static const Duration _wheelTurnCooldown = Duration(milliseconds: 180);
  static const double _webtoonTopPadding = 40;
  static const double _webtoonLeadingCardHeight = 132;

  final FocusNode _keyboardFocus = FocusNode();
  final GlobalKey _webtoonViewportKey = GlobalKey();
  final TransformationController _webtoonTransformCtrl =
      TransformationController();
  final Map<int, GlobalKey> _webtoonItemKeys = {};
  final Map<int, double> _webtoonItemHeights = {};
  final Map<int, int> _pageRetrySeeds = {};
  final Set<int> _preloadedPages = <int>{};
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);

  PageController? _pageController;
  ScrollController? _webtoonScrollController;
  DateTime _lastWheelTurnAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastWebtoonDetectAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _webtoonScrollTimer;
  Timer? _saveProgressTimer;
  int? _pendingSavePage;

  late List<Chapter> _orderedChapters; // oldest -> newest for prev/next nav
  late int _chapterIdx;
  late Chapter _currentChapter;

  List<PageItem> _allPages = const [];
  List<ChapterPart> _parts = const [];
  int _partIdx = 0;
  late int _chapterSplitSize;

  /// Active slice of pages currently mounted in the reader (max ~40 pages when
  /// chapter splitting is active so huge galleries stay fast & cool).
  List<PageItem> _pages = const [];
  bool _loading = true;
  String? _error;

  int _currentPage = 0;
  bool _showOverlay = true;
  late ReaderMode _activeMode;
  late ReaderBgOption _activeBg;
  double _webtoonZoom = 1.0;
  double _webtoonPinchScale = 1.0;

  // Paged mode: current PageView item (may be a transition card).
  int _currentItem = 0;
  late bool _transitionsEnabled;

  // Webtoon auto-scroll
  Ticker? _autoScrollTicker;
  Duration _lastAutoScrollTick = Duration.zero;
  bool _autoScrolling = false;
  late int _autoScrollLevel;

  // Night dimmer & colour tint (percent values, persisted on change end)
  late int _dimPercent;
  late int _tintPercent;
  late int _tintColor;

  // Android integrations
  bool _volumeKeysActive = false;
  late bool _immersiveEnabled;
  late ReaderOrientationOption _orientationOption;
  late bool _webtoonTapScroll;

  @override
  void initState() {
    super.initState();
    _orderedChapters = ChapterOrdering.sortAscending(
      widget.chapters,
      mangaTitle: widget.manga.title,
    );

    _chapterIdx = _orderedChapters.indexWhere(
      (c) => c.id == widget.initialChapter.id,
    );
    if (_chapterIdx < 0) {
      _orderedChapters = [widget.initialChapter];
      _chapterIdx = 0;
    }
    _currentChapter = _orderedChapters[_chapterIdx];

    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    _activeMode = widget.manga.readerModeOverride ?? settings.defaultReaderMode;
    _activeBg = settings.readerBgOption;
    _transitionsEnabled = settings.showChapterTransition;
    _autoScrollLevel = settings.autoScrollSpeed;
    _dimPercent = settings.readerDimPercent;
    _tintPercent = settings.readerTintPercent;
    _tintColor = settings.readerTintColor;
    _immersiveEnabled = settings.immersiveReader;
    _orientationOption = settings.readerOrientation;
    _webtoonTapScroll = settings.webtoonTapScroll;
    _chapterSplitSize = settings.chapterSplitSize;

    _syncVolumeKeys(settings.volumeKeyNavigation);
    _applyOrientation(_orientationOption);
    _applySystemUi();

    _loadChapter(_currentChapter, startPage: widget.initialPage);
  }

  @override
  void dispose() {
    _webtoonScrollTimer?.cancel();
    _flushPendingProgress();
    _autoScrollTicker?.dispose();
    if (_volumeKeysActive) {
      ReaderPlatformService.disableVolumeKeyNavigation();
    }
    if (_immersiveEnabled) {
      ReaderPlatformService.exitImmersive();
    }
    if (Platform.isAndroid && _orientationOption != ReaderOrientationOption.auto) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    _currentPageNotifier.dispose();
    _keyboardFocus.dispose();
    _webtoonTransformCtrl.dispose();
    _pageController?.dispose();
    _webtoonScrollController?.dispose();
    super.dispose();
  }

  void _setCurrentPage(int page) {
    _currentPage = page;
    if (_currentPageNotifier.value != page) {
      _currentPageNotifier.value = page;
    }
  }

  bool get _isDoublePage =>
      _activeMode == ReaderMode.doublePageRtl ||
      _activeMode == ReaderMode.doublePageLtr;

  bool get _isRtl =>
      _activeMode == ReaderMode.mangaRtl ||
      _activeMode == ReaderMode.doublePageRtl;

  ReaderPagedLayout _layoutFor(int pageCount) => ReaderPagedLayout(
    pageCount: pageCount,
    doublePage: _isDoublePage,
    withTransitions: _transitionsEnabled,
  );

  ReaderPagedLayout get _pagedLayout => _layoutFor(_pages.length);

  bool get _hasPrevChapter => _chapterIdx > 0;

  bool get _hasNextChapter => _chapterIdx < _orderedChapters.length - 1;

  ChapterPart? get _activePart =>
      (_partIdx >= 0 && _partIdx < _parts.length) ? _parts[_partIdx] : null;

  bool get _isSplitChapter => _parts.length > 1;

  int get _partStartPage => _activePart?.startPage ?? 0;

  int _toGlobalPage(int localPage) {
    if (_allPages.isEmpty) return 0;
    return (_partStartPage + localPage).clamp(0, _allPages.length - 1);
  }

  int get _globalCurrentPage => _toGlobalPage(_currentPage);

  bool get _hasPrevStep => _partIdx > 0 || _hasPrevChapter;

  bool get _hasNextStep =>
      (_isSplitChapter && _partIdx < _parts.length - 1) || _hasNextChapter;

  int get _webtoonLeadingCount => _transitionsEnabled ? 1 : 0;

  // ==================== OVERLAY & PLATFORM ====================

  void _setOverlay(bool visible) {
    if (_showOverlay == visible) return;
    setState(() => _showOverlay = visible);
    _applySystemUi();
  }

  void _toggleOverlay() => _setOverlay(!_showOverlay);

  void _applyOrientation(ReaderOrientationOption option) {
    if (!Platform.isAndroid) return;
    switch (option) {
      case ReaderOrientationOption.auto:
        SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      case ReaderOrientationOption.portrait:
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
      case ReaderOrientationOption.landscape:
        SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
    }
  }

  void _handleWebtoonTapUp(TapUpDetails details) {
    if (!_webtoonTapScroll) {
      _toggleOverlay();
      return;
    }
    final ctrl = _webtoonScrollController;
    if (ctrl == null || !ctrl.hasClients) {
      _toggleOverlay();
      return;
    }
    final h = MediaQuery.sizeOf(context).height;
    final y = details.globalPosition.dy;
    final step = h * 0.75;
    if (y < h * 0.25) {
      final target = (ctrl.offset - step).clamp(0.0, ctrl.position.maxScrollExtent);
      ctrl.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else if (y > h * 0.75) {
      final target = (ctrl.offset + step).clamp(0.0, ctrl.position.maxScrollExtent);
      ctrl.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else {
      _toggleOverlay();
    }
  }

  /// Immersive (Android): hide system bars while the reader HUD is hidden.
  void _applySystemUi() {
    if (!_immersiveEnabled) return;
    if (_showOverlay) {
      ReaderPlatformService.exitImmersive();
    } else {
      ReaderPlatformService.enterImmersive();
    }
  }

  void _syncVolumeKeys(bool enabled) {
    if (enabled && !_volumeKeysActive) {
      _volumeKeysActive = true;
      ReaderPlatformService.enableVolumeKeyNavigation(_onVolumeKey);
    } else if (!enabled && _volumeKeysActive) {
      _volumeKeysActive = false;
      ReaderPlatformService.disableVolumeKeyNavigation();
    }
  }

  void _onVolumeKey(VolumeKeyDirection direction) {
    if (!mounted || _loading) return;
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    var forward = direction == VolumeKeyDirection.down;
    if (settings.invertVolumeKeys) forward = !forward;
    _stepPage(forward ? 1 : -1);
  }

  // ==================== AUTO-SCROLL (WEBTOON) ====================

  void _startAutoScroll() {
    if (_activeMode != ReaderMode.webtoon || _pages.isEmpty) return;
    final ctrl = _webtoonScrollController;
    if (ctrl == null || !ctrl.hasClients) return;
    if (ctrl.offset >= ctrl.position.maxScrollExtent - 1) return;
    _autoScrollTicker ??= createTicker(_onAutoScrollTick);
    _lastAutoScrollTick = Duration.zero;
    if (!_autoScrollTicker!.isActive) _autoScrollTicker!.start();
    setState(() => _autoScrolling = true);
    _setOverlay(false);
  }

  void _stopAutoScroll() {
    if (!_autoScrolling && !(_autoScrollTicker?.isActive ?? false)) return;
    _autoScrollTicker?.stop();
    if (mounted) setState(() => _autoScrolling = false);
  }

  void _toggleAutoScroll() =>
      _autoScrolling ? _stopAutoScroll() : _startAutoScroll();

  void _onAutoScrollTick(Duration elapsed) {
    final ctrl = _webtoonScrollController;
    if (!_autoScrolling || ctrl == null || !ctrl.hasClients) return;
    final dt = (elapsed - _lastAutoScrollTick).inMicroseconds / 1e6;
    _lastAutoScrollTick = elapsed;
    if (dt <= 0 || dt > 0.5) return; // skip first frame & long hiccups

    final maxScroll = ctrl.position.maxScrollExtent;
    final next =
        ctrl.offset +
        AppSettings.autoScrollPixelsPerSecond(_autoScrollLevel) * dt;
    if (next >= maxScroll) {
      ctrl.jumpTo(maxScroll);
      _stopAutoScroll(); // reached the end-of-chapter card
      return;
    }
    ctrl.jumpTo(next);
  }

  void _setAutoScrollLevel(int level, {bool persist = true}) {
    setState(() => _autoScrollLevel = level.clamp(1, 10));
    if (persist) {
      ref
          .read(settingsProvider.notifier)
          .updateSettings((s) => s.copyWith(autoScrollSpeed: _autoScrollLevel));
    }
  }

  Future<void> _loadChapter(
    Chapter chapter, {
    int startPage = 0,
    bool forceRefresh = false,
  }) async {
    _webtoonScrollTimer?.cancel();
    _flushPendingProgress();
    _stopAutoScroll();
    setState(() {
      _currentChapter = chapter;
      _loading = true;
      _error = null;
      _allPages = const [];
      _parts = const [];
      _partIdx = 0;
      _pages = const [];
      _pageRetrySeeds.clear();
      _preloadedPages.clear();
      _webtoonItemKeys.clear();
      _webtoonItemHeights.clear();
      _resetWebtoonPinch(notify: false);
    });

    try {
      List<PageItem> loaded;
      if (chapter.isDownloaded && chapter.downloadPath.isNotEmpty) {
        loaded = await LocalSource.loadPagesFromLocalPath(chapter.downloadPath);
      } else {
        final source = ref
            .read(sourceRegistryProvider)
            .getById(widget.manga.sourceId);
        if (source == null) {
          throw Exception(tr('Extension untuk komik ini sedang tidak aktif.', 'The extension for this comic is disabled.'));
        }
        loaded = source is NativeMihonSource
            ? await source.fetchChapterPagesWithOptions(
                chapter,
                forceRefresh: forceRefresh,
              )
            : await source.fetchChapterPages(chapter);
      }

      if (!mounted) return;
      final clampedGlobal = loaded.isEmpty
          ? 0
          : startPage.clamp(0, loaded.length - 1);
      final parts = ChapterPartSlicer.buildParts(
        loaded.length,
        chunkSize: _chapterSplitSize,
      );
      final targetPartIdx = ChapterPartSlicer.partIndexForGlobalPage(
        parts,
        clampedGlobal,
      );
      final activePart = parts.isEmpty ? null : parts[targetPartIdx];
      final slice = activePart == null
          ? const <PageItem>[]
          : loaded.sublist(activePart.startPage, activePart.endPage);
      final localStart = activePart == null || slice.isEmpty
          ? 0
          : (clampedGlobal - activePart.startPage).clamp(0, slice.length - 1);

      _recreateControllers(localStart, pageCount: slice.length);
      _setCurrentPage(localStart);
      setState(() {
        _allPages = loaded;
        _parts = parts;
        _partIdx = targetPartIdx;
        _pages = slice;
        _loading = false;
      });

      if (loaded.isNotEmpty) {
        _saveProgress(localStart);
        _preloadAround(localStart);
        if (_activeMode == ReaderMode.webtoon && localStart > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _jumpWebtoonToPage(localStart, animate: false);
          });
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

  void _goToPart(
    int targetPartIdx, {
    int? targetGlobalPage,
    bool fromEnd = false,
  }) {
    if (targetPartIdx < 0 || targetPartIdx >= _parts.length) return;
    _webtoonScrollTimer?.cancel();
    _flushPendingProgress();
    _stopAutoScroll();

    // Release decoded bitmaps from the previous part to keep RAM flat & prevent
    // thermal throttling on 100+ page single-chapter galleries.
    PaintingBinding.instance.imageCache.clear();

    final part = _parts[targetPartIdx];
    final slice = _allPages.sublist(part.startPage, part.endPage);
    final localStart = slice.isEmpty
        ? 0
        : targetGlobalPage != null
            ? (targetGlobalPage - part.startPage).clamp(0, slice.length - 1)
            : (fromEnd ? slice.length - 1 : 0);

    _pageRetrySeeds.clear();
    _preloadedPages.clear();
    _recreateControllers(localStart, pageCount: slice.length);
    _setCurrentPage(localStart);
    setState(() {
      _partIdx = targetPartIdx;
      _pages = slice;
    });

    if (slice.isNotEmpty) {
      _saveProgress(localStart);
      _preloadAround(localStart);
      if (_activeMode == ReaderMode.webtoon && localStart > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _jumpWebtoonToPage(localStart, animate: false);
        });
      }
    }
  }

  void _applyChapterSplitSize(int nextSize) {
    final globalBefore = _globalCurrentPage;
    _chapterSplitSize = nextSize;
    ref
        .read(settingsProvider.notifier)
        .updateSettings((s) => s.copyWith(chapterSplitSize: nextSize));
    if (_allPages.isEmpty) {
      setState(() {});
      return;
    }
    final nextParts = ChapterPartSlicer.buildParts(
      _allPages.length,
      chunkSize: nextSize,
    );
    final nextIdx = ChapterPartSlicer.partIndexForGlobalPage(
      nextParts,
      globalBefore,
    );
    _parts = nextParts;
    _goToPart(nextIdx, targetGlobalPage: globalBefore);
  }

  void _goToNextStep() {
    if (_isSplitChapter && _partIdx < _parts.length - 1) {
      _goToPart(_partIdx + 1);
      return;
    }
    _goToChapter(_chapterIdx + 1);
  }

  void _goToPrevStep({bool fromEnd = false}) {
    if (_isSplitChapter && _partIdx > 0) {
      _goToPart(_partIdx - 1, fromEnd: fromEnd);
      return;
    }
    _goToChapter(_chapterIdx - 1, fromEnd: fromEnd);
  }

  Future<String> _resolveChapterWebUrl(MangaSource? source) async {
    if (source is NativeMihonSource) {
      final chUrl = await source.resolveChapterWebUrl(_currentChapter);
      if (SecurityGuard.safeLaunchableHttpUri(chUrl) != null) return chUrl;
      final mangaUrl = await source.resolveMangaWebUrl(widget.manga);
      if (SecurityGuard.safeLaunchableHttpUri(mangaUrl) != null) return mangaUrl;
    }
    final rawCh = _currentChapter.url.trim();
    if (SecurityGuard.safeLaunchableHttpUri(rawCh) != null) return rawCh;
    if (source != null && source.baseUrl.trim().isNotEmpty) {
      final base = source.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
      if (rawCh.isNotEmpty) {
        final joined = rawCh.startsWith('/') ? '$base$rawCh' : '$base/$rawCh';
        if (SecurityGuard.safeLaunchableHttpUri(joined) != null) return joined;
      }
      if (SecurityGuard.safeLaunchableHttpUri(source.baseUrl) != null) {
        return source.baseUrl;
      }
    }
    return '';
  }

  Future<void> _openChapterInWebView() async {
    final source = ref.read(sourceRegistryProvider).getById(widget.manga.sourceId);
    final url = await _resolveChapterWebUrl(source);
    if (url.isEmpty) return;
    final ua = ref.read(settingsProvider).value?.customUserAgent ?? '';
    final opened = await WebViewPlatformService.openWebView(
      url: url,
      title: '${widget.manga.title} • ${_currentChapter.name}',
      userAgent: ua,
    );
    if (opened && mounted) {
      if (source is NativeMihonSource) {
        await source.clearHttpCache();
      }
      await _loadChapter(
        _currentChapter,
        startPage: _globalCurrentPage,
        forceRefresh: true,
      );
    } else if (!opened) {
      final uri = SecurityGuard.safeLaunchableHttpUri(url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    }
  }

  void _recreateControllers(int targetPage, {int? pageCount}) {
    _stopAutoScroll();
    _pageController?.dispose();
    _webtoonScrollController?.dispose();
    _webtoonItemKeys.clear();
    _webtoonItemHeights.clear();
    _resetWebtoonPinch(notify: false);

    final layout = _layoutFor(pageCount ?? _pages.length);
    _currentItem = layout.itemForPage(targetPage);
    _pageController = PageController(initialPage: _currentItem);
    _webtoonScrollController = ScrollController();
    _webtoonScrollController!.addListener(_onWebtoonScroll);
  }

  void _resetWebtoonPinch({bool notify = true}) {
    _webtoonTransformCtrl.value = Matrix4.identity();
    if (notify) {
      if (_webtoonPinchScale != 1.0) {
        setState(() => _webtoonPinchScale = 1.0);
      }
    } else {
      _webtoonPinchScale = 1.0;
    }
  }

  void _syncWebtoonPinchScale({bool snapIfNearOne = false}) {
    final scale = _webtoonTransformCtrl.value.getMaxScaleOnAxis();
    if (snapIfNearOne && scale <= 1.03) {
      _webtoonTransformCtrl.value = Matrix4.identity();
      if (_webtoonPinchScale != 1.0) {
        setState(() => _webtoonPinchScale = 1.0);
      }
      return;
    }
    if ((scale - _webtoonPinchScale).abs() >= 0.01) {
      setState(() => _webtoonPinchScale = scale);
    }
  }

  void _handleWebtoonDoubleTap(TapDownDetails details) {
    if (_webtoonPinchScale > 1.05) {
      _resetWebtoonPinch();
      return;
    }
    const targetScale = 2.0;
    final pos = details.localPosition;
    final dx = -pos.dx * (targetScale - 1.0);
    final dy = -pos.dy * (targetScale - 1.0);
    final matrix = Matrix4.identity()
      ..setEntry(0, 0, targetScale)
      ..setEntry(1, 1, targetScale)
      ..setEntry(0, 3, dx)
      ..setEntry(1, 3, dy);
    _webtoonTransformCtrl.value = matrix;
    setState(() => _webtoonPinchScale = targetScale);
  }

  GlobalKey _keyForWebtoonPage(int index) =>
      _webtoonItemKeys.putIfAbsent(index, GlobalKey.new);

  int? _detectVisibleWebtoonPage() {
    final vpBox =
        _webtoonViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (vpBox == null || !vpBox.hasSize) return null;

    final vpTop = vpBox.localToGlobal(Offset.zero).dy;
    final vpHeight = vpBox.size.height;
    final vpBottom = vpTop + vpHeight;
    final readingLineY = vpTop + vpHeight * 0.35;

    int? containingPage;
    int? nearestPage;
    double nearestDistance = double.infinity;
    var lastPageVisible = false;

    for (final entry in _webtoonItemKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final obj = ctx.findRenderObject();
      if (obj is! RenderBox || !obj.hasSize) continue;

      final top = obj.localToGlobal(Offset.zero).dy;
      final height = obj.size.height;
      final bottom = top + height;
      if (height > 20) {
        _webtoonItemHeights[entry.key] = height;
      }

      if (entry.key == _pages.length - 1 && bottom > vpTop && top < vpBottom) {
        lastPageVisible = true;
      }

      if (top <= readingLineY && bottom >= readingLineY) {
        containingPage = entry.key;
      }

      final centerY = (top + bottom) * 0.5;
      final dist = (centerY - readingLineY).abs();
      if (dist < nearestDistance) {
        nearestDistance = dist;
        nearestPage = entry.key;
      }
    }

    final ctrl = _webtoonScrollController;
    if (ctrl != null && ctrl.hasClients) {
      if (ctrl.offset <= 2 && _webtoonItemKeys[0]?.currentContext != null) {
        return 0;
      }
      if (lastPageVisible &&
          ctrl.position.maxScrollExtent > 0 &&
          ctrl.offset >= ctrl.position.maxScrollExtent - 24) {
        return _pages.length - 1;
      }
    }

    return containingPage ?? nearestPage;
  }

  void _onWebtoonScroll() {
    final ctrl = _webtoonScrollController;
    if (ctrl == null || !ctrl.hasClients || _pages.isEmpty) return;

    final now = DateTime.now();
    if (now.difference(_lastWebtoonDetectAt) >=
        const Duration(milliseconds: 80)) {
      _webtoonScrollTimer?.cancel();
      _runWebtoonPageDetect();
    } else if (!(_webtoonScrollTimer?.isActive ?? false)) {
      _webtoonScrollTimer = Timer(
        const Duration(milliseconds: 90),
        _runWebtoonPageDetect,
      );
    }
  }

  void _runWebtoonPageDetect() {
    if (!mounted) return;
    final ctrl = _webtoonScrollController;
    if (ctrl == null || !ctrl.hasClients || _pages.isEmpty) return;
    _lastWebtoonDetectAt = DateTime.now();

    if (_webtoonItemKeys.length > 32) {
      _webtoonItemKeys.removeWhere((_, k) => k.currentContext == null);
    }

    int? detected = _detectVisibleWebtoonPage();
    if (detected == null) {
      final maxScroll = ctrl.position.maxScrollExtent;
      if (maxScroll <= 0) return;
      final ratio = (ctrl.offset / maxScroll).clamp(0.0, 1.0);
      detected = (ratio * (_pages.length - 1)).round().clamp(
        0,
        _pages.length - 1,
      );
    }

    if (detected != _currentPage) {
      _setCurrentPage(detected);
      _scheduleSaveProgress(detected);
      _preloadAround(detected);
    }
  }

  void _jumpWebtoonToPage(int targetPage, {required bool animate}) {
    final ctrl = _webtoonScrollController;
    if (ctrl == null || !ctrl.hasClients || _pages.isEmpty) return;
    final clamped = targetPage.clamp(0, _pages.length - 1);

    final mountedCtx = _webtoonItemKeys[clamped]?.currentContext;
    if (mountedCtx != null) {
      Scrollable.ensureVisible(
        mountedCtx,
        duration: animate ? const Duration(milliseconds: 220) : Duration.zero,
        curve: Curves.easeOut,
        alignment: 0.05,
      );
      return;
    }

    final maxScroll = ctrl.position.maxScrollExtent;
    if (maxScroll <= 0 || _pages.length <= 1) return;

    double targetOffset;
    if (_webtoonItemHeights.isNotEmpty) {
      final avgHeight =
          _webtoonItemHeights.values.reduce((a, b) => a + b) /
          _webtoonItemHeights.length;
      var sum =
          _webtoonTopPadding +
          (_webtoonLeadingCount == 1 ? _webtoonLeadingCardHeight : 0);
      for (var i = 0; i < clamped; i++) {
        sum += _webtoonItemHeights[i] ?? avgHeight;
      }
      targetOffset = sum.clamp(0.0, maxScroll);
    } else {
      targetOffset = (clamped / (_pages.length - 1)) * maxScroll;
    }

    if (animate) {
      ctrl.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    } else {
      ctrl.jumpTo(targetOffset);
    }
  }

  void _scheduleSaveProgress(int pageIndex) {
    if (_pages.isEmpty) return;
    // Reaching the last page of the whole chapter immediately persists read state.
    if (_toGlobalPage(pageIndex) >= _allPages.length - 1) {
      _saveProgressTimer?.cancel();
      _pendingSavePage = null;
      _saveProgress(pageIndex);
      return;
    }
    _pendingSavePage = pageIndex;
    _saveProgressTimer?.cancel();
    _saveProgressTimer = Timer(const Duration(milliseconds: 450), () {
      final page = _pendingSavePage;
      _pendingSavePage = null;
      if (page != null && mounted) {
        _saveProgress(page);
      }
    });
  }

  void _flushPendingProgress() {
    _saveProgressTimer?.cancel();
    final page = _pendingSavePage;
    _pendingSavePage = null;
    if (page != null && _pages.isNotEmpty) {
      _saveProgress(page);
    }
  }

  Future<void> _saveProgress(int pageIndex) async {
    if (_pages.isEmpty || _allPages.isEmpty) return;
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    final globalPage = _toGlobalPage(pageIndex);
    final isFinished = globalPage >= _allPages.length - 1;
    await ref
        .read(databaseProvider)
        .updateChapterProgress(
          mangaId: widget.manga.id,
          chapterId: _currentChapter.id,
          lastPageRead: globalPage,
          totalPages: _allPages.length,
          markRead: isFinished,
          recordHistory: !settings.incognitoMode,
        );

    if (isFinished &&
        settings.autoDeleteReadDownloads &&
        _currentChapter.isDownloaded &&
        widget.manga.sourceId != 'builtin.local') {
      await ref
          .read(downloadServiceProvider)
          .deleteDownloadedChapter(_currentChapter);
      _currentChapter = _currentChapter.copyWith(
        isDownloaded: false,
        downloadPath: '',
      );
    }

    if (isFinished &&
        settings.autoSyncOnRead &&
        settings.syncFolderPath.trim().isNotEmpty) {
      try {
        await ref
            .read(backupServiceProvider)
            .exportSyncSnapshot(settings.syncFolderPath);
      } catch (_) {}
    }
  }

  void _preloadAround(int index) {
    if (!mounted) return;
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    final maxAhead = _pages.length >= 60 ? 2 : 5;
    final ahead = settings.preloadPagesAhead.clamp(1, maxAhead);
    final decodeWidth = computeReaderDecodeWidth(
      context,
      downscale: settings.downscaleReaderImages,
    );

    for (var offset = 1; offset <= ahead; offset++) {
      final target = index + offset;
      if (target >= _pages.length) break;
      if (!_preloadedPages.add(target)) continue;
      final page = _pages[target];
      if (page.isLocal && page.localFilePath != null) {
        final lower = page.localFilePath!.toLowerCase();
        if (!lower.endsWith('.avif') && !lower.endsWith('.avis')) {
          final sizedProvider = UniversalImage.sizedImageProvider(
            FileImage(File(page.localFilePath!)),
            width: decodeWidth,
            height: computeReaderDecodeHeight(decodeWidth),
          );
          precacheImage(sizedProvider, context).catchError((_) {});
        }
      } else if (!page.isMemory &&
          page.imageUrl != null &&
          page.imageUrl!.isNotEmpty) {
        UniversalImage.precacheNetworkUrl(
          context,
          page.imageUrl!,
          headers: page.headers,
          decodeWidth: decodeWidth,
          decodeHeight: computeReaderDecodeHeight(decodeWidth),
        ).ignore();
      }
    }
  }

  Future<void> _retryPage(PageItem page) async {
    _preloadedPages.remove(page.index);
    final url = page.imageUrl;
    if (url != null && url.isNotEmpty) {
      await UniversalImage.evictCache(url);
    }
    if (!mounted) return;
    setState(() {
      _pageRetrySeeds[page.index] = (_pageRetrySeeds[page.index] ?? 0) + 1;
    });
  }

  void _goToPage(int pageIndex, {bool commit = true}) {
    if (_pages.isEmpty) return;
    final clamped = pageIndex.clamp(0, _pages.length - 1);
    _setCurrentPage(clamped);
    if (commit) {
      _scheduleSaveProgress(clamped);
      _preloadAround(clamped);
    }

    if (_activeMode == ReaderMode.webtoon) {
      _jumpWebtoonToPage(clamped, animate: commit);
    } else {
      final item = _pagedLayout.itemForPage(clamped);
      _currentItem = item;
      if (_pageController != null && _pageController!.hasClients) {
        if (commit) {
          _pageController!.animateToPage(
            item,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        } else {
          _pageController!.jumpToPage(item);
        }
      }
    }
  }

  void _stepPage(int delta) {
    if (_pages.isEmpty) return;
    if (_activeMode == ReaderMode.webtoon) {
      final ctrl = _webtoonScrollController;
      if (ctrl != null && ctrl.hasClients) {
        final nextOffset = (ctrl.offset + delta * 460).clamp(
          0.0,
          ctrl.position.maxScrollExtent,
        );
        ctrl.animateTo(
          nextOffset,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
      return;
    }

    final layout = _pagedLayout;
    final targetItem = _currentItem + delta;
    if (targetItem < 0) {
      _goToPrevStep(fromEnd: true);
    } else if (targetItem >= layout.itemCount) {
      _goToNextStep();
    } else {
      _currentItem = targetItem;
      if (_pageController != null && _pageController!.hasClients) {
        _pageController!.animateToPage(
          targetItem,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    }
  }

  void _onPagedItemChanged(int item) {
    final layout = _pagedLayout;
    _currentItem = item;
    if (layout.isLeadingCard(item)) {
      _setCurrentPage(0);
      return;
    }
    final pageIdx = layout.pageForItem(item);
    // In double-page mode the last visible page of the spread decides progress
    final lastVisible = _isDoublePage
        ? (pageIdx + 1).clamp(0, _pages.length - 1)
        : pageIdx;
    final progressPage = layout.isTrailingCard(item)
        ? _pages.length - 1
        : lastVisible;
    _setCurrentPage(pageIdx);
    _scheduleSaveProgress(progressPage);
    _preloadAround(pageIdx);
  }

  void _goToChapter(int targetIndex, {bool fromEnd = false}) {
    if (targetIndex < 0 || targetIndex >= _orderedChapters.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          content: Text(
            targetIndex < 0
                ? tr('Ini sudah chapter pertama', 'This is already the first chapter')
                : tr('Ini sudah chapter terakhir', 'This is already the last chapter'),
          ),
        ),
      );
      return;
    }
    _chapterIdx = targetIndex;
    _loadChapter(
      _orderedChapters[_chapterIdx],
      // Going backwards lands on the last page of the previous chapter
      startPage: fromEnd ? 1 << 30 : 0,
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.keyH ||
        key == LogicalKeyboardKey.keyF) {
      _toggleOverlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP && _activeMode == ReaderMode.webtoon) {
      _toggleAutoScroll();
      return KeyEventResult.handled;
    }
    // Any manual navigation pauses auto-scroll
    _stopAutoScroll();
    if (key == LogicalKeyboardKey.pageUp) {
      _goToPrevStep();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _goToNextStep();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.keyS) {
      _stepPage(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.keyW) {
      _stepPage(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyD) {
      _stepPage(_isRtl ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyA) {
      _stepPage(_isRtl ? 1 : -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.numpadAdd) {
      setState(() => _webtoonZoom = (_webtoonZoom + 0.15).clamp(0.7, 2.5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      setState(() => _webtoonZoom = (_webtoonZoom - 0.15).clamp(0.7, 2.5));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit0) {
      setState(() {
        _webtoonZoom = 1.0;
        _resetWebtoonPinch(notify: false);
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final bgColor = Color(_activeBg.colorValue);
    final isLightBg =
        _activeBg == ReaderBgOption.white || _activeBg == ReaderBgOption.sepia;

    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: bgColor,
        body: Stack(
          children: [
            Positioned.fill(
              child: _wrapWithColorTint(
                _buildReaderContent(settings, isLightBg),
              ),
            ),
            if (_dimPercent > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: _dimPercent / 100),
                  ),
                ),
              ),
            if (settings.showPageNumber && _pages.isNotEmpty && !_showOverlay)
              Positioned(
                bottom: 12 + MediaQuery.paddingOf(context).bottom,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ValueListenableBuilder<int>(
                        valueListenable: _currentPageNotifier,
                        builder: (_, page, _) => Text(
                          _isSplitChapter
                              ? '${_partStartPage + page + 1} / ${_allPages.length} • ${tr('Bag.', 'Pt.')} ${_partIdx + 1}/${_parts.length}'
                              : '${page + 1} / ${_pages.length}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_showOverlay) _buildTopOverlay(context),
            if (_showOverlay) _buildBottomOverlay(context),
          ],
        ),
      ),
    );
  }

  Widget _buildReaderContent(AppSettings settings, bool isLightBg) {
    final source = ref.watch(sourceRegistryProvider).getById(widget.manga.sourceId);
    final canOpenWebView = source != null && !source.isLocal;

    if (_loading) {
      return LoadingStateView(
        message: tr('Memuat ${_currentChapter.name}...', 'Loading ${_currentChapter.name}...'),
        foregroundColor: isLightBg ? Colors.black87 : Colors.white70,
      );
    }

    if (_error != null) {
      return ErrorStateView(
        error: _error!,
        onRetry: () => _loadChapter(
          _currentChapter,
          startPage: _globalCurrentPage,
          forceRefresh: true,
        ),
        onOpenWebView: canOpenWebView ? _openChapterInWebView : null,
        foregroundColor: isLightBg ? Colors.black87 : Colors.white,
        mutedColor: isLightBg ? Colors.black54 : Colors.white70,
      );
    }

    if (_pages.isEmpty) {
      final fg = isLightBg ? Colors.black87 : Colors.white;
      final muted = isLightBg ? Colors.black54 : Colors.white70;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.image_not_supported_outlined,
                  size: 46,
                  color: muted,
                ),
                const SizedBox(height: 12),
                Text(
                  tr('Chapter ini belum memuat halaman gambar.', 'This chapter has no image pages.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: fg,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tr(
                    'Chapter baru mungkin belum selesai diproses di situs sumber, atau perlu login/verifikasi lewat WebView.',
                    'A new chapter may still be processing on the source site, or it may require login or verification in WebView.',
                  ),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 13),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _loadChapter(
                        _currentChapter,
                        startPage: _globalCurrentPage,
                        forceRefresh: true,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(tr('Coba Lagi', 'Retry')),
                    ),
                    if (canOpenWebView)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: fg,
                          side: BorderSide(color: fg.withValues(alpha: 0.45)),
                        ),
                        onPressed: _openChapterInWebView,
                        icon: const Icon(Icons.public_rounded, size: 18),
                        label: Text(tr('Buka di WebView', 'Open in WebView')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_activeMode == ReaderMode.webtoon) {
      return _buildWebtoonReader(settings);
    }
    return _buildPagedReader(settings);
  }

  Widget _buildWebtoonReader(AppSettings settings) {
    final screenSize = MediaQuery.sizeOf(context);
    final screenWidth = screenSize.width;
    final bottomSafe = MediaQuery.paddingOf(context).bottom;
    final defaultPlaceholderHeight =
        (screenSize.height * 0.65).clamp(380.0, 640.0);
    final configuredBase = settings.webtoonMaxWidthPx <= 0
        ? screenWidth
        : (screenWidth > settings.webtoonMaxWidthPx
              ? settings.webtoonMaxWidthPx.toDouble()
              : screenWidth);
    final maxReaderWidth = configuredBase * _webtoonZoom;

    final leading = _webtoonLeadingCount;
    return Listener(
      // Touching or wheel-scrolling the page pauses auto-scroll
      onPointerDown: (_) => _stopAutoScroll(),
      onPointerSignal: (_) => _stopAutoScroll(),
      child: GestureDetector(
        key: _webtoonViewportKey,
        behavior: HitTestBehavior.translucent,
        onTapUp: _handleWebtoonTapUp,
        onDoubleTapDown: _handleWebtoonDoubleTap,
        onDoubleTap: () {},
        child: InteractiveViewer(
          transformationController: _webtoonTransformCtrl,
          minScale: 1.0,
          maxScale: 3.5,
          panEnabled: _webtoonPinchScale > 1.01,
          scaleEnabled: true,
          onInteractionUpdate: (_) => _syncWebtoonPinchScale(),
          onInteractionEnd: (_) => _syncWebtoonPinchScale(snapIfNearOne: true),
          child: ListView.builder(
            controller: _webtoonScrollController,
            addAutomaticKeepAlives: false,
            scrollCacheExtent: const ScrollCacheExtent.pixels(600),
            padding: EdgeInsets.only(
              top: _webtoonTopPadding,
              bottom: 80 + bottomSafe,
            ),
            itemCount: leading + _pages.length + 1,
            itemBuilder: (context, index) {
              if (leading == 1 && index == 0) {
                return SizedBox(
                  height: _webtoonLeadingCardHeight,
                  child: _buildTransitionCard(isEnd: false, compact: true),
                );
              }
              final pageIdx = index - leading;
              if (pageIdx == _pages.length) {
                return _transitionsEnabled
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        child: _buildTransitionCard(isEnd: true),
                      )
                    : _buildChapterEndFooter();
              }
              final page = _pages[pageIdx];
              return Center(
                key: _keyForWebtoonPage(pageIdx),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxReaderWidth),
                  child: _ReaderPageImage(
                    page: page,
                    fit: BoxFit.fitWidth,
                    downscale: settings.downscaleReaderImages,
                    placeholderHeight:
                        _webtoonItemHeights[pageIdx] ?? defaultPlaceholderHeight,
                    retrySeed: _pageRetrySeeds[page.index] ?? 0,
                    onRetry: () => _retryPage(page),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPagedReader(AppSettings settings) {
    return Listener(
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent && signal.scrollDelta.dy.abs() > 20) {
          final now = DateTime.now();
          if (now.difference(_lastWheelTurnAt) < _wheelTurnCooldown) {
            return;
          }
          _lastWheelTurnAt = now;
          _stepPage(signal.scrollDelta.dy > 0 ? 1 : -1);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (details) {
          if (!settings.tapNavigationEnabled) {
            _toggleOverlay();
            return;
          }
          final w = MediaQuery.sizeOf(context).width;
          final x = details.globalPosition.dx;
          final dir = settings.invertTapNavigation ? -1 : 1;
          if (x < w * 0.30) {
            _stepPage((_isRtl ? 1 : -1) * dir);
          } else if (x > w * 0.70) {
            _stepPage((_isRtl ? -1 : 1) * dir);
          } else {
            _toggleOverlay();
          }
        },
        child: PageView.builder(
          controller: _pageController,
          reverse: _isRtl,
          itemCount: _pagedLayout.itemCount,
          onPageChanged: _onPagedItemChanged,
          itemBuilder: (context, item) {
            final layout = _pagedLayout;
            if (layout.isTransitionCard(item)) {
              return Center(
                child: SingleChildScrollView(
                  child: _buildTransitionCard(
                    isEnd: layout.isTrailingCard(item),
                  ),
                ),
              );
            }
            final spreadIndex = layout.spreadForItem(item);
            if (_isDoublePage) {
              final firstIdx = spreadIndex * 2;
              final secondIdx = firstIdx + 1;
              final first = _pages[firstIdx];
              final second = secondIdx < _pages.length
                  ? _pages[secondIdx]
                  : null;
              final left = _isRtl ? second : first;
              final right = _isRtl ? first : second;

              return InteractiveViewer(
                minScale: 1.0,
                maxScale: 3.5,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (left != null)
                      Expanded(
                        child: _ReaderPageImage(
                          page: left,
                          fit: BoxFit.contain,
                          downscale: settings.downscaleReaderImages,
                          retrySeed: _pageRetrySeeds[left.index] ?? 0,
                          onRetry: () => _retryPage(left),
                        ),
                      ),
                    if (right != null)
                      Expanded(
                        child: _ReaderPageImage(
                          page: right,
                          fit: BoxFit.contain,
                          downscale: settings.downscaleReaderImages,
                          retrySeed: _pageRetrySeeds[right.index] ?? 0,
                          onRetry: () => _retryPage(right),
                        ),
                      ),
                  ],
                ),
              );
            }

            final page = _pages[spreadIndex];
            return InteractiveViewer(
              minScale: 1.0,
              maxScale: 4.0,
              child: Center(
                child: _ReaderPageImage(
                  page: page,
                  fit: BoxFit.contain,
                  downscale: settings.downscaleReaderImages,
                  retrySeed: _pageRetrySeeds[page.index] ?? 0,
                  onRetry: () => _retryPage(page),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Blue-light / custom tint: multiplies the chosen colour over the pages so
  /// white areas become warm while dark areas stay dark.
  Widget _wrapWithColorTint(Widget child) {
    if (_tintPercent <= 0) return child;
    final tint = Color.lerp(
      Colors.white,
      Color(_tintColor),
      (_tintPercent / 100).clamp(0.0, 1.0),
    )!;
    return ColorFiltered(
      colorFilter: ColorFilter.mode(tint, BlendMode.multiply),
      child: child,
    );
  }

  /// "Selesai Ch. X → Lanjut Ch. Y" (end) or "Ch. sebelumnya ← Awal Ch. X"
  /// (start) card shown between chapters.
  Widget _buildTransitionCard({required bool isEnd, bool compact = false}) {
    final isLightBg =
        _activeBg == ReaderBgOption.white || _activeBg == ReaderBgOption.sepia;
    final fg = isLightBg ? Colors.black87 : Colors.white;
    final muted = isLightBg ? Colors.black54 : Colors.white60;
    final cardColor = isLightBg
        ? Colors.black.withValues(alpha: 0.05)
        : Colors.white.withValues(alpha: 0.07);

    final isPartNext = isEnd && _isSplitChapter && _partIdx < _parts.length - 1;
    final isPartPrev = !isEnd && _isSplitChapter && _partIdx > 0;

    final Chapter? target = (isPartNext || isPartPrev)
        ? null
        : isEnd
            ? (_hasNextChapter ? _orderedChapters[_chapterIdx + 1] : null)
            : (_hasPrevChapter ? _orderedChapters[_chapterIdx - 1] : null);
    final gap = target == null
        ? 0
        : (isEnd
              ? missingChapterCount(_currentChapter, target)
              : missingChapterCount(target, _currentChapter));

    final String headline;
    final String detail;
    final Widget? action;

    if (isPartNext) {
      final cur = _parts[_partIdx];
      final next = _parts[_partIdx + 1];
      headline = tr(
        'Selesai Bagian ${cur.displayPartNumber}/${cur.totalParts} (Hal. ${cur.displayStartPage}–${cur.displayEndPage})',
        'Finished Part ${cur.displayPartNumber}/${cur.totalParts} (Pages ${cur.displayStartPage}–${cur.displayEndPage})',
      );
      detail = tr(
        'Lanjut: ${next.fullLabel()}',
        'Next: ${next.fullLabel()}',
      );
      action = FilledButton.icon(
        key: const ValueKey('reader-next-part-button'),
        onPressed: () => _goToPart(_partIdx + 1),
        icon: const Icon(Icons.skip_next_rounded),
        label: Text(
          compact
              ? tr('Bag. ${next.displayPartNumber}', 'Pt. ${next.displayPartNumber}')
              : tr(
                  'Lanjut ke Bagian ${next.displayPartNumber}',
                  'Continue to Part ${next.displayPartNumber}',
                ),
        ),
      );
    } else if (isPartPrev) {
      final cur = _parts[_partIdx];
      final prev = _parts[_partIdx - 1];
      headline = tr(
        'Awal Bagian ${cur.displayPartNumber}/${cur.totalParts} (Hal. ${cur.displayStartPage}–${cur.displayEndPage})',
        'Start of Part ${cur.displayPartNumber}/${cur.totalParts} (Pages ${cur.displayStartPage}–${cur.displayEndPage})',
      );
      detail = tr(
        'Sebelumnya: ${prev.fullLabel()}',
        'Previous: ${prev.fullLabel()}',
      );
      action = OutlinedButton.icon(
        key: const ValueKey('reader-prev-part-button'),
        onPressed: () => _goToPart(_partIdx - 1, fromEnd: true),
        style: OutlinedButton.styleFrom(
          foregroundColor: fg,
          side: BorderSide(color: muted),
        ),
        icon: const Icon(Icons.skip_previous_rounded),
        label: Text(
          compact
              ? tr('Bag. ${prev.displayPartNumber}', 'Pt. ${prev.displayPartNumber}')
              : tr(
                  'Bagian sebelumnya',
                  'Previous part',
                ),
        ),
      );
    } else if (isEnd) {
      headline = tr(
        'Selesai: ${_currentChapter.name}',
        'Finished: ${_currentChapter.name}',
      );
      detail = target != null
          ? tr('Lanjut: ${target.name}', 'Next: ${target.name}')
          : tr('Tidak ada chapter berikutnya.', 'No next chapter.');
      action = target == null
          ? null
          : FilledButton.icon(
              onPressed: () => _goToChapter(_chapterIdx + 1),
              icon: const Icon(Icons.skip_next_rounded),
              label: Text(
                compact
                    ? tr('Lanjut', 'Next')
                    : tr('Lanjut ke ${target.name}', 'Continue to ${target.name}'),
              ),
            );
    } else {
      headline = tr(
        'Awal: ${_currentChapter.name}',
        'Start: ${_currentChapter.name}',
      );
      detail = target != null
          ? tr('Sebelumnya: ${target.name}', 'Previous: ${target.name}')
          : tr('Ini chapter pertama.', 'This is the first chapter.');
      action = target == null
          ? null
          : OutlinedButton.icon(
              onPressed: () => _goToChapter(_chapterIdx - 1, fromEnd: true),
              style: OutlinedButton.styleFrom(
                foregroundColor: fg,
                side: BorderSide(color: muted),
              ),
              icon: const Icon(Icons.skip_previous_rounded),
              label: Text(
                compact
                    ? tr('Sebelumnya', 'Previous')
                    : tr('Chapter sebelumnya', 'Previous chapter'),
              ),
            );
    }

    final textColumn = Column(
      crossAxisAlignment: compact
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          headline,
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          textAlign: compact ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            color: fg,
            fontWeight: FontWeight.bold,
            fontSize: compact ? 14 : 17,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          detail,
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          textAlign: compact ? TextAlign.start : TextAlign.center,
          style: TextStyle(color: muted, fontSize: compact ? 12.5 : 14),
        ),
        if (gap > 0) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Colors.orangeAccent,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  tr('$gap chapter tidak tersedia di antaranya', '$gap chapters missing in between'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.orangeAccent,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: compact ? 8 : 0,
          ),
          child: Material(
            color: cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: EdgeInsets.all(compact ? 14 : 22),
              child: compact
                  ? Row(
                      children: [
                        Icon(Icons.menu_book_rounded, color: muted, size: 22),
                        const SizedBox(width: 12),
                        Expanded(child: textColumn),
                        if (action != null) ...[
                          const SizedBox(width: 8),
                          action,
                        ],
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isEnd
                              ? Icons.check_circle_outline_rounded
                              : Icons.first_page_rounded,
                          color: muted,
                          size: 34,
                        ),
                        const SizedBox(height: 10),
                        textColumn,
                        if (action != null) ...[
                          const SizedBox(height: 16),
                          action,
                        ],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChapterEndFooter() {
    final nextPart =
        _isSplitChapter && _partIdx < _parts.length - 1 ? _parts[_partIdx + 1] : null;
    final prevPart = _isSplitChapter && _partIdx > 0 ? _parts[_partIdx - 1] : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      child: Center(
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (prevPart != null)
              OutlinedButton.icon(
                onPressed: () => _goToPart(_partIdx - 1),
                icon: const Icon(Icons.skip_previous_rounded),
                label: Text(tr('Bagian ${prevPart.displayPartNumber}', 'Part ${prevPart.displayPartNumber}')),
              )
            else if (_chapterIdx > 0)
              OutlinedButton.icon(
                onPressed: () => _goToChapter(_chapterIdx - 1),
                icon: const Icon(Icons.skip_previous_rounded),
                label: Text(tr('Chapter Sebelumnya', 'Previous chapter')),
              ),
            if (nextPart != null)
              FilledButton.icon(
                key: const ValueKey('reader-next-part-footer-button'),
                onPressed: () => _goToPart(_partIdx + 1),
                icon: const Icon(Icons.skip_next_rounded),
                label: Text(
                  tr(
                    'Lanjut Bagian ${nextPart.displayPartNumber} (Hal. ${nextPart.displayStartPage}–${nextPart.displayEndPage})',
                    'Next Part ${nextPart.displayPartNumber} (Pages ${nextPart.displayStartPage}–${nextPart.displayEndPage})',
                  ),
                ),
              )
            else if (_chapterIdx < _orderedChapters.length - 1)
              FilledButton.icon(
                onPressed: () => _goToChapter(_chapterIdx + 1),
                icon: const Icon(Icons.skip_next_rounded),
                label: Text(tr('Chapter Berikutnya', 'Next chapter')),
              ),
          ],
        ),
      ),
    );
  }

  void _showPartPickerSheet(BuildContext context) {
    if (!_isSplitChapter) return;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Pilih Bagian Chapter', 'Choose chapter part'),
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr(
                        'Total ${_allPages.length} halaman dibagi menjadi ${_parts.length} bagian agar tetap ringan.',
                        '${_allPages.length} pages split into ${_parts.length} parts for smooth performance.',
                      ),
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _parts.length,
                  itemBuilder: (context, idx) {
                    final part = _parts[idx];
                    final active = idx == _partIdx;
                    return ListTile(
                      selected: active,
                      leading: CircleAvatar(
                        radius: 15,
                        backgroundColor: active
                            ? cs.primary
                            : cs.surfaceContainerHighest,
                        foregroundColor: active
                            ? cs.onPrimary
                            : cs.onSurfaceVariant,
                        child: Text(
                          '${part.displayPartNumber}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      title: Text(part.fullLabel()),
                      subtitle: Text(
                        tr('${part.pageCount} halaman', '${part.pageCount} pages'),
                      ),
                      trailing: active
                          ? Icon(Icons.check_rounded, color: cs.primary)
                          : null,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        if (idx != _partIdx) {
                          _goToPart(idx);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopOverlay(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Material(
        // Nearly opaque so labels stay readable over bright pages.
        color: const Color(0xF0101014),
        child: SafeArea(
          bottom: false,
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.manga.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      _isSplitChapter && _activePart != null
                          ? '${_currentChapter.name} • ${_activePart!.shortLabel()}'
                          : _currentChapter.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isSplitChapter)
                Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Material(
                    color: Colors.white.withValues(alpha: 0.14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('reader-part-picker-button'),
                      onTap: () => _showPartPickerSheet(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              tr(
                                'Bag. ${_partIdx + 1}/${_parts.length}',
                                'Pt. ${_partIdx + 1}/${_parts.length}',
                              ),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Icon(
                              Icons.arrow_drop_down_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              IconButton(
                tooltip: tr('Bookmark Chapter', 'Bookmark chapter'),
                icon: Icon(
                  _currentChapter.isBookmarked
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                  color: Colors.white,
                ),
                onPressed: () async {
                  final next = !_currentChapter.isBookmarked;
                  await ref
                      .read(databaseProvider)
                      .toggleChapterBookmark(_currentChapter.id, next);
                  setState(() {
                    _currentChapter = _currentChapter.copyWith(
                      isBookmarked: next,
                    );
                  });
                },
              ),
              IconButton(
                tooltip: tr('Pengaturan Reader', 'Reader settings'),
                icon: const Icon(Icons.tune_rounded, color: Colors.white),
                onPressed: () => _showQuickReaderSettings(context),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomOverlay(BuildContext context) {
    final total = _pages.length;
    final isCompact = MediaQuery.sizeOf(context).width < 520;
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Material(
        // Nearly opaque so labels stay readable over bright pages.
        color: const Color(0xF0101014),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (total > 1)
                  ValueListenableBuilder<int>(
                    valueListenable: _currentPageNotifier,
                    builder: (_, page, _) => Row(
                      children: [
                        IconButton(
                          tooltip: _isSplitChapter && _partIdx > 0
                              ? tr('Bagian Sebelumnya', 'Previous part')
                              : tr('Chapter Sebelumnya', 'Previous chapter'),
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            color: Colors.white,
                          ),
                          onPressed: _hasPrevStep ? () => _goToPrevStep() : null,
                        ),
                        Text(
                          '${_partStartPage + page + 1}',
                          style: const TextStyle(color: Colors.white),
                        ),
                        Expanded(
                          child: Slider(
                            value: page.toDouble().clamp(
                              0,
                              (total - 1).toDouble(),
                            ),
                            min: 0,
                            max: (total - 1).toDouble(),
                            divisions: total <= 80 ? total - 1 : null,
                            onChanged: (v) => _goToPage(v.round(), commit: false),
                            onChangeEnd: (v) {
                              final target = v.round().clamp(0, total - 1);
                              _scheduleSaveProgress(target);
                              _preloadAround(target);
                            },
                          ),
                        ),
                        Text(
                          '${_activePart?.endPage ?? total}',
                          style: const TextStyle(color: Colors.white),
                        ),
                        IconButton(
                          tooltip: _isSplitChapter && _partIdx < _parts.length - 1
                              ? tr('Bagian Berikutnya', 'Next part')
                              : tr('Chapter Berikutnya', 'Next chapter'),
                          icon: const Icon(
                            Icons.skip_next_rounded,
                            color: Colors.white,
                          ),
                          onPressed: _hasNextStep ? _goToNextStep : null,
                        ),
                      ],
                    ),
                  ),
                Row(
                  key: const ValueKey('reader-bottom-controls'),
                  mainAxisAlignment: isCompact
                      ? MainAxisAlignment.spaceBetween
                      : MainAxisAlignment.spaceEvenly,
                  children: [
                    Flexible(
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 8 : 12,
                            vertical: 6,
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _showQuickReaderSettings(context),
                        icon: const Icon(
                          Icons.view_carousel_outlined,
                          color: Colors.white70,
                          size: 18,
                        ),
                        label: Text(
                          _activeMode.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    if (_activeMode == ReaderMode.webtoon)
                      _buildAutoScrollControls(compact: isCompact),
                    if (_activeMode == ReaderMode.webtoon && !isCompact)
                      _buildWebtoonZoomControls(),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWebtoonZoomControls({
    Color iconColor = Colors.white70,
    Color textColor = Colors.white70,
    VoidCallback? onChanged,
  }) {
    return Row(
      key: const ValueKey('reader-webtoon-zoom-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: tr('Perkecil', 'Zoom out'),
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.zoom_out, color: iconColor, size: 20),
          onPressed: () {
            setState(
              () => _webtoonZoom = (_webtoonZoom - 0.15).clamp(0.7, 2.5),
            );
            onChanged?.call();
          },
        ),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            setState(() {
              _webtoonZoom = 1.0;
              _resetWebtoonPinch(notify: false);
            });
            onChanged?.call();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Text(
              '${(_webtoonZoom * _webtoonPinchScale * 100).round()}%',
              style: TextStyle(color: textColor, fontSize: 12),
            ),
          ),
        ),
        IconButton(
          tooltip: tr('Perbesar', 'Zoom in'),
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.zoom_in, color: iconColor, size: 20),
          onPressed: () {
            setState(
              () => _webtoonZoom = (_webtoonZoom + 0.15).clamp(0.7, 2.5),
            );
            onChanged?.call();
          },
        ),
      ],
    );
  }

  Widget _buildAutoScrollControls({bool compact = false}) {
    final btnConstraints = compact
        ? const BoxConstraints(minWidth: 32, minHeight: 32)
        : null;
    final btnPadding = compact ? const EdgeInsets.all(4) : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _autoScrolling ? tr('Jeda Auto-Scroll (P)', 'Pause auto-scroll (P)') : tr('Auto-Scroll (P)', 'Auto-scroll (P)'),
          constraints: compact
              ? const BoxConstraints(minWidth: 36, minHeight: 36)
              : null,
          padding: btnPadding,
          icon: Icon(
            _autoScrolling
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_outline_rounded,
            color: Colors.white,
            size: compact ? 22 : 24,
          ),
          onPressed: _toggleAutoScroll,
        ),
        IconButton(
          tooltip: tr('Lebih lambat', 'Slower'),
          visualDensity: VisualDensity.compact,
          constraints: btnConstraints,
          padding: btnPadding,
          icon: const Icon(Icons.remove, color: Colors.white70, size: 18),
          onPressed: _autoScrollLevel > 1
              ? () => _setAutoScrollLevel(_autoScrollLevel - 1)
              : null,
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr('Gulir otomatis', 'Auto-scroll'),
              style: const TextStyle(color: Colors.white60, fontSize: 9.5),
            ),
            Text(
              tr('Kecepatan $_autoScrollLevel', 'Speed $_autoScrollLevel'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        IconButton(
          tooltip: tr('Lebih cepat', 'Faster'),
          visualDensity: VisualDensity.compact,
          constraints: btnConstraints,
          padding: btnPadding,
          icon: const Icon(Icons.add, color: Colors.white70, size: 18),
          onPressed: _autoScrollLevel < 10
              ? () => _setAutoScrollLevel(_autoScrollLevel + 1)
              : null,
        ),
      ],
    );
  }

  void _persistReaderFilters() {
    ref
        .read(settingsProvider.notifier)
        .updateSettings(
          (s) => s.copyWith(
            readerDimPercent: _dimPercent,
            readerTintPercent: _tintPercent,
            readerTintColor: _tintColor,
          ),
        );
  }

  void _showQuickReaderSettings(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tr('Mode Baca', 'Reading mode'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: ReaderMode.values.map((mode) {
                    return ChoiceChip(
                      label: Text(mode.label),
                      selected: _activeMode == mode,
                      onSelected: (_) {
                        setState(() {
                          _activeMode = mode;
                          _recreateControllers(_currentPage);
                        });
                        ref
                            .read(databaseProvider)
                            .setMangaReaderModeOverride(widget.manga.id, mode);
                        setSheetState(() {});
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Text(
                  tr('Warna Latar Reader', 'Reader background'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: ReaderBgOption.values.map((bg) {
                    return ChoiceChip(
                      label: Text(bg.label),
                      selected: _activeBg == bg,
                      onSelected: (_) {
                        setState(() => _activeBg = bg);
                        ref
                            .read(settingsProvider.notifier)
                            .updateSettings(
                              (s) => s.copyWith(readerBgOption: bg),
                            );
                        setSheetState(() {});
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                Text(
                  tr('Filter Malam', 'Night filter'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                _sliderRow(
                  context,
                  icon: Icons.brightness_4_outlined,
                  label: tr('Redup', 'Dim'),
                  value: _dimPercent,
                  max: 80,
                  onChanged: (v) {
                    setState(() => _dimPercent = v);
                    setSheetState(() {});
                  },
                  onChangeEnd: (_) => _persistReaderFilters(),
                ),
                _sliderRow(
                  context,
                  icon: Icons.wb_twilight_rounded,
                  label: tr('Hangat', 'Warm'),
                  value: _tintPercent,
                  max: 100,
                  onChanged: (v) {
                    setState(() => _tintPercent = v);
                    setSheetState(() {});
                  },
                  onChangeEnd: (_) => _persistReaderFilters(),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (i, color)
                        in AppSettings.readerTintPresets.indexed)
                      ChoiceChip(
                        avatar: CircleAvatar(backgroundColor: Color(color)),
                        label: Text(
                          [tr('Hangat', 'Warm'), 'Sepia', tr('Merah', 'Red')][i],
                        ),
                        selected: _tintColor == color,
                        onSelected: (_) {
                          setState(() {
                            _tintColor = color;
                            if (_tintPercent == 0) _tintPercent = 35;
                          });
                          setSheetState(() {});
                          _persistReaderFilters();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  tr('Potong Chapter Panjang', 'Split long chapters'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  tr(
                    'Bagi chapter ratusan halaman per bagian agar lebih ringan & HP tidak cepat panas.',
                    'Split 100+ page chapters into parts to reduce lag & heat.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final size in ChapterPartSlicer.chunkSizeOptions)
                      ChoiceChip(
                        label: Text(
                          ChapterPartSlicer.formatShortChipLabel(size),
                        ),
                        selected: _chapterSplitSize == size,
                        onSelected: (_) {
                          _applyChapterSplitSize(size);
                          setSheetState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Kartu Transisi Chapter', 'Chapter transition card')),
                  subtitle: Text(tr('"Selesai Ch. X → Lanjut Ch. Y"', '"Finished Ch. X → Next Ch. Y"')),
                  value: _transitionsEnabled,
                  onChanged: (v) {
                    setState(() {
                      _transitionsEnabled = v;
                      _recreateControllers(_currentPage);
                    });
                    if (_activeMode == ReaderMode.webtoon && _currentPage > 0) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          _jumpWebtoonToPage(_currentPage, animate: false);
                        }
                      });
                    }
                    ref
                        .read(settingsProvider.notifier)
                        .updateSettings(
                          (s) => s.copyWith(showChapterTransition: v),
                        );
                    setSheetState(() {});
                  },
                ),
                if (_activeMode == ReaderMode.webtoon) ...[
                  _sliderRow(
                    context,
                    icon: Icons.speed_rounded,
                    label: tr('Gulir otomatis', 'Auto-scroll'),
                    value: _autoScrollLevel,
                    min: 1,
                    max: 10,
                    divisions: 9,
                    valueLabel: tr('Kecepatan $_autoScrollLevel', 'Speed $_autoScrollLevel'),
                    onChanged: (v) {
                      _setAutoScrollLevel(v, persist: false);
                      setSheetState(() {});
                    },
                    onChangeEnd: (v) => _setAutoScrollLevel(v),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.zoom_in_rounded, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text(tr('Zoom Webtoon', 'Webtoon zoom'))),
                      _buildWebtoonZoomControls(
                        iconColor: Theme.of(context).colorScheme.onSurface,
                        textColor: Theme.of(context).colorScheme.onSurface,
                        onChanged: () => setSheetState(() {}),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Ketuk Atas/Bawah untuk Gulir', 'Tap top/bottom to scroll')),
                    subtitle: Text(
                      tr(
                        'Ketuk 25% atas/bawah layar untuk menggulir cepat',
                        'Tap the top or bottom 25% of the screen to scroll',
                      ),
                    ),
                    value: _webtoonTapScroll,
                    onChanged: (v) {
                      setState(() => _webtoonTapScroll = v);
                      ref
                          .read(settingsProvider.notifier)
                          .updateSettings((s) => s.copyWith(webtoonTapScroll: v));
                      setSheetState(() {});
                    },
                  ),
                ],
                if (Platform.isAndroid) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('Orientasi Layar', 'Screen orientation'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: ReaderOrientationOption.values.map((opt) {
                      return ChoiceChip(
                        label: Text(opt.label),
                        selected: _orientationOption == opt,
                        onSelected: (_) {
                          setState(() => _orientationOption = opt);
                          _applyOrientation(opt);
                          ref
                              .read(settingsProvider.notifier)
                              .updateSettings(
                                (s) => s.copyWith(readerOrientation: opt),
                              );
                          setSheetState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Ganti Halaman dengan Tombol Volume', 'Turn pages with volume keys')),
                    value:
                        ref.read(settingsProvider).value?.volumeKeyNavigation ??
                        false,
                    onChanged: (v) {
                      _syncVolumeKeys(v);
                      ref
                          .read(settingsProvider.notifier)
                          .updateSettings(
                            (s) => s.copyWith(volumeKeyNavigation: v),
                          );
                      setSheetState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Layar Penuh (Immersive)', 'Full screen (immersive)')),
                    value: _immersiveEnabled,
                    onChanged: (v) {
                      setState(() => _immersiveEnabled = v);
                      if (v) {
                        _applySystemUi();
                      } else {
                        ReaderPlatformService.exitImmersive();
                      }
                      ref
                          .read(settingsProvider.notifier)
                          .updateSettings(
                            (s) => s.copyWith(immersiveReader: v),
                          );
                      setSheetState(() {});
                    },
                  ),
                ],
                if (Platform.isWindows) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('Shortcut Windows: Panah / A-D (halaman), W-S (scroll), PageUp/PageDown (chapter), Space/F (HUD), P (auto-scroll), +/- (zoom), Esc (keluar).', 'Windows shortcuts: arrows / A-D (page), W-S (scroll), PageUp/PageDown (chapter), Space/F (HUD), P (auto-scroll), +/- (zoom), Esc (exit).'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _sliderRow(
  BuildContext context, {
  required IconData icon,
  required String label,
  required int value,
  required int max,
  required ValueChanged<int> onChanged,
  required ValueChanged<int> onChangeEnd,
  int min = 0,
  int? divisions,
  String? valueLabel,
}) {
  return Row(
    children: [
      Icon(icon, size: 20),
      const SizedBox(width: 8),
      SizedBox(width: 78, child: Text(label)),
      Expanded(
        child: Slider(
          value: value.clamp(min, max).toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: divisions ?? (max - min),
          label: valueLabel ?? '$value%',
          onChanged: (v) => onChanged(v.round()),
          onChangeEnd: (v) => onChangeEnd(v.round()),
        ),
      ),
      SizedBox(
        width: 48,
        child: Text(
          valueLabel ?? '$value%',
          textAlign: TextAlign.end,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}

int? computeReaderDecodeWidth(BuildContext context, {required bool downscale}) {
  if (!downscale) return null;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  final screenW = MediaQuery.sizeOf(context).width;
  // Cap decoded image width to prevent 4K scans from eating excessive RAM
  return (screenW * dpr).round().clamp(720, 1800);
}

/// Upper bound for a decoded page's height. Very long webtoon strips (some
/// sites serve 15 000+ px single images) otherwise become textures of
/// hundreds of MB and can exceed the GPU's max texture size, which shows up
/// as stutter, blank pages or the app being killed. Normal pages are far below
/// this, so they are decoded exactly as before.
const int kReaderMaxDecodeHeight = 12000;

int? computeReaderDecodeHeight(int? decodeWidth) =>
    decodeWidth == null ? null : kReaderMaxDecodeHeight;

class _ReaderPageImage extends StatelessWidget {
  const _ReaderPageImage({
    required this.page,
    required this.fit,
    required this.downscale,
    required this.retrySeed,
    required this.onRetry,
    this.placeholderHeight = 360,
  });

  final PageItem page;
  final BoxFit fit;
  final bool downscale;
  final int retrySeed;
  final VoidCallback onRetry;
  final double placeholderHeight;

  Widget _loadingBox(BuildContext context, {double? progress}) {
    return SizedBox(
      height: placeholderHeight,
      child: Center(child: CircularProgressIndicator(value: progress)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final decodeWidth = computeReaderDecodeWidth(context, downscale: downscale);
    final decodeHeight = computeReaderDecodeHeight(decodeWidth);
    final widgetKey = ValueKey(
      '${page.index}_${page.imageUrl ?? page.localFilePath ?? 'mem'}_$retrySeed',
    );
    final webtoonPlaceholder = fit == BoxFit.fitWidth
        ? (BuildContext ctx) => _loadingBox(ctx)
        : null;

    if (page.isMemory && page.memoryBytes != null) {
      return UniversalImage.memory(
        page.memoryBytes!,
        key: widgetKey,
        fit: fit,
        memCacheWidth: decodeWidth,
        memCacheHeight: decodeHeight,
        gaplessPlayback: true,
        placeholder: webtoonPlaceholder,
        errorBuilder: (_) => _errorBox(),
      );
    }

    if (page.isLocal && page.localFilePath != null) {
      return UniversalImage.file(
        File(page.localFilePath!),
        key: widgetKey,
        fit: fit,
        memCacheWidth: decodeWidth,
        memCacheHeight: decodeHeight,
        gaplessPlayback: true,
        placeholder: webtoonPlaceholder,
        errorBuilder: (_) => _errorBox(),
      );
    }

    if (page.imageUrl == null || page.imageUrl!.isEmpty) {
      return _errorBox();
    }

    return UniversalImage.network(
      page.imageUrl!,
      key: widgetKey,
      headers: page.headers,
      fit: fit,
      memCacheWidth: decodeWidth,
      memCacheHeight: decodeHeight,
      progressIndicatorBuilder: (context, progress) =>
          _loadingBox(context, progress: progress),
      errorBuilder: (_) => _errorBox(),
    );
  }

  Widget _errorBox() {
    return Container(
      height: 300,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.broken_image_outlined,
            size: 40,
            color: Colors.white54,
          ),
          const SizedBox(height: 6),
          Text(
            tr('Gagal memuat halaman ${page.index + 1}', 'Failed to load page ${page.index + 1}'),
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white38),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(tr('Coba Lagi', 'Retry')),
          ),
        ],
      ),
    );
  }
}
