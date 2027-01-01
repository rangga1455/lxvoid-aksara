import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database/app_database.dart';
import '../core/utils/formatters.dart';
import '../core/utils/memory_manager.dart';
import '../extensions/extension_manager.dart';
import '../extensions/source_registry.dart';
import '../models/app_settings.dart';
import '../models/category.dart';
import '../models/custom_tag.dart';
import '../models/extension_models.dart';
import '../models/history_entry.dart';
import '../models/manga.dart';
import '../models/reading_stats.dart';
import '../services/ai_vision_scanner_service.dart';
import '../services/backup_service.dart';
import '../services/doh_service.dart';
import '../services/download_service.dart';
import '../services/http_service.dart';
import '../services/library_update_service.dart';
import '../services/native_mihon_bridge_service.dart';
import '../services/platform_security_service.dart';
import '../services/suwayomi_bridge_service.dart';

final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase.instance);

final extensionManagerProvider = Provider<ExtensionManager>(
  (ref) => ExtensionManager(db: ref.watch(databaseProvider)),
);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(db: ref.watch(databaseProvider)),
);

final aiVisionScannerProvider = Provider<AiVisionScannerService>(
  (_) => AiVisionScannerService(),
);

final libraryUpdateServiceProvider = Provider<LibraryUpdateService>(
  (ref) => LibraryUpdateService(db: ref.watch(databaseProvider)),
);

final downloadServiceProvider = Provider<DownloadService>((ref) {
  final service = DownloadService(db: ref.watch(databaseProvider));
  ref.onDispose(service.dispose);
  return service;
});

final downloadQueueProvider = StreamProvider<DownloadQueueState>((ref) async* {
  final service = ref.watch(downloadServiceProvider);
  yield service.state;
  yield* service.stream;
});

// ==================== SETTINGS ====================

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final db = ref.watch(databaseProvider);
    final settings = await db.loadSettings();
    _applyRuntimeSettings(settings);
    return settings;
  }

  Future<void> updateSettings(AppSettings Function(AppSettings) updater) async {
    final current = state.value ?? const AppSettings();
    final next = updater(current);
    state = AsyncData(next);
    _applyRuntimeSettings(next);
    if (next.dohProvider != current.dohProvider ||
        next.suwayomiServerUrl != current.suwayomiServerUrl) {
      SuwayomiBridgeService.instance.syncDohSettings().ignore();
    }
    await ref.read(databaseProvider).saveSettings(next);
  }

  Future<void> resetToDefaults() async {
    const defaults = AppSettings();
    state = const AsyncData(defaults);
    _applyRuntimeSettings(defaults);
    await ref.read(databaseProvider).saveSettings(defaults);
  }

  void _applyRuntimeSettings(AppSettings settings) {
    MemoryManager.applyImageCacheBudgetMb(settings.maxImageCacheMb);
    DohService.instance.setProvider(settings.dohProvider);
    Formatters.activeDateFormat = settings.dateFormatOption;
    HttpService.instance.setUserAgent(settings.customUserAgent);
    SuwayomiBridgeService.instance.setServerUrl(settings.suwayomiServerUrl);
    NativeMihonBridgeService.instance
        .syncNetworkConfig(
          dohProvider: settings.dohProvider,
          customUserAgent: settings.customUserAgent,
        )
        .ignore();
    PlatformSecurityService.setSecureScreen(settings.secureScreen).ignore();
  }
}

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

// ==================== CATEGORIES ====================

class CategoriesNotifier extends AsyncNotifier<List<MangaCategory>> {
  @override
  Future<List<MangaCategory>> build() async {
    return ref.watch(databaseProvider).getCategories();
  }

  Future<void> refresh() async {
    state = AsyncData(await ref.read(databaseProvider).getCategories());
  }

  Future<int> addCategory(String name) async {
    final id = await ref.read(databaseProvider).addCategory(name);
    await refresh();
    return id;
  }

  Future<void> renameCategory(int id, String newName) async {
    await ref.read(databaseProvider).renameCategory(id, newName);
    await refresh();
  }

  Future<void> deleteCategory(int id) async {
    await ref.read(databaseProvider).deleteCategory(id);
    await refresh();
    ref.invalidate(libraryProvider);
  }
}

final categoriesProvider =
    AsyncNotifierProvider<CategoriesNotifier, List<MangaCategory>>(
  CategoriesNotifier.new,
);

// ==================== CUSTOM TAGS (LOCAL / LAB) ====================

class CustomTagsNotifier extends AsyncNotifier<List<CustomTag>> {
  @override
  Future<List<CustomTag>> build() async {
    return ref.watch(databaseProvider).getCustomTags();
  }

  Future<void> refresh() async {
    state = AsyncData(await ref.read(databaseProvider).getCustomTags());
    ref.invalidate(mangaCustomTagMapProvider);
  }

  Future<CustomTag> saveTag(CustomTag tag) async {
    final saved = await ref.read(databaseProvider).upsertCustomTag(tag);
    await refresh();
    return saved;
  }

