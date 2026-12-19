import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import 'settings_subpages.dart';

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

const List<_SettingsCategoryMeta> _kSettingsCategories = [
  _SettingsCategoryMeta(
    category: SettingsCategory.appearance,
    icon: Icons.palette_outlined,
    title: 'Tampilan',
    subtitle: 'Tema, warna aksen, format tanggal & waktu',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.library,
    icon: Icons.collections_bookmark_outlined,
    title: 'Pustaka',
    subtitle: 'Kategori, pembaruan global, tampilan & sortir',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.reader,
    icon: Icons.chrome_reader_mode_outlined,
    title: 'Pembaca',
    subtitle: 'Mode membaca, tampilan, navigasi, pramuatan',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.downloads,
    icon: Icons.download_outlined,
    title: 'Unduhan',
    subtitle: 'Antrean unduhan, lokasi folder, hapus otomatis',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.sync,
    icon: Icons.sync_rounded,
    title: 'Sinkronisasi',
    subtitle: 'Sinkronisasi progres Android ↔ Windows, folder sync',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.browse,
    icon: Icons.explore_outlined,
    title: 'Jelajahi',
    subtitle: 'Sumber, ekstensi, repositori, filter NSFW',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.dataStorage,
    icon: Icons.storage_rounded,
    title: 'Data dan penyimpanan',
    subtitle: 'Pencadangan manual & otomatis, ruang penyimpanan',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.security,
    icon: Icons.security_outlined,
    title: 'Keamanan dan privasi',
    subtitle: 'Kunci aplikasi (PIN), mode incognito, amankan layar',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.advanced,
    icon: Icons.code_rounded,
    title: 'Lanjutan',
    subtitle: 'DNS over HTTPS (DoH), batas RAM, User-Agent, reset',
  ),
  _SettingsCategoryMeta(
    category: SettingsCategory.about,
    icon: Icons.info_outline_rounded,
    title: 'Tentang',
    subtitle: '${AppConstants.appName} Stable v${AppConstants.appVersion}',
  ),
];

