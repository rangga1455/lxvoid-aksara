import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../models/custom_tag.dart';
import 'settings_subpages.dart';
import '../../core/l10n/app_language.dart';
import '../../providers/app_providers.dart';

enum SettingsCategory {
  appearance,
  library,
  reader,
  downloads,
  sync,
  browse,
  dataStorage,
  security,
  advanced,
  about,
  lab,
}

class _SettingsCategoryMeta {
  const _SettingsCategoryMeta({
    required this.category,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final SettingsCategory category;
  final IconData icon;
  final String title;
  final String subtitle;
}

class _SettingsSearchItem {
  const _SettingsSearchItem({
    required this.title,
    required this.keywords,
    required this.category,
    required this.categoryTitle,
  });

  final String title;
  final String keywords;
  final SettingsCategory category;
  final String categoryTitle;
}

List<_SettingsCategoryMeta> get _kSettingsCategories => [
  _SettingsCategoryMeta(
    category: SettingsCategory.appearance,
    icon: Icons.palette_outlined,
    title: tr('Tampilan', 'Appearance'),
    subtitle: tr('Bahasa, tema, warna aksen, format tanggal & waktu', 'Language, theme, accent color, date & time format'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.library,
    icon: Icons.collections_bookmark_outlined,
    title: tr('Koleksi', 'Library'),
    subtitle: tr('Kategori, pembaruan global, tampilan & sortir', 'Categories, global update, display & sort'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.reader,
    icon: Icons.chrome_reader_mode_outlined,
    title: tr('Pembaca', 'Reader'),
    subtitle: tr('Mode membaca, tampilan, navigasi, pramuatan', 'Reading mode, display, navigation, preloading'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.downloads,
    icon: Icons.download_outlined,
    title: tr('Unduhan', 'Downloads'),
    subtitle: tr('Antrean unduhan, lokasi folder, hapus otomatis', 'Download queue, folder location, auto delete'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.sync,
    icon: Icons.sync_rounded,
    title: tr('Sinkronisasi', 'Sync'),
    subtitle: tr('Sinkronisasi progres Android ↔ Windows, folder sync', 'Sync progress Android ↔ Windows, sync folder'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.browse,
    icon: Icons.explore_outlined,
    title: tr('Jelajah', 'Browse'),
    subtitle: tr('Sumber, ekstensi, repositori, filter NSFW', 'Sources, extensions, repositories, NSFW filter'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.dataStorage,
    icon: Icons.storage_rounded,
    title: tr('Data dan penyimpanan', 'Data & storage'),
    subtitle: tr('Backup .json/.tachibk, kelola penyimpanan & cache', '.json/.tachibk backup, storage & cache manager'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.security,
    icon: Icons.security_outlined,
    title: tr('Keamanan dan privasi', 'Security & privacy'),
    subtitle: tr('Kunci aplikasi (PIN), mode incognito, amankan layar', 'App lock (PIN), incognito mode, secure screen'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.advanced,
    icon: Icons.code_rounded,
    title: tr('Lanjutan', 'Advanced'),
    subtitle: tr('DoH, User-Agent, log crash & performa RAM', 'DoH, User-Agent, crash logs & RAM performance'),
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.about,
    icon: Icons.info_outline_rounded,
    title: tr('Tentang', 'About'),
    subtitle: '${AppConstants.appName} Stable v${AppConstants.appVersion}',
  ),
];

_SettingsCategoryMeta get _kLabCategoryMeta => _SettingsCategoryMeta(
      category: SettingsCategory.lab,
      icon: Icons.science_outlined,
      title: tr('Tag Custom & Lab', 'Custom Tags & Lab'),
      subtitle: tr('Tag pribadi, aturan kata kunci & pindai AI Vision', 'Custom tags, keyword rules & AI Vision scanner'),
    );

List<_SettingsCategoryMeta> _visibleCategories(bool labUnlocked) => [
      ..._kSettingsCategories,
      if (labUnlocked) _kLabCategoryMeta,
    ];

List<_SettingsSearchItem> get _kSearchIndex => [
  _SettingsSearchItem(
    title: tr('Tema Aplikasi (Terang / Gelap / AMOLED)', 'App theme (Light / Dark / AMOLED)'),
    keywords: 'tema theme dark light amoled hitam bahasa language english indonesia',
    category: SettingsCategory.appearance,
    categoryTitle: tr('Tampilan', 'Appearance'),
  ),
  _SettingsSearchItem(
    title: tr('Warna Aksen', 'Accent color'),
    keywords: 'warna aksen color indigo teal crimson',
    category: SettingsCategory.appearance,
    categoryTitle: tr('Tampilan', 'Appearance'),
  ),
  _SettingsSearchItem(
    title: tr('Format Tanggal & Waktu', 'Date & time format'),
    keywords: 'tanggal waktu date format relatif',
    category: SettingsCategory.appearance,
    categoryTitle: tr('Tampilan', 'Appearance'),
  ),
  _SettingsSearchItem(
    title: tr('Kelola Kategori Pustaka', 'Manage library categories'),
    keywords: 'kategori category pustaka library',
    category: SettingsCategory.library,
    categoryTitle: tr('Koleksi', 'Library'),
  ),
  _SettingsSearchItem(
    title: tr('Mode Tampilan & Kolom Grid Pustaka', 'Library display mode & grid columns'),
    keywords: 'grid list kolom compact comfortable badge',
    category: SettingsCategory.library,
    categoryTitle: tr('Koleksi', 'Library'),
  ),
  _SettingsSearchItem(
    title: tr('Pembaruan Global & Filter Berlangsung', 'Global update & ongoing filter'),
    keywords: 'update pembaruan global ongoing berlangsung',
    category: SettingsCategory.library,
    categoryTitle: tr('Koleksi', 'Library'),
  ),
  _SettingsSearchItem(
    title: tr('Mode Baca Default (Webtoon / Manga RTL / Komik LTR / 2 Halaman)', 'Default reading mode (Webtoon / Manga RTL / Comic LTR / 2 pages)'),
    keywords: 'reader mode webtoon manga rtl ltr double page',
    category: SettingsCategory.reader,
    categoryTitle: tr('Pembaca', 'Reader'),
  ),
  _SettingsSearchItem(
    title: tr('Warna Latar Reader & Nomor Halaman', 'Reader background & page number'),
    keywords: 'background latar sepia putih hitam nomor halaman',
    category: SettingsCategory.reader,
    categoryTitle: tr('Pembaca', 'Reader'),
  ),
  _SettingsSearchItem(
    title: tr('Navigasi Tap Zone, Pramuatan & Lebar Webtoon', 'Tap zones, preloading & webtoon width'),
    keywords: 'tap zone balik arah invert preload pramuatan lebar width keyboard',
    category: SettingsCategory.reader,
    categoryTitle: tr('Pembaca', 'Reader'),
  ),
  _SettingsSearchItem(
    title: tr('Antrean Unduhan & Folder Unduhan Offline', 'Download queue & offline download folder'),
    keywords: 'unduhan download queue antrean offline folder',
    category: SettingsCategory.downloads,
    categoryTitle: tr('Unduhan', 'Downloads'),
  ),
  _SettingsSearchItem(
    title: tr('Hapus Unduhan Otomatis Setelah Selesai Dibaca', 'Auto-delete downloads after reading'),
    keywords: 'hapus otomatis auto delete download selesai baca',
    category: SettingsCategory.downloads,
    categoryTitle: tr('Unduhan', 'Downloads'),
  ),
  _SettingsSearchItem(
    title: tr('Sinkronisasi Folder Android ↔ Windows', 'Android ↔ Windows sync folder'),
    keywords: 'sync sinkronisasi google drive onedrive syncthing snapshot',
    category: SettingsCategory.sync,
    categoryTitle: tr('Sinkronisasi', 'Sync'),
  ),
  _SettingsSearchItem(
    title: tr('Kelola Repositori Extension & Filter NSFW', 'Manage extension repositories & NSFW filter'),
    keywords: 'repo repository extension ekstensi nsfw 18+ sumber browse',
    category: SettingsCategory.browse,
    categoryTitle: tr('Jelajah', 'Browse'),
  ),
  _SettingsSearchItem(
    title: tr('Backup & Restore (.json)', 'Backup & restore (.json)'),
    keywords: 'backup restore cadangan pulihkan json impor ekspor',
    category: SettingsCategory.dataStorage,
    categoryTitle: tr('Data dan penyimpanan', 'Data & storage'),
  ),
  _SettingsSearchItem(
    title: tr('Folder Local Source (.cbz / .zip / Folder)', 'Local source folder (.cbz / .zip / folder)'),
    keywords: 'local source lokal cbz zip folder penyimpanan',
    category: SettingsCategory.dataStorage,
    categoryTitle: tr('Data dan penyimpanan', 'Data & storage'),
  ),
  _SettingsSearchItem(
    title: tr('Bersihkan Cache Gambar & Riwayat Baca', 'Clear image cache & reading history'),
    keywords: 'cache bersihkan clear riwayat history ruang storage',
    category: SettingsCategory.dataStorage,
    categoryTitle: tr('Data dan penyimpanan', 'Data & storage'),
  ),
  _SettingsSearchItem(
    title: tr('Kunci Aplikasi (PIN)', 'App lock (PIN)'),
    keywords: 'pin kunci lock keamanan security password',
    category: SettingsCategory.security,
    categoryTitle: tr('Keamanan dan privasi', 'Security & privacy'),
  ),
  _SettingsSearchItem(
    title: tr('Mode Incognito & Amankan Layar (Blur)', 'Incognito mode & secure screen (blur)'),
    keywords: 'incognito privasi blur amankan layar secure screen',
    category: SettingsCategory.security,
    categoryTitle: tr('Keamanan dan privasi', 'Security & privacy'),
  ),
  _SettingsSearchItem(
    title: 'DNS over HTTPS (DoH)',
    keywords: 'dns doh cloudflare google quad9 adguard isp ssl sertifikat jaringan',
    category: SettingsCategory.advanced,
    categoryTitle: tr('Lanjutan', 'Advanced'),
  ),
  _SettingsSearchItem(
    title: tr('Batas RAM Cache Gambar & Optimasi Decode', 'Image cache RAM limit & decode optimisation'),
    keywords: 'ram memori performa cache gambar downscale decode ringan',
    category: SettingsCategory.advanced,
    categoryTitle: tr('Lanjutan', 'Advanced'),
  ),
  _SettingsSearchItem(
    title: tr('Custom User-Agent & Reset Pengaturan', 'Custom User-Agent & reset settings'),
    keywords: 'user agent ua diagnostik sqlite reset default lanjutan',
    category: SettingsCategory.advanced,
    categoryTitle: tr('Lanjutan', 'Advanced'),
  ),
  _SettingsSearchItem(
    title: tr('Tentang Lxvoid Aksara, Versi & Shortcut Keyboard', 'About Lxvoid Aksara, version & keyboard shortcuts'),
    keywords: 'tentang about versi lisensi shortcut keyboard windows lxvoid aksara',
    category: SettingsCategory.about,
    categoryTitle: tr('Tentang', 'About'),
  ),
];

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.initialCategory});

  final SettingsCategory? initialCategory;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _searching = false;
  String _searchQuery = '';
  late SettingsCategory _selectedCategory;

  @override
  void initState() {
    super.initState();
    _selectedCategory = widget.initialCategory ?? SettingsCategory.appearance;
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild in place when the app language or hidden lab mode changes.
    ref.watch(settingsProvider.select((s) => s.value?.appLanguage));
    final labUnlocked =
        ref.watch(settingsProvider.select((s) => s.value?.secretLabEnabled)) ==
            true;
    if (!labUnlocked && _selectedCategory == SettingsCategory.lab) {
      _selectedCategory = SettingsCategory.appearance;
    }
    final isWide = MediaQuery.sizeOf(context).width >= 860;

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: tr('Cari pengaturan (mis. DoH, PIN, RAM, Tema)...', 'Search settings (e.g. DoH, PIN, RAM, theme)...'),
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
                onSubmitted: (v) => _handleSearchSubmit(
                  context,
                  v,
                  labUnlocked: labUnlocked,
                  isWide: isWide,
                ),
              )
            : Text(tr('Pengaturan', 'Settings')),
        actions: [
          IconButton(
            tooltip: _searching ? tr('Tutup pencarian', 'Close search') : tr('Cari Pengaturan', 'Search settings'),
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) _searchQuery = '';
              });
            },
          ),
        ],
      ),
      body: _searching && _searchQuery.trim().isNotEmpty
          ? _buildSearchResults(context, isWide, labUnlocked: labUnlocked)
          : isWide
              ? _buildWideSplitLayout(context, labUnlocked: labUnlocked)
              : _buildCategoryList(context, isWide: false, labUnlocked: labUnlocked),
    );
  }

