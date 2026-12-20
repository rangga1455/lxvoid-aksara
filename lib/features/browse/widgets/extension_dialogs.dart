import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/utils/language_catalog.dart';
import '../../../extensions/extension_manager.dart';
import '../../../models/extension_models.dart';
import '../../../providers/app_providers.dart';
import '../../../core/l10n/app_language.dart';

/// Represents a group of installed extension entries sharing one package
/// (e.g. a multi-language Mihon extension collapsed into a single row).
class InstalledExtensionGroup {
  const InstalledExtensionGroup({
    required this.groupKey,
    required this.entries,
  });

  final String groupKey;
  final List<InstalledExtension> entries;

  InstalledExtension get primary => entries.first;
  bool get isMultiLanguage => entries.length > 1;
  bool get anyEnabled => entries.any((e) => e.isEnabled);
  int get enabledCount => entries.where((e) => e.isEnabled).length;
  bool get isNsfw => entries.any((e) => e.nsfw);
  String get version => primary.version;
  String get repoUrl => primary.repoUrl;
  String get iconUrl => primary.iconUrl;
  String get lang => isMultiLanguage ? 'all' : primary.lang;

  String get displayName {
    final savedPkgTitle =
        (primary.manifest.config['pkgDisplayName'] ?? '').toString().trim();
    if (savedPkgTitle.isNotEmpty) return savedPkgTitle;
    if (!isMultiLanguage) return primary.name;
    // Strip trailing language suffix like "Hitomi (ALL)" -> "Hitomi"
    return primary.name
        .replaceFirst(RegExp(r'\s*\([A-Za-z0-9_-]{2,8}\)$'), '')
        .trim();
  }
}

String _formatRepoInputError(Object error) {
  if (error is FormatException) {
    return error.message;
  }
  return error
      .toString()
      .replaceFirst('SecurityException: ', '')
      .replaceFirst('Exception: ', '')
      .trim();
}

/// Dialog for adding/removing extension repositories (Mihon `.pb`/`.json`,
/// Mangayomi JS `index.json`, or Lxvoid JSON).
class ManageReposDialog extends ConsumerStatefulWidget {
  const ManageReposDialog({super.key});

  @override
  ConsumerState<ManageReposDialog> createState() => _ManageReposDialogState();
}