const List<_SettingsSearchItem> _kSearchIndex = [
  _SettingsSearchItem(
    title: 'Tema Aplikasi (Terang / Gelap / AMOLED)',
    keywords: 'tema theme dark light amoled hitam',
    category: SettingsCategory.appearance,
    categoryTitle: 'Tampilan',
  ),
  _SettingsSearchItem(
    title: 'Warna Aksen',
    keywords: 'warna aksen color indigo teal crimson',
    category: SettingsCategory.appearance,
    categoryTitle: 'Tampilan',
  ),
  _SettingsSearchItem(
    title: 'Format Tanggal & Waktu',
    keywords: 'tanggal waktu date format relatif',
    category: SettingsCategory.appearance,
    categoryTitle: 'Tampilan',
  ),
  _SettingsSearchItem(
    title: 'Kelola Kategori Pustaka',
    keywords: 'kategori category pustaka library',
    category: SettingsCategory.library,
    categoryTitle: 'Pustaka',
  ),
  _SettingsSearchItem(
    title: 'Mode Tampilan & Kolom Grid Pustaka',
    keywords: 'grid list kolom compact comfortable badge',
    category: SettingsCategory.library,
    categoryTitle: 'Pustaka',
  ),
  _SettingsSearchItem(
    title: 'Pembaruan Global & Filter Berlangsung',
    keywords: 'update pembaruan global ongoing berlangsung',
    category: SettingsCategory.library,
    categoryTitle: 'Pustaka',
  ),
  _SettingsSearchItem(
    title: 'Mode Baca Default (Webtoon / Manga RTL / Komik LTR / 2 Halaman)',
    keywords: 'reader mode webtoon manga rtl ltr double page',
    category: SettingsCategory.reader,
    categoryTitle: 'Pembaca',
  ),
  _SettingsSearchItem(
    title: 'Warna Latar Reader & Nomor Halaman',
    keywords: 'background latar sepia putih hitam nomor halaman',
    category: SettingsCategory.reader,
    categoryTitle: 'Pembaca',
  ),
  _SettingsSearchItem(
    title: 'Navigasi Tap Zone, Pramuatan & Lebar Webtoon',
    keywords: 'tap zone balik arah invert preload pramuatan lebar width keyboard',
    category: SettingsCategory.reader,
    categoryTitle: 'Pembaca',
  ),
  _SettingsSearchItem(
    title: 'Antrean Unduhan & Folder Unduhan Offline',
    keywords: 'unduhan download queue antrean offline folder',
    category: SettingsCategory.downloads,
    categoryTitle: 'Unduhan',
  ),
  _SettingsSearchItem(
    title: 'Hapus Unduhan Otomatis Setelah Selesai Dibaca',
    keywords: 'hapus otomatis auto delete download selesai baca',
    category: SettingsCategory.downloads,
    categoryTitle: 'Unduhan',
  ),
  _SettingsSearchItem(
    title: 'Sinkronisasi Folder Android ↔ Windows',
    keywords: 'sync sinkronisasi google drive onedrive syncthing snapshot',
    category: SettingsCategory.sync,
    categoryTitle: 'Sinkronisasi',
  ),
  _SettingsSearchItem(
    title: 'Kelola Repositori Extension & Filter NSFW',
    keywords: 'repo repository extension ekstensi nsfw 18+ sumber browse',
    category: SettingsCategory.browse,
    categoryTitle: 'Jelajahi',
  ),
  _SettingsSearchItem(
    title: 'Backup & Restore (.json)',
    keywords: 'backup restore cadangan pulihkan json impor ekspor',
    category: SettingsCategory.dataStorage,
    categoryTitle: 'Data dan penyimpanan',
  ),
  _SettingsSearchItem(
    title: 'Folder Local Source (.cbz / .zip / Folder)',
    keywords: 'local source lokal cbz zip folder penyimpanan',
    category: SettingsCategory.dataStorage,
    categoryTitle: 'Data dan penyimpanan',
  ),
  _SettingsSearchItem(
    title: 'Bersihkan Cache Gambar & Riwayat Baca',
    keywords: 'cache bersihkan clear riwayat history ruang storage',
    category: SettingsCategory.dataStorage,
    categoryTitle: 'Data dan penyimpanan',
  ),
  _SettingsSearchItem(
    title: 'Kunci Aplikasi (PIN)',
    keywords: 'pin kunci lock keamanan security password',
    category: SettingsCategory.security,
    categoryTitle: 'Keamanan dan privasi',
  ),
  _SettingsSearchItem(
    title: 'Mode Incognito & Amankan Layar (Blur)',
    keywords: 'incognito privasi blur amankan layar secure screen',
    category: SettingsCategory.security,
    categoryTitle: 'Keamanan dan privasi',
  ),
  _SettingsSearchItem(
    title: 'DNS over HTTPS (DoH)',
    keywords: 'dns doh cloudflare google quad9 adguard isp ssl sertifikat jaringan',
    category: SettingsCategory.advanced,
    categoryTitle: 'Lanjutan',
  ),
  _SettingsSearchItem(
    title: 'Batas RAM Cache Gambar & Optimasi Decode',
    keywords: 'ram memori performa cache gambar downscale decode ringan',
    category: SettingsCategory.advanced,
    categoryTitle: 'Lanjutan',
  ),
  _SettingsSearchItem(
    title: 'Custom User-Agent & Reset Pengaturan',
    keywords: 'user agent ua diagnostik sqlite reset default lanjutan',
    category: SettingsCategory.advanced,
    categoryTitle: 'Lanjutan',
  ),
  _SettingsSearchItem(
    title: 'Tentang Lxvoid Aksara, Versi & Shortcut Keyboard',
    keywords: 'tentang about versi lisensi shortcut keyboard windows lxvoid aksara',
    category: SettingsCategory.about,
    categoryTitle: 'Tentang',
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
    final isWide = MediaQuery.sizeOf(context).width >= 860;

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Cari pengaturan (mis. DoH, PIN, RAM, Tema)...',
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: (v) => setState(() => _searchQuery = v),
              )
            : const Text('Pengaturan'),
        actions: [
          IconButton(
            tooltip: _searching ? 'Tutup pencarian' : 'Cari Pengaturan',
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
          ? _buildSearchResults(context, isWide)
          : isWide
              ? _buildWideSplitLayout(context)
              : _buildCategoryList(context, isWide: false),
    );
  }

  Widget _buildWideSplitLayout(BuildContext context) {
    final meta = _kSettingsCategories.firstWhere(
      (c) => c.category == _selectedCategory,
    );

    return Row(
      children: [
        SizedBox(
          width: 340,
          child: _buildCategoryList(context, isWide: true),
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

  Widget _buildCategoryList(BuildContext context, {required bool isWide}) {
    final cs = Theme.of(context).colorScheme;

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: _kSettingsCategories.length,
      itemBuilder: (context, index) {
        final item = _kSettingsCategories[index];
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

  Widget _buildSearchResults(BuildContext context, bool isWide) {
    final q = _searchQuery.trim().toLowerCase();
    final matches = _kSearchIndex.where((item) {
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
            Text('Pengaturan "$q" tidak ditemukan'),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: matches.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final match = matches[index];
        final meta = _kSettingsCategories.firstWhere(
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
    final meta = _kSettingsCategories.firstWhere((c) => c.category == category);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(meta.title)),
          body: SettingsCategoryBody(category: category),
        ),
      ),
    );
  }
}
