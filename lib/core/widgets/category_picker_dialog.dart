import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/category.dart';
import '../../providers/app_providers.dart';
import '../l10n/app_language.dart';

/// Shows a reusable category selection dialog that also lets the user create a
/// new category/collection inline without leaving the current screen.
///
/// Newly created categories are immediately persisted via [categoriesProvider]
/// and automatically checked in the dialog.
Future<Set<int>?> showCategoryPickerDialog(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required List<MangaCategory> initialCategories,
  required Set<int> initialSelectedIds,
  bool fallbackToDefaultWhenEmpty = true,
  String? helperNote,
}) {
  return showDialog<Set<int>>(
    context: context,
    builder: (_) => _InlineCreateCategoryPickerDialog(
      ref: ref,
      title: title,
      initialCategories: initialCategories,
      initialSelectedIds: initialSelectedIds,
      fallbackToDefaultWhenEmpty: fallbackToDefaultWhenEmpty,
      helperNote: helperNote,
    ),
  );
}

class _InlineCreateCategoryPickerDialog extends StatefulWidget {
  const _InlineCreateCategoryPickerDialog({
    required this.ref,
    required this.title,
    required this.initialCategories,
    required this.initialSelectedIds,
    required this.fallbackToDefaultWhenEmpty,
    this.helperNote,
  });

  final WidgetRef ref;
  final String title;
  final List<MangaCategory> initialCategories;
  final Set<int> initialSelectedIds;
  final bool fallbackToDefaultWhenEmpty;
  final String? helperNote;

  @override
  State<_InlineCreateCategoryPickerDialog> createState() =>
      _InlineCreateCategoryPickerDialogState();
}

class _InlineCreateCategoryPickerDialogState
    extends State<_InlineCreateCategoryPickerDialog> {
  late List<MangaCategory> _categories;
  late final Set<int> _selected;
  final TextEditingController _newNameCtrl = TextEditingController();
  bool _creating = false;
  bool _savingNew = false;
  String? _createError;

  @override
  void initState() {
    super.initState();
    _categories = List<MangaCategory>.of(widget.initialCategories);
    _selected = Set<int>.of(widget.initialSelectedIds);
  }

  @override
  void dispose() {
    _newNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitNewCategory() async {
    if (_savingNew) return;
    final trimmed = _newNameCtrl.text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _createError = tr(
          'Nama kategori tidak boleh kosong',
          'Category name cannot be empty',
        );
      });
      return;
    }

    final lower = trimmed.toLowerCase();
    final duplicate = _categories.any(
      (c) =>
          c.name.trim().toLowerCase() == lower ||
          c.displayName.trim().toLowerCase() == lower,
    );
    if (duplicate) {
      setState(() {
        _createError = tr(
          'Kategori "$trimmed" sudah ada',
          'Category "$trimmed" already exists',
        );
      });
      return;
    }

    setState(() {
      _savingNew = true;
      _createError = null;
    });
    try {
      final newId = await widget.ref
          .read(categoriesProvider.notifier)
          .addCategory(trimmed);
      final latest = await widget.ref.read(databaseProvider).getCategories();
      if (!mounted) return;
      setState(() {
        _categories = latest;
        _selected.add(newId);
        _newNameCtrl.clear();
        _creating = false;
        _savingNew = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _savingNew = false;
        _createError = tr(
          'Gagal membuat kategori baru',
          'Failed to create category',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final cat in _categories)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(cat.displayName),
                  value: _selected.contains(cat.id),
                  onChanged: (v) {
                    setState(() {
                      if (v == true) {
                        _selected.add(cat.id);
                      } else {
                        _selected.remove(cat.id);
                      }
                    });
                  },
                ),
              const SizedBox(height: 6),
              if (!_creating)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('category-picker-new-button'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () {
                      setState(() {
                        _creating = true;
                        _createError = null;
                      });
                    },
                    icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: Text(
                      tr('Buat kategori baru', 'Create new category'),
                    ),
                  ),
                )
              else
                Material(
                  color: cs.surfaceContainerHigh.withValues(alpha: 0.7),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: cs.primary.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextField(
                          key: const ValueKey('category-picker-new-input'),
                          controller: _newNameCtrl,
                          autofocus: true,
                          enabled: !_savingNew,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _submitNewCategory(),
                          onChanged: (_) {
                            if (_createError != null) {
                              setState(() => _createError = null);
                            }
                          },
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: tr(
                              'Nama koleksi / kategori baru…',
                              'New collection / category name…',
                            ),
                            errorText: _createError,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: _savingNew
                                  ? null
                                  : () {
                                      setState(() {
                                        _creating = false;
                                        _createError = null;
                                        _newNameCtrl.clear();
                                      });
                                    },
                              child: Text(tr('Batal', 'Cancel')),
                            ),
                            const SizedBox(width: 6),
                            FilledButton.tonalIcon(
                              key: const ValueKey('category-picker-new-submit'),
                              onPressed: _savingNew ? null : _submitNewCategory,
                              icon: _savingNew
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.add_rounded, size: 17),
                              label: Text(tr('Tambah', 'Add')),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (widget.helperNote != null) ...[
                const SizedBox(height: 6),
                Text(
                  widget.helperNote!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          key: const ValueKey('category-picker-save-button'),
          onPressed: () {
            final result = _selected.isEmpty && widget.fallbackToDefaultWhenEmpty
                ? <int>{1}
                : Set<int>.of(_selected);
            Navigator.pop(context, result);
          },
          child: Text(tr('Simpan', 'Save')),
        ),
      ],
    );
  }
}
