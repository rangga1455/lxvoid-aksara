enum DownloadStatus {
  queued,
  downloading,
  paused,
  completed,
  failed,
  cancelled,
}

class DownloadTask {
  const DownloadTask({
    required this.chapterId,
    required this.mangaId,
    required this.sourceId,
    required this.mangaTitle,
    required this.chapterName,
    required this.chapterUrl,
    this.status = DownloadStatus.queued,
    this.downloadedPages = 0,
    this.totalPages = 0,
    this.errorMessage,
  });

  final String chapterId;
  final String mangaId;
  final String sourceId;
  final String mangaTitle;
  final String chapterName;
  final String chapterUrl;
  final DownloadStatus status;
  final int downloadedPages;
  final int totalPages;
  final String? errorMessage;

  double get progress =>
      totalPages > 0 ? (downloadedPages / totalPages).clamp(0.0, 1.0) : 0.0;

  DownloadTask copyWith({
    DownloadStatus? status,
    int? downloadedPages,
    int? totalPages,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadTask(
      chapterId: chapterId,
      mangaId: mangaId,
      sourceId: sourceId,
      mangaTitle: mangaTitle,
      chapterName: chapterName,
      chapterUrl: chapterUrl,
      status: status ?? this.status,
      downloadedPages: downloadedPages ?? this.downloadedPages,
      totalPages: totalPages ?? this.totalPages,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}
