import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../models/app_settings.dart';
import '../../providers/app_providers.dart';
import 'categories_screen.dart';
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
          constraints: const BoxConstraints(maxWidth: 780),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              // ==================== BRAND HEADER CARD ====================
              Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset(
                          AppConstants.appLogoAsset,
                          width: 58,
                          height: 58,
                          filterQuality: FilterQuality.medium,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    AppConstants.appName,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: cs.primaryContainer,
                                    borderRadius: BorderRadius.circular(10),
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
                            const SizedBox(height: 3),
                            Text(
                              'Pembaca Manga & Komik Ringan • Android & Windows',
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
              ),

              // ==================== PRIVASI CEPAT ====================
              Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: SwitchListTile(
                  secondary: const Icon(Icons.visibility_off_outlined),
                  title: const Text(
                    'Mode Incognito',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Hentikan pencatatan riwayat baca sementara',
                  ),
                  value: settings.incognitoMode,
                  onChanged: (v) {
                    ref
                        .read(settingsProvider.notifier)
                        .updateSettings((s) => s.copyWith(incognitoMode: v));
                  },
                ),
              ),

              // ==================== PUSTAKA & DATA ====================
              _sectionLabel(context, 'Pustaka & Data'),
              Card(
                margin: const EdgeInsets.only(bottom: 14),
                child: Column(
                  children: [
                    ListTile(
                      leading: Badge(
                        isLabelVisible: activeDownloads > 0,
                        label: Text('$activeDownloads'),
                        child: const Icon(Icons.download_outlined),
                      ),
                      title: const Text('Antrean Unduhan (Offline)'),
                      subtitle: Text(
                        activeDownloads > 0
                            ? '$activeDownloads chapter sedang diunduh'
                            : 'Kelola unduhan chapter offline',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DownloadQueueScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.insights_rounded),
                      title: const Text('Statistik'),
                      subtitle: const Text(
                        'Progres baca, status komik, unduhan & genre favorit',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const StatsScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.label_outline_rounded),
                      title: const Text('Kategori Library'),
                      subtitle: const Text('Tambah, ubah nama, atau hapus kategori'),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const CategoriesScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.backup_outlined),
                      title: const Text('Backup Library & Progress'),
                      subtitle: const Text(
                        'Ekspor ke file .json agar bisa dipindah antara Android ↔ Windows',
                      ),
                      onTap: () async {
                        try {
                          final path = await ref
                              .read(backupServiceProvider)
                              .exportBackupToFile();
                          if (!context.mounted) return;
                          if (path != null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Backup disimpan ke: $path'),
                              ),
                            );
                          }
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Gagal membuat backup: $e')),
                          );
                        }
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.restore_rounded),
                      title: const Text('Restore dari Backup (.json)'),
                      subtitle: const Text(
                        'Pulihkan koleksi, progress, repo & setting',
                      ),
                      onTap: () async {
                        try {
                          final ok = await ref
                              .read(backupServiceProvider)
                              .restoreBackupFromFile();
                          if (!context.mounted) return;
                          if (ok) {
                            ref.invalidate(libraryProvider);
                            ref.invalidate(categoriesProvider);
                            ref.invalidate(updatesProvider);
                            ref.invalidate(historyProvider);
                            ref.invalidate(extensionReposProvider);
                            ref.invalidate(installedExtensionsProvider);
                            ref.invalidate(settingsProvider);
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Backup berhasil dipulihkan!'),
                              ),
                            );
                          }
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Gagal memulihkan backup: $e'),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),

              // ==================== APLIKASI ====================
              _sectionLabel(context, 'Aplikasi'),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.settings_outlined),
                      title: const Text('Pengaturan'),
                      subtitle: const Text(
                        'Tema, Reader, DoH, Batas RAM Cache, Penyimpanan',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const SettingsScreen(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.keyboard_outlined),
                      title: const Text('Shortcut Keyboard (Windows)'),
                      subtitle: const Text(
                        'Daftar tombol cepat saat membaca di PC',
                      ),
                      onTap: () => _showShortcutsDialog(context),
                    ),
                    const Divider(height: 1, indent: 56),
                    ListTile(
                      leading: const Icon(Icons.info_outline_rounded),
                      title: const Text('Tentang ${AppConstants.appName}'),
                      onTap: () {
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
                          children: const [
                            Text(
                              'Pembaca manga & komik lintas platform (Android & Windows) ringan bagian dari ekosistem Lxvoid. '
                              'Mendukung sistem extension modular lintas platform, DNS over HTTPS (DoH), Local Source (.cbz/.zip/folder), offline downloads, dan manajemen RAM ketat.',
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 8),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
      ),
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
