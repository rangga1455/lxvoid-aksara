import 'dart:io';

import 'package:flutter/services.dart';

/// Bridges platform-native screen security controls (Android `FLAG_SECURE`)
/// so sensitive library and reader screens cannot be captured in screenshots
/// or recent-apps previews when `secureScreen` is enabled.
class PlatformSecurityService {
  PlatformSecurityService._();

  static const MethodChannel _channel =
      MethodChannel('com.lxvoid.aksara/security');

  static Future<void> setSecureScreen(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'setSecureScreen',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Safe no-op in unit/widget tests or unsupported embedders
    } on PlatformException {
      // Never crash runtime settings sync if Activity window isn't ready
    }
  }
}
