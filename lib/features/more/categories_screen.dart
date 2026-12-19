import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/category.dart';
import '../../providers/app_providers.dart';
import '../../core/l10n/app_language.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(categoriesProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Kategori Library', 'Library categories')),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showNameDialog(context, ref),
        icon: const Icon(Icons.add),
        label: Text(tr('Kategori Baru', 'New category')),
      ),
      body: categoriesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text('Error: $err')),
        data: (categories) => ListView.separated(
          padding: const EdgeInsets.only(bottom: 88),
          itemCount: categories.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final cat = categories[index];
            return ListTile(
              leading: const Icon(Icons.label_outline_rounded),
              title: Text(cat.name),
              subtitle: cat.isDefault ? Text(tr('Kategori bawaan', 'Default category')) : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: tr('Ubah Nama', 'Rename'),
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () => _showNameDialog(context, ref, existing: cat),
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

  void _showNameDialog(
    BuildContext context,
    WidgetRef ref, {
    MangaCategory? existing,
  }) {
    final ctrl = TextEditingController(text: existing?.name ?? '');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? tr('Kategori Baru', 'New category') : tr('Ubah Nama Kategori', 'Rename category')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tr('Nama Kategori', 'Category name'),
            hintText: tr('Contoh: Manhwa Action', 'Example: Action manhwa'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              try {
                if (existing == null) {
                  await ref.read(categoriesProvider.notifier).addCategory(name);
                } else {
                  await ref
                      .read(categoriesProvider.notifier)
                      .renameCategory(existing.id, name);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (!ctx.mounted) return;
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text(tr('Gagal menyimpan kategori: $e', 'Failed to save category: $e'))),
                );
              }
            },
            child: Text(tr('Simpan', 'Save')),
          ),
        ],
      ),
    );
  }
}
