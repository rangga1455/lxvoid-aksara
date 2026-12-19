enum ReaderMode {
  webtoon('webtoon', 'Webtoon (Long Strip)'),
  mangaRtl('manga_rtl', 'Manga (Kanan ke Kiri)'),
  comicLtr('comic_ltr', 'Komik (Kiri ke Kanan)'),
  doublePageRtl('double_rtl', '2 Halaman (Manga RTL)'),
  doublePageLtr('double_ltr', '2 Halaman (Komik LTR)');

  const ReaderMode(this.code, this.label);
  final String code;
  final String label;

  static ReaderMode fromCode(String? code) {
    return ReaderMode.values.firstWhere(
      (e) => e.code == code,
      orElse: () => ReaderMode.webtoon,
    );
  }
}

enum MangaStatus {
  unknown('unknown', 'Tidak Diketahui'),
  ongoing('ongoing', 'Berlangsung'),
  completed('completed', 'Tamat'),
  hiatus('hiatus', 'Hiatus'),
  cancelled('cancelled', 'Dibatalkan');

  const MangaStatus(this.code, this.label);
  final String code;
  final String label;

  static MangaStatus fromString(String? raw) {
    final normalized = (raw ?? '').toLowerCase().trim();
    if (normalized.contains('ongoing') ||
        normalized.contains('publishing') ||
        normalized.contains('berlangsung')) {
      return MangaStatus.ongoing;
    }
    if (normalized.contains('completed') ||
        normalized.contains('finished') ||
        normalized.contains('tamat')) {
      return MangaStatus.completed;
    }
    if (normalized.contains('hiatus')) {
      return MangaStatus.hiatus;
    }
    if (normalized.contains('cancel') || normalized.contains('discontinued')) {
      return MangaStatus.cancelled;
    }
    return MangaStatus.unknown;
  }
}

enum LibraryDisplayMode {
  compactGrid('compact_grid', 'Compact Grid'),
  comfortableGrid('comfortable_grid', 'Comfortable Grid'),
  list('list', 'List');

  const LibraryDisplayMode(this.code, this.label);
  final String code;
  final String label;

  static LibraryDisplayMode fromCode(String? code) {
    return LibraryDisplayMode.values.firstWhere(
      (e) => e.code == code,
      orElse: () => LibraryDisplayMode.compactGrid,
    );
  }
}

enum LibrarySortBy {
  alphabetical('alphabetical', 'Abjad (A-Z)'),
  lastRead('last_read', 'Terakhir Dibaca'),
  unreadCount('unread_count', 'Jumlah Belum Dibaca'),
  dateAdded('date_added', 'Tanggal Ditambahkan'),
  lastUpdated('last_updated', 'Terakhir Diperbarui');

  const LibrarySortBy(this.code, this.label);
  final String code;
  final String label;

  static LibrarySortBy fromCode(String? code) {
    return LibrarySortBy.values.firstWhere(
      (e) => e.code == code,
      orElse: () => LibrarySortBy.alphabetical,
    );
  }
}

enum AppThemeOption {
  system('system', 'Ikuti Sistem'),
  light('light', 'Terang'),
  dark('dark', 'Gelap'),
  amoled('amoled', 'AMOLED Hitam Pekat');

  const AppThemeOption(this.code, this.label);
  final String code;
  final String label;

  static AppThemeOption fromCode(String? code) {
    return AppThemeOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => AppThemeOption.dark,
    );
  }
}

enum AccentOption {
  indigo('indigo', 'Indigo (Mihon)', 0xFF5C6BC0),
  teal('teal', 'Teal', 0xFF26A69A),
  crimson('crimson', 'Crimson', 0xFFEF5350),
  amber('amber', 'Amber', 0xFFFFB300),
  violet('violet', 'Violet', 0xFF7E57C2),
  emerald('emerald', 'Emerald', 0xFF43A047);

  const AccentOption(this.code, this.label, this.colorValue);
  final String code;
  final String label;
  final int colorValue;

  static AccentOption fromCode(String? code) {
    return AccentOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => AccentOption.indigo,
    );
  }
}

enum ReaderBgOption {
  black('black', 'Hitam', 0xFF000000),
  darkGray('dark_gray', 'Abu Gelap', 0xFF18181B),
  white('white', 'Putih', 0xFFFFFFFF),
  sepia('sepia', 'Sepia Lembut', 0xFFF4ECD8);

  const ReaderBgOption(this.code, this.label, this.colorValue);
  final String code;
  final String label;
  final int colorValue;

  static ReaderBgOption fromCode(String? code) {
    return ReaderBgOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => ReaderBgOption.black,
    );
  }
}

enum DohProviderOption {
  none('none', 'Nonaktif (DNS Sistem)', '', ''),
  cloudflare(
    'cloudflare',
    'Cloudflare (1.1.1.1)',
    'https://1.1.1.1/dns-query',
    'https://cloudflare-dns.com/dns-query',
  ),
  google(
    'google',
    'Google (8.8.8.8)',
    'https://8.8.8.8/resolve',
    'https://dns.google/resolve',
  ),
  quad9(
    'quad9',
    'Quad9 (9.9.9.9)',
    'https://9.9.9.9:5053/dns-query',
    'https://dns.quad9.net:5053/dns-query',
  ),
  adguard(
    'adguard',
    'AdGuard DNS',
    'https://94.140.14.14/resolve',
    'https://dns.adguard-dns.com/resolve',
  );

  const DohProviderOption(
    this.code,
    this.label,
    this.primaryEndpoint,
    this.fallbackEndpoint,
  );

  final String code;
  final String label;
  final String primaryEndpoint;
  final String fallbackEndpoint;

  static DohProviderOption fromCode(String? code) {
    return DohProviderOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => DohProviderOption.cloudflare,
    );
  }
}

enum DateFormatOption {
  relative('relative', 'Relatif (2 jam lalu)'),
  dmy('dmy', 'DD/MM/YYYY (19/12/2026)'),
  ymd('ymd', 'YYYY-MM-DD (2026-12-19)'),
  pretty('pretty', '19 Des 2026');

  const DateFormatOption(this.code, this.label);
  final String code;
  final String label;

  static DateFormatOption fromCode(String? code) {
    return DateFormatOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => DateFormatOption.relative,
    );
  }
}
