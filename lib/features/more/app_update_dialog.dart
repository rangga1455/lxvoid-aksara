import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/constants.dart';
import '../../core/utils/formatters.dart';
import '../../models/app_settings.dart';
import '../../providers/app_providers.dart';
import '../../services/app_update_platform_service.dart';
import '../../services/app_update_service.dart';

/// Checks GitHub Releases for a newer Lxvoid Aksara version and opens the
/// Material 3 update dialog when available.
///
/// When [manual] is `false` (startup check), errors, 404 (unpublished repo),
/// up-to-date status, and user-skipped versions stay completely silent.
Future<void> checkAndPromptAppUpdate(
  BuildContext context,
  WidgetRef ref, {
  bool manual = false,
}) async {
  final settings = ref.read(settingsProvider).value ?? const AppSettings();
  final result = await AppUpdateService.instance.checkForUpdate();
  if (!context.mounted) return;

  switch (result.status) {
    case AppUpdateCheckStatus.updateAvailable:
      final release = result.release;
      if (release == null) return;
      if (!manual &&
          settings.skippedAppVersion.isNotEmpty &&
          AppUpdateService.normalizeVersion(settings.skippedAppVersion) ==
              release.version) {
        return;
      }
      await showAppUpdateDialog(
        context,
        ref,
        currentVersion: result.currentVersion,
        release: release,
      );
      return;

    case AppUpdateCheckStatus.upToDate:
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${AppConstants.appName} v${result.currentVersion} sudah versi terbaru.',
            ),
          ),
        );
      }
      return;

    case AppUpdateCheckStatus.noPublicReleaseYet:
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Belum ada rilis publik baru (terpasang v${result.currentVersion}).',
            ),
          ),
        );
      }
      return;

    case AppUpdateCheckStatus.error:
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Gagal memeriksa pembaruan. Periksa koneksi internet lalu coba lagi.',
            ),
          ),
        );
      }
      return;
  }
}

Future<void> showAppUpdateDialog(
  BuildContext context,
  WidgetRef ref, {
  required String currentVersion,
  required AppReleaseInfo release,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _AppUpdateDialog(
      currentVersion: currentVersion,
      release: release,
      onSkipVersion: () {
        ref
            .read(settingsProvider.notifier)
            .updateSettings((s) => s.copyWith(skippedAppVersion: release.version));
      },
    ),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.currentVersion,
    required this.release,
    required this.onSkipVersion,
  });

  final String currentVersion;
  final AppReleaseInfo release;
  final VoidCallback onSkipVersion;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _downloading = false;
  int _received = 0;
  int _total = 0;
  String? _statusNote;
  String? _errorText;
  File? _downloadedApk;
  CancelToken? _cancelToken;

  @override
  void dispose() {
    _cancelToken?.cancel('dialog closed');
    super.dispose();
  }

  Future<void> _downloadAndInstall() async {
    final apk = widget.release.preferredApk;
    if (!Platform.isAndroid || apk == null) {
      final uri = Uri.tryParse(widget.release.htmlUrl);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }

    // If already downloaded (e.g. user just granted unknown-sources permission),
    // trigger installer directly without re-downloading.
    final cached = _downloadedApk;
    if (cached != null && await cached.exists()) {
      await _triggerInstall(cached);
      return;
    }

    final token = CancelToken();
    setState(() {
      _downloading = true;
      _received = 0;
      _total = apk.sizeBytes;
      _errorText = null;
      _statusNote = 'Mengunduh ${apk.name}...';
      _cancelToken = token;
    });

    try {
      final file = await AppUpdateService.instance.downloadApk(
        apk,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadedApk = file;
        _statusNote = 'Unduhan selesai. Membuka installer Android...';
      });
      await _triggerInstall(file);
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e)) {
        setState(() {
          _downloading = false;
          _statusNote = 'Unduhan dibatalkan.';
        });
      } else {
        setState(() {
          _downloading = false;
          _errorText = 'Gagal mengunduh APK. Periksa koneksi lalu coba lagi.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _errorText = 'Gagal menyiapkan pembaruan: $e';
      });
    }
  }

  Future<void> _triggerInstall(File apkFile) async {
    final res = await AppUpdatePlatformService.instance.installApk(apkFile.path);
    if (!mounted) return;
    switch (res.status) {
      case ApkInstallStatus.launched:
        Navigator.of(context).pop();
        return;
      case ApkInstallStatus.needsPermission:
        setState(() {
          _statusNote = res.message;
          _errorText = null;
        });
        return;
      case ApkInstallStatus.unsupported:
      case ApkInstallStatus.error:
        setState(() {
          _errorText = res.message;
        });
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final apk = widget.release.preferredApk;
    final canDirectInstall = Platform.isAndroid && apk != null;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;

    return AlertDialog(
      icon: Icon(Icons.system_update_rounded, color: cs.primary, size: 32),
      title: const Text('Pembaruan Tersedia'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      'v${widget.currentVersion} → v${widget.release.version}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (apk != null && apk.sizeBytes > 0)
                    Text(
                      Formatters.formatBytes(apk.sizeBytes),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                    ),
                ],
              ),
              if (widget.release.changelog.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Catatan Rilis',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                Material(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      widget.release.changelog,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
              if (_downloading) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 6),
                Text(
                  _total > 0
                      ? '${Formatters.formatBytes(_received)} / ${Formatters.formatBytes(_total)}'
                      : 'Mengunduh...',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ],
              if (_statusNote != null && !_downloading) ...[
                const SizedBox(height: 10),
                Text(
                  _statusNote!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.primary,
                      ),
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.error,
                      ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_downloading)
          TextButton(
            onPressed: () => _cancelToken?.cancel('user cancelled'),
            child: const Text('Batalkan'),
          )
        else ...[
          TextButton(
            onPressed: () {
              widget.onSkipVersion();
              Navigator.of(context).pop();
            },
            child: const Text('Lewati'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Nanti'),
          ),
          FilledButton.icon(
            onPressed: _downloadAndInstall,
            icon: Icon(
              canDirectInstall
                  ? Icons.download_rounded
                  : Icons.open_in_new_rounded,
              size: 18,
            ),
            label: Text(
              _downloadedApk != null
                  ? 'Pasang Sekarang'
                  : canDirectInstall
                      ? 'Unduh & Pasang'
                      : 'Buka Rilis',
            ),
          ),
        ],
      ],
    );
  }
}
