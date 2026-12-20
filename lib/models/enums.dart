import '../core/l10n/app_language.dart';

enum ReaderMode {
  webtoon('webtoon', 'Webtoon (Long Strip)', 'Webtoon (long strip)'),
  mangaRtl('manga_rtl', 'Manga (Kanan ke Kiri)', 'Manga (right to left)'),
  comicLtr('comic_ltr', 'Komik (Kiri ke Kanan)', 'Comic (left to right)'),
  doublePageRtl('double_rtl', '2 Halaman (Manga RTL)', '2 pages (manga RTL)'),
  doublePageLtr('double_ltr', '2 Halaman (Komik LTR)', '2 pages (comic LTR)');

  const ReaderMode(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

  static ReaderMode fromCode(String? code) {
    return ReaderMode.values.firstWhere(
      (e) => e.code == code,
      orElse: () => ReaderMode.webtoon,
    );
  }
}

enum MangaStatus {
  unknown('unknown', 'Tidak Diketahui', 'Unknown'),
  ongoing('ongoing', 'Berlangsung', 'Ongoing'),
  completed('completed', 'Tamat', 'Completed'),
  hiatus('hiatus', 'Hiatus', 'Hiatus'),
  cancelled('cancelled', 'Dibatalkan', 'Cancelled');

  const MangaStatus(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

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
  compactGrid('compact_grid', 'Compact Grid', 'Compact grid'),
  comfortableGrid('comfortable_grid', 'Comfortable Grid', 'Comfortable grid'),
  list('list', 'List', 'List');

  const LibraryDisplayMode(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

  static LibraryDisplayMode fromCode(String? code) {
    return LibraryDisplayMode.values.firstWhere(
      (e) => e.code == code,
      orElse: () => LibraryDisplayMode.compactGrid,
    );
  }
}

enum LibrarySortBy {
  alphabetical('alphabetical', 'Abjad (A-Z)', 'Alphabetical (A-Z)'),
  lastRead('last_read', 'Terakhir Dibaca', 'Last read'),
  unreadCount('unread_count', 'Jumlah Belum Dibaca', 'Unread count'),
  dateAdded('date_added', 'Tanggal Ditambahkan', 'Date added'),
  lastUpdated('last_updated', 'Terakhir Diperbarui', 'Last updated');

  const LibrarySortBy(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

  static LibrarySortBy fromCode(String? code) {
    return LibrarySortBy.values.firstWhere(
      (e) => e.code == code,
      orElse: () => LibrarySortBy.alphabetical,
    );
  }
}

enum AppThemeOption {
  system('system', 'Ikuti Sistem', 'Follow system'),
  light('light', 'Terang', 'Light'),
  dark('dark', 'Gelap', 'Dark'),
  amoled('amoled', 'AMOLED Hitam Pekat', 'AMOLED pure black');

  const AppThemeOption(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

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
  black('black', 'Hitam', 'Black', 0xFF000000),
  darkGray('dark_gray', 'Abu Gelap', 'Dark gray', 0xFF18181B),
  white('white', 'Putih', 'White', 0xFFFFFFFF),
  sepia('sepia', 'Sepia Lembut', 'Soft sepia', 0xFFF4ECD8);

  const ReaderBgOption(this.code, this._labelId, this._labelEn, this.colorValue);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);
  final int colorValue;

  static ReaderBgOption fromCode(String? code) {
    return ReaderBgOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => ReaderBgOption.black,
    );
  }
}

enum DohProviderOption {
  none('none', 'Nonaktif (DNS Sistem)', 'Off (System DNS)', '', ''),
  cloudflare(
    'cloudflare',
    'Cloudflare (1.1.1.1)',
    'Cloudflare (1.1.1.1)',
    'https://1.1.1.1/dns-query',
    'https://cloudflare-dns.com/dns-query',
  ),
  google(
    'google',
    'Google (8.8.8.8)',
    'Google (8.8.8.8)',
    'https://8.8.8.8/resolve',
    'https://dns.google/resolve',
  ),
  quad9(
    'quad9',
    'Quad9 (9.9.9.9)',
    'Quad9 (9.9.9.9)',
    'https://9.9.9.9:5053/dns-query',
    'https://dns.quad9.net:5053/dns-query',
  ),
  adguard(
    'adguard',
    'AdGuard DNS',
    'AdGuard DNS',
    'https://94.140.14.14/resolve',
    'https://dns.adguard-dns.com/resolve',
  );

  const DohProviderOption(
    this.code,
    this._labelId,
    this._labelEn,
    this.primaryEndpoint,
    this.fallbackEndpoint,
  );

  final String code;
  final String _labelId;
  final String _labelEn;
  final String primaryEndpoint;
  final String fallbackEndpoint;

  String get label => tr(_labelId, _labelEn);

  static DohProviderOption fromCode(String? code) {
    return DohProviderOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => DohProviderOption.cloudflare,
    );
  }
}

enum DateFormatOption {
  relative('relative', 'Relatif (2 jam lalu)', 'Relative (2 hours ago)'),
  dmy('dmy', 'DD/MM/YYYY (19/12/2026)', 'DD/MM/YYYY (19/12/2026)'),
  ymd('ymd', 'YYYY-MM-DD (2026-12-19)', 'YYYY-MM-DD (2026-12-19)'),
  pretty('pretty', '19 Des 2026', '19 Dec 2026');

  const DateFormatOption(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

  static DateFormatOption fromCode(String? code) {
    return DateFormatOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => DateFormatOption.relative,
    );
  }
}

enum ReaderOrientationOption {
  auto('auto', 'Otomatis (Ikuti Perangkat)', 'Auto (follow device)'),
  portrait('portrait', 'Kunci Potret', 'Lock portrait'),
  landscape('landscape', 'Kunci Lanskap', 'Lock landscape');

  const ReaderOrientationOption(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);

  static ReaderOrientationOption fromCode(String? code) {
    return ReaderOrientationOption.values.firstWhere(
      (e) => e.code == code,
      orElse: () => ReaderOrientationOption.auto,
    );
  }
}

enum LocalBrowseSortOption {
  sourceDefault('default', 'Bawaan Sumber', 'Source default'),
  titleAsc('title_asc', 'Judul (A–Z)', 'Title (A–Z)'),
  titleDesc('title_desc', 'Judul (Z–A)', 'Title (Z–A)');

  const LocalBrowseSortOption(this.code, this._labelId, this._labelEn);
  final String code;
  final String _labelId;
  final String _labelEn;

  String get label => tr(_labelId, _labelEn);
}
