import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/changelog.dart';
import '../../core/constants.dart';
import '../../models/app_settings.dart';
import '../../providers/app_providers.dart';
import '../../core/l10n/app_language.dart';

/// The last version released before "Yang Baru" existed.
const String kVersionBeforeWhatsNew = '1.0.0';

/// Shows "Yang Baru" once after the app was updated, then remembers the
/// current version. A fresh install only records the version.
Future<void> showWhatsNewIfUpdated(BuildContext context, WidgetRef ref) async {
  final AppSettings settings;
  try {
    settings = await ref.read(settingsProvider.future);
  } catch (_) {
    return;
  }
  const current = AppConstants.appVersion;
  if (settings.lastSeenAppVersion == current) return;

  var lastSeen = settings.lastSeenAppVersion;
  if (lastSeen.isEmpty) {
    // 1.0.0 did not record this yet: an existing database means an update
    // from 1.0.0, an empty one means a fresh install (show nothing).
    final existing = await ref
        .read(databaseProvider)
        .hasExistingUserData()
        .catchError((_) => false);
    lastSeen = existing ? kVersionBeforeWhatsNew : '';
  }

  final entries = changelogSince(lastSeen, current);
  await ref
      .read(settingsProvider.notifier)
      .updateSettings((s) => s.copyWith(lastSeenAppVersion: current));
  if (entries.isEmpty || !context.mounted) return;

  await showChangelogDialog(
    context,
    entries: entries,
    title: tr('Yang Baru di v$current', 'What is new in v$current'),
  );
}

/// Full history from About, always with version headers.
Future<void> showFullChangelog(BuildContext context) =>
    showChangelogDialog(context, showVersionHeaders: true);

/// Full release history, newest first.
Future<void> showChangelogDialog(
  BuildContext context, {
  List<ChangelogEntry> entries = kChangelog,
  String? title,
  bool? showVersionHeaders,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(
        Icons.auto_awesome_rounded,
        color: Theme.of(ctx).colorScheme.primary,
        size: 30,
      ),
      title: Text(title ?? tr('Riwayat Perubahan', 'Changelog')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final e in entries)
                _EntryView(
                  entry: e,
                  showHeader: showVersionHeaders ?? entries.length > 1,
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(tr('Mengerti', 'Got it')),
        ),
      ],
    ),
  );
}

class _EntryView extends StatelessWidget {
  const _EntryView({required this.entry, required this.showHeader});

  final ChangelogEntry entry;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'v${entry.version} · ${entry.date}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          for (final section in entry.localizedSections.entries) ...[
            Text(
              section.key,
              style: theme.textTheme.labelLarge?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            for (final item in section.value)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  '),
                    Expanded(
                      child: Text(item, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}
