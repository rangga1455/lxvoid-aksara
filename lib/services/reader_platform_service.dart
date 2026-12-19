import 'dart:io';

import 'package:flutter/services.dart';

/// Direction reported by a hardware volume key press while reading.
enum VolumeKeyDirection { up, down }

/// Android-only reader integrations: hardware volume-key page turning and
/// immersive fullscreen. Every call is a safe no-op on Windows and in tests.
class ReaderPlatformService {
  ReaderPlatformService._();

  static const MethodChannel _channel = MethodChannel(
    'com.lxvoid.aksara/reader',
  );

  static void Function(VolumeKeyDirection direction)? _volumeHandler;
  static bool _handlerInstalled = false;

  /// Starts intercepting volume keys natively and forwards presses to
  /// [onVolumeKey]. Volume keys keep their normal function when disabled.
  static Future<void> enableVolumeKeyNavigation(
    void Function(VolumeKeyDirection direction) onVolumeKey,
  ) async {
    if (!Platform.isAndroid) return;
    _volumeHandler = onVolumeKey;
    if (!_handlerInstalled) {
      _handlerInstalled = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'volumeKey') return null;
        final handler = _volumeHandler;
        if (handler == null) return null;
        handler(
          call.arguments == 'up'
              ? VolumeKeyDirection.up
              : VolumeKeyDirection.down,
        );
        return null;
      });
    }
    await _invoke('setVolumeKeyNavigation', {'enabled': true});
  }

  static Future<void> disableVolumeKeyNavigation() async {
    _volumeHandler = null;
    if (!Platform.isAndroid) return;
    await _invoke('setVolumeKeyNavigation', {'enabled': false});
  }

  /// Hides status & navigation bars (swipe from the edge shows them briefly).
  static Future<void> enterImmersive() async {
    if (!Platform.isAndroid) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } on PlatformException {
      // Ignore on embedders without system UI control
    }
  }

  /// Restores the normal edge-to-edge system bars.
  static Future<void> exitImmersive() async {
    if (!Platform.isAndroid) return;
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } on PlatformException {
      // Ignore on embedders without system UI control
    }
  }

  static Future<void> _invoke(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Safe no-op in unit/widget tests or unsupported embedders
    } on PlatformException {
      // Never crash the reader if the Activity isn't ready
    }
  }
}