  Future<void> deleteTag(int tagId) async {
    await ref.read(databaseProvider).deleteCustomTag(tagId);
    await refresh();
  }
}

final customTagsProvider =
    AsyncNotifierProvider<CustomTagsNotifier, List<CustomTag>>(
  CustomTagsNotifier.new,
);

final mangaCustomTagMapProvider = FutureProvider<Map<String, Set<int>>>((ref) {
  ref.watch(customTagsProvider);
  return ref.watch(databaseProvider).getAllMangaCustomTagMap();
});

// ==================== INSTALLED EXTENSIONS & REPOS ====================

class InstalledExtensionsNotifier
    extends AsyncNotifier<List<InstalledExtension>> {
  @override
  Future<List<InstalledExtension>> build() async {
    final manager = ref.watch(extensionManagerProvider);
    await manager.ensureDefaultSeeded();
    return ref.watch(databaseProvider).getInstalledExtensions();
  }

  Future<void> refresh() async {
    state = AsyncData(
      await ref.read(databaseProvider).getInstalledExtensions(),
    );
  }

  Future<void> install(ExtensionManifest manifest) async {
    await ref.read(extensionManagerProvider).installExtension(manifest);
    await refresh();
  }

  Future<void> uninstall(String id) async {
    await ref.read(extensionManagerProvider).uninstallExtension(id);
    await refresh();
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await ref.read(extensionManagerProvider).setExtensionEnabled(id, enabled);
    await refresh();
  }

  Future<void> setMultipleEnabled(Map<String, bool> states) async {
    await ref
        .read(extensionManagerProvider)
        .setMultipleExtensionsEnabled(states);
    await refresh();
  }

  Future<int> importFile(String content, {String fileName = 'local.json'}) async {
    final count = await ref
        .read(extensionManagerProvider)
        .importFromFileContent(content, fileName: fileName);
    await refresh();
    return count;
  }

  Future<int> importJson(String jsonContent) => importFile(jsonContent);
}

final installedExtensionsProvider = AsyncNotifierProvider<
    InstalledExtensionsNotifier, List<InstalledExtension>>(
  InstalledExtensionsNotifier.new,
);

class ExtensionReposNotifier extends AsyncNotifier<List<ExtensionRepo>> {
  @override
  Future<List<ExtensionRepo>> build() async {
    return ref.watch(databaseProvider).getExtensionRepos();
  }

  Future<void> refresh() async {
    state = AsyncData(await ref.read(databaseProvider).getExtensionRepos());
  }

  Future<void> addRepo(String name, String url) async {
    await ref.read(extensionManagerProvider).addRepo(name, url);
    await refresh();
  }

  Future<void> deleteRepo(int id) async {
    await ref.read(extensionManagerProvider).deleteRepo(id);
    await refresh();
  }
}

final extensionReposProvider =
    AsyncNotifierProvider<ExtensionReposNotifier, List<ExtensionRepo>>(
  ExtensionReposNotifier.new,
);

final availableRepoExtensionsProvider =
    FutureProvider<List<RepoFetchResult>>((ref) async {
  ref.watch(extensionReposProvider);
  return ref.read(extensionManagerProvider).fetchAllRepos();
});

final sourceRegistryProvider = Provider<SourceRegistry>((ref) {
  final installed = ref.watch(installedExtensionsProvider).value ?? const [];
  final localPath = ref.watch(settingsProvider).value?.localSourcePath ?? '';
  final registry = SourceRegistry(
    installedExtensions: installed,
    localSourcePath: localPath,
  );
  ref.onDispose(registry.disposeAll);
  return registry;
});

// ==================== LIBRARY, UPDATES, HISTORY ====================

final libraryProvider = FutureProvider<List<Manga>>((ref) async {
  return ref.watch(databaseProvider).getLibraryManga();
});

final updatesProvider = FutureProvider<List<UpdateEntry>>((ref) async {
  return ref.watch(databaseProvider).getRecentUpdates();
});

final historyProvider = FutureProvider<List<HistoryEntry>>((ref) async {
  return ref.watch(databaseProvider).getHistoryEntries();
});

/// Reading statistics; auto-disposed so each visit to the page is fresh.
final readingStatsProvider = FutureProvider.autoDispose<ReadingStats>((ref) {
  return ref.watch(databaseProvider).getReadingStats();
});

class LibraryUpdateStateNotifier extends Notifier<LibraryUpdateProgress> {
  @override
  LibraryUpdateProgress build() => const LibraryUpdateProgress();

  Future<LibraryUpdateProgress> runUpdate({int? categoryId}) async {
    if (state.isRunning) return state;
    final registry = ref.read(sourceRegistryProvider);
    final service = ref.read(libraryUpdateServiceProvider);
    final result = await service.updateLibrary(
      registry: registry,
      categoryId: categoryId,
      onProgress: (progress) {
        state = progress;
      },
    );
    ref.invalidate(libraryProvider);
    ref.invalidate(updatesProvider);
    return result;
  }
}

final libraryUpdateProvider =
    NotifierProvider<LibraryUpdateStateNotifier, LibraryUpdateProgress>(
  LibraryUpdateStateNotifier.new,
);
