import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_language.dart';
import '../../core/widgets/app_snackbar.dart';
import '../../models/app_settings.dart';
import '../../models/chapter.dart';
import '../../models/custom_tag.dart';
import '../../models/manga.dart';
import '../../providers/app_providers.dart';
import '../../services/ai_vision_scanner_service.dart';

/// Opens a dialog to create or edit a [CustomTag] with color swatch, optional
/// multilingual keyword rules, and optional AI Vision criteria prompt.
Future<CustomTag?> showCustomTagEditorDialog(
  BuildContext context, {
  CustomTag? existing,
}) {
  return showDialog<CustomTag>(
    context: context,
    builder: (_) => _CustomTagEditorDialog(existing: existing),
  );
}

class _CustomTagEditorDialog extends StatefulWidget {
  const _CustomTagEditorDialog({this.existing});

  final CustomTag? existing;

  @override
  State<_CustomTagEditorDialog> createState() => _CustomTagEditorDialogState();
}

class _CustomTagEditorDialogState extends State<_CustomTagEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _keywordsCtrl;
  late final TextEditingController _aiPromptCtrl;
  late int _colorValue;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _keywordsCtrl = TextEditingController(
      text: e?.keywords.join(', ') ?? '',
    );
    _aiPromptCtrl = TextEditingController(text: e?.aiPrompt ?? '');
    _colorValue = e?.colorValue ?? CustomTag.defaultColorValue;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _keywordsCtrl.dispose();
    _aiPromptCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final tag = CustomTag(
      id: widget.existing?.id ?? 0,
      name: name,
      colorValue: _colorValue,
      keywords: CustomTag.parseKeywordInput(_keywordsCtrl.text),
      aiPrompt: _aiPromptCtrl.text.trim(),
      createdAt: widget.existing?.createdAt ?? 0,
    );
    Navigator.of(context).pop(tag);
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        isEdit
            ? tr('Edit Tag Custom', 'Edit custom tag')
            : tr('Buat Tag Custom', 'Create custom tag'),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                autofocus: !isEdit,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: tr('Nama Tag', 'Tag name'),
                  hintText: tr('Mis. Tahap Kehamilan, Art Bagus...', 'e.g. Pregnancy Stages, Great Art...'),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                tr('Warna Label', 'Badge color'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in CustomTag.colorPresets)
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => setState(() => _colorValue = c),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: _colorValue == c
                              ? Border.all(color: cs.onSurface, width: 2.5)
                              : null,
                        ),
                        child: _colorValue == c
                            ? const Icon(
                                Icons.check_rounded,
                                size: 17,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _keywordsCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tr(
                    'Kata Kunci Otomatis Multibahasa (opsional)',
                    'Multilingual auto-keywords (optional)',
                  ),
                  hintText: tr(
                    'Pisahkan koma: pregnant, kehamilan, беременности, 妊娠',
                    'Comma separated: pregnant, pregnancy, беременности, 妊娠',
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _aiPromptCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: tr(
                    'Kriteria Pindai Gambar AI Vision (opsional)',
                    'AI Vision image scan criteria (optional)',
                  ),
                  hintText: tr(
                    'Mis. Tandai jika di halaman terlihat perkembangan/tahap kehamilan dari awal hingga membesar atau melahirkan.',
                    'e.g. Match if the pages show visible pregnancy progression/stages from early to late stage.',
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Batal', 'Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(tr('Simpan', 'Save')),
        ),
      ],
    );
  }
}