  Future<void> _handleSearchSubmit(
    BuildContext context,
    String rawValue, {
    required bool labUnlocked,
    required bool isWide,
  }) async {
    if (!SecretLabUnlock.matches(rawValue)) return;
    final next = !labUnlocked;
    await ref
        .read(settingsProvider.notifier)
        .updateSettings((s) => s.copyWith(secretLabEnabled: next));
    if (!context.mounted) return;
    setState(() {
      _searching = false;
      _searchQuery = '';
    });
    showAppSnackBar(
      context,
      next
          ? tr('Mode Lab aktif.', 'Lab mode enabled.')
          : tr('Mode Lab disembunyikan.', 'Lab mode hidden.'),
    );
    if (next) {
      _openCategory(context, SettingsCategory.lab, isWide: isWide);
    }
  }

  Widget _buildWideSplitLayout(BuildContext context, {required bool labUnlocked}) {
    final categories = _visibleCategories(labUnlocked);
    final meta = categories.firstWhere(
      (c) => c.category == _selectedCategory,
      orElse: () => categories.first,
    );

    return Row(
      children: [
        SizedBox(
          width: 340,
          child: _buildCategoryList(context, isWide: true, labUnlocked: labUnlocked),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
                child: Row(
                  children: [
                    Icon(
                      meta.icon,
                      color: Theme.of(context).colorScheme.primary,
                      size: 26,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            meta.title,
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          Text(
                            meta.subtitle,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SettingsCategoryBody(category: _selectedCategory),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryList(
    BuildContext context, {
    required bool isWide,
    required bool labUnlocked,
  }) {
    final cs = Theme.of(context).colorScheme;
    final categories = _visibleCategories(labUnlocked);

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(0, 6, 0, 12 + bottomInset),
      itemCount: categories.length,
      itemBuilder: (context, index) {
        final item = categories[index];
        final isSelected = isWide && item.category == _selectedCategory;

        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: isWide ? 8 : 0,
            vertical: isWide ? 2 : 0,
          ),
          child: ListTile(
            shape: isWide
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  )
                : null,
            selected: isSelected,
            selectedTileColor: cs.primaryContainer.withValues(alpha: 0.35),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 6,
            ),
            leading: Icon(
              item.icon,
              color: cs.primary,
              size: 24,
            ),
            title: Text(
              item.title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                item.subtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontSize: 13,
                    ),
              ),
            ),
            onTap: () => _openCategory(context, item.category, isWide: isWide),
          ),
        );
      },
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    bool isWide, {
    required bool labUnlocked,
  }) {
    final q = _searchQuery.trim().toLowerCase();
    final categories = _visibleCategories(labUnlocked);
    final searchPool = [
      ..._kSearchIndex,
      if (labUnlocked)
        _SettingsSearchItem(
          title: tr('Tag Custom & Pemindai AI Vision', 'Custom tags & AI Vision scanner'),
          keywords: 'tag custom label ai vision ollama lm studio openrouter lab',
          category: SettingsCategory.lab,
          categoryTitle: tr('Tag Custom & Lab', 'Custom Tags & Lab'),
        ),
    ];
    final matches = searchPool.where((item) {
      return item.title.toLowerCase().contains(q) ||
          item.keywords.toLowerCase().contains(q) ||
          item.categoryTitle.toLowerCase().contains(q);
    }).toList();

    if (matches.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 52,
              color: Theme.of(context)
                  .colorScheme
                  .onSurfaceVariant
                  .withValues(alpha: 0.5),
            ),
            const SizedBox(height: 10),
            Text(tr('Pengaturan "$q" tidak ditemukan', 'No settings found for "$q"')),
          ],
        ),
      );
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(0, 8, 0, 12 + bottomInset),
      itemCount: matches.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final match = matches[index];
        final meta = categories.firstWhere(
          (c) => c.category == match.category,
        );
        return ListTile(
          leading: Icon(meta.icon, color: Theme.of(context).colorScheme.primary),
          title: Text(match.title),
          subtitle: Text(match.categoryTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            setState(() {
              _searching = false;
              _searchQuery = '';
            });
            _openCategory(context, match.category, isWide: isWide);
          },
        );
      },
    );
  }

  void _openCategory(
    BuildContext context,
    SettingsCategory category, {
    required bool isWide,
  }) {
    if (isWide) {
      setState(() => _selectedCategory = category);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Consumer(
          builder: (context, ref, _) {
            // Title follows a language switch made on this very page.
            ref.watch(settingsProvider.select((s) => s.value?.appLanguage));
            final labOpen = ref.watch(
                  settingsProvider.select((s) => s.value?.secretLabEnabled),
                ) ==
                true;
            final meta = _visibleCategories(labOpen).firstWhere(
              (c) => c.category == category,
              orElse: () => _kLabCategoryMeta,
            );
            return Scaffold(
              appBar: AppBar(title: Text(meta.title)),
              body: SettingsCategoryBody(
                category: category,
                onLabHidden: () => Navigator.of(context).maybePop(),
              ),
            );
          },
        ),
      ),
    );
  }
}
