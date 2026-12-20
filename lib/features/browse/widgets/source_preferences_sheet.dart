import 'package:material_ui/material_ui.dart';

import '../../../models/source_preference.dart';
import '../../../services/suwayomi_bridge_service.dart';
import '../../../core/l10n/app_language.dart';

typedef FetchSourcePreferencesFn = Future<List<SourcePreference>> Function(
  String sourceId,
);

typedef UpdateSourcePreferenceFn = Future<List<SourcePreference>> Function({
  required String sourceId,
  required SourcePreference preference,
  required Object value,
});

/// Opens the per-extension settings (Mihon `ConfigurableSource` preferences)
/// for a Suwayomi-backed or Native Android Mihon source, e.g. to switch
/// mirror/domain or image quality.
Future<void> showSourcePreferencesSheet(
  BuildContext context, {
  required String sourceId,
  required String sourceName,
  SuwayomiBridgeService? bridge,
  FetchSourcePreferencesFn? fetchPreferences,
  UpdateSourcePreferenceFn? updatePreference,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scrollCtrl) => SourcePreferencesPanel(
        sourceId: sourceId,
        sourceName: sourceName,
        bridge: bridge ?? SuwayomiBridgeService.instance,
        fetchPreferences: fetchPreferences,
        updatePreference: updatePreference,
        scrollController: scrollCtrl,
      ),
    ),
  );
}

class SourcePreferencesPanel extends StatefulWidget {
  const SourcePreferencesPanel({
    super.key,
    required this.sourceId,
    required this.sourceName,
    required this.bridge,
    this.fetchPreferences,
    this.updatePreference,
    this.scrollController,
  });

  final String sourceId;
  final String sourceName;
  final SuwayomiBridgeService bridge;
  final FetchSourcePreferencesFn? fetchPreferences;
  final UpdateSourcePreferenceFn? updatePreference;
  final ScrollController? scrollController;

  @override
  State<SourcePreferencesPanel> createState() => _SourcePreferencesPanelState();
}

