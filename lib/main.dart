import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/constants.dart';
import 'core/database/app_database.dart';
import 'core/utils/formatters.dart';
import 'core/utils/memory_manager.dart';
import 'services/doh_service.dart';
import 'services/http_service.dart';
import 'services/native_mihon_bridge_service.dart';
import 'services/suwayomi_bridge_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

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
  SuwayomiBridgeService.instance.setServerUrl(savedSettings.suwayomiServerUrl);
  SuwayomiBridgeService.instance.syncDohSettings().ignore();
  await NativeMihonBridgeService.instance.initialize(
    dohProvider: savedSettings.dohProvider,
    customUserAgent: savedSettings.customUserAgent,
  );

  runApp(
    const ProviderScope(
      child: KomiFlowApp(),
    ),
  );
}
