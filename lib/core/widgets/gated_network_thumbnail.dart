import 'dart:async';
import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import 'universal_image.dart';

/// Limits how many thumbnails download and decode at the same time.
///
/// Opening a chapter's page grid used to start every page (often 40+) at
/// once; their downloads and decodes all finished in the same few seconds and
/// the UI stuttered for up to ~300 ms at a time. Loading a few at a time keeps
/// the work spread out, and visible tiles (built first) still come first.
class ThumbnailLoadPool {
  ThumbnailLoadPool._();

  static int maxConcurrent = 3;
  static int _active = 0;
  static final Queue<ThumbnailLoadTicket> _waiting = Queue<ThumbnailLoadTicket>();

  /// Number of loads currently holding a slot (for tests and diagnostics).
  static int get activeCount => _active;
  static int get waitingCount => _waiting.length;

  static ThumbnailLoadTicket acquire() {
    final ticket = ThumbnailLoadTicket();
    if (_active < maxConcurrent) {
      _active++;
      ticket._grant();
    } else {
      _waiting.add(ticket);
    }
    return ticket;
  }

  static void _release(ThumbnailLoadTicket ticket) {
    if (!ticket._granted) {
      // Still queued (widget scrolled away before its turn): just drop it.
      _waiting.remove(ticket);
      return;
    }
    _active--;
    while (_waiting.isNotEmpty && _active < maxConcurrent) {
      _active++;
      _waiting.removeFirst()._grant();
    }
  }
}

class ThumbnailLoadTicket {
  bool _granted = false;
  bool _released = false;
  final Completer<void> _ready = Completer<void>();

  Future<void> get granted => _ready.future;

  void _grant() {
    _granted = true;
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Frees the slot (or leaves the queue). Safe to call more than once.
  void release() {
    if (_released) return;
    _released = true;
    ThumbnailLoadPool._release(this);
  }
}

/// Network thumbnail that waits for a [ThumbnailLoadPool] slot, pre-decodes
/// the image at its small target size, then shows it from the memory cache.
class GatedNetworkThumbnail extends StatefulWidget {
  const GatedNetworkThumbnail({
    super.key,
    required this.url,
    this.headers = const {},
    required this.decodeWidth,
    required this.decodeHeight,
    this.fit = BoxFit.cover,
    required this.placeholder,
    required this.errorBuilder,
  });

  final String url;
  final Map<String, String> headers;
  final int decodeWidth;
  final int decodeHeight;
  final BoxFit fit;
  final WidgetBuilder placeholder;
  final WidgetBuilder errorBuilder;

  @override
  State<GatedNetworkThumbnail> createState() => _GatedNetworkThumbnailState();
}

class _GatedNetworkThumbnailState extends State<GatedNetworkThumbnail> {
  ThumbnailLoadTicket? _ticket;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ticket == null && !_ready) _load();
  }

  @override
  void didUpdateWidget(covariant GatedNetworkThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _ticket?.release();
      _ticket = null;
      _ready = false;
      _load();
    }
  }

  Future<void> _load() async {
    final ticket = ThumbnailLoadPool.acquire();
    _ticket = ticket;
    await ticket.granted;
    if (!mounted || _ticket != ticket) {
      ticket.release();
      return;
    }
    try {
      await UniversalImage.precacheNetworkUrl(
        context,
        widget.url,
        headers: widget.headers,
        decodeWidth: widget.decodeWidth,
        decodeHeight: widget.decodeHeight,
      );
    } catch (_) {
      // UniversalImage shows its own error state below.
    } finally {
      ticket.release();
    }
    if (!mounted || _ticket != ticket) return;
    setState(() => _ready = true);
  }

  @override
  void dispose() {
    _ticket?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return widget.placeholder(context);
    return UniversalImage.network(
      widget.url,
      headers: widget.headers,
      memCacheWidth: widget.decodeWidth,
      memCacheHeight: widget.decodeHeight,
      fit: widget.fit,
      placeholder: widget.placeholder,
      errorBuilder: widget.errorBuilder,
    );
  }
}
