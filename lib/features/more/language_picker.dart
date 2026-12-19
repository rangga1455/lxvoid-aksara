import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_language.dart';
import '../../providers/app_providers.dart';

/// Lets the user switch the app language. The choice is saved in settings and
/// the whole app is rebuilt in the new language right away.
Future<void> showAppLanguagePicker(BuildContext context, WidgetRef ref) async {
  final current = AppLanguage.fromCode(
    ref.read(settingsProvider).value?.appLanguage,
  );
  final picked = await showDialog<AppLanguage>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Bahasa / Language'),
      children: [
        for (final lang in AppLanguage.values)
          ListTile(
            title: Text(lang.nativeName),
            trailing: lang == current
                ? Icon(
                    Icons.check_rounded,
                    color: Theme.of(ctx).colorScheme.primary,
                  )
                : null,
            onTap: () => Navigator.of(ctx).pop(lang),
          ),
      ],
    ),
  );
  if (picked == null || picked == current) return;
  await ref
      .read(settingsProvider.notifier)
      .updateSettings((s) => s.copyWith(appLanguage: picked.code));
}
