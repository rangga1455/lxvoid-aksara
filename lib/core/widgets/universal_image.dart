import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_avif/flutter_avif.dart';
import 'package:flutter_avif_platform_interface/flutter_avif_platform_interface.dart'
    as avif_platform;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/native_mihon_bridge_service.dart';

/// Detects ISO-BMFF AVIF / AVIS files by checking for the `ftyp` box and
/// `avif` or `avis` brand inside the first 64 header bytes.
/// Handles both `ftypavif`/`ftypavis` major brands and `ftypmif1` files that
/// advertise `avif` in their compatible-brands list.
bool isAvifBytes(Uint8List bytes) {
  if (bytes.length < 12) return false;
  // ISO-BMFF `ftyp` box starts at byte 4 (`66 74 79 70`)
  if (bytes[4] != 0x66 ||
      bytes[5] != 0x74 ||
      bytes[6] != 0x79 ||
      bytes[7] != 0x70) {
    return false;
  }
  final limit = bytes.length < 64 ? bytes.length : 64;
  for (var i = 8; i <= limit - 4; i++) {
    if (bytes[i] == 0x61 && // 'a'
        bytes[i + 1] == 0x76 && // 'v'
        bytes[i + 2] == 0x69 && // 'i'
        (bytes[i + 3] == 0x66 || bytes[i + 3] == 0x73)) {
      return true;
    }
  }
  return false;
}

/// Returns `true` when [bytes] begins with an animated AVIF (`avis`) brand.
bool isAnimatedAvifBytes(Uint8List bytes) {
  if (bytes.length < 12) return false;
  if (bytes[4] != 0x66 ||
      bytes[5] != 0x74 ||
      bytes[6] != 0x79 ||
      bytes[7] != 0x70) {
    return false;
  }
  final limit = bytes.length < 64 ? bytes.length : 64;
  for (var i = 8; i <= limit - 4; i++) {
    if (bytes[i] == 0x61 &&
        bytes[i + 1] == 0x76 &&
        bytes[i + 2] == 0x69 &&
        bytes[i + 3] == 0x73) {
      return true;
    }
  }
  return false;
}

Future<Uint8List> _readHeaderBytes(File file) async {
  try {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in file.openRead(0, 64)) {
      builder.add(chunk);
      if (builder.length >= 64) break;
    }
    return builder.takeBytes();
  } catch (_) {
    return Uint8List(0);
  }
}

/// Drop-in image widget supporting JPEG, PNG, WebP, GIF, BMP, **and AVIF**
/// across both Android and Windows with zero extra network requests.
///
/// Standard formats go straight through Flutter's native codec (`CachedNetworkImage`
/// / `Image.file` / `Image.memory`) with `memCacheWidth` downscaling. When an
/// image turns out to be `image/avif` (e.g. Hitomi or modern CDNs), it seamlessly
/// decodes the already-cached file via native `libavif` (`flutter_avif`).
class UniversalImage extends StatelessWidget {
  const UniversalImage.network(
    this.imageUrl, {
    super.key,
    this.headers = const {},
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.gaplessPlayback = false,
    this.placeholder,
    this.progressIndicatorBuilder,
    required this.errorBuilder,
  }) : file = null,
       memoryBytes = null;

