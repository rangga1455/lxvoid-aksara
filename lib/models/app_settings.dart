import 'dart:convert';

import '../core/constants.dart';
import '../core/utils/language_catalog.dart';
import 'enums.dart';

class AppSettings {
  const AppSettings({
    this.themeOption = AppThemeOption.dark,
    this.accentOption = AccentOption.indigo,
    this.dateFormatOption = DateFormatOption.relative,
    this.defaultReaderMode = ReaderMode.webtoon,
    this.readerBgOption = ReaderBgOption.black,
    this.incognitoMode = false,
    this.libraryDisplayMode = LibraryDisplayMode.compactGrid,
    this.librarySortBy = LibrarySortBy.alphabetical,
    this.librarySortAscending = true,
    this.gridColumns = 0, // 0 = auto adaptive
    this.showLibraryBadges = true,
    this.updateOnlyOngoing = false,
    this.maxImageCacheMb = AppConstants.defaultImageCacheMb,
    this.downscaleReaderImages = true,
    this.showPageNumber = true,
    this.tapNavigationEnabled = true,
    this.invertTapNavigation = false,
    this.preloadPagesAhead = 2,
    this.webtoonMaxWidthPx = 860,
    this.keepScreenAwake = false,
    this.localSourcePath = '',
    this.downloadPath = '',
    this.autoDeleteReadDownloads = false,
    this.syncFolderPath = '',
    this.autoSyncOnRead = false,
    this.showNsfwExtensions = true,
    this.showInLibraryBadgeOnBrowse = true,
    this.enabledExtensionLanguages = const [],
    this.appLockEnabled = false,
    this.appLockPinHash = '',
    this.secureScreen = false,
    this.dohProvider = DohProviderOption.cloudflare,
    this.customUserAgent = '',
    this.suwayomiServerUrl = '',
    this.showChapterTransition = true,
    this.autoScrollSpeed = 4,
    this.readerDimPercent = 0,
    this.readerTintPercent = 0,
    this.readerTintColor = defaultReaderTintColor,
    this.volumeKeyNavigation = false,
    this.invertVolumeKeys = false,
    this.immersiveReader = true,
    this.pinnedSourceGroups = const [],
    this.downloadAsCbz = false,
    this.autoCheckAppUpdate = true,
    this.skippedAppVersion = '',
    this.lastSeenAppVersion = '',
    this.backgroundUpdateIntervalHours = 0,
    this.backgroundUpdateWifiOnly = true,
    this.backgroundUpdateOnlyCharging = false,
    this.appLanguage = 'id',
    this.onboardingDismissed = false,
    this.readerOrientation = ReaderOrientationOption.auto,
    this.webtoonTapScroll = false,
    this.recentGlobalSearches = const [],
    this.recentSourceSearches = const [],
    this.secretLabEnabled = false,
    this.aiVisionBaseUrl = '',
    this.aiVisionApiKey = '',
    this.aiVisionModel = '',
    this.aiVisionSamplePages = 6,
    this.chapterSplitSize = 40,
  });

  /// Warm amber tint used as the default blue-light filter colour.
  static const int defaultReaderTintColor = 0xFFFFA347;

  /// Preset tint colours offered in the reader quick settings.
  static const List<int> readerTintPresets = [
    0xFFFFA347, // Hangat (amber)
    0xFFFFC98A, // Sepia lembut
    0xFFFF7A5C, // Merah malam
  ];

  final AppThemeOption themeOption;
  final AccentOption accentOption;
  final DateFormatOption dateFormatOption;
  final ReaderMode defaultReaderMode;
  final ReaderBgOption readerBgOption;
  final bool incognitoMode;
  final LibraryDisplayMode libraryDisplayMode;
  final LibrarySortBy librarySortBy;
  final bool librarySortAscending;
  final int gridColumns;
  final bool showLibraryBadges;
  final bool updateOnlyOngoing;
  final int maxImageCacheMb;
  final bool downscaleReaderImages;
  final bool showPageNumber;
  final bool tapNavigationEnabled;
  final bool invertTapNavigation;
  final int preloadPagesAhead;
  final int webtoonMaxWidthPx;
  final bool keepScreenAwake;
  final String localSourcePath;
  final String downloadPath;
  final bool autoDeleteReadDownloads;
  final String syncFolderPath;
  final bool autoSyncOnRead;
  final bool showNsfwExtensions;
  final bool showInLibraryBadgeOnBrowse;

