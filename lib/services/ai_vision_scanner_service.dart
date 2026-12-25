import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/l10n/app_language.dart';
import '../core/utils/chapter_ordering.dart';
import '../extensions/engines/local_source.dart';
import '../extensions/manga_source.dart';
import '../models/chapter.dart';
import '../models/custom_tag.dart';
import '../models/manga.dart';
import '../models/page_item.dart';

class AiVisionConfig {
  const AiVisionConfig({
    required this.baseUrl,
    this.apiKey = '',
    required this.model,
    this.samplePages = 6,
  });

  final String baseUrl;
  final String apiKey;
  final String model;
  final int samplePages;

  bool get isConfigured =>
      baseUrl.trim().isNotEmpty && model.trim().isNotEmpty;
}

class AiVisionSampleImage {
  const AiVisionSampleImage({
    required this.bytes,
    required this.mimeType,
    required this.label,
  });

  final Uint8List bytes;
  final String mimeType;
  final String label;
}

class AiVisionScanResult {
  const AiVisionScanResult({
    required this.matchedTagIds,
    required this.reasons,
    required this.pagesScanned,
    required this.rawResponse,
  });

  final Set<int> matchedTagIds;
  final Map<int, String> reasons;
  final int pagesScanned;
  final String rawResponse;
}

class AiVisionConnectionResult {
  const AiVisionConnectionResult({
    required this.ok,
    required this.message,
    this.models = const [],
  });

  final bool ok;
  final String message;
  final List<String> models;
}

