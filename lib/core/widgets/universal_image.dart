import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_avif/flutter_avif.dart';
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
    this.gaplessPlayback = false,
    this.placeholder,
    this.progressIndicatorBuilder,
    required this.errorBuilder,
  })  : file = null,
        memoryBytes = null;

  const UniversalImage.file(
    this.file, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.memCacheWidth,
    this.gaplessPlayback = true,
    this.placeholder,
    required this.errorBuilder,
  })  : imageUrl = null,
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
    this.gaplessPlayback = true,
    this.placeholder,
    required this.errorBuilder,
  })  : imageUrl = null,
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
  final bool gaplessPlayback;
  final WidgetBuilder? placeholder;
  final Widget Function(BuildContext context, double? progress)?
      progressIndicatorBuilder;
  final WidgetBuilder errorBuilder;

  static const int _maxKnownAvifUrls = 800;
  static final Set<String> _knownAvifUrls = <String>{};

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
  /// doomed Skia decode attempt.
  static Future<void> precacheNetworkUrl(
    BuildContext context,
    String url, {
    Map<String, String> headers = const {},
    int? decodeWidth,
  }) async {
    if (url.isEmpty) return;
    final resolved = _resolveUrl(url);
    final cacheKey = _resolveCacheKey(resolved);
    if (_looksLikeAvifUrl(resolved) || isKnownAvifUrl(resolved)) {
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
    final sizedProvider = ResizeImage.resizeIfNeeded(
      decodeWidth,
      null,
      baseProvider,
    );
    try {
      await precacheImage(sizedProvider, context);
    } catch (_) {
      // If Skia failed because the downloaded file is actually AVIF, tag it
      // so rendering immediately uses libavif with zero extra delay.
      try {
        final cached =
            await DefaultCacheManager().getFileFromCache(cacheKey ?? resolved);
        if (cached != null) {
          final head = await _readHeaderBytes(cached.file);
          if (isAvifBytes(head)) {
            markKnownAvifUrl(resolved);
          }
        }
      } catch (_) {}
    }
  }

  static bool _looksLikeAvifUrl(String url) {
    final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
    return path.endsWith('.avif') || path.endsWith('.avis');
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

  Widget _buildMemory(BuildContext context, Uint8List bytes) {
    if (isAvifBytes(bytes)) {
      return AvifImage(
        image: _SafeBytesAvifImageProvider(bytes),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        errorBuilder: (ctx, _, _) => errorBuilder(ctx),
      );
    }
    return Image.memory(
      bytes,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: memCacheWidth,
      gaplessPlayback: gaplessPlayback,
      errorBuilder: (ctx, _, _) => errorBuilder(ctx),
    );
  }

  Widget _buildFile(BuildContext context, File targetFile) {
    final lowerPath = targetFile.path.toLowerCase();
    if (lowerPath.endsWith('.avif') || lowerPath.endsWith('.avis')) {
      return AvifImage(
        image: _SafeFileAvifImageProvider(targetFile),
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: gaplessPlayback,
        errorBuilder: (ctx, _, _) => errorBuilder(ctx),
      );
    }
    return Image.file(
      targetFile,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: memCacheWidth,
      gaplessPlayback: gaplessPlayback,
      errorBuilder: (ctx, _, _) => _AvifLocalFileFallback(
        file: targetFile,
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
    if (isKnownAvifUrl(url) || _looksLikeAvifUrl(url)) {
      return _buildCachedAvifNetwork(url, cacheKey: cacheKey);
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
      errorWidget: (ctx, failedUrl, _) => _AvifNetworkCacheFallback(
        url: failedUrl,
        cacheKey: cacheKey,
        headers: headers,
        fit: fit,
        width: width,
        height: height,
        placeholder: placeholder,
        progressIndicatorBuilder: progressIndicatorBuilder,
        errorBuilder: errorBuilder,
      ),
    );
  }

  Widget _buildCachedAvifNetwork(String url, {String? cacheKey}) {
    return AvifImage(
      image: _SafeCachedNetworkAvifProvider(
        url,
        cacheKey: cacheKey,
        headers: headers.isEmpty ? null : headers,
      ),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: gaplessPlayback,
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
      errorBuilder: (ctx, _, _) => errorBuilder(ctx),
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
    this.placeholder,
    this.progressIndicatorBuilder,
    required this.errorBuilder,
  });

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
      final info = await DefaultCacheManager()
          .getFileFromCache(widget.cacheKey ?? widget.url);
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
        image: _SafeFileAvifImageProvider(file),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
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
    this.placeholder,
    required this.errorBuilder,
  });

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
        image: _SafeFileAvifImageProvider(widget.file),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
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
  const _SafeFileAvifImageProvider(this.file);

  final File file;

  @override
  Future<_SafeFileAvifImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<_SafeFileAvifImageProvider>(this);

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
    final codec = isAnimatedAvifBytes(bytes)
        ? MultiFrameAvifCodec(key: hashCode, avifBytes: bytes)
        : SingleFrameAvifCodec(bytes: bytes);
    await codec.ready();
    return codec;
  }

  @override
  bool operator ==(Object other) =>
      other is _SafeFileAvifImageProvider && other.file.path == file.path;

  @override
  int get hashCode => file.path.hashCode;
}

class _SafeBytesAvifImageProvider
    extends ImageProvider<_SafeBytesAvifImageProvider> {
  const _SafeBytesAvifImageProvider(this.bytes);

  final Uint8List bytes;

  @override
  Future<_SafeBytesAvifImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<_SafeBytesAvifImageProvider>(this);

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
    final codec = isAnimatedAvifBytes(bytes)
        ? MultiFrameAvifCodec(key: hashCode, avifBytes: bytes)
        : SingleFrameAvifCodec(bytes: bytes);
    await codec.ready();
    return codec;
  }

  @override
  bool operator ==(Object other) =>
      other is _SafeBytesAvifImageProvider && identical(other.bytes, bytes);

  @override
  int get hashCode => identityHashCode(bytes);
}

class _SafeCachedNetworkAvifProvider
    extends ImageProvider<_SafeCachedNetworkAvifProvider> {
  const _SafeCachedNetworkAvifProvider(
    this.url, {
    this.cacheKey,
    this.headers,
  });

  final String url;
  final String? cacheKey;
  final Map<String, String>? headers;

  @override
  Future<_SafeCachedNetworkAvifProvider> obtainKey(
    ImageConfiguration configuration,
  ) =>
      SynchronousFuture<_SafeCachedNetworkAvifProvider>(this);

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
            throw StateError('$url is not a valid AVIF image.');
          }
          final codec = isAnimatedAvifBytes(bytes)
              ? MultiFrameAvifCodec(key: hashCode, avifBytes: bytes)
              : SingleFrameAvifCodec(bytes: bytes);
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
      other is _SafeCachedNetworkAvifProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