  /// Empty list means "show all languages"; otherwise only selected language
  /// codes (e.g. `['id', 'en', 'all']`) are shown.
  final List<String> enabledExtensionLanguages;
  final bool appLockEnabled;
  final String appLockPinHash;
  final bool secureScreen;
  final DohProviderOption dohProvider;
  final String customUserAgent;
  final String suwayomiServerUrl;

  /// Shows "Selesai Ch. X → Lanjut Ch. Y" cards between chapters.
  final bool showChapterTransition;

  /// Webtoon auto-scroll speed level (1 = slowest, 10 = fastest).
  final int autoScrollSpeed;

  /// Night dimmer overlay strength in percent (0–80).
  final int readerDimPercent;

  /// Colour tint (blue-light filter) strength in percent (0–100).
  final int readerTintPercent;

  /// ARGB colour multiplied over reader pages when [readerTintPercent] > 0.
  final int readerTintColor;

  /// Android: turn pages with the hardware volume keys while reading.
  final bool volumeKeyNavigation;

  /// Android: swap volume up/down direction.
  final bool invertVolumeKeys;

  /// Android: hide status & navigation bars (immersive sticky) while reading.
  final bool immersiveReader;

  /// Source package groups (`MangaSource.packageGroupId`) pinned to the top of
  /// the Sources tab.
  final List<String> pinnedSourceGroups;

  /// Pack finished chapter downloads into a single `.cbz` archive.
  final bool downloadAsCbz;

  /// Automatically check GitHub Releases for a newer app version on startup.
  final bool autoCheckAppUpdate;

  /// Normalized version string skipped by the user (e.g. `1.1.0`).
  final String skippedAppVersion;

  /// Version whose "Yang Baru" changelog was last shown. Empty on a fresh
  /// install, so the first launch shows nothing.
  final String lastSeenAppVersion;

  /// Periodic background library chapter check interval in hours on Android
  /// (`0` = disabled; supported presets: `0`, `6`, `12`, `24`).
  final int backgroundUpdateIntervalHours;

  /// Restrict Android WorkManager library checks to unmetered Wi-Fi.
  final bool backgroundUpdateWifiOnly;

  /// Restrict Android WorkManager library checks to while device is charging.
  final bool backgroundUpdateOnlyCharging;

  /// UI language code: `id` (Bahasa Indonesia) or `en` (English).
  final String appLanguage;

  /// Whether the first-run "Mulai di sini" guide on Browse was closed.
  final bool onboardingDismissed;

  /// Screen orientation lock while reading (Android).
  final ReaderOrientationOption readerOrientation;

  /// Webtoon mode: tap top/bottom 25% of screen to scroll up/down one viewport.
  final bool webtoonTapScroll;

  /// Recent queries submitted in Global Search (newest first, up to 10).
  final List<String> recentGlobalSearches;

  /// Recent queries submitted inside Source Browse (newest first, up to 10).
  final List<String> recentSourceSearches;

  /// Hidden lab features (custom tags & AI Vision scanner). Always `false` by
  /// default and excluded from portable backups.
  final bool secretLabEnabled;

  /// OpenAI-compatible Vision endpoint URL (e.g. Ollama/LM Studio on PC or OpenRouter).
  final String aiVisionBaseUrl;

  /// Optional bearer API key (leave blank for local Ollama / LM Studio).
  final String aiVisionApiKey;

  /// Vision model identifier (e.g. `qwen2.5vl:7b`).
  final String aiVisionModel;

  /// Number of evenly-spaced sample pages sent per comic scan (3–12).
  final int aiVisionSamplePages;

  /// Auto-splits long chapters (e.g. 150–1,000+ page single-chapter galleries)
  /// into virtual parts of this many pages (`0` disables splitting).
  final int chapterSplitSize;

