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
import 'language_picker.dart';
import 'crash_log_screen.dart';
import 'storage_manager_screen.dart';
import 'secret_lab_screen.dart';
import 'settings_screen.dart';
import '../browse/widgets/extension_dialogs.dart';
import '../reader/chapter_part_slicer.dart';
import '../../core/l10n/app_language.dart';

class SettingsCategoryBody extends ConsumerStatefulWidget {
  const SettingsCategoryBody({
    super.key,
    required this.category,
    this.onLabHidden,
  });

  final SettingsCategory category;
  final VoidCallback? onLabHidden;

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
      SettingsCategory.lab => SecretLabSettingsBody(onHidden: widget.onLabHidden),
    };
  }

  // ==================== 1. TAMPILAN ====================

  Widget _buildAppearance(
    BuildContext context,
    AppSettings settings,
    SettingsNotifier notifier,
  ) {
    return ListView(
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Bahasa', 'Language')),
        ListTile(
          key: const ValueKey('settings-app-language'),
          leading: const Icon(Icons.translate_rounded),
          title: const Text('Bahasa / Language'),
          subtitle: Text(AppLanguage.fromCode(settings.appLanguage).nativeName),
          onTap: () => showAppLanguagePicker(context, ref),
        ),
        const Divider(),
        _sectionHeader(context, tr('Tema', 'Theme')),
        ListTile(
          leading: const Icon(Icons.brightness_6_outlined),
          title: Text(tr('Mode Tema', 'Theme mode')),
          subtitle: Text(settings.themeOption.label),
          onTap: () => _showChoiceDialog<AppThemeOption>(
            context: context,
            title: tr('Pilih Mode Tema', 'Choose theme mode'),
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
                tr('Warna Aksen', 'Accent color'),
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
        _sectionHeader(context, tr('Tanggal & Waktu', 'Date & time')),
        ListTile(
          leading: const Icon(Icons.calendar_today_outlined),
          title: Text(tr('Format Tanggal', 'Date format')),
          subtitle: Text(settings.dateFormatOption.label),
          onTap: () => _showChoiceDialog<DateFormatOption>(
            context: context,
            title: tr('Format Tanggal', 'Date format'),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Kategori', 'Categories')),
        ListTile(
          leading: const Icon(Icons.label_outline_rounded),
          title: Text(tr('Kelola Kategori', 'Manage categories')),
          subtitle: Text(tr('${categories.length} kategori tersedia', '${categories.length} categories')),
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
        _sectionHeader(context, tr('Tampilan & Urutan', 'Display & order')),
        ListTile(
          leading: const Icon(Icons.grid_view_outlined),
          title: Text(tr('Mode Tampilan Default', 'Default display mode')),
          subtitle: Text(settings.libraryDisplayMode.label),
          onTap: () => _showChoiceDialog<LibraryDisplayMode>(
            context: context,
            title: tr('Mode Tampilan Koleksi', 'Library display mode'),
            options: LibraryDisplayMode.values,
            current: settings.libraryDisplayMode,
            labelOf: (e) => e.label,
            onSelected: (opt) => notifier
                .updateSettings((s) => s.copyWith(libraryDisplayMode: opt)),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.sort_rounded),
          title: Text(tr('Urutan Default', 'Default sort')),
          subtitle: Text(
            '${settings.librarySortBy.label} (${settings.librarySortAscending ? tr('Menaik', 'Ascending') : tr('Menurun', 'Descending')})',
          ),
          onTap: () => _showChoiceDialog<LibrarySortBy>(
            context: context,
            title: tr('Urutan Default Koleksi', 'Default library sort'),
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
                  Text(tr('Jumlah Kolom Grid', 'Grid columns')),
                  Text(
                    settings.gridColumns == 0
                        ? tr('Otomatis', 'Automatic')
                        : tr('${settings.gridColumns} kolom', '${settings.gridColumns} columns'),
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
          title: Text(tr('Tampilkan Badge Unread & Unduhan', 'Show unread & download badges')),
          subtitle: Text(tr('Menampilkan jumlah chapter di sudut cover', 'Shows chapter counts on the cover corner')),
          value: settings.showLibraryBadges,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(showLibraryBadges: v)),
        ),
        const Divider(),
        _sectionHeader(context, tr('Pembaruan Global', 'Global update')),
        SwitchListTile(
          secondary: const Icon(Icons.filter_alt_outlined),
          title: Text(tr('Lewati Komik Berstatus Tamat', 'Skip completed comics')),
          subtitle: Text(
            tr('Hanya periksa chapter baru untuk komik yang masih berlangsung agar lebih cepat', 'Only check ongoing comics for new chapters, for speed'),
          ),
          value: settings.updateOnlyOngoing,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(updateOnlyOngoing: v)),
        ),
        if (Platform.isAndroid) ...[
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: Text(tr('Pembaruan Otomatis di Latar Belakang', 'Automatic background updates')),
            subtitle: Text(
              _formatBgInterval(settings.backgroundUpdateIntervalHours),
            ),
            onTap: () => _showChoiceDialog<int>(
              context: context,
              title: tr('Jadwal Cek Chapter Otomatis', 'Automatic chapter check schedule'),
              options: const [0, 6, 12, 24],
              current: settings.backgroundUpdateIntervalHours,
              labelOf: _formatBgInterval,
              onSelected: (hours) async {
                if (hours > 0) {
                  final granted = await AppUpdatePlatformService.instance
                      .requestNotificationPermission();
                  if (!granted && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          tr('Izin notifikasi belum aktif — aktifkan di Pengaturan HP agar notif chapter baru muncul.', 'Notification permission is off — enable it in phone settings to get new-chapter notifications.'),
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
                            ? tr('Pembaruan latar belakang dimatikan.', 'Background updates turned off.')
                            : tr('Jadwal cek chapter aktif (${_formatBgInterval(hours)}).', 'Chapter check scheduled (${_formatBgInterval(hours)}).'),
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
              title: Text(tr('Hanya Saat Terhubung Wi-Fi', 'Only on Wi-Fi')),
              subtitle: Text(tr('Hemat kuota seluler saat cek chapter otomatis', 'Save mobile data during automatic checks')),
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
              title: Text(tr('Hanya Saat Mengisi Daya', 'Only while charging')),
              subtitle: Text(tr('Hemat baterai saat HP tidak dicas', 'Save battery when not charging')),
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
            title: Text(tr('Tes Notifikasi Chapter', 'Test chapter notification')),
            subtitle: Text(tr('Kirim notifikasi contoh untuk memastikan izin aktif', 'Send a sample notification to check permission')),
            onTap: () async {
              final granted = await AppUpdatePlatformService.instance
                  .requestNotificationPermission();
              if (!granted) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr('Izin notifikasi ditolak. Aktifkan di Pengaturan Aplikasi Android.', 'Notification permission denied. Enable it in Android app settings.'),
                      ),
                    ),
                  );
                }
                return;
              }
              final ok = await AppUpdatePlatformService.instance
                  .showChapterUpdateNotification(
                newChapters: 2,
                titles: [tr('Contoh: Chapter baru siap dibaca', 'Sample: New chapter ready to read')],
                summary:
                    tr('Notifikasi Lxvoid Aksara aktif! Ketuk untuk membuka tab Updates.', 'Lxvoid Aksara notifications work! Tap to open the Updates tab.'),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? tr('Notifikasi tes dikirim — cek bilah notifikasi HP kamu.', 'Test notification sent — check your notification shade.')
                          : tr('Gagal menampilkan notifikasi.', 'Failed to show the notification.'),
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
          title: Text(tr('Perbarui Koleksi Sekarang', 'Update library now')),
          subtitle: Text(
            updateState.isRunning
                ? tr('Memeriksa ${updateState.current + 1}/${updateState.total}: ${updateState.currentTitle}', 'Checking ${updateState.current + 1}/${updateState.total}: ${updateState.currentTitle}')
                : tr('Cek chapter baru di semua komik Koleksi', 'Check all library comics for new chapters'),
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
                    tr('Pembaruan selesai: ${res.newChaptersFound} chapter baru ditemukan', 'Update done: ${res.newChaptersFound} new chapters found'),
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
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        32 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _readerGroupCard(
          context,
          icon: Icons.chrome_reader_mode_outlined,
          title: tr('Mode Baca & Tampilan', 'Reading mode & display'),
          subtitle:
              '${settings.defaultReaderMode.label} • ${settings.readerBgOption.label}',
          initiallyExpanded: true,
          children: [
            ListTile(
              leading: const Icon(Icons.chrome_reader_mode_outlined),
              title: Text(tr('Mode Baca Default', 'Default reading mode')),
              subtitle: Text(settings.defaultReaderMode.label),
              onTap: () => _showChoiceDialog<ReaderMode>(
                context: context,
                title: tr('Mode Baca Default', 'Default reading mode'),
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
              title: Text(tr('Warna Latar Reader', 'Reader background')),
              subtitle: Text(settings.readerBgOption.label),
              onTap: () => _showChoiceDialog<ReaderBgOption>(
                context: context,
                title: tr('Warna Latar Reader', 'Reader background'),
                options: ReaderBgOption.values,
                current: settings.readerBgOption,
                labelOf: (e) => e.label,
                onSelected: (opt) => notifier.updateSettings(
                  (s) => s.copyWith(readerBgOption: opt),
                ),
              ),
            ),
            if (Platform.isAndroid)
              ListTile(
                leading: const Icon(Icons.screen_rotation_outlined),
                title: Text(tr('Orientasi Layar Reader', 'Reader orientation')),
                subtitle: Text(settings.readerOrientation.label),
                onTap: () => _showChoiceDialog<ReaderOrientationOption>(
                  context: context,
                  title: tr('Orientasi Layar Reader', 'Reader orientation'),
                  options: ReaderOrientationOption.values,
                  current: settings.readerOrientation,
                  labelOf: (e) => e.label,
                  onSelected: (opt) => notifier.updateSettings(
                    (s) => s.copyWith(readerOrientation: opt),
                  ),
                ),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.numbers_rounded),
              title: Text(tr('Tampilkan Nomor Halaman', 'Show page number')),
              subtitle: Text(
                tr('Indikator kecil di bagian bawah saat membaca', 'Small indicator at the bottom while reading'),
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
                      Flexible(
                        child: Text(tr('Lebar Maksimal Webtoon (Desktop/Tablet)', 'Max webtoon width (desktop/tablet)')),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        settings.webtoonMaxWidthPx <= 0
                            ? tr('Penuh', 'Full')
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
          title: tr('Navigasi & Pramuatan', 'Navigation & preloading'),
          subtitle:
              '${settings.tapNavigationEnabled ? tr('Tap Zone aktif', 'Tap zones on') : tr('Tap Zone mati', 'Tap zones off')} • ${tr('Preload ${settings.preloadPagesAhead} hal', 'Preload ${settings.preloadPagesAhead} pages')}',
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.touch_app_outlined),
              title: Text(tr('Navigasi Tap Zone (Mode Halaman)', 'Tap zone navigation (page mode)')),
              subtitle: Text(
                tr('Ketuk sisi kiri/kanan layar untuk pindah halaman', 'Tap the left/right side to turn pages'),
              ),
              value: settings.tapNavigationEnabled,
              onChanged: (v) => notifier.updateSettings(
                (s) => s.copyWith(tapNavigationEnabled: v),
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.swap_horiz_rounded),
              title: Text(tr('Balik Arah Tap Kiri/Kanan', 'Invert left/right taps')),
              subtitle: Text(tr('Tukar fungsi area ketuk kiri dan kanan', 'Swap the left and right tap areas')),
              value: settings.invertTapNavigation,
              onChanged: settings.tapNavigationEnabled
                  ? (v) => notifier.updateSettings(
                        (s) => s.copyWith(invertTapNavigation: v),
                      )
                  : null,
            ),
            SwitchListTile(
              secondary: const Icon(Icons.unfold_more_rounded),
              title: Text(tr('Ketuk Atas/Bawah untuk Gulir (Webtoon)', 'Tap top/bottom to scroll (webtoon)')),
              subtitle: Text(
                tr(
                  'Ketuk bagian atas/bawah layar untuk menggulir otomatis tanpa menggeser jari',
                  'Tap the top or bottom of the screen to scroll smoothly without swiping',
                ),
              ),
              value: settings.webtoonTapScroll,
              onChanged: (v) => notifier.updateSettings(
                (s) => s.copyWith(webtoonTapScroll: v),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(tr('Pramuatan Halaman di Depan (Preload)', 'Pages to preload ahead')),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tr('${settings.preloadPagesAhead} halaman', '${settings.preloadPagesAhead} pages'),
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
                    label: tr('${settings.preloadPagesAhead} hal', '${settings.preloadPagesAhead} pg'),
                    onChanged: (v) => notifier.updateSettings(
                      (s) => s.copyWith(preloadPagesAhead: v.round()),
                    ),
                  ),
                  Text(
                    tr('Nilai lebih kecil (1–2) lebih hemat RAM & kuota.', 'Smaller values (1–2) save RAM & data.'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.view_agenda_outlined),
              title: Text(tr('Potong Chapter Panjang', 'Split long chapters')),
              subtitle: Text(
                '${ChapterPartSlicer.formatOptionLabel(settings.chapterSplitSize)} • ${tr('Hemat RAM & cegah HP panas pada komik ratusan halaman', 'Saves RAM & prevents overheating on 100+ page galleries')}',
              ),
              onTap: () => _showChoiceDialog<int>(
                context: context,
                title: tr('Potong Chapter Panjang per Bagian', 'Split long chapters per part'),
                options: ChapterPartSlicer.chunkSizeOptions,
                current: settings.chapterSplitSize,
                labelOf: ChapterPartSlicer.formatOptionLabel,
                onSelected: (size) => notifier.updateSettings(
                  (s) => s.copyWith(chapterSplitSize: size),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _readerGroupCard(
          context,
          icon: Icons.wb_twilight_rounded,
          title: tr('Transisi, Auto-Scroll & Filter Malam', 'Transitions, auto-scroll & night filter'),
          subtitle:
              tr('Auto-Scroll Kec. ${settings.autoScrollSpeed} • Redup ${settings.readerDimPercent}%', 'Auto-scroll speed ${settings.autoScrollSpeed} • Dim ${settings.readerDimPercent}%'),
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.auto_stories_outlined),
              title: Text(tr('Kartu Transisi Chapter', 'Chapter transition card')),
              subtitle: Text(
                tr('Tampilkan "Selesai Ch. X → Lanjut Ch. Y" di awal/akhir chapter', 'Show "Finished Ch. X → Next Ch. Y" at chapter start/end'),
              ),
              value: settings.showChapterTransition,
              onChanged: (v) => notifier.updateSettings(
                (s) => s.copyWith(showChapterTransition: v),
              ),
            ),
            _readerPercentSlider(
              context,
              title: tr('Kecepatan Auto-Scroll Webtoon', 'Webtoon auto-scroll speed'),
              valueLabel: tr('Kec. ${settings.autoScrollSpeed}', 'Speed ${settings.autoScrollSpeed}'),
              value: settings.autoScrollSpeed,
              min: 1,
              max: 10,
              onChanged: (v) => notifier
                  .updateSettings((s) => s.copyWith(autoScrollSpeed: v)),
            ),
            _readerPercentSlider(
              context,
              title: tr('Redup Malam (Dimmer)', 'Night dimmer'),
              valueLabel: '${settings.readerDimPercent}%',
              value: settings.readerDimPercent,
              min: 0,
              max: 80,
              onChanged: (v) => notifier
                  .updateSettings((s) => s.copyWith(readerDimPercent: v)),
            ),
            _readerPercentSlider(
              context,
              title: tr('Filter Warna Hangat (Blue-Light)', 'Warm color filter (blue light)'),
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
            title: tr('Kontrol Android', 'Android controls'),
            subtitle:
                '${settings.volumeKeyNavigation ? tr('Tombol Volume aktif', 'Volume keys on') : tr('Tombol Volume mati', 'Volume keys off')} • ${settings.immersiveReader ? tr('Immersive aktif', 'Immersive on') : tr('Immersive mati', 'Immersive off')}',
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.volume_up_outlined),
                title: Text(tr('Ganti Halaman dengan Tombol Volume', 'Turn pages with volume keys')),
                subtitle: Text(
                  tr('Volume bawah = berikutnya, atas = sebelumnya', 'Volume down = next, up = previous'),
                ),
                value: settings.volumeKeyNavigation,
                onChanged: (v) => notifier.updateSettings(
                  (s) => s.copyWith(volumeKeyNavigation: v),
                ),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.swap_vert_rounded),
                title: Text(tr('Balik Arah Tombol Volume', 'Invert volume keys')),
                value: settings.invertVolumeKeys,
                onChanged: settings.volumeKeyNavigation
                    ? (v) => notifier.updateSettings(
                          (s) => s.copyWith(invertVolumeKeys: v),
                        )
                    : null,
              ),
              SwitchListTile(
                secondary: const Icon(Icons.fullscreen_rounded),
                title: Text(tr('Layar Penuh (Immersive)', 'Full screen (immersive)')),
                subtitle: Text(
                  tr('Sembunyikan status bar & navigasi saat HUD reader disembunyikan', 'Hide status & navigation bars when the reader HUD is hidden'),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Antrean & Lokasi', 'Queue & location')),
        ListTile(
          leading: Badge(
            isLabelVisible: activeCount > 0,
            label: Text('$activeCount'),
            child: const Icon(Icons.downloading_rounded),
          ),
          title: Text(tr('Antrean Unduhan', 'Download queue')),
          subtitle: Text(
            activeCount > 0
                ? tr('$activeCount chapter sedang diproses', '$activeCount chapters in progress')
                : tr('Tidak ada unduhan aktif saat ini', 'No active downloads'),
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
          title: Text(tr('Folder Penyimpanan Unduhan Offline', 'Offline download folder')),
          subtitle: Text(
            settings.downloadPath.isEmpty
                ? 'Default (Documents/KomiFlow/downloads)'
                : settings.downloadPath,
          ),
          trailing: settings.downloadPath.isNotEmpty
              ? IconButton(
                  tooltip: tr('Reset ke Default', 'Reset to default'),
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(downloadPath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: tr('Pilih Folder Unduhan Offline', 'Choose offline download folder'),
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
          title: Text(tr('Ruang Terpakai Unduhan Offline', 'Offline download space used')),
          subtitle: Text(
            _downloadsBytes == null
                ? tr('Menghitung...', 'Calculating...')
                : Formatters.formatBytes(_downloadsBytes!),
          ),
        ),
        const Divider(),
        _sectionHeader(context, tr('Otomatisasi', 'Automation')),
        SwitchListTile(
          secondary: const Icon(Icons.auto_delete_outlined),
          title: Text(tr('Hapus Unduhan Setelah Selesai Dibaca', 'Delete downloads after reading')),
          subtitle: Text(
            tr('Otomatis menghapus file gambar chapter offline saat mencapai halaman terakhir', 'Automatically deletes offline chapter images when you reach the last page'),
          ),
          value: settings.autoDeleteReadDownloads,
          onChanged: (v) => notifier
              .updateSettings((s) => s.copyWith(autoDeleteReadDownloads: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.folder_zip_outlined),
          title: Text(tr('Simpan Unduhan sebagai .cbz', 'Save downloads as .cbz')),
          subtitle: Text(
            tr(
              'Kemas tiap chapter jadi satu file arsip (lebih rapi & mudah dipindah). Berlaku untuk unduhan berikutnya.',
              'Pack each chapter into one archive file (tidier & easier to move). Applies to future downloads.',
            ),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Sinkronisasi Lintas Perangkat (Android ↔ Windows)', 'Cross-device sync (Android ↔ Windows)')),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                tr(
                  'Arahkan ke folder bersama yang disinkronkan oleh Google Drive, OneDrive, atau Syncthing agar Koleksi, Kategori, Progres Baca, dan Repo Extension tetap sinkron antara Windows dan Android.',
                  'Point this to a shared folder synced by Google Drive, OneDrive or Syncthing so your Library, categories, reading progress and extension repos stay in sync between Windows and Android.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.cloud_sync_outlined),
          title: Text(tr('Folder Sinkronisasi Bersama', 'Shared sync folder')),
          subtitle: Text(
            hasSyncFolder
                ? settings.syncFolderPath
                : tr('Belum dipilih — ketuk untuk memilih folder', 'Not set — tap to choose a folder'),
          ),
          trailing: hasSyncFolder
              ? IconButton(
                  tooltip: tr('Hapus Folder Sync', 'Remove sync folder'),
                  icon: const Icon(Icons.close),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(syncFolderPath: '', autoSyncOnRead: false),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: tr('Pilih Folder Sinkronisasi (Drive / OneDrive / Syncthing)', 'Choose sync folder (Drive / OneDrive / Syncthing)'),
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
          title: Text(tr('Auto-Simpan Snapshot Saat Selesai Chapter', 'Auto-save snapshot after each chapter')),
          subtitle: Text(tr('Otomatis perbarui lxvoid_aksara_sync.json setelah membaca', 'Automatically update lxvoid_aksara_sync.json after reading')),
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
                            SnackBar(content: Text(tr('Snapshot disimpan: $out', 'Snapshot saved: $out'))),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(tr('Gagal ekspor sync: $e', 'Sync export failed: $e'))),
                          );
                        }
                      },
                icon: const Icon(Icons.upload_rounded, size: 18),
                label: Text(tr('Simpan Snapshot Sync', 'Save sync snapshot')),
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
                            SnackBar(
                              content: Text(tr('Data berhasil disinkronkan dari snapshot!', 'Data synced from snapshot!')),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(tr('Gagal memuat sync: $e', 'Failed to load sync: $e'))),
                          );
                        }
                      },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(tr('Muat Snapshot Sync', 'Load sync snapshot')),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Ekstensi & Repositori', 'Extensions & repositories')),
        ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: Text(tr('Repositori Ekstensi', 'Extension repositories')),
          subtitle: Text(
            tr('${repos.length} repositori • ${installed.length} ekstensi terpasang', '${repos.length} repositories • ${installed.length} extensions installed'),
          ),
          trailing: FilledButton.tonal(
            onPressed: () => _showAddRepoDialog(context),
            child: Text(tr('Tambah Repo', 'Add repo')),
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
                ? Chip(label: Text(tr('Bawaan', 'Built-in')))
                : IconButton(
                    tooltip: tr('Hapus Repo', 'Remove repo'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => ref
                        .read(extensionReposProvider.notifier)
                        .deleteRepo(repo.id),
                  ),
          ),
        ),
        const Divider(),
        _sectionHeader(context, tr('Konten & Pencarian', 'Content & search')),
        SwitchListTile(
          secondary: const Icon(Icons.shield_outlined),
          title: Text(tr('Tampilkan Ekstensi 18+ / NSFW di Repo', 'Show 18+ / NSFW extensions in repos')),
          subtitle: Text(tr('Menyembunyikan sumber dewasa secara default', 'Adult sources are hidden by default')),
          value: settings.showNsfwExtensions,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(showNsfwExtensions: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.bookmark_added_outlined),
          title: Text(tr('Tampilkan Badge "Di Koleksi" saat Jelajah', 'Show "In Library" badge while browsing')),
          subtitle: Text(tr('Tandai judul yang sudah ada di Koleksi', 'Mark titles already in your library')),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Pencadangan & Pemulihan', 'Backup & restore')),
        ListTile(
          leading: const Icon(Icons.backup_outlined),
          title: Text(tr('Buat Cadangan (Backup .json)', 'Create backup (.json)')),
          subtitle: Text(tr('Simpan Library, kategori, progres, riwayat & repo', 'Saves library, categories, progress, history & repos')),
          onTap: () async {
            try {
              final path =
                  await ref.read(backupServiceProvider).exportBackupToFile();
              if (!context.mounted || path == null) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Backup disimpan ke: $path', 'Backup saved to: $path'))),
              );
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Gagal membuat backup: $e', 'Backup failed: $e'))),
              );
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.restore_rounded),
          title: Text(tr('Pulihkan Cadangan (Restore .json)', 'Restore backup (.json)')),
          subtitle: Text(tr('Impor file backup dari Android maupun Windows', 'Import a backup file from Android or Windows')),
          onTap: () async {
            try {
              final ok = await ref
                  .read(backupServiceProvider)
                  .restoreBackupFromFile();
              if (!context.mounted || !ok) return;
              _invalidateAllData();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Backup berhasil dipulihkan!', 'Backup restored!'))),
              );
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(tr('Gagal memulihkan backup: $e', 'Restore failed: $e'))),
              );
            }
          },
        ),
        ListTile(
          key: const ValueKey('settings-import-tachibk-tile'),
          leading: const Icon(Icons.move_to_inbox_outlined),
          title: Text(tr('Impor Backup Mihon (.tachibk)', 'Import Mihon backup (.tachibk)')),
          subtitle: Text(
            tr(
              'Pindahkan koleksi, kategori & progres baca dari file .tachibk / .proto.gz',
              'Migrate library, categories & progress from a .tachibk / .proto.gz file',
            ),
          ),
          onTap: () async {
            try {
              final res = await ref
                  .read(backupServiceProvider)
                  .importMihonBackupFromFile();
              if (!context.mounted || res == null) return;
              _invalidateAllData();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    tr(
                      'Berhasil impor ${res.mangaCount} komik, ${res.chapterCount} chapter, ${res.categoryCount} kategori baru.',
                      'Imported ${res.mangaCount} comics, ${res.chapterCount} chapters, ${res.categoryCount} new categories.',
                    ),
                  ),
                ),
              );
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    tr('Gagal impor backup .tachibk: $e', 'Failed to import .tachibk: $e'),
                  ),
                ),
              );
            }
          },
        ),
        const Divider(),
        _sectionHeader(context, tr('Lokasi Penyimpanan', 'Storage location')),
        ListTile(
          leading: const Icon(Icons.folder_zip_outlined),
          title: Text(tr('Folder Local Source (.cbz / .zip / Folder)', 'Local source folder (.cbz / .zip / folder)')),
          subtitle: Text(
            settings.localSourcePath.isEmpty
                ? 'Default (Documents/KomiFlow/local)'
                : settings.localSourcePath,
          ),
          trailing: settings.localSourcePath.isNotEmpty
              ? IconButton(
                  tooltip: tr('Reset ke Default', 'Reset to default'),
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(localSourcePath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: tr('Pilih Folder Local Source Komik', 'Choose local comics folder'),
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
          title: Text(tr('Folder Unduhan Offline', 'Offline download folder')),
          subtitle: Text(
            settings.downloadPath.isEmpty
                ? 'Default (Documents/KomiFlow/downloads)'
                : settings.downloadPath,
          ),
          trailing: settings.downloadPath.isNotEmpty
              ? IconButton(
                  tooltip: tr('Reset ke Default', 'Reset to default'),
                  icon: const Icon(Icons.restore),
                  onPressed: () => notifier.updateSettings(
                    (s) => s.copyWith(downloadPath: ''),
                  ),
                )
              : null,
          onTap: () async {
            final uri = await FilePicker.pickDirectory(
              dialogTitle: tr('Pilih Folder Penyimpanan Unduhan Offline', 'Choose offline download folder'),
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
        _sectionHeader(context, tr('Cache & Pembersihan', 'Cache & cleanup')),
        ListTile(
          key: const ValueKey('settings-storage-manager-tile'),
          leading: const Icon(Icons.storage_outlined),
          title: Text(tr('Kelola Penyimpanan & Unduhan', 'Manage storage & downloads')),
          subtitle: Text(
            _downloadsBytes != null
                ? tr(
                    'Lihat ukuran per komik & hapus unduhan • Total: ${Formatters.formatBytes(_downloadsBytes!)}',
                    'Inspect per-comic size & remove downloads • Total: ${Formatters.formatBytes(_downloadsBytes!)}',
                  )
                : tr(
                    'Lihat ukuran unduhan per komik & bersihkan cache gambar',
                    'Inspect per-comic download size & clear image cache',
                  ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const StorageManagerScreen(),
              ),
            );
            _computeDownloadSize();
            if (mounted) setState(() {});
          },
        ),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: Text(tr('Bersihkan Cache Gambar (RAM & Disk)', 'Clear image cache (RAM & disk)')),
          subtitle: Text(
            tr(
                  'RAM gambar saat ini: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} gambar)',
                  'Image RAM now: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} images)',
                ) +
                (_downloadsBytes != null
                    ? tr(
                        ' • Unduhan: ${Formatters.formatBytes(_downloadsBytes!)}',
                        ' • Downloads: ${Formatters.formatBytes(_downloadsBytes!)}',
                      )
                    : ''),
          ),
          onTap: () async {
            await MemoryManager.clearAllCaches();
            if (!context.mounted) return;
            setState(() {});
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Cache gambar berhasil dibersihkan', 'Image cache cleared'))),
            );
          },
        ),
        ListTile(
          leading: Icon(
            Icons.delete_sweep_outlined,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(tr('Hapus Semua Riwayat Baca', 'Delete all reading history')),
          subtitle: Text(tr('Tidak menghapus koleksi Library atau status chapter', 'Does not remove your library or chapter status')),
          onTap: () async {
            await ref.read(databaseProvider).clearHistory();
            ref.invalidate(historyProvider);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Riwayat baca telah dibersihkan', 'Reading history cleared'))),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Kunci Aplikasi', 'App lock')),
        SwitchListTile(
          secondary: const Icon(Icons.lock_outline_rounded),
          title: Text(tr('Kunci Aplikasi dengan PIN', 'Lock app with a PIN')),
          subtitle: Text(
            settings.appLockEnabled && hasPin
                ? tr('Aktif — PIN diminta saat aplikasi dibuka kembali', 'On — PIN is asked when the app is reopened')
                : tr('Lindungi koleksi komikmu dengan PIN lokal', 'Protect your comics with a local PIN'),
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
            title: Text(tr('Ubah PIN Kunci Aplikasi', 'Change app lock PIN')),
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
        _sectionHeader(context, tr('Privasi Layar & Riwayat', 'Screen & history privacy')),
        SwitchListTile(
          secondary: const Icon(Icons.visibility_off_outlined),
          title: Text(tr('Mode Incognito', 'Incognito mode')),
          subtitle: Text(tr('Jeda pencatatan riwayat baca untuk sementara', 'Temporarily pause saving reading history')),
          value: settings.incognitoMode,
          onChanged: (v) =>
              notifier.updateSettings((s) => s.copyWith(incognitoMode: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.blur_on_rounded),
          title: Text(tr('Amankan Layar (FLAG_SECURE & Blur)', 'Secure screen (FLAG_SECURE & blur)')),
          subtitle: Text(
            tr('Cegah tangkapan layar di Android dan samarkan tampilan otomatis saat berpindah aplikasi', 'Block screenshots on Android and blur the app when switching apps'),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
      children: [
        _sectionHeader(context, tr('Jaringan', 'Network')),
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: const Text('DNS over HTTPS (DoH)'),
          subtitle: Text(
            tr('${settings.dohProvider.label} • Mengatasi pemblokiran DNS/sertifikat ISP', '${settings.dohProvider.label} • Bypasses ISP DNS/certificate blocking'),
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
          title: Text(tr('Bersihkan Cache DNS', 'Clear DNS cache')),
          subtitle: Text(tr('Muat ulang alamat IP terbaru dari server DoH', 'Reload the latest IP addresses from the DoH server')),
          onTap: () {
            DohService.instance.clearCache();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(tr('Cache DNS berhasil dibersihkan', 'DNS cache cleared'))),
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
                ? tr('Otomatis Lokal (${SuwayomiBridgeService.defaultLocalUrl})', 'Local automatic (${SuwayomiBridgeService.defaultLocalUrl})')
                : settings.suwayomiServerUrl,
          ),
          onTap: () => _showSuwayomiUrlDialog(context, settings, notifier),
        ),
        const Divider(),
        _sectionHeader(context, tr('Performa & Penghematan RAM', 'Performance & RAM saving')),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    tr('Batas Maksimal Cache Gambar di RAM', 'Max image cache in RAM'),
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
                tr(
                  'Terpakai sekarang: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} gambar)',
                  'In use now: ${MemoryManager.currentImageCacheMb.toStringAsFixed(1)} MB (${MemoryManager.currentCachedImageCount} images)',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.compress_rounded),
          title: Text(tr('Optimasi Decode Resolusi Gambar', 'Image decode optimisation')),
          subtitle: Text(
            tr('Sesuaikan decode gambar dengan lebar layar agar hemat RAM', 'Decode images at screen width to save RAM'),
          ),
          value: settings.downscaleReaderImages,
          onChanged: (v) => notifier
              .updateSettings((s) => s.copyWith(downscaleReaderImages: v)),
        ),
        const Divider(),
        _sectionHeader(context, tr('Diagnostik & Reset', 'Diagnostics & reset')),
        ListTile(
          key: const ValueKey('settings-crash-logs-tile'),
          leading: const Icon(Icons.bug_report_outlined),
          title: Text(tr('Log Crash & Diagnostik', 'Crash & diagnostic logs')),
          subtitle: Text(
            tr(
              'Lihat, salin, atau simpan catatan crash aplikasi & ekstensi',
              'View, copy, or save app & extension crash logs',
            ),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CrashLogScreen(),
              ),
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.analytics_outlined),
          title: Text(tr('Ringkasan Database SQLite', 'SQLite database summary')),
          subtitle: Text(
            tr('$libCount komik di Library • $extCount ekstensi • $histCount entri riwayat', '$libCount comics in library • $extCount extensions • $histCount history entries'),
          ),
        ),
        ListTile(
          leading: Icon(
            Icons.restart_alt_rounded,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(tr('Reset Semua Pengaturan ke Default', 'Reset all settings to default')),
          subtitle: Text(tr('Koleksi Library, chapter & riwayat tidak akan terhapus', 'Your library, chapters & history will not be deleted')),
          onTap: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(tr('Reset Pengaturan?', 'Reset settings?')),
                content: Text(
                  tr('Semua preferensi tampilan, pembaca, DoH, dan keamanan PIN akan dikembalikan ke bawaan.', 'All appearance, reader, DoH and PIN preferences will be reset to default.'),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text(tr('Batal', 'Cancel')),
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
                SnackBar(
                  content: Text(tr('Pengaturan dikembalikan ke bawaan', 'Settings reset to default')),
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
      padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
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
          title: Text(tr('Periksa Pembaruan Aplikasi', 'Check for app updates')),
          subtitle: Text(
            _checkingAppUpdate
                ? tr('Memeriksa rilis terbaru...', 'Checking latest release...')
                : tr('Cek versi baru Lxvoid Aksara secara manual', 'Manually check for a new Lxvoid Aksara version'),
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
          title: Text(tr('Cek Pembaruan Otomatis', 'Check for updates automatically')),
          subtitle: Text(
            tr('Tampilkan pemberitahuan saat versi aplikasi baru tersedia', 'Notify when a new app version is available'),
          ),
          value: settings.autoCheckAppUpdate,
          onChanged: (v) => notifier.updateSettings(
            (s) => s.copyWith(autoCheckAppUpdate: v),
          ),
        ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.layers_outlined),
          title: Text(tr('Arsitektur', 'Architecture')),
          subtitle: Text('Flutter + SQLite + Modular Extension Engine (Android & Windows)'),
        ),
        ListTile(
          leading: const Icon(Icons.keyboard_outlined),
          title: Text(tr('Shortcut Keyboard Reader (Windows)', 'Reader keyboard shortcuts (Windows)')),
          subtitle: Text(
            tr('Panah / A-D: Halaman • W-S: Scroll • PageUp/Down: Chapter • Space/F: HUD • P: Auto-Scroll • +/-/0: Zoom • Esc: Keluar', 'Arrows / A-D: page • W-S: scroll • PageUp/Down: chapter • Space/F: HUD • P: auto-scroll • +/-/0: zoom • Esc: exit'),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.auto_awesome_outlined),
          title: Text(tr('Riwayat Perubahan', 'Changelog')),
          subtitle: Text(tr('Yang baru di tiap versi', 'What is new in each version')),
          onTap: () => showFullChangelog(context),
        ),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: Text(tr('Lisensi Open Source', 'Open source licenses')),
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
    if (hours <= 0) return tr('Mati (hanya manual)', 'Off (manual only)');
    return tr('Setiap $hours jam', 'Every $hours hours');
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
                err = tr('PIN salah', 'Wrong PIN');
              });
            }
          }

          return AlertDialog(
            title: Text(tr('Verifikasi PIN Saat Ini', 'Verify current PIN')),
            content: TextField(
              controller: ctrl,
              enabled: !busy,
              obscureText: true,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tr('Masukkan PIN lama', 'Enter old PIN'),
                errorText: err,
              ),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: Text(tr('Batal', 'Cancel')),
              ),
              FilledButton(
                onPressed: busy ? null : submit,
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(tr('Verifikasi', 'Verify')),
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
          title: Text(tr('Atur PIN Kunci Aplikasi', 'Set app lock PIN')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pin1,
                enabled: !busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: tr('PIN Baru (minimal 4 angka)', 'New PIN (at least 4 digits)'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pin2,
                enabled: !busy,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: tr('Konfirmasi PIN', 'Confirm PIN'),
                  errorText: err,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: Text(tr('Batal', 'Cancel')),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final p1 = pin1.text.trim();
                      final p2 = pin2.text.trim();
                      if (p1.length < 4) {
                        setDlgState(() => err = tr('PIN minimal 4 karakter', 'PIN must be at least 4 characters'));
                        return;
                      }
                      if (p1 != p2) {
                        setDlgState(() => err = tr('Konfirmasi PIN tidak cocok', 'PINs do not match'));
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
                          SnackBar(
                            content: Text(tr('PIN Kunci Aplikasi diaktifkan', 'App lock PIN enabled')),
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
                  : Text(tr('Simpan', 'Save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddRepoDialog(BuildContext context) async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => const AddRepoDialog(),
    );
    if (added == true && context.mounted) {
      showAppSnackBar(
        context,
        tr('Repositori ditambahkan', 'Repository added'),
      );
    }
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
          decoration: InputDecoration(
            hintText: tr('Kosongkan untuk memakai User-Agent bawaan', 'Leave empty to use the default User-Agent'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              notifier.updateSettings((s) => s.copyWith(customUserAgent: ''));
              Navigator.pop(ctx);
            },
            child: Text(tr('Reset Default', 'Reset default')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              notifier.updateSettings(
                (s) => s.copyWith(customUserAgent: ctrl.text.trim()),
              );
              Navigator.pop(ctx);
            },
            child: Text(tr('Simpan', 'Save')),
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
        title: Text(tr('URL Mihon / Suwayomi Engine', 'Mihon / Suwayomi engine URL')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr(
                'Di Windows biarkan kosong (otomatis lokal http://127.0.0.1:4567).\nDi Android bisa diisi IP PC di Wi-Fi yang sama (mis. http://192.168.1.5:4567).',
                'On Windows leave empty (local http://127.0.0.1:4567 automatically).\nOn Android you can enter the PC IP on the same Wi-Fi (e.g. http://192.168.1.5:4567).',
              ),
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
            child: Text(tr('Reset Lokal', 'Reset to local')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () {
              notifier.updateSettings(
                (s) => s.copyWith(suwayomiServerUrl: ctrl.text.trim()),
              );
              ref.invalidate(availableRepoExtensionsProvider);
              Navigator.pop(ctx);
            },
            child: Text(tr('Simpan', 'Save')),
          ),
        ],
      ),
    );
  }
}
