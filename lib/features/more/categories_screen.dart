import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_language.dart';
import '../../core/widgets/empty_state.dart';
import '../../models/category.dart';
import '../../providers/app_providers.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(categoriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Kategori Koleksi', 'Library categories')),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showNameDialog(context),
        icon: const Icon(Icons.add),
        label: Text(tr('Kategori Baru', 'New category')),
      ),
      body: categoriesAsync.when(
        loading: () => LoadingStateView(
          message: tr('Memuat kategori...', 'Loading categories...'),
        ),
        error: (err, _) => ErrorStateView(
          error: err,
          onRetry: () => ref.invalidate(categoriesProvider),
        ),
        data: (categories) => ListView.separated(
          padding: EdgeInsets.only(
            bottom: 88 + MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: categories.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final cat = categories[index];
            return ListTile(
              leading: const Icon(Icons.label_outline_rounded),
              title: Text(cat.displayName),
              subtitle: cat.isDefault
                  ? Text(tr('Kategori bawaan', 'Default category'))
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: tr('Ubah Nama', 'Rename'),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _showNameDialog(context, existing: cat),
                  ),
                  if (!cat.isDefault)
                    IconButton(
                      tooltip: tr('Hapus Kategori', 'Delete category'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await ref
                            .read(categoriesProvider.notifier)
                            .deleteCategory(cat.id);
                      },
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _showNameDialog(BuildContext context, {MangaCategory? existing}) {
    showDialog<void>(
      context: context,
      builder: (_) => _CategoryNameDialog(existing: existing),
    );
  }
}

class _CategoryNameDialog extends ConsumerStatefulWidget {
  const _CategoryNameDialog({this.existing});

  final MangaCategory? existing;

  @override
  ConsumerState<_CategoryNameDialog> createState() =>
      _CategoryNameDialogState();
}

class _CategoryNameDialogState extends ConsumerState<_CategoryNameDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.existing?.displayName ?? '',
  );
  bool _saving = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _ctrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      final existing = widget.existing;
      if (existing == null) {
        await ref.read(categoriesProvider.notifier).addCategory(name);
      } else {
        await ref
            .read(categoriesProvider.notifier)
            .renameCategory(existing.id, name);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Gagal menyimpan kategori: $e', 'Failed to save category: $e'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isNew = widget.existing == null;
    return AlertDialog(
      title: Text(
        isNew
            ? tr('Kategori Baru', 'New category')
            : tr('Ubah Nama Kategori', 'Rename category'),
      ),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        enabled: !_saving,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: tr('Nama Kategori', 'Category name'),
          hintText: tr('Contoh: Manhwa Action', 'Example: Action manhwa'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(tr('Simpan', 'Save')),
        ),
      ],
    );
  }
}