class _ManageReposDialogState extends ConsumerState<ManageReposDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  bool _submitting = false;
  String? _errorText;
  String? _successText;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final rawUrl = _urlCtrl.text.trim();
    if (rawUrl.isEmpty) {
      setState(() {
        _errorText = tr(
          'Masukkan URL repositori terlebih dahulu.',
          'Enter a repository URL first.',
        );
        _successText = null;
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
      _successText = null;
    });

    try {
      await ref
          .read(extensionReposProvider.notifier)
          .addRepo(_nameCtrl.text.trim(), rawUrl);
      if (!mounted) return;
      _nameCtrl.clear();
      _urlCtrl.clear();
      setState(() {
        _submitting = false;
        _successText = tr(
          'Repositori ditambahkan. Memuat daftar ekstensi…',
          'Repository added. Loading extensions…',
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = _formatRepoInputError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final repos = ref.watch(extensionReposProvider).value ?? const [];
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Text(
        tr('Kelola Extension Repositories', 'Manage extension repositories'),
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Mendukung URL index.pb, index.json, index.min.json, serta tautan mihon:// atau tachiyomi://.',
                  'Supports index.pb, index.json, index.min.json URLs, as well as mihon:// or tachiyomi:// links.',
                ),
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('manage-repos-url-field'),
                controller: _urlCtrl,
                enabled: !_submitting,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                onChanged: (_) {
                  if (_errorText != null || _successText != null) {
                    setState(() {
                      _errorText = null;
                      _successText = null;
                    });
                  }
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tr(
                    'URL Repo (index.pb / index.json)',
                    'Repo URL (index.pb / index.json)',
                  ),
                  hintText:
                      'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
                  errorText: _errorText,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('manage-repos-name-field'),
                controller: _nameCtrl,
                enabled: !_submitting,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tr('Nama Repo (opsional)', 'Repo name (optional)'),
                  hintText: tr(
                    'Contoh: Keiyoushi / Yūzōnō / FelipeGFA',
                    'Example: Keiyoushi / Yūzōnō / FelipeGFA',
                  ),
                ),
              ),
              if (_successText != null) ...[
                const SizedBox(height: 10),
                Material(
                  color: cs.primaryContainer.withValues(alpha: 0.45),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _successText!,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const Divider(height: 22),
              Text(
                tr(
                  'Repo Terdaftar (${repos.length})',
                  'Added repos (${repos.length})',
                ),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              ...repos.map(
                (r) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    r.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    r.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: r.isBuiltin
                      ? Chip(label: Text(tr('Bawaan', 'Built-in')))
                      : IconButton(
                          tooltip: tr('Hapus Repo', 'Remove repo'),
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: _submitting
                              ? null
                              : () async {
                                  try {
                                    await ref
                                        .read(extensionReposProvider.notifier)
                                        .deleteRepo(r.id);
                                  } catch (e) {
                                    if (!mounted) return;
                                    setState(
                                      () =>
                                          _errorText = _formatRepoInputError(e),
                                    );
                                  }
                                },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: Text(tr('Tutup', 'Close')),
        ),
        FilledButton.icon(
          key: const ValueKey('manage-repos-submit-button'),
          icon: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add_rounded, size: 18),
          label: Text(tr('Tambah Repo', 'Add repo')),
          onPressed: _submitting ? null : _submit,
        ),
      ],
    );
  }
}

/// Focused single-purpose dialog for adding one repository (used from
/// Settings → Browse where the repository list is already shown underneath).
/// Pops with `true` when a repository was added.
class AddRepoDialog extends ConsumerStatefulWidget {
  const AddRepoDialog({super.key});

  @override
  ConsumerState<AddRepoDialog> createState() => _AddRepoDialogState();
}

class _AddRepoDialogState extends ConsumerState<AddRepoDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  bool _submitting = false;
  String? _errorText;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final rawUrl = _urlCtrl.text.trim();
    if (rawUrl.isEmpty) {
      setState(() {
        _errorText = tr(
          'Masukkan URL repositori terlebih dahulu.',
          'Enter a repository URL first.',
        );
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    try {
      await ref
          .read(extensionReposProvider.notifier)
          .addRepo(_nameCtrl.text.trim(), rawUrl);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = _formatRepoInputError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        tr('Tambah Repositori Extension', 'Add extension repository'),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'Mendukung URL index.pb, index.json, index.min.json, serta tautan mihon:// atau tachiyomi://.',
                  'Supports index.pb, index.json, index.min.json URLs, as well as mihon:// or tachiyomi:// links.',
                ),
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const ValueKey('add-repo-url-field'),
                controller: _urlCtrl,
                enabled: !_submitting,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() => _errorText = null);
                  }
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tr(
                    'URL Repo (index.pb / index.json)',
                    'Repo URL (index.pb / index.json)',
                  ),
                  hintText:
                      'https://github.com/keiyoushi/extensions/raw/repo/index.pb',
                  errorText: _errorText,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('add-repo-name-field'),
                controller: _nameCtrl,
                enabled: !_submitting,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: tr('Nama Repo (opsional)', 'Repo name (optional)'),
                  hintText: tr(
                    'Contoh: Keiyoushi / Yūzōnō / FelipeGFA',
                    'Example: Keiyoushi / Yūzōnō / FelipeGFA',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context, false),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          key: const ValueKey('add-repo-submit-button'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(tr('Tambah', 'Add')),
        ),
      ],
    );
  }
}

/// Dialog for toggling individual languages inside a multi-language extension
/// package or uninstalling the whole package in one click.
class PackageLanguagesDialog extends ConsumerStatefulWidget {
  const PackageLanguagesDialog({super.key, required this.group});