  const UniversalImage.file(
    this.file, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.gaplessPlayback = true,
    this.placeholder,
    required this.errorBuilder,
  }) : imageUrl = null,
       headers = const {},
       memoryBytes = null,
       progressIndicatorBuilder = null;

  const UniversalImage.memory(
    this.memoryBytes, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.memCacheWidth,
    this.memCacheHeight,
    this.gaplessPlayback = true,
    this.placeholder,
    required this.errorBuilder,
  }) : imageUrl = null,
       headers = const {},
       file = null,
       progressIndicatorBuilder = null;

  final String? imageUrl;
  final Map<String, String> headers;
  final File? file;
  final Uint8List? memoryBytes;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? memCacheWidth;

  /// Optional decode-height cap. Together with [memCacheWidth] the image is
  /// decoded to fit *inside* both bounds (aspect ratio kept), so very tall
  /// webtoon strips shown as small thumbnails don't become huge textures.
  final int? memCacheHeight;
  final bool gaplessPlayback;
  final WidgetBuilder? placeholder;
  final Widget Function(BuildContext context, double? progress)?
  progressIndicatorBuilder;
  final WidgetBuilder errorBuilder;

  static const int _maxKnownAvifUrls = 800;
  static final Set<String> _knownAvifUrls = <String>{};
  static final Map<String, Future<void>> _inFlightPrecaches =
      <String, Future<void>>{};

  static String _resolveUrl(String url) =>
      NativeMihonBridgeService.instance.normalizeProxyUrl(url);

  static String? _resolveCacheKey(String url) =>
      NativeMihonBridgeService.instance.stableCacheKeyForProxyUrl(url);

  static String _avifTrackingKey(String url) => _resolveCacheKey(url) ?? url;

  static bool isKnownAvifUrl(String url) =>
      _knownAvifUrls.contains(_avifTrackingKey(url));

  static void markKnownAvifUrl(String url) {
    final key = _avifTrackingKey(url);
    if (_knownAvifUrls.length >= _maxKnownAvifUrls &&
        _knownAvifUrls.isNotEmpty) {
      _knownAvifUrls.remove(_knownAvifUrls.first);
    }
    _knownAvifUrls.add(key);
  }

  /// Evicts both Flutter's memory image cache and `DefaultCacheManager` disk entry
  /// (plus AVIF hint) so a manual Retry genuinely re-fetches the image.
  static Future<void> evictCache(String url) async {
    final resolved = _resolveUrl(url);
    final cacheKey = _resolveCacheKey(resolved);
    _knownAvifUrls.remove(_avifTrackingKey(resolved));
    try {
      await CachedNetworkImage.evictFromCache(resolved, cacheKey: cacheKey);
    } catch (_) {}
    try {
      await DefaultCacheManager().removeFile(cacheKey ?? resolved);
    } catch (_) {}
  }

  /// Pre-warms disk/memory cache for a URL ahead of time.
  /// Known AVIF URLs are warmed in `DefaultCacheManager` without triggering a
  /// doomed Skia decode attempt. Concurrent calls for the same image share a
  /// single in-flight request.
  static Future<void> precacheNetworkUrl(
    BuildContext context,
    String url, {
    Map<String, String> headers = const {},
    int? decodeWidth,
    int? decodeHeight,
  }) async {
    if (url.isEmpty) return;
    final resolved = _resolveUrl(url);
    final cacheKey = _resolveCacheKey(resolved);
    final dedupKey = '${cacheKey ?? resolved}|$decodeWidth|$decodeHeight';
    final existing = _inFlightPrecaches[dedupKey];
    if (existing != null) return existing;

    final future = _precacheNetworkUrlInner(
      context,
      resolved,
      cacheKey: cacheKey,
      headers: headers,
      decodeWidth: decodeWidth,
      decodeHeight: decodeHeight,
    );
    _inFlightPrecaches[dedupKey] = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightPrecaches[dedupKey], future)) {
        _inFlightPrecaches.remove(dedupKey);
      }
    }
  }

  static Future<void> _precacheNetworkUrlInner(
    BuildContext context,
    String resolved, {
    required String? cacheKey,
    required Map<String, String> headers,
    required int? decodeWidth,
    required int? decodeHeight,
  }) async {
    if (looksLikeAvifUrl(resolved) || isKnownAvifUrl(resolved)) {
      try {
        await DefaultCacheManager().downloadFile(
          resolved,
          key: cacheKey,
          authHeaders: headers.isEmpty ? null : headers,
        );
      } catch (_) {}
      return;
    }

    final baseProvider = CachedNetworkImageProvider(
      resolved,
      cacheKey: cacheKey,
      headers: headers.isEmpty ? null : headers,
    );
    // Must build the same provider key as the widget (see [_sized]) so the
    // pre-decoded image is reused instead of decoded a second time.
    final sizedProvider = sizedImageProvider(
      baseProvider,
      width: decodeWidth,
      height: decodeHeight,
    );
    try {
      await precacheImage(sizedProvider, context);
    } catch (_) {
      // If Skia failed because the downloaded file is actually AVIF, tag it
      // so rendering immediately uses libavif with zero extra delay.
      try {
        final cached = await DefaultCacheManager().getFileFromCache(
          cacheKey ?? resolved,
        );
        if (cached != null) {
          final head = await _readHeaderBytes(cached.file);
          if (isAvifBytes(head)) {
            markKnownAvifUrl(resolved);
          }
        }
      } catch (_) {}
    }
  }

  /// Checks whether [url] (or its proxied `url` query parameter from
  /// `NativeImageProxyServer`) points to an `.avif` / `.avis` file so Hitomi
  /// and similar AVIF-heavy sources skip doomed Skia decode attempts.
  @visibleForTesting
  static bool looksLikeAvifUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      final path = uri.path.toLowerCase();
      if (path.endsWith('.avif') || path.endsWith('.avis')) return true;
      final proxied = uri.queryParameters['url'];
      if (proxied != null && proxied.isNotEmpty) {
        final nestedPath =
            (Uri.tryParse(proxied)?.path ?? proxied).toLowerCase();
        if (nestedPath.endsWith('.avif') || nestedPath.endsWith('.avis')) {
          return true;
        }
      }
      return false;
    }
    final lower = url.toLowerCase();
    return lower.endsWith('.avif') || lower.endsWith('.avis');
  }

  /// Wraps [provider] so it decodes at the requested size. With only a width
  /// (or height) the other side follows the aspect ratio, like `cacheWidth`;
  /// with both, the image fits inside the box without being stretched.
  ImageProvider<Object> _sized(ImageProvider<Object> provider) =>
      sizedImageProvider(provider, width: memCacheWidth, height: memCacheHeight);

  /// Shared decode-size wrapper used by the widget and by precaching.
  static ImageProvider<Object> sizedImageProvider(
    ImageProvider<Object> provider, {
    int? width,
    int? height,
  }) {
    if (width == null && height == null) return provider;
    return ResizeImage(
      provider,
      width: width,
      height: height,
      policy: width != null && height != null
          ? ResizeImagePolicy.fit
          : ResizeImagePolicy.exact,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (memoryBytes != null) {
      return _buildMemory(context, memoryBytes!);
    }
    if (file != null) {
      return _buildFile(context, file!);
    }
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return _buildNetwork(context, imageUrl!);
    }
    return errorBuilder(context);
  }

  Widget? _buildPendingWidget(BuildContext ctx) {
    if (progressIndicatorBuilder != null) {
      return progressIndicatorBuilder!(ctx, null);
    }
    return placeholder?.call(ctx);
  }

  Widget _pendingFrameBuilder(
    BuildContext ctx,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded || frame != null) return child;
    return _buildPendingWidget(ctx) ?? child;
  }

  Widget _buildMemory(BuildContext context, Uint8List bytes) {
    if (isAvifBytes(bytes)) {
      return AvifImage(
        image: _SafeBytesAvifImageProvider(
          bytes,
          targetWidth: memCacheWidth,
          targetHeight: memCacheHeight,
        ),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        frameBuilder: placeholder != null ? _pendingFrameBuilder : null,
        errorBuilder: (ctx, _, _) => errorBuilder(ctx),
      );
    }
    return Image(
      image: _sized(MemoryImage(bytes)),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: gaplessPlayback,
      frameBuilder: placeholder != null ? _pendingFrameBuilder : null,
      errorBuilder: (ctx, _, _) => errorBuilder(ctx),
    );
  }

  Widget _buildFile(BuildContext context, File targetFile) {
    final lowerPath = targetFile.path.toLowerCase();
    if (lowerPath.endsWith('.avif') || lowerPath.endsWith('.avis')) {
      return AvifImage(
        image: _SafeFileAvifImageProvider(
          targetFile,
          targetWidth: memCacheWidth,
          targetHeight: memCacheHeight,
        ),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        frameBuilder: placeholder != null ? _pendingFrameBuilder : null,
        errorBuilder: (ctx, _, _) => errorBuilder(ctx),
      );
    }
    return Image(
      image: _sized(FileImage(targetFile)),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: gaplessPlayback,
      frameBuilder: placeholder != null ? _pendingFrameBuilder : null,
      errorBuilder: (ctx, _, _) => _AvifLocalFileFallback(
        file: targetFile,
        targetWidth: memCacheWidth,
        targetHeight: memCacheHeight,
        fit: fit,
        width: width,
        height: height,
        placeholder: placeholder,
        errorBuilder: errorBuilder,
      ),
    );
  }

  Widget _buildNetwork(BuildContext context, String rawUrl) {
    final url = _resolveUrl(rawUrl);
    final cacheKey = _resolveCacheKey(url);
    if (isKnownAvifUrl(url) || looksLikeAvifUrl(url)) {
      return _buildCachedAvifNetwork(context, url, cacheKey: cacheKey);
    }
    return _buildStandardNetwork(
      context,
      url,
      cacheKey: cacheKey,
      allowAvifFallback: true,
    );
  }

  Widget _buildStandardNetwork(
    BuildContext context,
    String url, {
    required String? cacheKey,
    required bool allowAvifFallback,
  }) {
    Widget onError(BuildContext ctx, String failedUrl) {
      if (!allowAvifFallback) return errorBuilder(ctx);
      return _AvifNetworkCacheFallback(
        url: failedUrl,
        cacheKey: cacheKey,
        headers: headers,
        fit: fit,
        width: width,
        height: height,
        targetWidth: memCacheWidth,
        targetHeight: memCacheHeight,
        placeholder: placeholder,
        progressIndicatorBuilder: progressIndicatorBuilder,
        errorBuilder: errorBuilder,
      );
    }

    // CachedNetworkImage stretches the image when both memCacheWidth and
    // memCacheHeight are set (exact resize), so a height cap goes through a
    // plain Image with a fit-inside ResizeImage instead.
    if (memCacheHeight != null) {
      return Image(
        image: _sized(
          CachedNetworkImageProvider(
            url,
            cacheKey: cacheKey,
            headers: headers.isEmpty ? null : headers,
          ),
        ),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        // Always keep a non-zero placeholder before the first frame arrives
        // (both before chunk events start and while Skia decodes) so webtoon
        // ListView.builder never collapses unloaded pages to 0 px and mounts
        // hundreds of pages at once.
        frameBuilder:
            (progressIndicatorBuilder != null || placeholder != null)
            ? _pendingFrameBuilder
            : null,
        loadingBuilder: progressIndicatorBuilder == null
            ? null
            : (ctx, child, progress) {
                if (progress == null) return child;
                final total = progress.expectedTotalBytes;
                return progressIndicatorBuilder!(
                  ctx,
                  total != null && total > 0
                      ? (progress.cumulativeBytesLoaded / total).clamp(0.0, 1.0)
                      : null,
                );
              },
        errorBuilder: (ctx, _, _) => onError(ctx, url),
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      cacheKey: cacheKey,
      httpHeaders: headers.isEmpty ? null : headers,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memCacheWidth,
      useOldImageOnUrlChange: gaplessPlayback,
      placeholder: progressIndicatorBuilder == null && placeholder != null
          ? (ctx, _) => placeholder!(ctx)
          : null,
      progressIndicatorBuilder: progressIndicatorBuilder != null
          ? (ctx, _, p) => progressIndicatorBuilder!(ctx, p.progress)
          : null,
      errorWidget: (ctx, failedUrl, _) => onError(ctx, failedUrl),
    );
  }

  Widget _buildCachedAvifNetwork(
    BuildContext context,
    String url, {
    String? cacheKey,
  }) {
    return AvifImage(
      image: _SafeCachedNetworkAvifProvider(
        url,
        cacheKey: cacheKey,
        headers: headers.isEmpty ? null : headers,
        targetWidth: memCacheWidth,
        targetHeight: memCacheHeight,
      ),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: gaplessPlayback,
      // Hold placeholder height while libavif decodes after download finishes.
      frameBuilder:
          (progressIndicatorBuilder != null || placeholder != null)
          ? _pendingFrameBuilder
          : null,
      loadingBuilder: (ctx, child, loadingProgress) {
        if (loadingProgress == null) return child;
        if (progressIndicatorBuilder != null) {
          final total = loadingProgress.expectedTotalBytes;
          final pct = total != null && total > 0
              ? (loadingProgress.cumulativeBytesLoaded / total).clamp(0.0, 1.0)
              : null;
          return progressIndicatorBuilder!(ctx, pct);
        }
        return placeholder != null ? placeholder!(ctx) : child;
      },
      errorBuilder: (ctx, error, _) {
        if (error is _NotAvifImageException) {
          _knownAvifUrls.remove(_avifTrackingKey(url));
          return _buildStandardNetwork(
            ctx,
            url,
            cacheKey: cacheKey,
            allowAvifFallback: false,
          );
        }
        return errorBuilder(ctx);
      },
    );
  }
}