  /// Inserts [query] at the head of [current], deduplicating case-insensitively
  /// and trimming to [maxItems].
  static List<String> pushRecentSearch(
    List<String> current,
    String query, {
    int maxItems = 10,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return current;
    final lower = trimmed.toLowerCase();
    final next = <String>[
      trimmed,
      for (final item in current)
        if (item.trim().isNotEmpty && item.trim().toLowerCase() != lower)
          item.trim(),
    ];
    return List.unmodifiable(next.take(maxItems).toList());
  }

  /// Pixels per second scrolled by the webtoon auto-scroll for [level].
  static double autoScrollPixelsPerSecond(int level) =>
      30.0 + level.clamp(1, 10) * 45.0;

  AppSettings copyWith({
    AppThemeOption? themeOption,
    AccentOption? accentOption,
    DateFormatOption? dateFormatOption,
    ReaderMode? defaultReaderMode,
    ReaderBgOption? readerBgOption,
    bool? incognitoMode,
    LibraryDisplayMode? libraryDisplayMode,
    LibrarySortBy? librarySortBy,
    bool? librarySortAscending,
    int? gridColumns,
    bool? showLibraryBadges,
    bool? updateOnlyOngoing,
    int? maxImageCacheMb,
    bool? downscaleReaderImages,
    bool? showPageNumber,
    bool? tapNavigationEnabled,
    bool? invertTapNavigation,
    int? preloadPagesAhead,
    int? webtoonMaxWidthPx,
    bool? keepScreenAwake,
    String? localSourcePath,
    String? downloadPath,
    bool? autoDeleteReadDownloads,
    String? syncFolderPath,
    bool? autoSyncOnRead,
    bool? showNsfwExtensions,
    bool? showInLibraryBadgeOnBrowse,
    List<String>? enabledExtensionLanguages,
    bool? appLockEnabled,
    String? appLockPinHash,
    bool? secureScreen,
    DohProviderOption? dohProvider,
    String? customUserAgent,
    String? suwayomiServerUrl,
    bool? showChapterTransition,
    int? autoScrollSpeed,
    int? readerDimPercent,
    int? readerTintPercent,
    int? readerTintColor,
    bool? volumeKeyNavigation,
    bool? invertVolumeKeys,
    bool? immersiveReader,
    List<String>? pinnedSourceGroups,
    bool? downloadAsCbz,
    bool? autoCheckAppUpdate,
    String? skippedAppVersion,
    String? lastSeenAppVersion,
    int? backgroundUpdateIntervalHours,
    bool? backgroundUpdateWifiOnly,
    bool? backgroundUpdateOnlyCharging,
    String? appLanguage,
    bool? onboardingDismissed,
    ReaderOrientationOption? readerOrientation,
    bool? webtoonTapScroll,
    List<String>? recentGlobalSearches,
    List<String>? recentSourceSearches,
    bool? secretLabEnabled,
    String? aiVisionBaseUrl,
    String? aiVisionApiKey,
    String? aiVisionModel,
    int? aiVisionSamplePages,
    int? chapterSplitSize,
  }) {
    return AppSettings(
      themeOption: themeOption ?? this.themeOption,
      accentOption: accentOption ?? this.accentOption,
      dateFormatOption: dateFormatOption ?? this.dateFormatOption,
      defaultReaderMode: defaultReaderMode ?? this.defaultReaderMode,
      readerBgOption: readerBgOption ?? this.readerBgOption,
      incognitoMode: incognitoMode ?? this.incognitoMode,
      libraryDisplayMode: libraryDisplayMode ?? this.libraryDisplayMode,
      librarySortBy: librarySortBy ?? this.librarySortBy,
      librarySortAscending: librarySortAscending ?? this.librarySortAscending,
      gridColumns: gridColumns ?? this.gridColumns,
      showLibraryBadges: showLibraryBadges ?? this.showLibraryBadges,
      updateOnlyOngoing: updateOnlyOngoing ?? this.updateOnlyOngoing,
      maxImageCacheMb: maxImageCacheMb ?? this.maxImageCacheMb,
      downscaleReaderImages:
          downscaleReaderImages ?? this.downscaleReaderImages,
      showPageNumber: showPageNumber ?? this.showPageNumber,
      tapNavigationEnabled: tapNavigationEnabled ?? this.tapNavigationEnabled,
      invertTapNavigation: invertTapNavigation ?? this.invertTapNavigation,
      preloadPagesAhead: preloadPagesAhead ?? this.preloadPagesAhead,
      webtoonMaxWidthPx: webtoonMaxWidthPx ?? this.webtoonMaxWidthPx,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      localSourcePath: localSourcePath ?? this.localSourcePath,
      downloadPath: downloadPath ?? this.downloadPath,
      autoDeleteReadDownloads:
          autoDeleteReadDownloads ?? this.autoDeleteReadDownloads,
      syncFolderPath: syncFolderPath ?? this.syncFolderPath,
      autoSyncOnRead: autoSyncOnRead ?? this.autoSyncOnRead,
      showNsfwExtensions: showNsfwExtensions ?? this.showNsfwExtensions,
      showInLibraryBadgeOnBrowse:
          showInLibraryBadgeOnBrowse ?? this.showInLibraryBadgeOnBrowse,
      enabledExtensionLanguages: enabledExtensionLanguages != null
          ? LanguageCatalog.normalizeList(enabledExtensionLanguages)
          : this.enabledExtensionLanguages,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      appLockPinHash: appLockPinHash ?? this.appLockPinHash,
      secureScreen: secureScreen ?? this.secureScreen,
      dohProvider: dohProvider ?? this.dohProvider,
      customUserAgent: customUserAgent ?? this.customUserAgent,
      suwayomiServerUrl: suwayomiServerUrl ?? this.suwayomiServerUrl,
      showChapterTransition:
          showChapterTransition ?? this.showChapterTransition,
      autoScrollSpeed: (autoScrollSpeed ?? this.autoScrollSpeed).clamp(1, 10),
      readerDimPercent: (readerDimPercent ?? this.readerDimPercent).clamp(
        0,
        80,
      ),
      readerTintPercent: (readerTintPercent ?? this.readerTintPercent).clamp(
        0,
        100,
      ),
      readerTintColor: readerTintColor ?? this.readerTintColor,
      volumeKeyNavigation: volumeKeyNavigation ?? this.volumeKeyNavigation,
      invertVolumeKeys: invertVolumeKeys ?? this.invertVolumeKeys,
      immersiveReader: immersiveReader ?? this.immersiveReader,
      pinnedSourceGroups: pinnedSourceGroups != null
          ? List.unmodifiable(pinnedSourceGroups.toSet().toList())
          : this.pinnedSourceGroups,
      downloadAsCbz: downloadAsCbz ?? this.downloadAsCbz,
      autoCheckAppUpdate: autoCheckAppUpdate ?? this.autoCheckAppUpdate,
      skippedAppVersion: skippedAppVersion ?? this.skippedAppVersion,
      lastSeenAppVersion: lastSeenAppVersion ?? this.lastSeenAppVersion,
      backgroundUpdateIntervalHours:
          (backgroundUpdateIntervalHours ?? this.backgroundUpdateIntervalHours)
              .clamp(0, 168),
      backgroundUpdateWifiOnly:
          backgroundUpdateWifiOnly ?? this.backgroundUpdateWifiOnly,
      backgroundUpdateOnlyCharging:
          backgroundUpdateOnlyCharging ?? this.backgroundUpdateOnlyCharging,
      appLanguage: appLanguage ?? this.appLanguage,
      onboardingDismissed: onboardingDismissed ?? this.onboardingDismissed,
      readerOrientation: readerOrientation ?? this.readerOrientation,
      webtoonTapScroll: webtoonTapScroll ?? this.webtoonTapScroll,
      recentGlobalSearches: recentGlobalSearches != null
          ? List.unmodifiable(recentGlobalSearches)
          : this.recentGlobalSearches,
      recentSourceSearches: recentSourceSearches != null
          ? List.unmodifiable(recentSourceSearches)
          : this.recentSourceSearches,
      secretLabEnabled: secretLabEnabled ?? this.secretLabEnabled,
      aiVisionBaseUrl: aiVisionBaseUrl ?? this.aiVisionBaseUrl,
      aiVisionApiKey: aiVisionApiKey ?? this.aiVisionApiKey,
      aiVisionModel: aiVisionModel ?? this.aiVisionModel,
      aiVisionSamplePages:
          (aiVisionSamplePages ?? this.aiVisionSamplePages).clamp(3, 12),
      chapterSplitSize:
          (chapterSplitSize ?? this.chapterSplitSize).clamp(0, 200),
    );
  }

  Map<String, String> toKeyValues() => {
    'theme_option': themeOption.code,
    'accent_option': accentOption.code,
    'date_format_option': dateFormatOption.code,
    'default_reader_mode': defaultReaderMode.code,
    'reader_bg_option': readerBgOption.code,
    'incognito_mode': incognitoMode ? '1' : '0',
    'library_display_mode': libraryDisplayMode.code,
    'library_sort_by': librarySortBy.code,
    'library_sort_asc': librarySortAscending ? '1' : '0',
    'grid_columns': gridColumns.toString(),
    'show_library_badges': showLibraryBadges ? '1' : '0',
    'update_only_ongoing': updateOnlyOngoing ? '1' : '0',
    'max_image_cache_mb': maxImageCacheMb.toString(),
    'downscale_reader_images': downscaleReaderImages ? '1' : '0',
    'show_page_number': showPageNumber ? '1' : '0',
    'tap_navigation_enabled': tapNavigationEnabled ? '1' : '0',
    'invert_tap_navigation': invertTapNavigation ? '1' : '0',
    'preload_pages_ahead': preloadPagesAhead.toString(),
    'webtoon_max_width_px': webtoonMaxWidthPx.toString(),
    'keep_screen_awake': keepScreenAwake ? '1' : '0',
    'local_source_path': localSourcePath,
    'download_path': downloadPath,
    'auto_delete_read_downloads': autoDeleteReadDownloads ? '1' : '0',
    'sync_folder_path': syncFolderPath,
    'auto_sync_on_read': autoSyncOnRead ? '1' : '0',
    'show_nsfw_extensions': showNsfwExtensions ? '1' : '0',
    'show_in_library_badge_on_browse': showInLibraryBadgeOnBrowse ? '1' : '0',
    'enabled_extension_languages': enabledExtensionLanguages.join(','),
    'app_lock_enabled': appLockEnabled ? '1' : '0',
    'app_lock_pin_hash': appLockPinHash,
    'secure_screen': secureScreen ? '1' : '0',
    'doh_provider': dohProvider.code,
    'custom_user_agent': customUserAgent,
    'suwayomi_server_url': suwayomiServerUrl,
    'show_chapter_transition': showChapterTransition ? '1' : '0',
    'auto_scroll_speed': autoScrollSpeed.toString(),
    'reader_dim_percent': readerDimPercent.toString(),
    'reader_tint_percent': readerTintPercent.toString(),
    'reader_tint_color': readerTintColor.toString(),
    'volume_key_navigation': volumeKeyNavigation ? '1' : '0',
    'invert_volume_keys': invertVolumeKeys ? '1' : '0',
    'immersive_reader': immersiveReader ? '1' : '0',
    'pinned_source_groups': jsonEncode(pinnedSourceGroups),
    'download_as_cbz': downloadAsCbz ? '1' : '0',
    'auto_check_app_update': autoCheckAppUpdate ? '1' : '0',
    'skipped_app_version': skippedAppVersion,
    'last_seen_app_version': lastSeenAppVersion,
    'bg_update_interval_hours': backgroundUpdateIntervalHours.toString(),
    'bg_update_wifi_only': backgroundUpdateWifiOnly ? '1' : '0',
    'bg_update_only_charging': backgroundUpdateOnlyCharging ? '1' : '0',
    'app_language': appLanguage,
    'onboarding_dismissed': onboardingDismissed ? '1' : '0',
    'reader_orientation': readerOrientation.code,
    'webtoon_tap_scroll': webtoonTapScroll ? '1' : '0',
    'recent_global_searches': jsonEncode(recentGlobalSearches),
    'recent_source_searches': jsonEncode(recentSourceSearches),
    'secret_lab_enabled': secretLabEnabled ? '1' : '0',
    'ai_vision_base_url': aiVisionBaseUrl,
    'ai_vision_api_key': aiVisionApiKey,
    'ai_vision_model': aiVisionModel,
    'ai_vision_sample_pages': aiVisionSamplePages.toString(),
    'chapter_split_size': chapterSplitSize.toString(),
  };

  factory AppSettings.fromKeyValues(Map<String, String> map) {
    return AppSettings(
      themeOption: AppThemeOption.fromCode(map['theme_option']),
      accentOption: AccentOption.fromCode(map['accent_option']),
      dateFormatOption: DateFormatOption.fromCode(map['date_format_option']),
      defaultReaderMode: ReaderMode.fromCode(map['default_reader_mode']),
      readerBgOption: ReaderBgOption.fromCode(map['reader_bg_option']),
      incognitoMode: map['incognito_mode'] == '1',
      libraryDisplayMode: LibraryDisplayMode.fromCode(
        map['library_display_mode'],
      ),
      librarySortBy: LibrarySortBy.fromCode(map['library_sort_by']),
      librarySortAscending: map['library_sort_asc'] != '0',
      gridColumns: int.tryParse(map['grid_columns'] ?? '0') ?? 0,
      showLibraryBadges: map['show_library_badges'] != '0',
      updateOnlyOngoing: map['update_only_ongoing'] == '1',
      maxImageCacheMb:
          (int.tryParse(map['max_image_cache_mb'] ?? '') ??
                  AppConstants.defaultImageCacheMb)
              .clamp(
                AppConstants.minImageCacheMb,
                AppConstants.maxImageCacheMb,
              ),
      downscaleReaderImages: map['downscale_reader_images'] != '0',
      showPageNumber: map['show_page_number'] != '0',
      tapNavigationEnabled: map['tap_navigation_enabled'] != '0',
      invertTapNavigation: map['invert_tap_navigation'] == '1',
      preloadPagesAhead: (int.tryParse(map['preload_pages_ahead'] ?? '2') ?? 2)
          .clamp(1, 5),
      webtoonMaxWidthPx:
          int.tryParse(map['webtoon_max_width_px'] ?? '860') ?? 860,
      keepScreenAwake: map['keep_screen_awake'] == '1',
      localSourcePath: map['local_source_path'] ?? '',
      downloadPath: map['download_path'] ?? '',
      autoDeleteReadDownloads: map['auto_delete_read_downloads'] == '1',
      syncFolderPath: map['sync_folder_path'] ?? '',
      autoSyncOnRead: map['auto_sync_on_read'] == '1',
      showNsfwExtensions: map['show_nsfw_extensions'] != '0',
      showInLibraryBadgeOnBrowse: map['show_in_library_badge_on_browse'] != '0',
      enabledExtensionLanguages: LanguageCatalog.normalizeList(
        (map['enabled_extension_languages'] ?? '').split(','),
      ),
      appLockEnabled: map['app_lock_enabled'] == '1',
      appLockPinHash: map['app_lock_pin_hash'] ?? '',
      secureScreen: map['secure_screen'] == '1',
      dohProvider: DohProviderOption.fromCode(map['doh_provider']),
      customUserAgent: map['custom_user_agent'] ?? '',
      suwayomiServerUrl: map['suwayomi_server_url'] ?? '',
      showChapterTransition: map['show_chapter_transition'] != '0',
      autoScrollSpeed: (int.tryParse(map['auto_scroll_speed'] ?? '') ?? 4)
          .clamp(1, 10),
      readerDimPercent: (int.tryParse(map['reader_dim_percent'] ?? '') ?? 0)
          .clamp(0, 80),
      readerTintPercent: (int.tryParse(map['reader_tint_percent'] ?? '') ?? 0)
          .clamp(0, 100),
      readerTintColor:
          int.tryParse(map['reader_tint_color'] ?? '') ??
          defaultReaderTintColor,
      volumeKeyNavigation: map['volume_key_navigation'] == '1',
      invertVolumeKeys: map['invert_volume_keys'] == '1',
      immersiveReader: map['immersive_reader'] != '0',
      pinnedSourceGroups: _decodeStringList(map['pinned_source_groups']),
      downloadAsCbz: map['download_as_cbz'] == '1',
      autoCheckAppUpdate: map['auto_check_app_update'] != '0',
      skippedAppVersion: map['skipped_app_version'] ?? '',
      lastSeenAppVersion: map['last_seen_app_version'] ?? '',
      backgroundUpdateIntervalHours:
          (int.tryParse(map['bg_update_interval_hours'] ?? '0') ?? 0)
              .clamp(0, 168),
      backgroundUpdateWifiOnly: map['bg_update_wifi_only'] != '0',
      backgroundUpdateOnlyCharging: map['bg_update_only_charging'] == '1',
      appLanguage: map['app_language'] == 'en' ? 'en' : 'id',
      onboardingDismissed: map['onboarding_dismissed'] == '1',
      readerOrientation: ReaderOrientationOption.fromCode(
        map['reader_orientation'],
      ),
      webtoonTapScroll: map['webtoon_tap_scroll'] == '1',
      recentGlobalSearches: _decodeStringList(map['recent_global_searches']),
      recentSourceSearches: _decodeStringList(map['recent_source_searches']),
      secretLabEnabled: map['secret_lab_enabled'] == '1',
      aiVisionBaseUrl: map['ai_vision_base_url'] ?? '',
      aiVisionApiKey: map['ai_vision_api_key'] ?? '',
      aiVisionModel: map['ai_vision_model'] ?? '',
      aiVisionSamplePages:
          (int.tryParse(map['ai_vision_sample_pages'] ?? '6') ?? 6)
              .clamp(3, 12),
      chapterSplitSize:
          (int.tryParse(map['chapter_split_size'] ?? '40') ?? 40).clamp(0, 200),
    );
  }

  static List<String> _decodeStringList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return List.unmodifiable(
          decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toSet()
              .toList(),
        );
      }
    } catch (_) {
      // Corrupted value: fall back to "nothing pinned"
    }
    return const [];
  }
}
