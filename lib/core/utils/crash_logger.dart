import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../services/webview_platform_service.dart';
import '../constants.dart';

/// Lightweight rotating crash & error log persisted on disk so crashes,
/// uncaught async exceptions, and native extension errors can be inspected
/// and exported quickly from Settings → Advanced → Crash & Diagnostic Logs.
class CrashLogger {
  CrashLogger._();

  static final CrashLogger instance = CrashLogger._();

  static const int maxFileBytes = 256 * 1024;
  static const int trimTargetBytes = 128 * 1024;

  /// Overridable in unit tests so tests never touch real user directories.
  Future<File> Function()? fileResolverOverride;

  /// Overridable in unit tests to inject mock native Android logs.
  Future<String> Function()? nativeLogReaderOverride;

  /// Overridable in unit tests to intercept clearing native logs.
  Future<void> Function()? nativeLogClearerOverride;

  Future<void> _writeChain = Future<void>.value();
  bool _hooksInstalled = false;

  Future<File> _resolveFile() async {
    if (fileResolverOverride != null) {
      return fileResolverOverride!();
    }
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'flutter_crash_logs.txt'));
  }

  /// Installs global Flutter framework and platform dispatcher error hooks.
  /// Existing error handlers are preserved and chained.
  void installGlobalHooks() {
    if (_hooksInstalled) return;
    _hooksInstalled = true;

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      unawaited(
        record(
          'FlutterError',
          details.exceptionAsString(),
          details.stack,
          details.context?.toDescription(),
        ),
      );
      if (previousFlutterError != null) {
        previousFlutterError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(record('PlatformDispatcher', error, stack));
      if (previousPlatformError != null) {
        return previousPlatformError(error, stack);
      }
      return false;
    };
  }

  /// Appends a single timestamped diagnostic or crash record to disk.
  Future<void> record(
    String source,
    Object error, [
    StackTrace? stackTrace,
    String? context,
  ]) {
    final timestamp = DateTime.now().toIso8601String();
    final buf = StringBuffer()
      ..writeln('=== [$timestamp] [$source] ===')
      ..writeln(error.toString().trim());
    if (context != null && context.trim().isNotEmpty) {
      buf.writeln('Context: ${context.trim()}');
    }
    if (stackTrace != null) {
      final lines = stackTrace.toString().trim().split('\n');
      final capped = lines.take(24).join('\n');
      if (capped.isNotEmpty) {
        buf.writeln(capped);
      }
    }
    buf.writeln();
    final entry = buf.toString();

    _writeChain = _writeChain.then((_) => _appendEntry(entry)).catchError((_) {});
    return _writeChain;
  }

  Future<void> _appendEntry(String entry) async {
    try {
      final file = await _resolveFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(entry, mode: FileMode.append, flush: true);
      final size = await file.length();
      if (size > maxFileBytes) {
        final content = await file.readAsString();
        final bytes = content.length;
        final cutStart = (bytes - trimTargetBytes).clamp(0, bytes);
        final nextBoundary = content.indexOf('=== [', cutStart);
        final trimmed = nextBoundary >= 0
            ? content.substring(nextBoundary)
            : content.substring(cutStart);
        await file.writeAsString(trimmed, mode: FileMode.write, flush: true);
      }
    } catch (_) {
      // Never throw from the crash logger itself.
    }
  }

  /// Reads Flutter/Dart logs combined with any native Android logs.
  Future<String> readAllLogs() async {
    await _writeChain;
    final parts = <String>[];

    try {
      final file = await _resolveFile();
      if (await file.exists()) {
        final flutterText = (await file.readAsString()).trim();
        if (flutterText.isNotEmpty) {
          parts.add('--- Flutter / App Logs ---\n$flutterText');
        }
      }
    } catch (_) {}

    try {
      final nativeText = (nativeLogReaderOverride != null
              ? await nativeLogReaderOverride!()
              : await WebViewPlatformService.readNativeLogs())
          .trim();
      if (nativeText.isNotEmpty) {
        parts.add('--- Native Android Logs ---\n$nativeText');
      }
    } catch (_) {}

    return parts.join('\n\n');
  }

  /// Builds a full diagnostic report including app & environment metadata.
  Future<String> buildFullReport() async {
    final logs = await readAllLogs();
    final header = StringBuffer()
      ..writeln('${AppConstants.appName} v${AppConstants.appVersion}')
      ..writeln('OS: ${Platform.operatingSystem} (${Platform.operatingSystemVersion})')
      ..writeln('Generated: ${DateTime.now().toIso8601String()}')
      ..writeln('----------------------------------------');
    if (logs.isEmpty) {
      header.writeln('(No crash or error logs recorded)');
    } else {
      header.writeln(logs);
    }
    return header.toString();
  }

  /// Deletes all stored Flutter and native crash logs.
  Future<void> clearLogs() async {
    await _writeChain;
    try {
      final file = await _resolveFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
    try {
      if (nativeLogClearerOverride != null) {
        await nativeLogClearerOverride!();
      } else {
        await WebViewPlatformService.clearNativeLogs();
      }
    } catch (_) {}
  }
}