  final InstalledExtensionGroup group;

  @override
  ConsumerState<PackageLanguagesDialog> createState() =>
      _PackageLanguagesDialogState();
}

class _PackageLanguagesDialogState
    extends ConsumerState<PackageLanguagesDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  late Map<String, bool> _states;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _states = {
      for (final e in widget.group.entries) e.id: e.isEnabled,
    };
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = widget.group.entries.where((e) {
      if (q.isEmpty) return true;
      return e.lang.toLowerCase().contains(q) ||
          LanguageCatalog.displayName(e.lang).toLowerCase().contains(q) ||
          e.name.toLowerCase().contains(q);
    }).toList();
    final activeCount = _states.values.where((v) => v).length;

    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('Bahasa • ${widget.group.displayName}', 'Languages • ${widget.group.displayName}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tr('$activeCount dari ${widget.group.entries.length} bahasa aktif di tab Sumber', '$activeCount of ${widget.group.entries.length} languages active in Sources'),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Tutup', 'Close'),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _searchCtrl,
                decoration: InputDecoration(
                  hintText: tr('Cari bahasa...', 'Search languages...'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  ActionChip(
                    label: Text(tr('Hanya ID & EN', 'Only ID & EN'),
                        style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = const {'id', 'en'}
                              .contains(LanguageCatalog.normalize(e.lang));
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: Text(tr('Aktifkan Semua', 'Enable all'),
                        style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = true;
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    label: Text(tr('Matikan Semua', 'Disable all'),
                        style: TextStyle(fontSize: 12)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        for (final e in widget.group.entries) {
                          _states[e.id] = false;
                        }
                      });
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
                itemBuilder: (context, index) {
                  final ext = filtered[index];
                  final enabled = _states[ext.id] ?? false;
                  return SwitchListTile(
                    dense: true,
                    value: enabled,
                    title: Text(
                      LanguageCatalog.displayName(ext.lang),
                      style: TextStyle(
                        fontWeight:
                            enabled ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                    subtitle: Text(
                      LanguageCatalog.shortCode(ext.lang),
                      style:
                          TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                    onChanged: (v) => setState(() => _states[ext.id] = v),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Material(
              color: cs.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: cs.error),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(tr('Hapus Paket', 'Remove package')),
                      onPressed: () async {
                        await ref
                            .read(installedExtensionsProvider.notifier)
                            .uninstall(widget.group.primary.id);
                        if (!context.mounted) return;
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content:
                                Text(tr('${widget.group.displayName} dihapus', '${widget.group.displayName} removed')),
                          ),
                        );
                      },
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('Batal', 'Cancel')),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () async {
                        await ref
                            .read(installedExtensionsProvider.notifier)
                            .setMultipleEnabled(_states);
                        if (!context.mounted) return;
                        Navigator.pop(context);
                      },
                      child: Text(tr('Simpan', 'Save')),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact bottom sheet bundling language filter, 18+ toggle, repo picker,
/// repo manager, and local file import for narrow screens.
class ExtensionsFilterSheet extends ConsumerStatefulWidget {
  const ExtensionsFilterSheet({
    super.key,
    required this.repos,
    required this.fetchedByUrl,
    required this.selectedRepoUrl,
    required this.repoAllKey,
    required this.repoLocalKey,
    required this.hasLocalImports,
    required this.localImportCount,
    required this.enabledLanguages,
    required this.languageCounts,
    required this.onSelectRepo,
    required this.onOpenLanguagePicker,
    required this.onManageRepos,
    required this.onImportFile,
  });

  final List<ExtensionRepo> repos;
  final Map<String, RepoFetchResult> fetchedByUrl;
  final String selectedRepoUrl;
  final String repoAllKey;
  final String repoLocalKey;
  final bool hasLocalImports;
  final int localImportCount;
  final List<String> enabledLanguages;
  final Map<String, int> languageCounts;
  final ValueChanged<String> onSelectRepo;
  final VoidCallback onOpenLanguagePicker;
  final VoidCallback onManageRepos;
  final VoidCallback onImportFile;

  @override
  ConsumerState<ExtensionsFilterSheet> createState() =>
      _ExtensionsFilterSheetState();
}

class _ExtensionsFilterSheetState extends ConsumerState<ExtensionsFilterSheet> {
  late String _selectedRepo = widget.selectedRepoUrl;

  IconData _repoIcon(ExtensionRepo repo) {
    if (repo.isBuiltin) return Icons.verified_outlined;
    if (ExtensionManager.isMihonRepoUrl(repo.url)) {
      return Icons.hub_outlined;
    }
    return Icons.javascript_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value;
    final showNsfw = settings?.showNsfwExtensions ?? true;
    final enabledLangs =
        settings?.enabledExtensionLanguages ?? widget.enabledLanguages;
    final cs = Theme.of(context).colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  tr('Filter & Repositori', 'Filter & repositories'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                if (enabledLangs.isNotEmpty ||
                    _selectedRepo != widget.repoAllKey)
                  TextButton(
                    onPressed: () {
                      setState(() => _selectedRepo = widget.repoAllKey);
                      widget.onSelectRepo(widget.repoAllKey);
                      ref.read(settingsProvider.notifier).updateSettings(
                            (s) =>
                                s.copyWith(enabledExtensionLanguages: const []),
                          );
                    },
                    child: const Text('Reset'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.translate_rounded),
              title: Text(tr('Bahasa Extension', 'Extension languages')),
              subtitle: Text(
                enabledLangs.isEmpty
                    ? tr('Semua Bahasa', 'All languages')
                    : LanguageCatalog.summaryLabel(enabledLangs),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(context);
                widget.onOpenLanguagePicker();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(
                Icons.shield_outlined,
                color: showNsfw ? cs.error : cs.onSurfaceVariant,
              ),
              title: Text(tr('Tampilkan Konten 18+', 'Show 18+ content')),
              subtitle: Text(
                tr('Sertakan ekstensi dewasa dari repositori', 'Include adult extensions from repositories'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              value: showNsfw,
              onChanged: (v) {
                ref
                    .read(settingsProvider.notifier)
                    .updateSettings((s) => s.copyWith(showNsfwExtensions: v));
              },
            ),
            const Divider(height: 20),
            Text(
              tr('Repositori', 'Repositories'),
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  avatar: const Icon(Icons.layers_outlined, size: 16),
                  label: Text(tr('Semua Repo', 'All repos')),
                  selected: _selectedRepo == widget.repoAllKey,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) {
                    setState(() => _selectedRepo = widget.repoAllKey);
                    widget.onSelectRepo(widget.repoAllKey);
                  },
                ),
                for (final repo in widget.repos)
                  ChoiceChip(
                    avatar: Icon(_repoIcon(repo), size: 16),
                    label: Text(
                      () {
                        final count =
                            widget.fetchedByUrl[repo.url]?.extensions.length;
                        return count != null
                            ? '${repo.shortDisplayName} (${LanguageCatalog.formatCount(count)})'
                            : repo.shortDisplayName;
                      }(),
                    ),
                    selected: _selectedRepo == repo.url,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _selectedRepo = repo.url);
                      widget.onSelectRepo(repo.url);
                    },
                  ),
                if (widget.hasLocalImports)
                  ChoiceChip(
                    avatar: const Icon(Icons.folder_open_outlined, size: 16),
                    label: Text(tr('Impor Lokal (${widget.localImportCount})', 'Local import (${widget.localImportCount})')),
                    selected: _selectedRepo == widget.repoLocalKey,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _selectedRepo = widget.repoLocalKey);
                      widget.onSelectRepo(widget.repoLocalKey);
                    },
                  ),
              ],
            ),
            const Divider(height: 24),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onManageRepos();
                    },
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: Text(tr('Kelola Repo', 'Manage repos')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onImportFile();
                    },
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: Text(tr('Impor File', 'Import file')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