/// Dialog to assign/unassign [CustomTag]s on one or more comics, with quick
/// inline tag creation.
Future<Set<int>?> showAssignCustomTagsDialog(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  required Set<int> initialTagIds,
}) async {
  var tags = await ref.read(customTagsProvider.future);
  if (!context.mounted) return null;
  final picked = {...initialTagIds};

  return showDialog<Set<int>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tags.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    tr(
                      'Belum ada Tag Custom. Buat tag baru di bawah ini.',
                      'No custom tags yet. Create one below.',
                    ),
                    style: TextStyle(
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final tag in tags)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: picked.contains(tag.id),
                          secondary: CircleAvatar(
                            radius: 9,
                            backgroundColor: Color(tag.colorValue),
                          ),
                          title: Text(tag.name),
                          subtitle: tag.hasAiPrompt || tag.hasKeywordRules
                              ? Text(
                                  [
                                    if (tag.hasKeywordRules)
                                      tr('${tag.keywords.length} kata kunci', '${tag.keywords.length} keywords'),
                                    if (tag.hasAiPrompt) 'AI Vision',
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11.5),
                                )
                              : null,
                          onChanged: (v) => setDialogState(() {
                            if (v == true) {
                              picked.add(tag.id);
                            } else {
                              picked.remove(tag.id);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(tr('Buat Tag Custom Baru', 'Create new custom tag')),
                onPressed: () async {
                  final created = await showCustomTagEditorDialog(ctx);
                  if (created == null) return;
                  final saved = await ref
                      .read(customTagsProvider.notifier)
                      .saveTag(created);
                  tags = await ref.read(customTagsProvider.future);
                  setDialogState(() {
                    picked.add(saved.id);
                  });
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Batal', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(picked),
            child: Text(tr('Simpan', 'Save')),
          ),
        ],
      ),
    ),
  );
}

/// Runs AI Vision scanning for a single comic with live progress dialog and
/// automatically saves matched custom tags into SQLite.
Future<AiVisionScanResult?> runSingleMangaAiVisionScanDialog(
  BuildContext context,
  WidgetRef ref, {
  required Manga manga,
  required List<Chapter> chapters,
}) async {
  final settings = ref.read(settingsProvider).value ?? const AppSettings();
  final config = AiVisionConfig(
    baseUrl: settings.aiVisionBaseUrl,
    apiKey: settings.aiVisionApiKey,
    model: settings.aiVisionModel,
    samplePages: settings.aiVisionSamplePages,
  );
  if (!config.isConfigured) {
    showAppSnackBar(
      context,
      tr(
        'Atur URL server & model AI Vision dulu di Pengaturan → Tag Custom & Lab.',
        'Configure AI Vision URL & model first in Settings → Custom Tags & Lab.',
      ),
    );
    return null;
  }

  final allTags = await ref.read(customTagsProvider.future);
  final candidateTags = allTags.where((t) => t.hasAiPrompt).toList();
  final effectiveTags = candidateTags.isNotEmpty ? candidateTags : allTags;
  if (effectiveTags.isEmpty) {
    if (context.mounted) {
      showAppSnackBar(
        context,
        tr(
          'Buat minimal 1 Tag Custom terlebih dahulu sebelum memindai.',
          'Create at least 1 custom tag before scanning.',
        ),
      );
    }
    return null;
  }

  if (!context.mounted) return null;
  final cancelToken = CancelToken();
  final statusNotifier = ValueNotifier<String>(
    tr('Menyiapkan halaman sampel...', 'Preparing sample pages...'),
  );

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(tr('Memindai Gambar (AI Vision)', 'Scanning images (AI Vision)')),
        content: ValueListenableBuilder<String>(
          valueListenable: statusNotifier,
          builder: (_, msg, _) => Row(
            children: [
              const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.4),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(msg)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              if (!cancelToken.isCancelled) cancelToken.cancel();
            },
            child: Text(tr('Batal', 'Cancel')),
          ),
        ],
      ),
    ),
  );

  AiVisionScanResult? result;
  String? errorMessage;

  try {
    final scanner = ref.read(aiVisionScannerProvider);
    final source = ref.read(sourceRegistryProvider).getById(manga.sourceId);
    final db = ref.read(databaseProvider);
    final activeChapters = chapters.isNotEmpty
        ? chapters
        : await db.getChaptersForManga(manga.id);

    final samples = await scanner.loadSamplePageImages(
      manga: manga,
      chapters: activeChapters,
      source: source,
      sampleCount: config.samplePages,
      onStatus: (s) => statusNotifier.value = s,
    );

    if (cancelToken.isCancelled) {
      throw Exception(tr('Pemindaian dibatalkan.', 'Scan cancelled.'));
    }

    statusNotifier.value = tr(
      'Mengirim ${samples.length} halaman ke ${config.model}...',
      'Sending ${samples.length} pages to ${config.model}...',
    );

    result = await scanner.scanMangaWithVision(
      config: config,
      manga: manga,
      candidateTags: effectiveTags,
      images: samples,
      cancelToken: cancelToken,
    );

    if (result.matchedTagIds.isNotEmpty) {
      await db.upsertManga(manga);
      final map = {
        for (final tid in result.matchedTagIds) tid: result.reasons[tid] ?? '',
      };
      await db.addCustomTagsToManga(manga.id, map, assignedBy: 'ai_vision');
      ref.invalidate(mangaCustomTagMapProvider);
    }
  } catch (e) {
    errorMessage = e.toString().replaceFirst('Exception: ', '');
  } finally {
    statusNotifier.dispose();
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  if (!context.mounted) return result;
  if (errorMessage != null) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Pindai AI Gagal', 'AI scan failed')),
        content: Text(errorMessage!),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Tutup', 'Close')),
          ),
        ],
      ),
    );
    return null;
  }

  final scanRes = result;
  if (scanRes == null) return null;

  final matchedNames = effectiveTags
      .where((t) => scanRes.matchedTagIds.contains(t.id))
      .map((t) => t.name)
      .toList();

  if (matchedNames.isEmpty) {
    showAppSnackBar(
      context,
      tr(
        'Selesai (${scanRes.pagesScanned} halaman): tidak ada Tag Custom yang cocok.',
        'Done (${scanRes.pagesScanned} pages): no custom tags matched.',
      ),
    );
  } else {
    showAppSnackBar(
      context,
      tr(
        'Cocok (${scanRes.pagesScanned} hal): ${matchedNames.join(', ')}',
        'Matched (${scanRes.pagesScanned} pages): ${matchedNames.join(', ')}',
      ),
    );
  }
  return scanRes;
}

