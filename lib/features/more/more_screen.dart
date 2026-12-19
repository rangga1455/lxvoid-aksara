import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/utils/friendly_error.dart';
import '../../models/app_settings.dart';
import '../../providers/app_providers.dart';
import 'app_update_dialog.dart';
import 'categories_screen.dart';
import 'changelog_dialog.dart';
import 'download_queue_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final downloadState = ref.watch(downloadQueueProvider).value;
    final activeDownloads = downloadState?.activeCount ?? 0;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('More'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.only(bottom: 28),
            children: [
              // ==================== COMPACT BRAND HEADER ====================
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.asset(
                        AppConstants.appLogoAsset,
                        width: 44,
                        height: 44,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  AppConstants.appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w800),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'v${AppConstants.appVersion}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: cs.onPrimaryContainer,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Pembaca manga & komik ringan',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),

              // ==================== QUICK TOGGLE ====================
              SwitchListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                secondary: Icon(
                  Icons.visibility_off_outlined,
                  color: settings.incognitoMode ? cs.primary : cs.onSurfaceVariant,
                ),
                title: const Text('Mode Incognito'),
                subtitle: const Text(
                  'Jeda pencatatan riwayat baca sementara',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                value: settings.incognitoMode,
                onChanged: (v) {
                  ref
                      .read(settingsProvider.notifier)
                      .updateSettings((s) => s.copyWith(incognitoMode: v));
                },
              ),
              const Divider(height: 1),

              // ==================== PRIMARY MENU LIST ====================
              _menuTile(
                context,
                icon: Badge(
                  isLabelVisible: activeDownloads > 0,
                  label: Text('$activeDownloads'),
                  child: const Icon(Icons.download_outlined),
                ),
                title: 'Antrean Unduhan',
                subtitle: activeDownloads > 0
                    ? '$activeDownloads chapter sedang diunduh'
                    : 'Kelola unduhan offline',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const DownloadQueueScreen(),
                  ),
                ),
              ),
              _menuTile(
                context,
                icon: const Icon(Icons.label_outline_rounded),
                title: 'Kategori',
                subtitle: 'Atur kategori koleksi Library',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CategoriesScreen(),
                  ),
                ),
              ),
              _menuTile(
                context,
                icon: const Icon(Icons.insights_rounded),
                title: 'Statistik',
                subtitle: 'Ringkasan progres baca & genre favorit',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const StatsScreen(),
                  ),
                ),
              ),
              _menuTile(
                context,
                icon: const Icon(Icons.backup_outlined),
                title: 'Data & Backup',
                subtitle: 'Cadangkan atau pulihkan koleksi (.json)',
                onTap: () => _showDataBackupSheet(context, ref),
              ),
              const Divider(height: 1, indent: 56),
              _menuTile(
                context,
                icon: const Icon(Icons.settings_outlined),
                title: 'Pengaturan',
                subtitle: 'Tampilan, pembaca, jaringan & keamanan',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SettingsScreen(),
                  ),
                ),
              ),
              if (Platform.isWindows)
                _menuTile(
                  context,
                  icon: const Icon(Icons.keyboard_outlined),
                  title: 'Shortcut Keyboard',
                  subtitle: 'Daftar tombol cepat pembaca di Windows',
                  onTap: () => _showShortcutsDialog(context),
                ),
              _menuTile(
                context,
                icon: const Icon(Icons.info_outline_rounded),
                title: 'Tentang',
                subtitle: '${AppConstants.appName} v${AppConstants.appVersion}',
                onTap: () => _showAboutApp(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuTile(
    BuildContext context, {
    required Widget icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: IconTheme.merge(
        data: IconThemeData(color: cs.onSurfaceVariant, size: 24),
        child: icon,
      ),
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: cs.onSurfaceVariant),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: 20,
        color: cs.onSurfaceVariant.withValues(alpha: 0.7),
      ),
      onTap: onTap,
    );
  }

  void _showDataBackupSheet(BuildContext context, WidgetRef ref) {
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Data & Backup',
                style: Theme.of(sheetCtx)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Buat Cadangan (.json)'),
              subtitle: const Text(
                'Ekspor Library, progres, riwayat & repo',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                try {
                  final path = await ref
                      .read(backupServiceProvider)
                      .exportBackupToFile();
                  if (path != null) {
                    messenger.showSnackBar(
                      SnackBar(content: Text('Backup disimpan ke: $path')),
                    );
                  }
                } catch (e) {
                  final info = FriendlyError.describe(e);
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text('Gagal membuat backup: ${info.title}'),
                      persist: false,
                      showCloseIcon: true,
                      action: SnackBarAction(
                        label: 'Lihat detail',
                        onPressed: () => FriendlyError.showDetailDialog(
                          context,
                          title: 'Detail Error Backup',
                          technicalDetail: info.technicalDetail,
                        ),
                      ),
                    ),
                  );
                }
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: const Icon(Icons.restore_rounded),
              title: const Text('Pulihkan dari Backup (.json)'),
              subtitle: const Text(
                'Muat koleksi & pengaturan dari file cadangan',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () async {
                Navigator.pop(sheetCtx);
                try {
                  final ok = await ref
                      .read(backupServiceProvider)
                      .restoreBackupFromFile();
                  if (ok) {
                    ref.invalidate(libraryProvider);
                    ref.invalidate(categoriesProvider);
                    ref.invalidate(updatesProvider);
                    ref.invalidate(historyProvider);
                    ref.invalidate(extensionReposProvider);
                    ref.invalidate(installedExtensionsProvider);
                    ref.invalidate(settingsProvider);
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Backup berhasil dipulihkan!'),
                      ),
                    );
                  }
                } catch (e) {
                  final info = FriendlyError.describe(e);
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text('Gagal memulihkan backup: ${info.title}'),
                      persist: false,
                      showCloseIcon: true,
                      action: SnackBarAction(
                        label: 'Lihat detail',
                        onPressed: () => FriendlyError.showDetailDialog(
                          context,
                          title: 'Detail Error Restore',
                          technicalDetail: info.technicalDetail,
                        ),
                      ),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _showAboutApp(BuildContext context, WidgetRef ref) {
    showAboutDialog(
      context: context,
      applicationName: AppConstants.appName,
      applicationVersion: AppConstants.appVersion,
      applicationIcon: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.asset(
          AppConstants.appLogoAsset,
          width: 48,
          height: 48,
          filterQuality: FilterQuality.medium,
        ),
      ),
      children: [
        const Text(
          'Pembaca manga & komik lintas platform (Android & Windows) ringan bagian dari ekosistem Lxvoid. '
          'Mendukung sistem extension modular lintas platform, DNS over HTTPS (DoH), Local Source (.cbz/.zip/folder), offline downloads, dan manajemen RAM ketat.',
        ),
        const SizedBox(height: 14),
        FilledButton.tonalIcon(
          onPressed: () {
            Navigator.of(context).pop();
            checkAndPromptAppUpdate(context, ref, manual: true);
          },
          icon: const Icon(Icons.system_update_rounded, size: 18),
          label: const Text('Periksa Pembaruan'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            Navigator.of(context).pop();
            showFullChangelog(context);
          },
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: const Text('Riwayat Perubahan'),
        ),
      ],
    );
  }

  void _showShortcutsDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Shortcut Keyboard Reader'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• Panah Kiri / Kanan atau A / D : Pindah halaman'),
            SizedBox(height: 6),
            Text('• Panah Atas / Bawah atau W / S : Scroll Webtoon'),
            SizedBox(height: 6),
            Text('• PageUp / PageDown : Chapter sebelumnya / berikutnya'),
            SizedBox(height: 6),
            Text('• Space / H / F : Tampilkan atau sembunyikan HUD'),
            SizedBox(height: 6),
            Text('• P : Mulai / jeda Auto-Scroll Webtoon'),
            SizedBox(height: 6),
            Text('• + / - / 0 : Perbesar / perkecil / reset zoom Webtoon'),
            SizedBox(height: 6),
            Text('• Scroll Mouse : Gulir atau ganti halaman'),
            SizedBox(height: 6),
            Text('• Esc : Keluar dari Reader'),
          ],
        ),
        actions: [
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }
}