/// Inspects `DefaultCacheManager` after `CachedNetworkImage` reports a decode
/// error: if the downloaded file on disk is AVIF, decodes it directly via
/// native `libavif` without re-downloading over the network.
class _AvifNetworkCacheFallback extends StatefulWidget {
  const _AvifNetworkCacheFallback({
    required this.url,
    this.cacheKey,
    required this.headers,
    required this.fit,
    this.width,
    this.height,
    this.targetWidth,
    this.targetHeight,
    this.placeholder,
    this.progressIndicatorBuilder,
    required this.errorBuilder,
  });

  final int? targetWidth;
  final int? targetHeight;
  final String url;
  final String? cacheKey;
  final Map<String, String> headers;
  final BoxFit fit;
  final double? width;
  final double? height;
  final WidgetBuilder? placeholder;
  final Widget Function(BuildContext context, double? progress)?
  progressIndicatorBuilder;
  final WidgetBuilder errorBuilder;

  @override
  State<_AvifNetworkCacheFallback> createState() =>
      _AvifNetworkCacheFallbackState();
}

class _AvifNetworkCacheFallbackState extends State<_AvifNetworkCacheFallback> {
  File? _avifFile;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _probeCachedFile();
  }

  @override
  void didUpdateWidget(covariant _AvifNetworkCacheFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _avifFile = null;
      _checked = false;
      _probeCachedFile();
    }
  }

  Future<void> _probeCachedFile() async {
    try {
      final info = await DefaultCacheManager().getFileFromCache(
        widget.cacheKey ?? widget.url,
      );
      if (info != null && await info.file.exists()) {
        final head = await _readHeaderBytes(info.file);
        if (isAvifBytes(head)) {
          UniversalImage.markKnownAvifUrl(widget.url);
          if (!mounted) return;
          setState(() {
            _avifFile = info.file;
            _checked = true;
          });
          return;
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _checked = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) {
      if (widget.progressIndicatorBuilder != null) {
        return widget.progressIndicatorBuilder!(context, null);
      }
      if (widget.placeholder != null) {
        return widget.placeholder!(context);
      }
      return const SizedBox.shrink();
    }

    final file = _avifFile;
    if (file != null) {
      return AvifImage(
        image: _SafeFileAvifImageProvider(
          file,
          targetWidth: widget.targetWidth,
          targetHeight: widget.targetHeight,
        ),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        frameBuilder: (ctx, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          if (widget.progressIndicatorBuilder != null) {
            return widget.progressIndicatorBuilder!(ctx, null);
          }
          return widget.placeholder?.call(ctx) ?? child;
        },
        errorBuilder: (ctx, _, _) => widget.errorBuilder(ctx),
      );
    }

    return widget.errorBuilder(context);
  }
}

class _AvifLocalFileFallback extends StatefulWidget {
  const _AvifLocalFileFallback({
    required this.file,
    required this.fit,
    this.width,
    this.height,
    this.targetWidth,
    this.targetHeight,
    this.placeholder,
    required this.errorBuilder,
  });

  final int? targetWidth;
  final int? targetHeight;
  final File file;
  final BoxFit fit;
  final double? width;
  final double? height;
  final WidgetBuilder? placeholder;
  final WidgetBuilder errorBuilder;

  @override
  State<_AvifLocalFileFallback> createState() => _AvifLocalFileFallbackState();
}

class _AvifLocalFileFallbackState extends State<_AvifLocalFileFallback> {
  bool _isAvif = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    var detected = false;
    try {
      if (await widget.file.exists()) {
        final head = await _readHeaderBytes(widget.file);
        detected = isAvifBytes(head);
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _isAvif = detected;
      _checked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) {
      return widget.placeholder?.call(context) ?? const SizedBox.shrink();
    }
    if (_isAvif) {
      return AvifImage(
        image: _SafeFileAvifImageProvider(
          widget.file,
          targetWidth: widget.targetWidth,
          targetHeight: widget.targetHeight,
        ),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        frameBuilder: widget.placeholder == null
            ? null
            : (ctx, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) return child;
                return widget.placeholder!(ctx);
              },
        errorBuilder: (ctx, _, _) => widget.errorBuilder(ctx),
      );
    }
    return widget.errorBuilder(context);
  }
}