/// Runs sequential AI Vision scans over a batch of selected library comics with
/// live progress & cancel support.
Future<String?> runBatchAiVisionScanDialog(
  BuildContext context,
  WidgetRef ref, {
  required List<Manga> comics,
}) async {
  final settings = ref.read(settingsProvider).value ?? const AppSettings();
  final config = AiVisionConfig(
    baseUrl: settings.aiVisionBaseUrl,
    apiKey: settings.aiVisionApiKey,
    model: settings.aiVisionModel,
    samplePages: settings.aiVisionSamplePages,
  );
  if (!config.isConfigured) {
    return tr(
      'Atur URL server & model AI Vision dulu di Pengaturan → Tag Custom & Lab.',
      'Configure AI Vision URL & model first in Settings → Custom Tags & Lab.',
    );
  }

  final allTags = await ref.read(customTagsProvider.future);
  final candidateTags = allTags.where((t) => t.hasAiPrompt).toList();
  final effectiveTags = candidateTags.isNotEmpty ? candidateTags : allTags;
  if (effectiveTags.isEmpty) {
    return tr(
      'Buat minimal 1 Tag Custom terlebih dahulu.',
      'Create at least 1 custom tag first.',
    );
  }
  if (!context.mounted) return null;

  var cancelled = false;
  CancelToken? activeCancel;
  final progressNotifier = ValueNotifier<({int done, int total, String label})>(
    (done: 0, total: comics.length, label: comics.first.title),
  );

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(tr('Memindai Koleksi (AI Vision)', 'Scanning library (AI Vision)')),
        content: ValueListenableBuilder<({int done, int total, String label})>(
          valueListenable: progressNotifier,
          builder: (_, p, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${p.done}/${p.total} • ${p.label}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: p.total > 0 ? p.done / p.total : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              activeCancel?.cancel();
            },
            child: Text(tr('Hentikan', 'Stop')),
          ),
        ],
      ),
    ),
  );

  final scanner = ref.read(aiVisionScannerProvider);
  final db = ref.read(databaseProvider);
  final registry = ref.read(sourceRegistryProvider);

  var scanned = 0;
  var matchedComics = 0;
  var failed = 0;

  try {
    for (var i = 0; i < comics.length; i++) {
      if (cancelled) break;
      final manga = comics[i];
      progressNotifier.value = (done: i, total: comics.length, label: manga.title);
      activeCancel = CancelToken();
      try {
        var chapters = await db.getChaptersForManga(manga.id);
        final source = registry.getById(manga.sourceId);
        if (chapters.isEmpty && source != null) {
          chapters = await source.fetchChapters(manga);
        }
        final samples = await scanner.loadSamplePageImages(
          manga: manga,
          chapters: chapters,
          source: source,
          sampleCount: config.samplePages,
        );
        if (cancelled) break;
        final res = await scanner.scanMangaWithVision(
          config: config,
          manga: manga,
          candidateTags: effectiveTags,
          images: samples,
          cancelToken: activeCancel,
        );
        scanned++;
        if (res.matchedTagIds.isNotEmpty) {
          matchedComics++;
          final map = {
            for (final tid in res.matchedTagIds) tid: res.reasons[tid] ?? '',
          };
          await db.addCustomTagsToManga(manga.id, map, assignedBy: 'ai_vision');
        }
      } catch (_) {
        if (!cancelled) failed++;
      }
      progressNotifier.value = (done: i + 1, total: comics.length, label: manga.title);
    }
  } finally {
    progressNotifier.dispose();
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
    ref.invalidate(mangaCustomTagMapProvider);
  }

  return tr(
    'Scan AI selesai: $scanned dipindai, $matchedComics cocok'
        '${failed > 0 ? ', $failed gagal' : ''}'
        '${cancelled ? ' (dihentikan)' : ''}.',
    'AI scan done: $scanned scanned, $matchedComics matched'
        '${failed > 0 ? ', $failed failed' : ''}'
        '${cancelled ? ' (stopped)' : ''}.',
  );
}

