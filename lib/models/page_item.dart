import 'dart:typed_data';

class PageItem {
  const PageItem({
    required this.index,
    this.imageUrl,
    this.localFilePath,
    this.memoryBytes,
    this.headers = const {},
  });

  final int index;
  final String? imageUrl;
  final String? localFilePath;
  final Uint8List? memoryBytes;
  final Map<String, String> headers;

  bool get isLocal => localFilePath != null && localFilePath!.isNotEmpty;
  bool get isMemory => memoryBytes != null && memoryBytes!.isNotEmpty;
}

class SourceMangaPage {
  const SourceMangaPage({
    required this.items,
    this.hasNextPage = false,
  });

  final List<dynamic> items;
  final bool hasNextPage;
}