/// Decodes AVIF bytes from a local [File] with 64-byte header detection
/// (preventing RangeError on tiny files and supporting `ftypmif1...avif`).
class _SafeFileAvifImageProvider
    extends ImageProvider<_SafeFileAvifImageProvider> {
  const _SafeFileAvifImageProvider(
    this.file, {
    this.targetWidth,
    this.targetHeight,
  });

  final File file;
  final int? targetWidth;
  final int? targetHeight;

  @override
  Future<_SafeFileAvifImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_SafeFileAvifImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _SafeFileAvifImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return AvifImageStreamCompleter(
      key: key,
      codec: _loadAsync(key),
      scale: 1.0,
      debugLabel: file.path,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Path: ${file.path}'),
      ],
    );
  }

  Future<AvifCodec> _loadAsync(_SafeFileAvifImageProvider key) async {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || !isAvifBytes(bytes)) {
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('${file.path} is not a valid AVIF image.');
    }
    final codec = _avifCodecFor(bytes, hashCode, targetWidth, targetHeight);
    await codec.ready();
    return codec;
  }

  @override
  bool operator ==(Object other) =>
      other is _SafeFileAvifImageProvider &&
      other.file.path == file.path &&
      other.targetWidth == targetWidth &&
      other.targetHeight == targetHeight;

  @override
  int get hashCode => Object.hash(file.path, targetWidth, targetHeight);
}