/// OpenAI-compatible Vision API scanner supporting local Ollama / LM Studio
/// over Wi-Fi/Hotspot (zero cost, zero API key) as well as cloud providers
/// (e.g. OpenRouter) with user-provided API keys.
class AiVisionScannerService {
  AiVisionScannerService({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 120),
                sendTimeout: const Duration(seconds: 60),
                validateStatus: (_) => true,
              ),
            );

  final Dio _dio;

  static const int _maxSingleImageBytes = 4 * 1024 * 1024;

  /// Normalizes user-entered server URLs into an OpenAI-compatible `/v1` base:
  /// - `http://192.168.1.10:11434` -> `http://192.168.1.10:11434/v1`
  /// - `http://192.168.1.10:1234/v1/` -> `http://192.168.1.10:1234/v1`
  /// - `https://openrouter.ai/api/v1/chat/completions` -> `https://openrouter.ai/api/v1`
  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    trimmed = trimmed.replaceAll(RegExp(r'/+$'), '');
    if (trimmed.endsWith('/chat/completions')) {
      trimmed = trimmed.substring(0, trimmed.length - '/chat/completions'.length);
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return '';
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    if (path.isEmpty) {
      return '$trimmed/v1';
    }
    return trimmed;
  }

  /// Picks [sampleCount] evenly spaced page indices from `0 .. totalPages - 1`
  /// so start, middle, and ending progression are always represented.
  static List<int> selectSampleIndices(int totalPages, int sampleCount) {
    if (totalPages <= 0 || sampleCount <= 0) return const [];
    if (totalPages <= sampleCount) {
      return List<int>.generate(totalPages, (i) => i);
    }
    if (sampleCount == 1) return [totalPages ~/ 2];
    final out = <int>[];
    final seen = <int>{};
    for (var i = 0; i < sampleCount; i++) {
      final idx = ((i * (totalPages - 1)) / (sampleCount - 1)).round();
      if (seen.add(idx)) out.add(idx);
    }
    return out;
  }

  /// Detects common image MIME types from magic bytes (falling back to URL ext).
  static String? detectImageMime(Uint8List bytes, {String? hintPath}) {
    if (bytes.length < 12) return null;
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    // WEBP: RIFF....WEBP
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    // GIF: GIF87a / GIF89a
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      return 'image/gif';
    }
    final lower = (hintPath ?? '').toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return null;
  }

  /// Extracts the outermost JSON object from a model's text reply (even if
  /// wrapped in markdown code fences or brief prose).
  static Map<String, dynamic>? extractJsonObject(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return null;
    cleaned = cleaned
        .replaceAll(RegExp(r'^```(?:json)?\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\s*```$', multiLine: true), '')
        .trim();

    try {
      final direct = jsonDecode(cleaned);
      if (direct is Map<String, dynamic>) return direct;
      if (direct is Map) return direct.cast<String, dynamic>();
    } catch (_) {}

    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        final sliced = jsonDecode(cleaned.substring(start, end + 1));
        if (sliced is Map<String, dynamic>) return sliced;
        if (sliced is Map) return sliced.cast<String, dynamic>();
      } catch (_) {}
    }
    return null;
  }

  Map<String, String> _authHeaders(String apiKey) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final key = apiKey.trim();
    if (key.isNotEmpty) {
      headers['Authorization'] = 'Bearer $key';
    }
    return headers;
  }

  /// Fetches available model names from an OpenAI-compatible `/v1/models`
  /// endpoint, falling back to Ollama's native `/api/tags` when needed.
  Future<List<String>> listModels(AiVisionConfig config) async {
    final base = normalizeBaseUrl(config.baseUrl);
    if (base.isEmpty) {
      throw Exception(
        tr('URL server AI belum diisi.', 'AI server URL is empty.'),
      );
    }

    final models = <String>{};
    try {
      final resp = await _dio.get<dynamic>(
        '$base/models',
        options: Options(
          headers: _authHeaders(config.apiKey),
          receiveTimeout: const Duration(seconds: 12),
        ),
      );
      if ((resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300) {
        final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
        if (data is Map) {
          final list = data['data'];
          if (list is List) {
            for (final item in list) {
              if (item is Map && item['id'] != null) {
                final id = item['id'].toString().trim();
                if (id.isNotEmpty) models.add(id);
              }
            }
          }
        }
      }
    } catch (_) {}

    // Ollama native fallback: GET http://host:11434/api/tags
    if (models.isEmpty) {
      final uri = Uri.tryParse(base);
      if (uri != null && uri.host.isNotEmpty) {
        final origin = '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
        try {
          final resp = await _dio.get<dynamic>(
            '$origin/api/tags',
            options: Options(receiveTimeout: const Duration(seconds: 10)),
          );
          if ((resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300) {
            final data =
                resp.data is String ? jsonDecode(resp.data as String) : resp.data;
            if (data is Map && data['models'] is List) {
              for (final item in data['models'] as List) {
                if (item is Map) {
                  final name = (item['name'] ?? item['model'] ?? '').toString().trim();
                  if (name.isNotEmpty) models.add(name);
                }
              }
            }
          }
        } catch (_) {}
      }
    }

    final sorted = models.toList()..sort();
    return sorted;
  }

  Future<AiVisionConnectionResult> testConnection(AiVisionConfig config) async {
    final base = normalizeBaseUrl(config.baseUrl);
    if (base.isEmpty) {
      return AiVisionConnectionResult(
        ok: false,
        message: tr('URL server belum valid.', 'Server URL is invalid.'),
      );
    }
    try {
      final models = await listModels(config);
      if (models.isNotEmpty) {
        return AiVisionConnectionResult(
          ok: true,
          models: models,
          message: tr(
            'Terhubung! Ditemukan ${models.length} model siap pakai.',
            'Connected! Found ${models.length} available models.',
          ),
        );
      }
      // Some minimal proxies don't expose /models; verify origin responds cleanly.
      final resp = await _dio.get<dynamic>(
        '$base/models',
        options: Options(
          headers: _authHeaders(config.apiKey),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
      final code = resp.statusCode ?? 0;
      if (code == 401 || code == 403) {
        return AiVisionConnectionResult(
          ok: false,
          message: tr(
            'Ditolak server (HTTP $code). Periksa API key kamu.',
            'Rejected by server (HTTP $code). Check your API key.',
          ),
        );
      }
      if (code >= 200 && code < 500) {
        return AiVisionConnectionResult(
          ok: true,
          message: tr(
            'Server terjangkau (HTTP $code), silakan ketik nama model manual.',
            'Server reachable (HTTP $code); enter model name manually.',
          ),
        );
      }
      return AiVisionConnectionResult(
        ok: false,
        message: tr(
          'Server membalas HTTP $code.',
          'Server responded with HTTP $code.',
        ),
      );
    } on DioException catch (e) {
      return AiVisionConnectionResult(
        ok: false,
        message: _formatNetworkError(e),
      );
    } catch (e) {
      return AiVisionConnectionResult(
        ok: false,
        message: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  /// Loads evenly-spaced sample page images across [chapters] (or [manga]'s
  /// single chapter), supporting both local/downloaded files and online pages.
  Future<List<AiVisionSampleImage>> loadSamplePageImages({
    required Manga manga,
    required List<Chapter> chapters,
    required MangaSource? source,
    required int sampleCount,
    void Function(String status)? onStatus,
  }) async {
    final targetCount = sampleCount.clamp(2, 12);
    if (chapters.isEmpty) {
      throw Exception(
        tr('Komik ini belum punya daftar chapter untuk dipindai.', 'This comic has no chapters to scan.'),
      );
    }

    final ordered = ChapterOrdering.sortAscending(
      chapters,
      mangaTitle: manga.title,
    );

    // Choose representative chapters: if 1 chapter (oneshot/doujin), sample
    // across it; if multiple chapters, sample start, middle, and latest.
    final chapterPicks = <Chapter>[];
    if (ordered.length == 1) {
      chapterPicks.add(ordered.first);
    } else if (ordered.length == 2) {
      chapterPicks.addAll(ordered);
    } else {
      chapterPicks.add(ordered.first);
      chapterPicks.add(ordered[ordered.length ~/ 2]);
      chapterPicks.add(ordered.last);
    }

    final pagePlans = <({PageItem page, String label})>[];
    final perChapterQuota = (targetCount / chapterPicks.length).ceil().clamp(1, targetCount);

    for (final ch in chapterPicks) {
      onStatus?.call(
        tr('Memuat daftar halaman ${ch.name}...', 'Loading pages for ${ch.name}...'),
      );
      List<PageItem> pages;
      if (ch.isDownloaded && ch.downloadPath.isNotEmpty) {
        pages = await LocalSource.loadPagesFromLocalPath(ch.downloadPath);
      } else if (source != null) {
        pages = await source.fetchChapterPages(ch);
      } else {
        pages = const [];
      }
      if (pages.isEmpty) continue;

      final indices = selectSampleIndices(pages.length, perChapterQuota);
      for (final idx in indices) {
        pagePlans.add((
          page: pages[idx],
          label: '${ch.name} • p.${idx + 1}/${pages.length}',
        ));
      }
    }

    if (pagePlans.isEmpty) {
      throw Exception(
        tr('Tidak ada halaman gambar yang bisa diambil dari komik ini.', 'No image pages could be loaded from this comic.'),
      );
    }

    // Trim cleanly to targetCount preserving chronological spread.
    final finalPlans = pagePlans.length <= targetCount
        ? pagePlans
        : [
            for (final idx in selectSampleIndices(pagePlans.length, targetCount))
              pagePlans[idx],
          ];

    final samples = <AiVisionSampleImage>[];
    for (var i = 0; i < finalPlans.length; i++) {
      final plan = finalPlans[i];
      onStatus?.call(
        tr(
          'Mengambil sampel gambar ${i + 1}/${finalPlans.length}...',
          'Fetching sample image ${i + 1}/${finalPlans.length}...',
        ),
      );
      final loaded = await _readPageBytes(plan.page);
      if (loaded == null) continue;
      if (loaded.bytes.length > _maxSingleImageBytes) continue;
      samples.add(
        AiVisionSampleImage(
          bytes: loaded.bytes,
          mimeType: loaded.mimeType,
          label: plan.label,
        ),
      );
    }

    if (samples.isEmpty) {
      throw Exception(
        tr(
          'Halaman sampel gagal dibaca atau format gambar tidak didukung (mis. AVIF).',
          'Sample pages failed to load or used an unsupported format (e.g. AVIF).',
        ),
      );
    }
    return samples;
  }

  Future<({Uint8List bytes, String mimeType})?> _readPageBytes(
    PageItem page,
  ) async {
    try {
      if (page.isMemory && page.memoryBytes != null) {
        final mime = detectImageMime(page.memoryBytes!, hintPath: page.localFilePath);
        if (mime == null) return null;
        return (bytes: page.memoryBytes!, mimeType: mime);
      }
      if (page.isLocal && page.localFilePath != null) {
        final file = File(page.localFilePath!);
        if (!await file.exists()) return null;
        final bytes = await file.readAsBytes();
        final mime = detectImageMime(bytes, hintPath: page.localFilePath);
        if (mime == null) return null;
        return (bytes: bytes, mimeType: mime);
      }
      final url = page.imageUrl?.trim() ?? '';
      if (url.isEmpty) return null;
      final resp = await _dio.get<List<int>>(
        url,
        options: Options(
          headers: page.headers,
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 25),
        ),
      );
      if ((resp.statusCode ?? 0) < 200 || (resp.statusCode ?? 0) >= 300) {
        return null;
      }
      final raw = resp.data;
      if (raw == null || raw.isEmpty) return null;
      final bytes = Uint8List.fromList(raw);
      final mime = detectImageMime(bytes, hintPath: url);
      if (mime == null) return null;
      return (bytes: bytes, mimeType: mime);
    } catch (_) {
      return null;
    }
  }

  /// Sends [images] in chronological order along with [candidateTags] to the
  /// configured OpenAI-compatible Vision endpoint and returns matched tag IDs.
  Future<AiVisionScanResult> scanMangaWithVision({
    required AiVisionConfig config,
    required Manga manga,
    required List<CustomTag> candidateTags,
    required List<AiVisionSampleImage> images,
    CancelToken? cancelToken,
  }) async {
    final base = normalizeBaseUrl(config.baseUrl);
    if (base.isEmpty || config.model.trim().isEmpty) {
      throw Exception(
        tr(
          'Atur URL server dan nama model AI Vision terlebih dahulu di Mode Lab.',
          'Configure AI Vision server URL and model name in Lab Mode first.',
        ),
      );
    }
    if (candidateTags.isEmpty) {
      throw Exception(
        tr(
          'Belum ada Tag Custom dengan kriteria AI Vision.',
          'No Custom Tags have an AI Vision criterion yet.',
        ),
      );
    }
    if (images.isEmpty) {
      throw Exception(
        tr('Tidak ada gambar sampel untuk dipindai.', 'No sample images to scan.'),
      );
    }

    final tagSpecs = candidateTags.map((t) {
      final criteria = t.aiPrompt.trim().isNotEmpty
          ? t.aiPrompt.trim()
          : (t.keywords.isNotEmpty
              ? 'Matches themes/keywords: ${t.keywords.join(", ")}'
              : 'Matches the theme "${t.name}"');
      return '- id=${t.id} | name="${t.name}" | criteria="$criteria"';
    }).join('\n');

    final synopsisSnippet = manga.description.trim().length > 400
        ? '${manga.description.trim().substring(0, 400)}...'
        : manga.description.trim();

    final promptText = '''
You are a comic/manga/doujinshi cataloging assistant for a personal library.
Inspect the ordered sample pages below (from beginning to end of the comic) AND any visible text in any language (English, Japanese, Indonesian, Russian, etc.) plus the metadata below.

Comic metadata:
- Title: ${manga.title}
${manga.originalTitle.isNotEmpty ? '- Original title: ${manga.originalTitle}\n' : ''}- Existing tags: ${manga.genres.isEmpty ? '(none)' : manga.genres.join(', ')}
${synopsisSnippet.isNotEmpty ? '- Synopsis: $synopsisSnippet\n' : ''}
Candidate custom tags to evaluate:
$tagSpecs

Rules:
1. Only include a tag id in "matched_ids" if the sampled pages or metadata clearly satisfy that tag's criteria (pay attention to visual progression across earlier vs later pages when criteria ask about stages/progression).
2. Reply with ONLY valid JSON in this exact shape (no markdown, no extra text):
{"matched_ids": [1], "reasons": {"1": "short 1-sentence reason"}}
If none match, reply: {"matched_ids": [], "reasons": {}}
''';

    final contentParts = <Map<String, dynamic>>[
      {'type': 'text', 'text': promptText},
    ];
    for (var i = 0; i < images.length; i++) {
      final img = images[i];
      contentParts.add({
        'type': 'text',
        'text': 'Sample ${i + 1}/${images.length} (${img.label}):',
      });
      contentParts.add({
        'type': 'image_url',
        'image_url': {
          'url': 'data:${img.mimeType};base64,${base64Encode(img.bytes)}',
        },
      });
    }

    final body = {
      'model': config.model.trim(),
      'temperature': 0.1,
      'max_tokens': 512,
      'messages': [
        {
          'role': 'user',
          'content': contentParts,
        },
      ],
    };

    try {
      final resp = await _dio.post<dynamic>(
        '$base/chat/completions',
        data: body,
        cancelToken: cancelToken,
        options: Options(headers: _authHeaders(config.apiKey)),
      );

      final code = resp.statusCode ?? 0;
      final respData = resp.data is String
          ? _tryDecodeJson(resp.data as String)
          : resp.data;

      if (code < 200 || code >= 300) {
        final errMsg = _extractApiErrorMessage(respData) ?? 'HTTP $code';
        if (code == 401 || code == 403) {
          throw Exception(
            tr(
              'Akses ditolak server AI (HTTP $code): $errMsg',
              'AI server denied access (HTTP $code): $errMsg',
            ),
          );
        }
        throw Exception(
          tr(
            'Server AI mengembalikan error (HTTP $code): $errMsg',
            'AI server returned error (HTTP $code): $errMsg',
          ),
        );
      }

      final rawReply = _extractAssistantText(respData);
      if (rawReply.isEmpty) {
        throw Exception(
          tr(
            'Model AI mengembalikan respons kosong (mungkin menolak gambar atau tidak mendukung Vision).',
            'AI model returned an empty response (it may have refused the images or does not support vision).',
          ),
        );
      }

      final parsed = extractJsonObject(rawReply);
      if (parsed == null) {
        throw Exception(
          tr(
            'Model AI tidak mengembalikan JSON yang valid (kemungkinan menolak konten atau perlu model Vision lain). Balasan: ${rawReply.length > 160 ? '${rawReply.substring(0, 160)}...' : rawReply}',
            'AI model did not return valid JSON (it may have refused the content or needs a vision model). Reply: ${rawReply.length > 160 ? '${rawReply.substring(0, 160)}...' : rawReply}',
          ),
        );
      }

      final validIds = candidateTags.map((t) => t.id).toSet();
      final matchedIds = <int>{};
      final rawIds = parsed['matched_ids'] ?? parsed['matched_tag_ids'];
      if (rawIds is List) {
        for (final v in rawIds) {
          final id = v is num ? v.toInt() : int.tryParse(v.toString());
          if (id != null && validIds.contains(id)) {
            matchedIds.add(id);
          }
        }
      }

      final reasons = <int, String>{};
      final rawReasons = parsed['reasons'];
      if (rawReasons is Map) {
        rawReasons.forEach((k, v) {
          final id = int.tryParse(k.toString());
          final txt = v?.toString().trim() ?? '';
          if (id != null && matchedIds.contains(id) && txt.isNotEmpty) {
            reasons[id] = txt;
          }
        });
      }

      return AiVisionScanResult(
        matchedTagIds: matchedIds,
        reasons: reasons,
        pagesScanned: images.length,
        rawResponse: rawReply,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        throw Exception(tr('Pemindaian dibatalkan.', 'Scan cancelled.'));
      }
      throw Exception(_formatNetworkError(e));
    }
  }

  dynamic _tryDecodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  String? _extractApiErrorMessage(dynamic data) {
    if (data is Map) {
      final err = data['error'];
      if (err is Map && err['message'] != null) {
        return err['message'].toString().trim();
      }
      if (err != null) return err.toString().trim();
      if (data['message'] != null) return data['message'].toString().trim();
    } else if (data is String && data.trim().isNotEmpty) {
      final s = data.trim();
      return s.length > 160 ? '${s.substring(0, 160)}...' : s;
    }
    return null;
  }

  String _extractAssistantText(dynamic data) {
    if (data is! Map) return '';
    final choices = data['choices'];
    if (choices is List && choices.isNotEmpty) {
      final first = choices.first;
      if (first is Map) {
        final msg = first['message'];
        if (msg is Map) {
          final content = msg['content'];
          if (content is String) return content.trim();
          if (content is List) {
            return content
                .whereType<Map>()
                .map((p) => (p['text'] ?? '').toString())
                .join('\n')
                .trim();
          }
        }
      }
    }
    return '';
  }

  String _formatNetworkError(DioException e) {
    final msg = e.message ?? e.error?.toString() ?? '';
    final lower = msg.toLowerCase();
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return tr(
        'Koneksi ke server AI timeout. Pastikan PC/server aktif atau kurangi jumlah halaman sampel.',
        'Connection to AI server timed out. Check that your PC/server is running or reduce sample pages.',
      );
    }
    if (lower.contains('refused') ||
        lower.contains('failed host lookup') ||
        lower.contains('unreachable') ||
        e.type == DioExceptionType.connectionError) {
      return tr(
        'Tidak bisa menjangkau server AI. Pastikan HP & PC di Wi-Fi/Hotspot yang sama, Ollama sudah set OLLAMA_HOST=0.0.0.0 (atau LM Studio aktifkan Serve on Local Network), dan port diizinkan di Firewall.',
        'Cannot reach AI server. Make sure phone & PC share the same Wi-Fi/Hotspot, Ollama uses OLLAMA_HOST=0.0.0.0 (or LM Studio Serve on Local Network), and Windows Firewall allows the port.',
      );
    }
    return msg.isNotEmpty ? msg : e.toString();
  }
}
