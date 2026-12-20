import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/constants.dart';
import 'core/database/app_database.dart';
import 'core/l10n/app_language.dart';
import 'core/utils/crash_logger.dart';
import 'core/utils/formatters.dart';
import 'core/utils/memory_manager.dart';
import 'extensions/source_registry.dart';
import 'services/app_update_platform_service.dart';
import 'services/doh_service.dart';
import 'services/http_service.dart';
import 'services/library_update_service.dart';
import 'services/native_mihon_bridge_service.dart';
import 'services/suwayomi_bridge_service.dart';

/// Headless Android WorkManager entrypoint invoked by `LibraryUpdateWorker`.
/// Checks all Library manga for new chapters (including Native Mihon `.apk`
/// extensions) and posts a native Android notification when new chapters arrive.
@pragma('vm:entry-point')
Future<void> backgroundLibraryUpdateMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  var ok = false;
  try {
    HttpOverrides.global = DohHttpOverrides();
    await AppDatabase.instance.database;
    final settings = await AppDatabase.instance.loadSettings();
    AppLang.current = AppLanguage.fromCode(settings.appLanguage);

    DohService.instance.setProvider(settings.dohProvider);
    HttpService.instance.setUserAgent(settings.customUserAgent);
    SuwayomiBridgeService.instance.setServerUrl(settings.suwayomiServerUrl);
    await NativeMihonBridgeService.instance.initialize(
      dohProvider: settings.dohProvider,
      customUserAgent: settings.customUserAgent,
    );

    final installed = await AppDatabase.instance.getInstalledExtensions();
    final registry = SourceRegistry(
      installedExtensions: installed,
      localSourcePath: settings.localSourcePath,
    );

    try {
      final updater = LibraryUpdateService();
      final result = await updater.updateLibrary(
        registry: registry,
        onProgress: (_) {},
      );

      if (result.newChaptersFound > 0) {
        await AppUpdatePlatformService.instance.showChapterUpdateNotification(
          newChapters: result.newChaptersFound,
          titles: result.updatedTitles,
        );
      }
      ok = true;
    } finally {
      registry.disposeAll();
    }
  } catch (_) {
    ok = false;
  } finally {
    await AppUpdatePlatformService.instance.completeBackgroundUpdate(
      success: ok,
    );
  }
}

Future<void> main() async {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      CrashLogger.instance.installGlobalHooks();
      if (Platform.isAndroid) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).ignore();
      }

      // Enable built-in DNS over HTTPS (DoH) for Dio & CachedNetworkImage
      HttpOverrides.global = DohHttpOverrides();

      // Apply default lightweight RAM cap before images are decoded
      MemoryManager.applyImageCacheBudgetMb(AppConstants.defaultImageCacheMb);

      // Initialize cross-platform SQLite database (sqflite Android / FFI Windows)
      await AppDatabase.instance.database;
      final savedSettings = await AppDatabase.instance.loadSettings();
      DohService.instance.setProvider(savedSettings.dohProvider);
      MemoryManager.applyImageCacheBudgetMb(savedSettings.maxImageCacheMb);
      Formatters.activeDateFormat = savedSettings.dateFormatOption;
      HttpService.instance.setUserAgent(savedSettings.customUserAgent);
      SuwayomiBridgeService.instance.setServerUrl(
        savedSettings.suwayomiServerUrl,
      );
      SuwayomiBridgeService.instance.syncDohSettings().ignore();
      await NativeMihonBridgeService.instance.initialize(
        dohProvider: savedSettings.dohProvider,
        customUserAgent: savedSettings.customUserAgent,
      );
      AppUpdatePlatformService.instance
          .syncBackgroundSchedule(savedSettings)
          .ignore();

      runApp(
        const ProviderScope(
          child: KomiFlowApp(),
        ),
      );
    },
    (Object error, StackTrace stack) {
      CrashLogger.instance.record('UncaughtZone', error, stack);
    },
  );
}