/// Hidden settings page for Custom Tags and OpenAI-compatible AI Vision setup.
class SecretLabSettingsBody extends ConsumerStatefulWidget {
  const SecretLabSettingsBody({super.key, this.onHidden});

  final VoidCallback? onHidden;

  @override
  ConsumerState<SecretLabSettingsBody> createState() =>
      _SecretLabSettingsBodyState();
}

class _SecretLabSettingsBodyState extends ConsumerState<SecretLabSettingsBody> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  bool _seededControllers = false;
  bool _obscureApiKey = true;
  bool _testingConnection = false;
  bool _loadingModels = false;
  bool _runningKeywordScan = false;
  String? _connectionStatus;
  bool _connectionOk = false;
  List<String> _discoveredModels = const [];

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController();
    _apiKeyCtrl = TextEditingController();
    _modelCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  void _seedOnce(AppSettings settings) {
    if (_seededControllers) return;
    _seededControllers = true;
    _urlCtrl.text = settings.aiVisionBaseUrl;
    _apiKeyCtrl.text = settings.aiVisionApiKey;
    _modelCtrl.text = settings.aiVisionModel;
  }

  Future<void> _saveVisionConfig() async {
    await ref.read(settingsProvider.notifier).updateSettings(
          (s) => s.copyWith(
            aiVisionBaseUrl: _urlCtrl.text.trim(),
            aiVisionApiKey: _apiKeyCtrl.text.trim(),
            aiVisionModel: _modelCtrl.text.trim(),
          ),
        );
    if (mounted) {
      showAppSnackBar(
        context,
        tr('Pengaturan AI Vision disimpan.', 'AI Vision settings saved.'),
      );
    }
  }

  Future<void> _testConnection() async {
    await _saveVisionConfig();
    if (!mounted) return;
    setState(() {
      _testingConnection = true;
      _connectionStatus = null;
    });
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    final res = await ref.read(aiVisionScannerProvider).testConnection(
          AiVisionConfig(
            baseUrl: settings.aiVisionBaseUrl,
            apiKey: settings.aiVisionApiKey,
            model: settings.aiVisionModel,
            samplePages: settings.aiVisionSamplePages,
          ),
        );
    if (!mounted) return;
    setState(() {
      _testingConnection = false;
      _connectionOk = res.ok;
      _connectionStatus = res.message;
      if (res.models.isNotEmpty) {
        _discoveredModels = res.models;
        if (_modelCtrl.text.trim().isEmpty) {
          _modelCtrl.text = res.models.first;
        }
      }
    });
  }

  Future<void> _fetchModels() async {
    await ref.read(settingsProvider.notifier).updateSettings(
          (s) => s.copyWith(
            aiVisionBaseUrl: _urlCtrl.text.trim(),
            aiVisionApiKey: _apiKeyCtrl.text.trim(),
          ),
        );
    if (!mounted) return;
    setState(() => _loadingModels = true);
    try {
      final models = await ref.read(aiVisionScannerProvider).listModels(
            AiVisionConfig(
              baseUrl: _urlCtrl.text.trim(),
              apiKey: _apiKeyCtrl.text.trim(),
              model: _modelCtrl.text.trim(),
            ),
          );
      if (!mounted) return;
      setState(() {
        _loadingModels = false;
        _discoveredModels = models;
      });
      if (models.isEmpty) {
        showAppSnackBar(
          context,
          tr(
            'Tidak ada model terdeteksi; ketik nama model secara manual.',
            'No models detected; type the model name manually.',
          ),
        );
      } else {
        await _pickModelDialog(models);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingModels = false);
      showAppSnackBar(
        context,
        e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<void> _pickModelDialog(List<String> models) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Pilih Model AI (${models.length})', 'Pick AI model (${models.length})')),
        content: SizedBox(
          width: 380,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: models.length,
              itemBuilder: (_, i) {
                final m = models[i];
                return ListTile(
                  dense: true,
                  title: Text(m),
                  trailing: _modelCtrl.text.trim() == m
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(m),
                );
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Tutup', 'Close')),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _modelCtrl.text = chosen);
      await _saveVisionConfig();
    }
  }

  Future<void> _applyKeywordRulesToLibrary() async {
    setState(() => _runningKeywordScan = true);
    try {
      final db = ref.read(databaseProvider);
      final tags = await ref.read(customTagsProvider.future);
      final ruleTags = tags.where((t) => t.hasKeywordRules).toList();
      if (ruleTags.isEmpty) {
        if (mounted) {
          showAppSnackBar(
            context,
            tr(
              'Belum ada Tag Custom yang memiliki aturan kata kunci.',
              'No custom tags have keyword rules yet.',
            ),
          );
        }
        return;
      }

      final library = await db.getLibraryManga();
      var taggedComics = 0;
      var linksAdded = 0;
      for (final manga in library) {
        final matched = CustomTagMatcher.matchingTagsForManga(ruleTags, manga);
        if (matched.isEmpty) continue;
        final added = await db.addCustomTagsToManga(
          manga.id,
          {for (final t in matched) t.id: ''},
          assignedBy: 'keyword',
        );
        if (added > 0) {
          taggedComics++;
          linksAdded += added;
        }
      }
      ref.invalidate(mangaCustomTagMapProvider);
      if (mounted) {
        showAppSnackBar(
          context,
          tr(
            'Selesai: $linksAdded tag ditambahkan ke $taggedComics komik di Koleksi.',
            'Done: $linksAdded tags added across $taggedComics library comics.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _runningKeywordScan = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    _seedOnce(settings);
    final tagsAsync = ref.watch(customTagsProvider);
    final tagMap = ref.watch(mangaCustomTagMapProvider).value ?? const {};
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // Count how many comics hold each tag ID.
    final countByTag = <int, int>{};
    for (final set in tagMap.values) {
      for (final tid in set) {
        countByTag[tid] = (countByTag[tid] ?? 0) + 1;
      }
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 28 + bottomInset),
      children: [
        // ==================== SECTION 1: CUSTOM TAGS ====================
        Row(
          children: [
            Expanded(
              child: Text(
                tr('Tag Custom Pribadi', 'Personal Custom Tags'),
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(tr('Buat Tag', 'New tag')),
              onPressed: () async {
                final created = await showCustomTagEditorDialog(context);
                if (created == null) return;
                await ref.read(customTagsProvider.notifier).saveTag(created);
              },
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          tr(
            'Tag buatan sendiri untuk menandai komik di Detail & Koleksi (bisa filter gabungan AND/kecualikan dan ikut tersimpan di Backup JSON).',
            'Define your own tags for Detail & Library (supports multi-tag AND/exclude filtering and JSON backup).',
          ),
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 12),

        tagsAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Text('$e'),
          data: (tags) {
            if (tags.isEmpty) {
              return Material(
                color: cs.surfaceContainerHigh.withValues(alpha: 0.45),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    tr(
                      'Belum ada Tag Custom. Tekan "Buat Tag" untuk membuat tag pertama (mis. "Tahap Kehamilan").',
                      'No custom tags yet. Tap "New tag" to create your first tag.',
                    ),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              );
            }
            return Column(
              children: [
                for (final tag in tags) ...[
                  Material(
                    color: cs.surfaceContainerHigh.withValues(alpha: 0.55),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: CircleAvatar(
                        radius: 13,
                        backgroundColor: Color(tag.colorValue),
                        child: const Icon(
                          Icons.label_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                      title: Text(
                        '${tag.name} (${countByTag[tag.id] ?? 0})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        [
                          if (tag.hasKeywordRules)
                            tr(
                              'Kata kunci: ${tag.keywords.join(', ')}',
                              'Keywords: ${tag.keywords.join(', ')}',
                            ),
                          if (tag.hasAiPrompt)
                            'AI: ${tag.aiPrompt}',
                          if (!tag.hasKeywordRules && !tag.hasAiPrompt)
                            tr('Manual saja', 'Manual only'),
                        ].join(' • '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: tr('Edit', 'Edit'),
                            icon: const Icon(Icons.edit_outlined, size: 20),
                            onPressed: () async {
                              final edited = await showCustomTagEditorDialog(
                                context,
                                existing: tag,
                              );
                              if (edited == null) return;
                              await ref
                                  .read(customTagsProvider.notifier)
                                  .saveTag(edited);
                            },
                          ),
                          IconButton(
                            tooltip: tr('Hapus', 'Delete'),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: cs.error,
                            ),
                            onPressed: () async {
                              await ref
                                  .read(customTagsProvider.notifier)
                                  .deleteTag(tag.id);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    icon: _runningKeywordScan
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_fix_high_rounded, size: 18),
                    label: Text(
                      tr(
                        'Terapkan Aturan Kata Kunci ke Semua Koleksi',
                        'Apply keyword rules to entire library',
                      ),
                    ),
                    onPressed: _runningKeywordScan
                        ? null
                        : _applyKeywordRulesToLibrary,
                  ),
                ),
              ],
            );
          },
        ),

        const SizedBox(height: 24),
        const Divider(),
        const SizedBox(height: 16),

        // ==================== SECTION 2: AI VISION SCANNER ====================
        Text(
          tr('Pemindai Gambar AI Vision', 'AI Vision Image Scanner'),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          tr(
            'Kompatibel dengan Ollama & LM Studio di PC (gratis, tanpa API key, tanpa sensor 18+ lewat Wi-Fi/Hotspot) serta endpoint OpenAI-compatible seperti OpenRouter.',
            'Compatible with local Ollama & LM Studio on PC (free, no API key, uncensored over Wi-Fi/Hotspot) as well as OpenAI-compatible APIs like OpenRouter.',
          ),
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ActionChip(
              label: const Text('Ollama (PC)'),
              onPressed: () => setState(() {
                _urlCtrl.text = 'http://192.168.1.10:11434/v1';
                _apiKeyCtrl.clear();
              }),
            ),
            ActionChip(
              label: const Text('LM Studio (PC)'),
              onPressed: () => setState(() {
                _urlCtrl.text = 'http://192.168.1.10:1234/v1';
                _apiKeyCtrl.clear();
              }),
            ),
            ActionChip(
              label: const Text('OpenRouter'),
              onPressed: () => setState(() {
                _urlCtrl.text = 'https://openrouter.ai/api/v1';
              }),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _urlCtrl,
          decoration: InputDecoration(
            labelText: tr('URL Server (OpenAI-compatible)', 'Server URL (OpenAI-compatible)'),
            hintText: 'http://192.168.43.xxx:11434/v1',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiKeyCtrl,
          obscureText: _obscureApiKey,
          decoration: InputDecoration(
            labelText: tr(
              'API Key (kosongkan jika pakai Ollama/LM Studio lokal)',
              'API key (leave blank for local Ollama/LM Studio)',
            ),
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(
                _obscureApiKey
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () => setState(() => _obscureApiKey = !_obscureApiKey),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _modelCtrl,
                decoration: InputDecoration(
                  labelText: tr('Nama Model Vision', 'Vision model name'),
                  hintText: 'qwen2.5vl:7b',
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              icon: _loadingModels
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.list_alt_rounded, size: 18),
              label: Text(tr('Model', 'Models')),
              onPressed: _loadingModels ? null : _fetchModels,
            ),
          ],
        ),
        if (_discoveredModels.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in _discoveredModels.take(8))
                ChoiceChip(
                  label: Text(m, style: const TextStyle(fontSize: 11.5)),
                  selected: _modelCtrl.text.trim() == m,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _modelCtrl.text = m),
                ),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Text(tr('Jumlah Halaman Sampel: ', 'Sample pages per scan: ')),
            Text(
              '${settings.aiVisionSamplePages}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
        Slider(
          value: settings.aiVisionSamplePages.toDouble(),
          min: 3,
          max: 12,
          divisions: 9,
          label: '${settings.aiVisionSamplePages}',
          onChanged: (v) {
            ref.read(settingsProvider.notifier).updateSettings(
                  (s) => s.copyWith(aiVisionSamplePages: v.round()),
                );
          },
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              icon: const Icon(Icons.save_outlined, size: 18),
              label: Text(tr('Simpan', 'Save')),
              onPressed: _saveVisionConfig,
            ),
            OutlinedButton.icon(
              icon: _testingConnection
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_tethering_rounded, size: 18),
              label: Text(tr('Tes Koneksi', 'Test connection')),
              onPressed: _testingConnection ? null : _testConnection,
            ),
          ],
        ),
        if (_connectionStatus != null) ...[
          const SizedBox(height: 10),
          Material(
            color: (_connectionOk ? cs.primaryContainer : cs.errorContainer)
                .withValues(alpha: 0.65),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _connectionStatus!,
                style: TextStyle(
                  fontSize: 12.5,
                  color: _connectionOk
                      ? cs.onPrimaryContainer
                      : cs.onErrorContainer,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Material(
          color: cs.surfaceContainerHigh.withValues(alpha: 0.45),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              leading: const Icon(Icons.help_outline_rounded, size: 20),
              title: Text(
                tr('Cara sambungkan PC lewat Wi-Fi / Hotspot', 'How to connect PC over Wi-Fi / Hotspot'),
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              children: [
                Text(
                  tr(
                    '1. Sambungkan HP dan PC ke Wi-Fi atau Hotspot yang sama (tanpa kuota).\n'
                    '2. Ollama Windows: set environment variable OLLAMA_HOST=0.0.0.0 lalu restart Ollama.\n'
                    '3. LM Studio: buka tab Developer → aktifkan "Serve on Local Network" (port 1234).\n'
                    '4. Cek IP lokal PC dengan perintah ipconfig di Windows (mis. 192.168.43.120), lalu masukkan http://<IP-PC>:11434/v1 di atas dan tekan Tes Koneksi.',
                    '1. Connect phone and PC to the same Wi-Fi or Hotspot.\n'
                    '2. Ollama on Windows: set OLLAMA_HOST=0.0.0.0 and restart Ollama.\n'
                    '3. LM Studio: open Developer tab → enable "Serve on Local Network" (port 1234).\n'
                    '4. Run ipconfig on Windows to get your PC IP, enter http://<PC-IP>:11434/v1 above, then tap Test connection.',
                  ),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 24),
        const Divider(),
        const SizedBox(height: 12),

        // ==================== SECTION 3: HIDE LAB ====================
        Material(
          color: cs.errorContainer.withValues(alpha: 0.25),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: Icon(Icons.visibility_off_outlined, color: cs.error),
            title: Text(
              tr('Sembunyikan Kembali Mode Lab', 'Hide Lab Mode again'),
              style: TextStyle(fontWeight: FontWeight.w600, color: cs.error),
            ),
            subtitle: Text(
              tr(
                'Sembunyikan semua menu Tag Custom & AI Vision dari aplikasi. Data tag tetap aman di database.',
                'Hides all Custom Tag & AI Vision UI. Saved tags remain safely in the database.',
              ),
              style: const TextStyle(fontSize: 12),
            ),
            onTap: () async {
              await ref
                  .read(settingsProvider.notifier)
                  .updateSettings((s) => s.copyWith(secretLabEnabled: false));
              if (!context.mounted) return;
              showAppSnackBar(
                context,
                tr('Mode Lab disembunyikan.', 'Lab mode hidden.'),
              );
              widget.onHidden?.call();
            },
          ),
        ),
      ],
    );
  }
}