class _SafeBytesAvifImageProvider
    extends ImageProvider<_SafeBytesAvifImageProvider> {
  const _SafeBytesAvifImageProvider(
    this.bytes, {
    this.targetWidth,
    this.targetHeight,
  });

  final Uint8List bytes;
  final int? targetWidth;
  final int? targetHeight;

  @override
  Future<_SafeBytesAvifImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_SafeBytesAvifImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _SafeBytesAvifImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return AvifImageStreamCompleter(
      key: key,
      codec: _loadAsync(key),
      scale: 1.0,
      debugLabel: 'MemoryAvif(${bytes.length}B)',
    );
  }

  Future<AvifCodec> _loadAsync(_SafeBytesAvifImageProvider key) async {
    if (bytes.isEmpty || !isAvifBytes(bytes)) {
      PaintingBinding.instance.imageCache.evict(key);
      throw StateError('Memory buffer is not a valid AVIF image.');
    }
    final codec = _avifCodecFor(bytes, hashCode, targetWidth, targetHeight);
    await codec.ready();
    return codec;
  }

  @override
  bool operator ==(Object other) =>
      other is _SafeBytesAvifImageProvider &&
      identical(other.bytes, bytes) &&
      other.targetWidth == targetWidth &&
      other.targetHeight == targetHeight;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(bytes), targetWidth, targetHeight);
}

