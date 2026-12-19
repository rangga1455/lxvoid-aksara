import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/universal_image.dart';
import '../../../models/enums.dart';
import '../../../models/manga.dart';
import '../../../core/l10n/app_language.dart';

class MangaCoverImage extends StatelessWidget {
  const MangaCoverImage({
    super.key,
    required this.thumbnailUrl,
    this.headers = const {},
    this.fit = BoxFit.cover,
    this.memCacheWidth = 320,
  });

  final String thumbnailUrl;
  final Map<String, String> headers;
  final BoxFit fit;
  final int memCacheWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (thumbnailUrl.isEmpty) {
      return _emptyPlaceholder(cs);
    }

    if (thumbnailUrl.startsWith('http://') ||
        thumbnailUrl.startsWith('https://')) {
      return UniversalImage.network(
        thumbnailUrl,
        headers: headers,
        fit: fit,
        memCacheWidth: memCacheWidth,
        placeholder: (_) => _CoverLoadingPlaceholder(colorScheme: cs),
        errorBuilder: (_) => _errorPlaceholder(cs),
      );
    }

    final file = File(thumbnailUrl);
    return UniversalImage.file(
      file,
      fit: fit,
      memCacheWidth: memCacheWidth,
      placeholder: (_) => _CoverLoadingPlaceholder(colorScheme: cs),
      errorBuilder: (_) => _errorPlaceholder(cs),
    );
  }

  Widget _emptyPlaceholder(ColorScheme cs) {
    return Container(
      color: cs.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.menu_book_rounded,
        color: cs.onSurfaceVariant.withValues(alpha: 0.45),
        size: 30,
      ),
    );
  }

  Widget _errorPlaceholder(ColorScheme cs) {
    return Container(
      color: cs.surfaceContainerHighest.withValues(alpha: 0.85),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.broken_image_outlined,
            color: cs.error.withValues(alpha: 0.65),
            size: 26,
          ),
          const SizedBox(height: 4),
          Text(
            tr('Gagal muat', 'Failed to load'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: cs.onSurfaceVariant.withValues(alpha: 0.65),
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverLoadingPlaceholder extends StatefulWidget {
  const _CoverLoadingPlaceholder({required this.colorScheme});

  final ColorScheme colorScheme;

  @override
  State<_CoverLoadingPlaceholder> createState() =>
      _CoverLoadingPlaceholderState();
}

class _CoverLoadingPlaceholderState extends State<_CoverLoadingPlaceholder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _pulse = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = widget.colorScheme;
    final base = cs.surfaceContainerHighest;
    final highlight = cs.surfaceContainerHigh;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: Color.lerp(base, highlight, _pulse.value),
          ),
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.primary.withValues(alpha: 0.55),
              ),
            ),
          ),
        );
      },
    );
  }
}

class MangaCard extends StatelessWidget {
  const MangaCard({
    super.key,
    required this.manga,
    required this.onTap,
    this.displayMode = LibraryDisplayMode.compactGrid,
    this.showInLibraryBadge = false,
    this.showChapterBadges = true,
    this.headers = const {},
    this.onLongPress,
    this.onSecondaryTap,
    this.selected = false,
  });

  final Manga manga;
  final VoidCallback onTap;

  /// Long-press (Android) — used by the Library to enter multi-select.
  final VoidCallback? onLongPress;

  /// Right-click (Windows/desktop) — used by the Library to toggle selection.
  final VoidCallback? onSecondaryTap;

  /// Highlights the card as part of a multi-selection.
  final bool selected;
  final LibraryDisplayMode displayMode;
  final bool showInLibraryBadge;
  final bool showChapterBadges;
  final Map<String, String> headers;

  @override
  Widget build(BuildContext context) {
    if (displayMode == LibraryDisplayMode.list) {
      return _buildListTile(context);
    }
    return _buildGridCard(context);
  }

  Widget _buildGridCard(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isCompact = displayMode == LibraryDisplayMode.compactGrid;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onSecondaryTap,
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MangaCoverImage(
                      thumbnailUrl: manga.thumbnailUrl,
                      headers: headers,
                    ),
                    if (isCompact)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Color(0xCC000000),
                              ],
                            ),
                          ),
                          child: Text(
                            manga.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (showInLibraryBadge && manga.inLibrary)
                            _badge(
                              context,
                              label: tr('Di Koleksi', 'In library'),
                              bg: cs.primary,
                              fg: cs.onPrimary,
                            ),
                          if (showChapterBadges && manga.downloadedCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: _badge(
                                context,
                                label: '${manga.downloadedCount}',
                                bg: cs.tertiary,
                                fg: cs.onTertiary,
                              ),
                            ),
                          if (showChapterBadges && manga.unreadCount > 0)
                            _badge(
                              context,
                              label: '${manga.unreadCount}',
                              bg: cs.primary,
                              fg: cs.onPrimary,
                            ),
                        ],
                      ),
                    ),
                    if (selected) ...[
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: cs.primary.withValues(alpha: 0.35),
                              border: Border.all(color: cs.primary, width: 3),
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: cs.primary,
                          child: Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: cs.onPrimary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (!isCompact)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
                child: Text(
                  manga.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildListTile(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onSecondaryTap: onSecondaryTap,
      child: _buildListTileBody(context, cs),
    );
  }

  Widget _buildListTileBody(BuildContext context, ColorScheme cs) {
    return ListTile(
      onTap: onTap,
      onLongPress: onLongPress,
      selected: selected,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.55),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 44,
          height: 62,
          child: MangaCoverImage(
            thumbnailUrl: manga.thumbnailUrl,
            headers: headers,
            memCacheWidth: 160,
          ),
        ),
      ),
      title: Text(
        manga.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: manga.author.isNotEmpty
          ? Text(
              manga.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showChapterBadges && manga.downloadedCount > 0)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: _badge(
                context,
                label: '${manga.downloadedCount}',
                bg: cs.tertiary,
                fg: cs.onTertiary,
              ),
            ),
          if (showChapterBadges && manga.unreadCount > 0)
            _badge(
              context,
              label: '${manga.unreadCount}',
              bg: cs.primary,
              fg: cs.onPrimary,
            ),
        ],
      ),
    );
  }

  Widget _badge(
    BuildContext context, {
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