class _SourcePreferencesPanelState extends State<SourcePreferencesPanel> {
  List<SourcePreference> _prefs = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final prefs = widget.fetchPreferences != null
          ? await widget.fetchPreferences!(widget.sourceId)
          : await widget.bridge.fetchSourcePreferences(widget.sourceId);
      if (!mounted) return;
      setState(() {
        _prefs = prefs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _apply(SourcePreference pref, Object value) async {
    setState(() => _saving = true);
    try {
      final updated = widget.updatePreference != null
          ? await widget.updatePreference!(
              sourceId: widget.sourceId,
              preference: pref,
              value: value,
            )
          : await widget.bridge.updateSourcePreference(
              sourceId: widget.sourceId,
              preference: pref,
              value: value,
            );
      if (!mounted) return;
      setState(() {
        if (updated.isNotEmpty) _prefs = updated;
        _saving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            tr('Gagal menyimpan "${pref.title}": ', 'Failed to save "${pref.title}": ') +
                e.toString().replaceFirst('Exception: ', ''),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final visible = _prefs.where((p) => p.visible && p.isSupported).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Icon(Icons.settings_rounded, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('Pengaturan Sumber', 'Source settings'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      widget.sourceName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (_saving)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  tooltip: tr('Muat ulang', 'Reload'),
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: _loading ? null : _load,
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _buildBody(context, visible)),
      ],
    );
  }

  Widget _buildBody(BuildContext context, List<SourcePreference> visible) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.error_outline, size: 40),
          const SizedBox(height: 10),
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Center(
            child: FilledButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(tr('Coba Lagi', 'Retry')),
            ),
          ),
        ],
      );
    }
    if (visible.isEmpty) {
      return ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.all(32),
        children: [
          Icon(Icons.tune_rounded, size: 40),
          SizedBox(height: 10),
          Text(
            tr('Sumber ini tidak memiliki pengaturan.', 'This source has no settings.'),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }

    return AbsorbPointer(
      absorbing: _saving,
      child: ListView.builder(
        controller: widget.scrollController,
        padding: EdgeInsets.only(
          bottom: 24 + MediaQuery.paddingOf(context).bottom,
        ),
        itemCount: visible.length,
        itemBuilder: (context, i) => _buildTile(context, visible[i]),
      ),
    );
  }

  Widget _buildTile(BuildContext context, SourcePreference pref) {
    final subtitle = pref.summary.isNotEmpty ? Text(pref.summary) : null;
    switch (pref.type) {
      case SourcePreferenceType.checkBox:
        return CheckboxListTile(
          title: Text(pref.title),
          subtitle: subtitle,
          value: pref.boolValue,
          onChanged: pref.enabled ? (v) => _apply(pref, v ?? false) : null,
        );
      case SourcePreferenceType.switchToggle:
        return SwitchListTile(
          title: Text(pref.title),
          subtitle: subtitle,
          value: pref.boolValue,
          onChanged: pref.enabled ? (v) => _apply(pref, v) : null,
        );
      case SourcePreferenceType.list:
        return ListTile(
          enabled: pref.enabled,
          title: Text(pref.title),
          subtitle: Text(
            pref.selectedEntryLabel.isNotEmpty
                ? pref.selectedEntryLabel
                : (pref.summary.isNotEmpty ? pref.summary : '-'),
          ),
          trailing: const Icon(Icons.arrow_drop_down_rounded),
          onTap: () => _pickListValue(context, pref),
        );
      case SourcePreferenceType.multiSelect:
        final labels = <String>[
          for (var i = 0; i < pref.entryValues.length; i++)
            if (pref.selectedValues.contains(pref.entryValues[i]))
              i < pref.entries.length ? pref.entries[i] : pref.entryValues[i],
        ];
        return ListTile(
          enabled: pref.enabled,
          title: Text(pref.title),
          subtitle: Text(
            labels.isEmpty ? tr('Tidak ada yang dipilih', 'Nothing selected') : labels.join(', '),
          ),
          trailing: const Icon(Icons.checklist_rounded),
          onTap: () => _pickMultiValues(context, pref),
        );
      case SourcePreferenceType.editText:
        return ListTile(
          enabled: pref.enabled,
          title: Text(pref.title),
          subtitle: Text(
            pref.stringValue.isNotEmpty
                ? pref.stringValue
                : (pref.summary.isNotEmpty ? pref.summary : tr('(kosong)', '(empty)')),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () => _editText(context, pref),
        );
      case SourcePreferenceType.unknown:
        return const SizedBox.shrink();
    }
  }

  Future<void> _pickListValue(
    BuildContext context,
    SourcePreference pref,
  ) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(pref.title),
        children: [
          for (var i = 0; i < pref.entryValues.length; i++)
            ListTile(
              leading: Icon(
                pref.entryValues[i] == pref.stringValue
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: pref.entryValues[i] == pref.stringValue
                    ? Theme.of(ctx).colorScheme.primary
                    : null,
              ),
              title: Text(
                i < pref.entries.length ? pref.entries[i] : pref.entryValues[i],
              ),
              onTap: () => Navigator.pop(ctx, pref.entryValues[i]),
            ),
        ],
      ),
    );
    if (picked != null && picked != pref.stringValue) {
      await _apply(pref, picked);
    }
  }

  Future<void> _pickMultiValues(
    BuildContext context,
    SourcePreference pref,
  ) async {
    final working = {...pref.selectedValues};
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            pref.dialogTitle.isNotEmpty ? pref.dialogTitle : pref.title,
          ),
          content: SizedBox(
            width: 420,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (pref.dialogMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(pref.dialogMessage),
                  ),
                for (var i = 0; i < pref.entryValues.length; i++)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      i < pref.entries.length
                          ? pref.entries[i]
                          : pref.entryValues[i],
                    ),
                    value: working.contains(pref.entryValues[i]),
                    onChanged: (v) => setDialogState(() {
                      if (v == true) {
                        working.add(pref.entryValues[i]);
                      } else {
                        working.remove(pref.entryValues[i]);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Batal', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, working),
              child: Text(tr('Simpan', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (result != null) {
      await _apply(pref, result);
    }
  }

  Future<void> _editText(BuildContext context, SourcePreference pref) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _EditTextPreferenceDialog(pref: pref),
    );
    if (result != null && result != pref.stringValue) {
      await _apply(pref, result);
    }
  }
}

/// Owns its [TextEditingController] so it is disposed only after the dialog's
/// exit animation finishes.
class _EditTextPreferenceDialog extends StatefulWidget {
  const _EditTextPreferenceDialog({required this.pref});

  final SourcePreference pref;

  @override
  State<_EditTextPreferenceDialog> createState() =>
      _EditTextPreferenceDialogState();
}

class _EditTextPreferenceDialogState extends State<_EditTextPreferenceDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.pref.stringValue,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pref = widget.pref;
    return AlertDialog(
      title: Text(pref.dialogTitle.isNotEmpty ? pref.dialogTitle : pref.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (pref.dialogMessage.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(pref.dialogMessage),
            ),
          TextField(
            controller: _ctrl,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _ctrl.text),
          child: Text(tr('Simpan', 'Save')),
        ),
      ],
    );
  }
}
