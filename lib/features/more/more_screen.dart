import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../models/app_settings.dart';
import '../../providers/app_providers.dart';
import 'app_update_dialog.dart';
import 'changelog_dialog.dart';
import 'language_picker.dart';
import 'download_queue_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';
import '../../core/l10n/app_language.dart';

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
        title: Text(tr('Lainnya', 'More')),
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
                            tr('Pembaca manga & komik ringan', 'Lightweight manga & comic reader'),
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
                title: Text(tr('Mode Incognito', 'Incognito mode')),
                subtitle: Text(
                  tr('Jeda pencatatan riwayat baca sementara', 'Pause saving reading history'),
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
                title: tr('Antrean Unduhan', 'Download queue'),
                subtitle: activeDownloads > 0
                    ? tr('$activeDownloads chapter sedang diunduh', '$activeDownloads chapters downloading')
                    : tr('Kelola unduhan offline', 'Manage offline downloads'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const DownloadQueueScreen(),
                  ),
                ),
              ),
              _menuTile(
                context,
                icon: const Icon(Icons.insights_rounded),
                title: tr('Statistik', 'Statistics'),
                subtitle: tr('Ringkasan progres baca & genre favorit', 'Reading progress & favourite genres'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const StatsScreen(),
                  ),
                ),
              ),
              _menuTile(
                context,
                icon: const Icon(Icons.translate_rounded),
                title: 'Bahasa / Language',
                subtitle: AppLanguage.fromCode(settings.appLanguage).nativeName,
                onTap: () => showAppLanguagePicker(context, ref),
              ),
              const Divider(height: 1, indent: 56),
              _menuTile(
                context,
                icon: const Icon(Icons.settings_outlined),
                title: tr('Pengaturan', 'Settings'),
                subtitle: tr('Tampilan, pembaca, jaringan & keamanan', 'Appearance, reader, network & security'),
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
                  title: tr('Shortcut Keyboard', 'Keyboard shortcuts'),
                  subtitle: tr('Daftar tombol cepat pembaca di Windows', 'Reader hotkeys on Windows'),
                  onTap: () => _showShortcutsDialog(context),
                ),
              _menuTile(
                context,
                icon: const Icon(Icons.info_outline_rounded),
                title: tr('Tentang', 'About'),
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
        Text(
          tr(
            'Pembaca manga & komik lintas platform (Android & Windows) yang ringan, bagian dari ekosistem Lxvoid. Mendukung extension modular, DNS over HTTPS (DoH), Local Source (.cbz/.zip/folder), unduhan offline, dan manajemen RAM ketat.',
            'A lightweight cross-platform (Android & Windows) manga & comic reader, part of the Lxvoid ecosystem. Supports modular extensions, DNS over HTTPS (DoH), Local Source (.cbz/.zip/folder), offline downloads and strict RAM management.',
          ),
        ),
        const SizedBox(height: 14),
        FilledButton.tonalIcon(
          onPressed: () {
            Navigator.of(context).pop();
            checkAndPromptAppUpdate(context, ref, manual: true);
          },
          icon: const Icon(Icons.system_update_rounded, size: 18),
          label: Text(tr('Periksa Pembaruan', 'Check for updates')),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            Navigator.of(context).pop();
            showFullChangelog(context);
          },
          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
          label: Text(tr('Riwayat Perubahan', 'Changelog')),
        ),
      ],
    );
  }

  void _showShortcutsDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Shortcut Keyboard Reader', 'Reader keyboard shortcuts')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('• Panah Kiri / Kanan atau A / D : Pindah halaman', '• Left / Right arrow or A / D : Turn page')),
            SizedBox(height: 6),
            Text(tr('• Panah Atas / Bawah atau W / S : Scroll Webtoon', '• Up / Down arrow or W / S : Scroll webtoon')),
            SizedBox(height: 6),
            Text(tr('• PageUp / PageDown : Chapter sebelumnya / berikutnya', '• PageUp / PageDown : Previous / next chapter')),
            SizedBox(height: 6),
            Text(tr('• Space / H / F : Tampilkan atau sembunyikan HUD', '• Space / H / F : Show or hide HUD')),
            SizedBox(height: 6),
            Text(tr('• P : Mulai / jeda Auto-Scroll Webtoon', '• P : Start / pause webtoon auto-scroll')),
            SizedBox(height: 6),
            Text(tr('• + / - / 0 : Perbesar / perkecil / reset zoom Webtoon', '• + / - / 0 : Zoom in / out / reset webtoon')),
            SizedBox(height: 6),
            Text(tr('• Scroll Mouse : Gulir atau ganti halaman', '• Mouse wheel : Scroll or turn page')),
            SizedBox(height: 6),
            Text(tr('• Esc : Keluar dari Reader', '• Esc : Exit reader')),
          ],
        ),
        actions: [
          FilledButton.tonal(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Tutup', 'Close')),
          ),
        ],
      ),
    );
  }
}