class _SafeCachedNetworkAvifProvider
    extends ImageProvider<_SafeCachedNetworkAvifProvider> {
  const _SafeCachedNetworkAvifProvider(
    this.url, {
    this.cacheKey,
    this.headers,
    this.targetWidth,
    this.targetHeight,
  });

  final String url;
  final String? cacheKey;
  final Map<String, String>? headers;
  final int? targetWidth;
  final int? targetHeight;

  @override
  Future<_SafeCachedNetworkAvifProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_SafeCachedNetworkAvifProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _SafeCachedNetworkAvifProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return AvifImageStreamCompleter(
      key: key,
      codec: _loadAsync(key, chunkEvents),
      scale: 1.0,
      debugLabel: url,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Url: $url'),
      ],
      chunkEvents: chunkEvents.stream,
    );
  }

  Future<AvifCodec> _loadAsync(
    _SafeCachedNetworkAvifProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
  ) async {
    try {
      final stream = DefaultCacheManager().getFileStream(
        url,
        key: cacheKey,
        headers: headers,
        withProgress: true,
      );

      await for (final event in stream) {
        if (event is DownloadProgress) {
          chunkEvents.add(
            ImageChunkEvent(
              cumulativeBytesLoaded: event.downloaded,
              expectedTotalBytes: event.totalSize,
            ),
          );
        } else if (event is FileInfo) {
          final bytes = await event.file.readAsBytes();
          if (bytes.isEmpty || !isAvifBytes(bytes)) {
            PaintingBinding.instance.imageCache.evict(key);
            throw _NotAvifImageException(url);
          }
          final codec = _avifCodecFor(
            bytes,
            hashCode,
            targetWidth,
            targetHeight,
          );
          await codec.ready();
          return codec;
        }
      }
      throw StateError('Failed to load AVIF image from $url');
    } finally {
      await chunkEvents.close();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _SafeCachedNetworkAvifProvider &&
      other.url == url &&
      other.targetWidth == targetWidth &&
      other.targetHeight == targetHeight;

  @override
  int get hashCode => Object.hash(url, targetWidth, targetHeight);
}

/// Picks the AVIF codec: animated files keep the package's multi-frame codec,
/// still images go through [_SizedAvifCodec], which avoids a full-size pixel
/// copy on the UI isolate and can decode straight to a thumbnail size.
AvifCodec _avifCodecFor(
  Uint8List bytes,
  int key,
  int? targetWidth,
  int? targetHeight,
) {
  if (isAnimatedAvifBytes(bytes)) {
    return MultiFrameAvifCodec(key: key, avifBytes: bytes);
  }
  return _SizedAvifCodec(
    bytes,
    targetWidth: targetWidth,
    targetHeight: targetHeight,
  );
}

/// Returns the size an image of [srcWidth]x[srcHeight] should be decoded at so
/// it fits inside [targetWidth]/[targetHeight] (either may be null) without
/// ever upscaling. Returns `null` when no resize is needed.
@visibleForTesting
({int width, int height})? fitDecodeSize(
  int srcWidth,
  int srcHeight, {
  int? targetWidth,
  int? targetHeight,
}) {
  if (srcWidth <= 0 || srcHeight <= 0) return null;
  var scale = 1.0;
  if (targetWidth != null && targetWidth > 0) {
    scale = targetWidth / srcWidth < scale ? targetWidth / srcWidth : scale;
  }
  if (targetHeight != null && targetHeight > 0) {
    scale = targetHeight / srcHeight < scale ? targetHeight / srcHeight : scale;
  }
  if (scale >= 1.0) return null;
  final w = (srcWidth * scale).round();
  final h = (srcHeight * scale).round();
  return (width: w < 1 ? 1 : w, height: h < 1 ? 1 : h);
}

class _NotAvifImageException implements Exception {
  const _NotAvifImageException(this.url);
  final String url;

  @override
  String toString() => '$url is not a valid AVIF image.';
}

/// Limits concurrent native `libavif` decodes so huge single-chapter galleries
/// (e.g. Hitomi.la with 100–500 AVIF pages) cannot spike RGBA memory or starve
/// UI/raster threads with dozens of simultaneous FFI decodes.
class AvifDecodePool {
  AvifDecodePool._();

  static int maxConcurrent = 2;
  static int _active = 0;
  static final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  @visibleForTesting
  static int get activeCount => _active;

  @visibleForTesting
  static int get waitingCount => _waiting.length;

  static Future<T> run<T>(Future<T> Function() task) async {
    if (_active < maxConcurrent) {
      _active++;
    } else {
      final gate = Completer<void>();
      _waiting.add(gate);
      await gate.future;
    }
    try {
      return await task();
    } finally {
      _active--;
      while (_waiting.isNotEmpty && _active < maxConcurrent) {
        _active++;
        _waiting.removeFirst().complete();
      }
    }
  }
}

class _SizedAvifCodec implements AvifCodec {
  _SizedAvifCodec(this._bytes, {this.targetWidth, this.targetHeight});

  final Uint8List _bytes;
  final int? targetWidth;
  final int? targetHeight;

  @override
  int get frameCount => 1;

  @override
  int get durationMs => -1;

  @override
  Future<void> ready() async {}

  @override
  Future<AvifFrameInfo> getNextFrame() {
    return AvifDecodePool.run(() async {
      final frame = await avif_platform.FlutterAvifPlatform.api
          .decodeSingleFrameImage(avifBytes: _bytes);
      final data = frame.data;
      final pixels = data is Uint8List ? data : Uint8List.fromList(data);
      final target = fitDecodeSize(
        frame.width,
        frame.height,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        pixels,
        frame.width,
        frame.height,
        ui.PixelFormat.rgba8888,
        completer.complete,
        targetWidth: target?.width,
        targetHeight: target?.height,
      );
      final image = await completer.future;
      return AvifFrameInfo(
        image: image,
        duration: Duration(milliseconds: (frame.duration * 1000).round()),
      );
    });
  }

  @override
  void dispose() {}
}
