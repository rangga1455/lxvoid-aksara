import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../core/l10n/app_language.dart';
import '../../core/utils/crash_logger.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/empty_state.dart';

class CrashLogScreen extends StatefulWidget {
  const CrashLogScreen({super.key, this.logsLoader});

  final Future<String> Function()? logsLoader;

  @override
  State<CrashLogScreen> createState() => _CrashLogScreenState();
}

class _CrashLogScreenState extends State<CrashLogScreen> {
  String _logs = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final raw = await (widget.logsLoader != null
        ? widget.logsLoader!()
        : CrashLogger.instance.readAllLogs());
    if (!mounted) return;
    setState(() {
      _logs = raw;
      _loading = false;
    });
  }

  Future<void> _copyReport() async {
    final report = await CrashLogger.instance.buildFullReport();
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tr('Log diagnostik disalin ke clipboard', 'Diagnostic log copied to clipboard'),
        ),
      ),
    );
  }

  Future<void> _exportReport() async {
    try {
      final report = await CrashLogger.instance.buildFullReport();
      final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final saved = await FilePicker.saveFile(
        dialogTitle: tr('Simpan Log Crash', 'Save crash log'),
        fileName: 'lxvoid_aksara_crash_log_$ts.txt',
        bytes: Uint8List.fromList(utf8.encode(report)),
        mimeType: 'text/plain',
      );
      if (!mounted || saved == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Log disimpan ke file', 'Log saved to file')),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Gagal menyimpan log: $e', 'Failed to save log: $e')),
        ),
      );
    }
  }

  Future<void> _clearLogs() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Hapus Log Crash?', 'Clear crash logs?')),
        content: Text(
          tr(
            'Semua catatan error dan crash yang tersimpan di perangkat ini akan dihapus.',
            'All error and crash records stored on this device will be deleted.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('Hapus', 'Delete')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await CrashLogger.instance.clearLogs();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Log crash telah dibersihkan', 'Crash logs cleared')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final logBytes = utf8.encode(_logs).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Log Crash & Diagnostik', 'Crash & diagnostic logs')),
        actions: [
          IconButton(
            tooltip: tr('Muat ulang', 'Reload'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? LoadingStateView(
              message: tr('Membaca catatan log...', 'Reading log records...'),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                14,
                12,
                14,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                Material(
                  color: cs.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.bug_report_outlined, color: cs.primary),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${AppConstants.appName} v${AppConstants.appVersion}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            Text(
                              Formatters.formatBytes(logBytes),
                              style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'OS: ${Platform.operatingSystem} • ${Platform.operatingSystemVersion}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              key: const ValueKey('crash-log-copy-btn'),
                              onPressed: _copyReport,
                              icon: const Icon(Icons.copy_rounded, size: 17),
                              label: Text(tr('Salin Log', 'Copy log')),
                            ),
                            OutlinedButton.icon(
                              key: const ValueKey('crash-log-export-btn'),
                              onPressed: _exportReport,
                              icon: const Icon(Icons.save_alt_rounded, size: 17),
                              label: Text(tr('Simpan .txt', 'Save .txt')),
                            ),
                            if (_logs.isNotEmpty)
                              TextButton.icon(
                                key: const ValueKey('crash-log-clear-btn'),
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.error,
                                ),
                                onPressed: _clearLogs,
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 17,
                                ),
                                label: Text(tr('Hapus', 'Clear')),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                if (_logs.isEmpty)
                  EmptyStateView(
                    icon: Icons.check_circle_outline_rounded,
                    title: tr('Belum ada log crash', 'No crash logs yet'),
                    message: tr(
                      'Jika terjadi error atau crash pada aplikasi maupun ekstensi, catatan teknisnya akan otomatis tersimpan di sini.',
                      'If an app or extension error or crash occurs, technical details will be saved here automatically.',
                    ),
                  )
                else
                  Material(
                    color: cs.surfaceContainerLowest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: SelectableText(
                        _logs,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11.5,
                          height: 1.4,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
