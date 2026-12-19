import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/memory_manager.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../models/app_settings.dart';
import '../../models/enums.dart';
import '../../providers/app_providers.dart';
import '../../services/app_update_platform_service.dart';
import '../../services/doh_service.dart';
import '../../services/suwayomi_bridge_service.dart';
import 'app_update_dialog.dart';
import 'changelog_dialog.dart';
import 'categories_screen.dart';
import 'download_queue_screen.dart';
import 'settings_screen.dart';

class SettingsCategoryBody extends ConsumerStatefulWidget {
  const SettingsCategoryBody({super.key, required this.category});

  final SettingsCategory category;

  @override
  ConsumerState<SettingsCategoryBody> createState() =>
      _SettingsCategoryBodyState();
}

class _SettingsCategoryBodyState extends ConsumerState<SettingsCategoryBody> {
  int? _downloadsBytes;
  bool _checkingAppUpdate = false;

  @override
  void initState() {
    super.initState();
    if (widget.category == SettingsCategory.downloads ||
        widget.category == SettingsCategory.dataStorage) {
      _computeDownloadSize();
    }
  }

  @override
  void didUpdateWidget(covariant SettingsCategoryBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category &&
        (widget.category == SettingsCategory.downloads ||
            widget.category == SettingsCategory.dataStorage)) {
      _computeDownloadSize();
    }
  }

  Future<void> _computeDownloadSize() async {
    try {
      final root = await ref.read(downloadServiceProvider).resolveDownloadsRoot();
      if (!await root.exists()) {
        if (mounted) setState(() => _downloadsBytes = 0);
        return;
      }
      var total = 0;
      await for (final entity in root.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += await entity.length();
        }
      }
      if (mounted) setState(() => _downloadsBytes = total);
    } catch (_) {
      if (mounted) setState(() => _downloadsBytes = 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final notifier = ref.read(settingsProvider.notifier);

    return switch (widget.category) {
      SettingsCategory.appearance => _buildAppearance(context, settings, notifier),
      SettingsCategory.library => _buildLibrary(context, settings, notifier),
      SettingsCategory.reader => _buildReader(context, settings, notifier),
      SettingsCategory.downloads => _buildDownloads(context, settings, notifier),
      SettingsCategory.sync => _buildSync(context, settings, notifier),
      SettingsCategory.browse => _buildBrowse(context, settings, notifier),
      SettingsCategory.dataStorage =>
        _buildDataStorage(context, settings, notifier),
      SettingsCategory.security => _buildSecurity(context, settings, notifier),
      SettingsCategory.advanced => _buildAdvanced(context, settings, notifier),
      SettingsCategory.about => _buildAbout(context, settings, notifier),
    };
  }

  // ==================== 1. TAMPILAN ====================

  Widget _buildAppearance(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Tema'),
        ListTile(
          leading: const Icon(Icons.brightness_6_outlined),
          title: const Text('Mode Tema'),
          subtitle: Text(settings.themeOption.label),
          onTap: () => _showChoiceDialog<AppThemeOption>(
            context: context,
            title: 'Pilih Mode Tema',
            options: AppThemeOption.values,
            current: settings.themeOption,
            labelOf: (e) => e.label,
            onSelected: (opt) =>
                notifier.updateSettings((s) => s.copyWith(themeOption: opt)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Warna Aksen',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: AccentOption.values.map((accent) {
                  final selected = settings.accentOption == accent;
                  return Tooltip(
                    message: accent.label,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(24),
                      onTap: () => notifier.updateSettings(
                        (s) => s.copyWith(accentOption: accent),
                      ),
                      child: CircleAvatar(
                        radius: 20,
                        backgroundColor: Color(accent.colorValue),
                        child: selected
                            ? const Icon(
                                Icons.check,
                                color: Colors.white,
                                size: 20,
                              )
                            : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        const Divider(),
        _sectionHeader(context, 'Tanggal & Waktu'),
        ListTile(
          leading: const Icon(Icons.calendar_today_outlined),
          title: const Text('Format Tanggal'),
          subtitle: Text(settings.dateFormatOption.label),
          onTap: () => _showChoiceDialog<DateFormatOption>(
            context: context,
            title: 'Format Tanggal',
            options: DateFormatOption.values,
            current: settings.dateFormatOption,
            labelOf: (e) => e.label,
            onSelected: (opt) => notifier
                .updateSettings((s) => s.copyWith(dateFormatOption: opt)),
          ),
        ),
      ],
    );
  }

  // ==================== 2. PUSTAKA ====================

  Widget _buildLibrary(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final updateState = ref.watch(libraryUpdateProvider);

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Kategori'),
        ListTile(
          leading: const Icon(Icons.label_outline_rounded),
          title: const Text('Kelola Kategori'),
          subtitle: Text('${categories.length} kategori tersedia'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CategoriesScreen(),
              ),
            );
          },
        ),
        const Divider(),
        _sectionHeader(context, 'Tampilan & Urutan'),
        ListTile(
          leading: const Icon(Icons.grid_view_outlined),
          title: const Text('Mode Tampilan Default'),
          subtitle: Text(settings.libraryDisplayMode.label),
          onTap: () => _showChoiceDialog<LibraryDisplayMode>(
            context: context,
            title: 'Mode Tampilan Pustaka',
            options: LibraryDisplayMode.values,
            current: settings.libraryDisplayMode,
            labelOf: (e) => e.label,
            onSelected: (opt) => notifier
                .updateSettings((s) => s.copyWith(libraryDisplayMode: opt)),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.sort_rounded),
          title: const Text('Urutan Default'),
          subtitle: Text(
            '${settings.librarySortBy.label} (${settings.librarySortAscending ? 'Menaik' : 'Menurun'})',
          ),
          onTap: () => _showChoiceDialog<LibrarySortBy>(
            context: context,
            title: 'Urutan Default Pustaka',
            options: LibrarySortBy.values,
            current: settings.librarySortBy,
            labelOf: (e) => e.label,
            onSelected: (opt) =>
                notifier.updateSettings((s) => s.copyWith(librarySortBy: opt)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Jumlah Kolom Grid'),
                  Text(
                    settings.gridColumns == 0
                        ? 'Otomatis'
                        : '${settings.gridColumns} kolom',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.gridColumns.toDouble(),
                min: 0,
                max: 7,
                divisions: 7,
                label: settings.gridColumns == 0
                    ? 'Auto'
                    : '${settings.gridColumns}',
                onChanged: (v) => notifier.updateSettings(
                  (s) => s.copyWith(gridColumns: v.round()),
                ),
              ),
            ],
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.confirmation_number_outlined),
          title: const Text('Tampilkan Badge Unread & Unduhan'),
          subtitle: const Text('Menampilkan jumlah chapter di sudut cover'),
          value: settings.showLibraryBadges,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(showLibraryBadges: v)),
        ),
        const Divider(),
        _sectionHeader(context, 'Pembaruan Global'),
        SwitchListTile(
          secondary: const Icon(Icons.filter_alt_outlined),
          title: const Text('Lewati Komik Berstatus Tamat'),
          subtitle: const Text(
            'Hanya periksa chapter baru untuk komik yang masih berlangsung agar lebih cepat',
          ),
          value: settings.updateOnlyOngoing,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(updateOnlyOngoing: v)),
        ),
        if (Platform.isAndroid) ...[
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Pembaruan Otomatis di Latar Belakang'),
            subtitle: Text(
              _formatBgInterval(settings.backgroundUpdateIntervalHours),
            ),
            onTap: () => _showChoiceDialog<int>(
              context: context,
              title: 'Jadwal Cek Chapter Otomatis',
              options: const [0, 6, 12, 24],
              current: settings.backgroundUpdateIntervalHours,
              labelOf: _formatBgInterval,
              onSelected: (hours) async {
                if (hours > 0) {
                  final granted = await AppUpdatePlatformService.instance
                      .requestNotificationPermission();
                  if (!granted && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Izin notifikasi belum aktif — aktifkan di Pengaturan HP agar notif chapter baru muncul.',
                        ),
                      ),
                    );
                  }
                }
                final updated = settings.copyWith(
                  backgroundUpdateIntervalHours: hours,
                );
                await notifier.updateSettings(
                  (s) => s.copyWith(backgroundUpdateIntervalHours: hours),
                );
                await AppUpdatePlatformService.instance
                    .syncBackgroundSchedule(updated);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        hours == 0
                            ? 'Pembaruan latar belakang dimatikan.'
                            : 'Jadwal cek chapter aktif (${_formatBgInterval(hours)}).',
                      ),
                    ),
                  );
                }
              },
            ),
          ),
          if (settings.backgroundUpdateIntervalHours > 0) ...[
            SwitchListTile(
              secondary: const Icon(Icons.wifi_rounded),
              title: const Text('Hanya Saat Terhubung Wi-Fi'),
              subtitle: const Text('Hemat kuota seluler saat cek chapter otomatis'),
              value: settings.backgroundUpdateWifiOnly,
              onChanged: (v) async {
                final updated = settings.copyWith(backgroundUpdateWifiOnly: v);
                await notifier.updateSettings(
                  (s) => s.copyWith(backgroundUpdateWifiOnly: v),
                );
                await AppUpdatePlatformService.instance
                    .syncBackgroundSchedule(updated);
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.battery_charging_full_rounded),
              title: const Text('Hanya Saat Mengisi Daya'),
              subtitle: const Text('Hemat baterai saat HP tidak dicas'),
              value: settings.backgroundUpdateOnlyCharging,
              onChanged: (v) async {
                final updated =
                    settings.copyWith(backgroundUpdateOnlyCharging: v);
                await notifier.updateSettings(
                  (s) => s.copyWith(backgroundUpdateOnlyCharging: v),
                );
                await AppUpdatePlatformService.instance
                    .syncBackgroundSchedule(updated);
              },
            ),
          ],
          ListTile(
            leading: const Icon(Icons.notification_add_outlined),
            title: const Text('Tes Notifikasi Chapter'),
            subtitle: const Text('Kirim notifikasi contoh untuk memastikan izin aktif'),
            onTap: () async {
              final granted = await AppUpdatePlatformService.instance
                  .requestNotificationPermission();
              if (!granted) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Izin notifikasi ditolak. Aktifkan di Pengaturan Aplikasi Android.',
                      ),
                    ),
                  );
                }
                return;
              }
              final ok = await AppUpdatePlatformService.instance
                  .showChapterUpdateNotification(
                newChapters: 2,
                titles: const ['Contoh: Chapter baru siap dibaca'],
                summary:
                    'Notifikasi Lxvoid Aksara aktif! Ketuk untuk membuka tab Updates.',
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Notifikasi tes dikirim — cek bilah notifikasi HP kamu.'
                          : 'Gagal menampilkan notifikasi.',
                    ),
                  ),
                );
              }
            },
          ),
        ],
        ListTile(
          leading: updateState.isRunning
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded),
          title: const Text('Perbarui Pustaka Sekarang'),
          subtitle: Text(
            updateState.isRunning
                ? 'Memeriksa ${updateState.current + 1}/${updateState.total}: ${updateState.currentTitle}'
                : 'Cek chapter baru di semua komik Library',
          ),
          onTap: updateState.isRunning
              ? null
              : () async {
                  final res = await ref
                      .read(libraryUpdateProvider.notifier)
                      .runUpdate();
                  if (!context.mounted) return;
                  showAppSnackBar(
                    context,
                    'Pembaruan selesai: ${res.newChaptersFound} chapter baru ditemukan',
                  );
                },
        ),
      ],
    );
  }

  // ==================== 3. PEMBACA ====================

  Widget _buildReader(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      children: [
        _readerGroupCard(
          context,
          icon: Icons.chrome_reader_mode_outlined,
          title: 'Mode Baca & Tampilan',
          subtitle:
              '${settings.defaultReaderMode.label} • ${settings.readerBgOption.label}',
          initiallyExpanded: true,
          children: [
            ListTile(
              leading: const Icon(Icons.chrome_reader_mode_outlined),
              title: const Text('Mode Baca Default'),
              subtitle: Text(settings.defaultReaderMode.label),
              onTap: () => _showChoiceDialog<ReaderMode>(
                context: context,
                title: 'Mode Baca Default',
                options: ReaderMode.values,
                current: settings.defaultReaderMode,
                labelOf: (e) => e.label,
                onSelected: (opt) => notifier.updateSettings(
                  (s) => s.copyWith(defaultReaderMode: opt),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.format_color_fill_outlined),
              title: const Text('Warna Latar Reader'),
              subtitle: Text(settings.readerBgOption.label),
              onTap: () => _showChoiceDialog<ReaderBgOption>(
                context: context,
                title: 'Warna Latar Reader',
                options: ReaderBgOption.values,
                current: settings.readerBgOption,
                labelOf: (e) => e.label,
                onSelected: (opt) => notifier.updateSettings(
                  (s) => s.copyWith(readerBgOption: opt),
                ),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.numbers_rounded),
              title: const Text('Tampilkan Nomor Halaman'),
              subtitle: const Text(
                'Indikator kecil di bagian bawah saat membaca',
              ),
              value: settings.showPageNumber,
              onChanged: (v) =>
                  notifier.updateSettings((s) => s.copyWith(showPageNumber: v)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Flexible(
                        child: Text('Lebar Maksimal Webtoon (Desktop/Tablet)'),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        settings.webtoonMaxWidthPx <= 0
                            ? 'Penuh'
                            : '${settings.webtoonMaxWidthPx} px',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: settings.webtoonMaxWidthPx
                        .clamp(600, 1400)
                        .toDouble(),
                    min: 600,
                    max: 1400,
                    divisions: 16,
                    label: '${settings.webtoonMaxWidthPx} px',
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(webtoonMaxWidthPx: v.round()),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _readerGroupCard(
          context,
          icon: Icons.touch_app_outlined,
          title: 'Navigasi & Pramuatan',
          subtitle:
              '${settings.tapNavigationEnabled ? 'Tap Zone aktif' : 'Tap Zone mati'} • Preload ${settings.preloadPagesAhead} hal',
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.touch_app_outlined),
              title: const Text('Navigasi Tap Zone (Mode Halaman)'),
              subtitle: const Text(
                'Ketuk sisi kiri/kanan layar untuk pindah halaman',
              ),
              value: settings.tapNavigationEnabled,
              onChanged: (v) => notifier.updateSettings(
                (s) => s.copyWith(tapNavigationEnabled: v),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.swap_horiz_rounded),
              title: const Text('Balik Arah Tap Kiri/Kanan'),
              subtitle: const Text('Tukar fungsi area ketuk kiri dan kanan'),
              value: settings.invertTapNavigation,
              onChanged: settings.tapNavigationEnabled
                  ? (v) => notifier.updateSettings(
                        (s) => s.copyWith(invertTapNavigation: v),
                      )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Flexible(
                        child: Text('Pramuatan Halaman di Depan (Preload)'),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${settings.preloadPagesAhead} halaman',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: settings.preloadPagesAhead.toDouble(),
                    min: 1,
                    max: 5,
                    divisions: 4,
                    label: '${settings.preloadPagesAhead} hal',
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(preloadPagesAhead: v.round()),
                    ),
                  ),
                  Text(
                    'Nilai lebih kecil (1–2) lebih hemat RAM & kuota.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _readerGroupCard(
          context,
          icon: Icons.wb_twilight_rounded,
          title: 'Transisi, Auto-Scroll & Filter Malam',
          subtitle:
              'Auto-Scroll Kec. ${settings.autoScrollSpeed} • Redup ${settings.readerDimPercent}%',
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.auto_stories_outlined),
              title: const Text('Kartu Transisi Chapter'),
              subtitle: const Text(
                'Tampilkan "Selesai Ch. X → Lanjut Ch. Y" di awal/akhir chapter',
              ),
              value: settings.showChapterTransition,
              onChanged: (v) => notifier.updateSettings(
                (s) => s.copyWith(showChapterTransition: v),
              ),
            ),
            _readerPercentSlider(
              context,
              title: 'Kecepatan Auto-Scroll Webtoon',
              valueLabel: 'Kec. ${settings.autoScrollSpeed}',
              value: settings.autoScrollSpeed,
              min: 1,
              max: 10,
              onChanged: (v) => notifier
                  .updateSettings((s) => s.copyWith(autoScrollSpeed: v)),
            ),
            _readerPercentSlider(
              context,
              title: 'Redup Malam (Dimmer)',
              valueLabel: '${settings.readerDimPercent}%',
              value: settings.readerDimPercent,
              min: 0,
              max: 80,
              onChanged: (v) => notifier
                  .updateSettings((s) => s.copyWith(readerDimPercent: v)),
            ),
            _readerPercentSlider(
              context,
              title: 'Filter Warna Hangat (Blue-Light)',
              valueLabel: '${settings.readerTintPercent}%',
              value: settings.readerTintPercent,
              min: 0,
              max: 100,
              onChanged: (v) => notifier
                  .updateSettings((s) => s.copyWith(readerTintPercent: v)),
            ),
          ],
        ),
        if (Platform.isAndroid) ...[
          const SizedBox(height: 10),
          _readerGroupCard(
            context,
            icon: Icons.phone_android_rounded,
            title: 'Kontrol Android',
            subtitle:
                '${settings.volumeKeyNavigation ? 'Tombol Volume aktif' : 'Tombol Volume mati'} • ${settings.immersiveReader ? 'Immersive aktif' : 'Immersive mati'}',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.volume_up_outlined),
                title: const Text('Ganti Halaman dengan Tombol Volume'),
                subtitle: const Text(
                  'Volume bawah = berikutnya, atas = sebelumnya',
                ),
                value: settings.volumeKeyNavigation,
                onChanged: (v) => notifier.updateSettings(
                  (s) => s.copyWith(volumeKeyNavigation: v),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.swap_vert_rounded),
                title: const Text('Balik Arah Tombol Volume'),
                value: settings.invertVolumeKeys,
                onChanged: settings.volumeKeyNavigation
                    ? (v) => notifier.updateSettings(
                          (s) => s.copyWith(invertVolumeKeys: v),
                        )
                    : null,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.fullscreen_rounded),
                title: const Text('Layar Penuh (Immersive)'),
                subtitle: const Text(
                  'Sembunyikan status bar & navigasi saat HUD reader disembunyikan',
                ),
                value: settings.immersiveReader,
                onChanged: (v) => notifier.updateSettings(
                  (s) => s.copyWith(immersiveReader: v),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _readerGroupCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Widget> children,
    bool initiallyExpanded = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          leading: Icon(icon, color: cs.primary),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          childrenPadding: const EdgeInsets.only(bottom: 8),
          children: [
            const Divider(height: 1),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _readerPercentSlider(
    BuildContext context, {
    required String title,
    required String valueLabel,
    required int value,
    required int min,
    required int max,
    required ValueChanged<int> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: Text(title)),
              Text(
                valueLabel,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max).toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: max - min,
            label: valueLabel,
            onChanged: (v) => onChanged(v.round()),
          ),
        ],
      ),
    );
  }

  // ==================== 4. UNDUHAN ====================

  Widget _buildDownloads(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final activeCount =
        ref.watch(downloadQueueProvider).value?.activeCount ?? 0;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Antrean & Lokasi'),
        ListTile(
          leading: Badge(
            isLabelVisible: activeCount > 0,
            label: Text('$activeCount'),
            child: const Icon(Icons.downloading_rounded),
          ),
          title: const Text('Antrean Unduhan'),
          subtitle: Text(
            activeCount > 0
                ? '$activeCount chapter sedang diproses'
                : 'Tidak ada unduhan aktif saat ini',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const DownloadQueueScreen(),
              ),
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('Folder Penyimpanan Unduhan Offline'),
          subtitle: Text(
            settings.downloadPath.isEmpty
                ? 'Default (Documents/KomiFlow/downloads)'
                : settings.downloadPath,
          ),
          trailing: settings.downloadPath.isNotEmpty
              ? IconButton(
                  tooltip: 'Reset ke Default',
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(downloadPath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: 'Pilih Folder Unduhan Offline',
            );
            if (uri != null) {
              final dir =
                  uri.isScheme('file') ? uri.toFilePath() : uri.toString();
              await notifier.updateSettings((s) => s.copyWith(downloadPath: dir));
              _computeDownloadSize();
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.pie_chart_outline_rounded),
          title: const Text('Ruang Terpakai Unduhan Offline'),
          subtitle: Text(
            _downloadsBytes == null
                ? 'Menghitung...'
                : Formatters.formatBytes(_downloadsBytes!),
          ),
        ),
        const Divider(),
        _sectionHeader(context, 'Otomatisasi'),
        SwitchListTile(
          secondary: const Icon(Icons.auto_delete_outlined),
          title: const Text('Hapus Unduhan Setelah Selesai Dibaca'),
          subtitle: const Text(
            'Otomatis menghapus file gambar chapter offline saat mencapai halaman terakhir',
          ),
          value: settings.autoDeleteReadDownloads,
          onChanged: (v) => notifier
              .updateSettings((s) => s.copyWith(autoDeleteReadDownloads: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.folder_zip_outlined),
          title: const Text('Simpan Unduhan sebagai .cbz'),
          subtitle: const Text(
            'Kemas tiap chapter jadi satu file arsip (lebih rapi & mudah dipindah). '
            'Berlaku untuk unduhan berikutnya.',
          ),
          value: settings.downloadAsCbz,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(downloadAsCbz: v)),
        ),
      ],
    );
  }

  // ==================== 5. SINKRONISASI ====================

  Widget _buildSync(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final hasSyncFolder = settings.syncFolderPath.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Sinkronisasi Lintas Perangkat (Android ↔ Windows)'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Arahkan ke folder bersama yang disinkronkan oleh Google Drive, OneDrive, atau Syncthing '
                'agar koleksi Library, Kategori, Progres Baca, dan Repo Extension tetap sinkron antara Windows dan Android.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_sync_outlined),
          title: const Text('Folder Sinkronisasi Bersama'),
          subtitle: Text(
            hasSyncFolder
                ? settings.syncFolderPath
                : 'Belum dipilih — ketuk untuk memilih folder',
          ),
          trailing: hasSyncFolder
              ? IconButton(
                  tooltip: 'Hapus Folder Sync',
                  icon: const Icon(Icons.close),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(syncFolderPath: '', autoSyncOnRead: false),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: 'Pilih Folder Sinkronisasi (Drive / OneDrive / Syncthing)',
            );
            if (uri != null) {
              final dir =
                  uri.isScheme('file') ? uri.toFilePath() : uri.toString();
              await notifier.updateSettings(
                (s) => s.copyWith(syncFolderPath: dir),
              );
            }
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.autorenew_rounded),
          title: const Text('Auto-Simpan Snapshot Saat Selesai Chapter'),
          subtitle: const Text('Otomatis perbarui lxvoid_aksara_sync.json setelah membaca'),
          value: settings.autoSyncOnRead,
          onChanged: hasSyncFolder
              ? (v) =>
                  notifier.updateSettings((s) => s.copyWith(autoSyncOnRead: v))
              : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: !hasSyncFolder
                    ? null
                    : () async {
                        try {
                          final out = await ref
                              .read(backupServiceProvider)
                              .exportSyncSnapshot(settings.syncFolderPath);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Snapshot disimpan: $out')),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Gagal ekspor sync: $e')),
                          );
                        }
                      },
                icon: const Icon(Icons.upload_rounded, size: 18),
                label: const Text('Simpan Snapshot Sync'),
              ),
              FilledButton.tonalIcon(
                onPressed: !hasSyncFolder
                    ? null
                    : () async {
                        try {
                          await ref
                              .read(backupServiceProvider)
                              .importSyncSnapshot(settings.syncFolderPath);
                          _invalidateAllData();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Data berhasil disinkronkan dari snapshot!'),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Gagal memuat sync: $e')),
                          );
                        }
                      },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Muat Snapshot Sync'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==================== 6. JELAJAHI ====================

  Widget _buildBrowse(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final repos = ref.watch(extensionReposProvider).value ?? const [];
    final installed = ref.watch(installedExtensionsProvider).value ?? const [];

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Ekstensi & Repositori'),
        ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: const Text('Repositori Ekstensi'),
          subtitle: Text(
            '${repos.length} repositori • ${installed.length} ekstensi terpasang',
          ),
          trailing: FilledButton.tonal(
            onPressed: () => _showAddRepoDialog(context),
            child: const Text('Tambah Repo'),
          ),
        ),
        ...repos.map(
          (repo) => ListTile(
            dense: true,
            leading: Icon(
              repo.isBuiltin ? Icons.verified_outlined : Icons.link_rounded,
              size: 20,
            ),
            title: Text(repo.name),
            subtitle: Text(
              repo.url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: repo.isBuiltin
                ? const Chip(label: Text('Bawaan'))
                : IconButton(
                    tooltip: 'Hapus Repo',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => ref
                        .read(extensionReposProvider.notifier)
                        .deleteRepo(repo.id),
                  ),
          ),
        ),
        const Divider(),
        _sectionHeader(context, 'Konten & Pencarian'),
        SwitchListTile(
          secondary: const Icon(Icons.shield_outlined),
          title: const Text('Tampilkan Ekstensi 18+ / NSFW di Repo'),
          subtitle: const Text('Menyembunyikan sumber dewasa secara default'),
          value: settings.showNsfwExtensions,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(showNsfwExtensions: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.bookmark_added_outlined),
          title: const Text('Tampilkan Badge "Di Library" saat Browse'),
          subtitle: const Text('Tandai judul yang sudah ada di Library'),
          value: settings.showInLibraryBadgeOnBrowse,
          onChanged: (v) => notifier.updateSettings(
            (s) => s.copyWith(showInLibraryBadgeOnBrowse: v),
          ),
        ),
      ],
    );
  }

  // ==================== 7. DATA DAN PENYIMPANAN ====================

  Widget _buildDataStorage(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Pencadangan & Pemulihan'),
        ListTile(
          leading: const Icon(Icons.backup_outlined),
          title: const Text('Buat Cadangan (Backup .json)'),
          subtitle: const Text('Simpan Library, kategori, progres, riwayat & repo'),
          onTap: () async {
            try {
              final path =
                  await ref.read(backupServiceProvider).exportBackupToFile();
              if (!context.mounted || path == null) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Backup disimpan ke: $path')),
              );
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Gagal membuat backup: $e')),
              );
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.restore_rounded),
          title: const Text('Pulihkan Cadangan (Restore .json)'),
          subtitle: const Text('Impor file backup dari Android maupun Windows'),
          onTap: () async {
            try {
              final ok = await ref
                  .read(backupServiceProvider)
                  .restoreBackupFromFile();
              if (!context.mounted || !ok) return;
              _invalidateAllData();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Backup berhasil dipulihkan!')),
              );
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Gagal memulihkan backup: $e')),
              );
            }
          },
        ),
        const Divider(),
        _sectionHeader(context, 'Lokasi Penyimpanan'),
        ListTile(
          leading: const Icon(Icons.folder_zip_outlined),
          title: const Text('Folder Local Source (.cbz / .zip / Folder)'),
          subtitle: Text(
            settings.localSourcePath.isEmpty
                ? 'Default (Documents/KomiFlow/local)'
                : settings.localSourcePath,
          ),
          trailing: settings.localSourcePath.isNotEmpty
              ? IconButton(
                  tooltip: 'Reset ke Default',
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(localSourcePath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: 'Pilih Folder Local Source Komik',
            );
            if (uri != null) {
              final dir =
                  uri.isScheme('file') ? uri.toFilePath() : uri.toString();
              await notifier.updateSettings(
                (s) => s.copyWith(localSourcePath: dir),
              );
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.folder_outlined),
          title: const Text('Folder Unduhan Offline'),
          subtitle: Text(
            settings.downloadPath.isEmpty
                ? 'Default (Documents/KomiFlow/downloads)'
                : settings.downloadPath,
          ),
          trailing: settings.downloadPath.isNotEmpty
              ? IconButton(
                  tooltip: 'Reset ke Default',
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(downloadPath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: 'Pilih Folder Penyimpanan Unduhan Offline',
            );
            if (uri != null) {
              final dir =
                  uri.isScheme('file') ? uri.toFilePath() : uri.toString();
              await notifier.updateSettings((s) => s.copyWith(downloadPath: dir));
              _computeDownloadSize();
            }
          },
        ),
        const Divider(),
        _sectionHeader(context, 'Cache & Pembersihan'),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: const Text('Bersihkan Cache Gambar (RAM & Disk)'),
          subtitle: Text(
            'RAM gambar saat ini: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB '
            '(${MemoryManager.currentCachedImageCount} gambar)'
            '${_downloadsBytes != null ? ' • Unduhan: ${Formatters.formatBytes(_downloadsBytes!)}' : ''}',
          ),
          onTap: () async {
            await MemoryManager.clearAllCaches();
            if (!context.mounted) return;
            setState(() {});
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Cache gambar berhasil dibersihkan')),
            );
          },
        ),
        ListTile(
          leading: Icon(
            Icons.delete_sweep_outlined,
            color: Theme.of(context).colorScheme.error,
          ),
          title: const Text('Hapus Semua Riwayat Baca'),
          subtitle: const Text('Tidak menghapus koleksi Library atau status chapter'),
          onTap: () async {
            await ref.read(databaseProvider).clearHistory();
            ref.invalidate(historyProvider);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Riwayat baca telah dibersihkan')),
            );
          },
        ),
      ],
    );
  }

  // ==================== 8. KEAMANAN DAN PRIVASI ====================

  Widget _buildSecurity(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final hasPin = settings.appLockPinHash.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Kunci Aplikasi'),
        SwitchListTile(
          secondary: const Icon(Icons.lock_outline_rounded),
          title: const Text('Kunci Aplikasi dengan PIN'),
          subtitle: Text(
            settings.appLockEnabled && hasPin
                ? 'Aktif — PIN diminta saat aplikasi dibuka kembali'
                : 'Lindungi koleksi komikmu dengan PIN lokal',
          ),
          value: settings.appLockEnabled && hasPin,
          onChanged: (enable) async {
            if (enable) {
              await _showSetPinDialog(context, notifier);
            } else {
              final verified = await _verifyCurrentPinDialog(
                context,
                settings.appLockPinHash,
              );
              if (!verified) return;
              await notifier.updateSettings(
                (s) => s.copyWith(appLockEnabled: false),
              );
            }
          },
        ),
        if (hasPin)
          ListTile(
            leading: const Icon(Icons.pin_outlined),
            title: const Text('Ubah PIN Kunci Aplikasi'),
            onTap: () async {
              final verified = await _verifyCurrentPinDialog(
                context,
                settings.appLockPinHash,
              );
              if (!verified || !context.mounted) return;
              await _showSetPinDialog(context, notifier);
            },
          ),
        const Divider(),
        _sectionHeader(context, 'Privasi Layar & Riwayat'),
        SwitchListTile(
          secondary: const Icon(Icons.visibility_off_outlined),
          title: const Text('Mode Incognito'),
          subtitle: const Text('Jeda pencatatan riwayat baca untuk sementara'),
          value: settings.incognitoMode,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(incognitoMode: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.blur_on_rounded),
          title: const Text('Amankan Layar (FLAG_SECURE & Blur)'),
          subtitle: const Text(
            'Cegah tangkapan layar di Android dan samarkan tampilan otomatis saat berpindah aplikasi',
          ),
          value: settings.secureScreen,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(secureScreen: v)),
        ),
      ],
    );
  }

  // ==================== 9. LANJUTAN ====================

  Widget _buildAdvanced(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final libCount = ref.watch(libraryProvider).value?.length ?? 0;
    final extCount = ref.watch(installedExtensionsProvider).value?.length ?? 0;
    final histCount = ref.watch(historyProvider).value?.length ?? 0;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader(context, 'Jaringan'),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('DNS over HTTPS (DoH)'),
          subtitle: Text(
            '${settings.dohProvider.label} • Mengatasi pemblokiran DNS/sertifikat ISP',
          ),
          onTap: () => _showChoiceDialog<DohProviderOption>(
            context: context,
            title: 'DNS over HTTPS (DoH)',
            options: DohProviderOption.values,
            current: settings.dohProvider,
            labelOf: (e) => e.label,
            onSelected: (opt) =>
                notifier.updateSettings((s) => s.copyWith(dohProvider: opt)),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.refresh_rounded),
          title: const Text('Bersihkan Cache DNS'),
          subtitle: const Text('Muat ulang alamat IP terbaru dari server DoH'),
          onTap: () {
            DohService.instance.clearCache();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Cache DNS berhasil dibersihkan')),
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.http_rounded),
          title: const Text('Custom User-Agent'),
          subtitle: Text(
            settings.customUserAgent.isEmpty
                ? 'Default (${AppConstants.defaultUserAgent})'
                : settings.customUserAgent,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _showUserAgentDialog(context, settings, notifier),
        ),
        ListTile(
          leading: const Icon(Icons.hub_outlined),
          title: const Text('Mihon / Suwayomi Engine URL'),
          subtitle: Text(
            settings.suwayomiServerUrl.isEmpty
                ? 'Otomatis Lokal (${SuwayomiBridgeService.defaultLocalUrl})'
                : settings.suwayomiServerUrl,
          ),
          onTap: () => _showSuwayomiUrlDialog(context, settings, notifier),
        ),
        const Divider(),
        _sectionHeader(context, 'Performa & Penghematan RAM'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Batas Maksimal Cache Gambar di RAM',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '${settings.maxImageCacheMb} MB',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Slider(
                value: settings.maxImageCacheMb.toDouble(),
                min: AppConstants.minImageCacheMb.toDouble(),
                max: AppConstants.maxImageCacheMb.toDouble(),
                divisions: 21,
                label: '${settings.maxImageCacheMb} MB',
                onChanged: (v) => notifier.updateSettings(
                  (s) => s.copyWith(maxImageCacheMb: v.round()),
                ),
              ),
              Text(
                'Terpakai sekarang: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB '
                '(${MemoryManager.currentCachedImageCount} gambar)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.compress_rounded),
          title: const Text('Optimasi Decode Resolusi Gambar'),
          subtitle: const Text(
            'Sesuaikan decode gambar dengan lebar layar agar hemat RAM',
          ),
          value: settings.downscaleReaderImages,
          onChanged: (v) => notifier
              .updateSettings((s) => s.copyWith(downscaleReaderImages: v)),
        ),
        const Divider(),
        _sectionHeader(context, 'Diagnostik & Reset'),
        ListTile(
          leading: const Icon(Icons.analytics_outlined),
          title: const Text('Ringkasan Database SQLite'),
          subtitle: Text(
            '$libCount komik di Library • $extCount ekstensi • $histCount entri riwayat',
          ),
        ),
        ListTile(
          leading: Icon(
            Icons.restart_alt_rounded,
            color: Theme.of(context).colorScheme.error,
          ),
          title: const Text('Reset Semua Pengaturan ke Default'),
          subtitle: const Text('Koleksi Library, chapter & riwayat tidak akan terhapus'),
          onTap: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Reset Pengaturan?'),
                content: const Text(
                  'Semua preferensi tampilan, pembaca, DoH, dan keamanan PIN akan dikembalikan ke bawaan.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Batal'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Reset'),
                  ),
                ],
              ),
            );
            if (confirm == true) {
              await notifier.resetToDefaults();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Pengaturan dikembalikan ke bawaan'),
                ),
              );
            }
          },
        ),
      ],
    );
  }

  // ==================== 10. TENTANG ====================

  Widget _buildAbout(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final platformName = Platform.isWindows
        ? 'Windows Desktop'
        : Platform.isAndroid
            ? 'Android'
            : Platform.operatingSystem;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
          child: Column(
            children: [
              Image.asset(
                AppConstants.appLogoAsset,
                width: 96,
                height: 96,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(height: 12),
              Text(
                AppConstants.appName,
                style: Theme.of(context)
                    .textTheme
                    .headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                'Stable v${AppConstants.appVersion} • $platformName',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
        const Divider(),
        ListTile(
          leading: _checkingAppUpdate
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_rounded),
          title: const Text('Periksa Pembaruan Aplikasi'),
          subtitle: Text(
            _checkingAppUpdate
                ? 'Memeriksa rilis terbaru...'
                : 'Cek versi baru Lxvoid Aksara secara manual',
          ),
          onTap: _checkingAppUpdate
              ? null
              : () async {
                  setState(() => _checkingAppUpdate = true);
                  try {
                    await checkAndPromptAppUpdate(context, ref, manual: true);
                  } finally {
                    if (mounted) {
                      setState(() => _checkingAppUpdate = false);
                    }
                  }
                },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.update_rounded),
          title: const Text('Cek Pembaruan Otomatis'),
          subtitle: const Text(
            'Tampilkan pemberitahuan saat versi aplikasi baru tersedia',
          ),
          value: settings.autoCheckAppUpdate,
          onChanged: (v) => notifier.updateSettings(
            (s) => s.copyWith(autoCheckAppUpdate: v),
          ),
        ),
        const Divider(),
        const ListTile(
          leading: Icon(Icons.layers_outlined),
          title: Text('Arsitektur'),
          subtitle: Text('Flutter + SQLite + Modular Extension Engine (Android & Windows)'),
        ),
        ListTile(
          leading: const Icon(Icons.keyboard_outlined),
          title: const Text('Shortcut Keyboard Reader (Windows)'),
          subtitle: const Text(
            'Panah / A-D: Halaman • W-S: Scroll • PageUp/Down: Chapter • Space/F: HUD • P: Auto-Scroll • +/-/0: Zoom • Esc: Keluar',
          ),
        ),
        ListTile(
          leading: const Icon(Icons.auto_awesome_outlined),
          title: const Text('Riwayat Perubahan'),
          subtitle: const Text('Yang baru di tiap versi'),
          onTap: () => showFullChangelog(context),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('Lisensi Open Source'),
          onTap: () {
            showLicensePage(
              context: context,
              applicationName: AppConstants.appName,
              applicationVersion: AppConstants.appVersion,
            );
          },
        ),
      ],
    );
  }

  // ==================== HELPERS ====================

  String _formatBgInterval(int hours) {
    if (hours <= 0) return 'Mati (hanya manual)';
    return 'Setiap $hours jam';
  }

  Widget _sectionHeader(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }

  void _invalidateAllData() {
    ref.invalidate(libraryProvider);
    ref.invalidate(categoriesProvider);
    ref.invalidate(updatesProvider);
    ref.invalidate(historyProvider);
    ref.invalidate(extensionReposProvider);
    ref.invalidate(installedExtensionsProvider);
    ref.invalidate(settingsProvider);
  }

  void _showChoiceDialog<T>({
    required BuildContext context,
    required String title,
    required List<T> options,
    required T current,
    required String Function(T) labelOf,
    required void Function(T) onSelected,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(title),
        children: options
            .map(
              (opt) => SimpleDialogOption(
                onPressed: () {
                  onSelected(opt);
                  Navigator.pop(ctx);
                },
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    current == opt
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: current == opt
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  title: Text(labelOf(opt)),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Future<bool> _verifyCurrentPinDialog(
    BuildContext context,
    String expectedHash,
  ) async {
    if (expectedHash.isEmpty) return true;
    final ctrl = TextEditingController();
    String? err;
    var busy = false;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          Future<void> submit() async {
            if (busy) return;
            final entered = ctrl.text.trim();
            setDlgState(() {
              busy = true;
              err = null;
            });
            final ok = await Isolate.run(
              () => Formatters.verifyPin(entered, expectedHash),
            );
            if (!ctx.mounted) return;
            if (ok) {
              Navigator.pop(ctx, true);
            } else {
              setDlgState(() {
                busy = false;
                err = 'PIN salah';
              });
            }
          }

          return AlertDialog(
            title: const Text('Verifikasi PIN Saat Ini'),
            content: TextField(
              controller: ctrl,
              enabled: !busy,
              obscureText: true,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Masukkan PIN lama',
                errorText: err,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: busy ? null : submit,
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Verifikasi'),
              ),
            ],
          );
        },
      ),
    );
    return result == true;
  }

  Future<void> _showSetPinDialog(
    BuildContext context,
    SettingsNotifier notifier,
  ) async {
    final pin1 = TextEditingController();
    final pin2 = TextEditingController();
    String? err;
    var busy = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: const Text('Atur PIN Kunci Aplikasi'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pin1,
                enabled: !busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'PIN Baru (minimal 4 angka)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pin2,
                enabled: !busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Konfirmasi PIN',
                  errorText: err,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final p1 = pin1.text.trim();
                      final p2 = pin2.text.trim();
                      if (p1.length < 4) {
                        setDlgState(() => err = 'PIN minimal 4 karakter');
                        return;
                      }
                      if (p1 != p2) {
                        setDlgState(() => err = 'Konfirmasi PIN tidak cocok');
                        return;
                      }
                      setDlgState(() {
                        busy = true;
                        err = null;
                      });
                      final hashed = await Isolate.run(
                        () => Formatters.hashPin(p1),
                      );
                      await notifier.updateSettings(
                        (s) => s.copyWith(
                          appLockEnabled: true,
                          appLockPinHash: hashed,
                        ),
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('PIN Kunci Aplikasi diaktifkan'),
                          ),
                        );
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddRepoDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tambah Repositori Extension'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Nama Repo (opsional)'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL index.json',
                hintText: 'https://raw.githubusercontent.com/.../index.json',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () async {
              final url = urlCtrl.text.trim();
              if (url.isEmpty) return;
              await ref
                  .read(extensionReposProvider.notifier)
                  .addRepo(nameCtrl.text.trim(), url);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Tambah'),
          ),
        ],
      ),
    );
  }

  void _showUserAgentDialog(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final ctrl = TextEditingController(text: settings.customUserAgent);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Custom User-Agent'),
        content: TextField(
          controller: ctrl,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'Kosongkan untuk memakai User-Agent bawaan',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              notifier.updateSettings((s) => s.copyWith(customUserAgent: ''));
              Navigator.pop(ctx);
            },
            child: const Text('Reset Default'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              notifier.updateSettings(
                (s) => s.copyWith(customUserAgent: ctrl.text.trim()),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }

  void _showSuwayomiUrlDialog(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    final ctrl = TextEditingController(text: settings.suwayomiServerUrl);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('URL Mihon / Suwayomi Engine'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Di Windows biarkan kosong (otomatis lokal http://127.0.0.1:4567).\n'
              'Di Android bisa diisi IP PC di Wi-Fi yang sama (mis. http://192.168.1.5:4567).',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:4567',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              notifier.updateSettings((s) => s.copyWith(suwayomiServerUrl: ''));
              Navigator.pop(ctx);
            },
            child: const Text('Reset Lokal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              notifier.updateSettings(
                (s) => s.copyWith(suwayomiServerUrl: ctrl.text.trim()),
              );
              ref.invalidate(availableRepoExtensionsProvider);
              Navigator.pop(ctx);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
  }
}
