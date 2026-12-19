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
  });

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
        'show_in_library_badge_on_browse':
            showInLibraryBadgeOnBrowse ? '1' : '0',
        'enabled_extension_languages': enabledExtensionLanguages.join(','),
        'app_lock_enabled': appLockEnabled ? '1' : '0',
        'app_lock_pin_hash': appLockPinHash,
        'secure_screen': secureScreen ? '1' : '0',
        'doh_provider': dohProvider.code,
        'custom_user_agent': customUserAgent,
        'suwayomi_server_url': suwayomiServerUrl,
      };

  factory AppSettings.fromKeyValues(Map<String, String> map) {
    return AppSettings(
      themeOption: AppThemeOption.fromCode(map['theme_option']),
      accentOption: AccentOption.fromCode(map['accent_option']),
      dateFormatOption: DateFormatOption.fromCode(map['date_format_option']),
      defaultReaderMode: ReaderMode.fromCode(map['default_reader_mode']),
      readerBgOption: ReaderBgOption.fromCode(map['reader_bg_option']),
      incognitoMode: map['incognito_mode'] == '1',
      libraryDisplayMode:
          LibraryDisplayMode.fromCode(map['library_display_mode']),
      librarySortBy: LibrarySortBy.fromCode(map['library_sort_by']),
      librarySortAscending: map['library_sort_asc'] != '0',
      gridColumns: int.tryParse(map['grid_columns'] ?? '0') ?? 0,
      showLibraryBadges: map['show_library_badges'] != '0',
      updateOnlyOngoing: map['update_only_ongoing'] == '1',
      maxImageCacheMb: (int.tryParse(map['max_image_cache_mb'] ?? '') ??
              AppConstants.defaultImageCacheMb)
          .clamp(AppConstants.minImageCacheMb, AppConstants.maxImageCacheMb),
      downscaleReaderImages: map['downscale_reader_images'] != '0',
      showPageNumber: map['show_page_number'] != '0',
      tapNavigationEnabled: map['tap_navigation_enabled'] != '0',
      invertTapNavigation: map['invert_tap_navigation'] == '1',
      preloadPagesAhead:
          (int.tryParse(map['preload_pages_ahead'] ?? '2') ?? 2).clamp(1, 5),
      webtoonMaxWidthPx:
          int.tryParse(map['webtoon_max_width_px'] ?? '860') ?? 860,
      keepScreenAwake: map['keep_screen_awake'] == '1',
      localSourcePath: map['local_source_path'] ?? '',
      downloadPath: map['download_path'] ?? '',
      autoDeleteReadDownloads: map['auto_delete_read_downloads'] == '1',
      syncFolderPath: map['sync_folder_path'] ?? '',
      autoSyncOnRead: map['auto_sync_on_read'] == '1',
      showNsfwExtensions: map['show_nsfw_extensions'] != '0',
      showInLibraryBadgeOnBrowse:
          map['show_in_library_badge_on_browse'] != '0',
      enabledExtensionLanguages: LanguageCatalog.normalizeList(
        (map['enabled_extension_languages'] ?? '').split(','),
      ),
      appLockEnabled: map['app_lock_enabled'] == '1',
      appLockPinHash: map['app_lock_pin_hash'] ?? '',
      secureScreen: map['secure_screen'] == '1',
      dohProvider: DohProviderOption.fromCode(map['doh_provider']),
      customUserAgent: map['custom_user_agent'] ?? '',
      suwayomiServerUrl: map['suwayomi_server_url'] ?? '',
    );
  }
}
