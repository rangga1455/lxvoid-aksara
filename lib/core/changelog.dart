import 'l10n/app_language.dart';

/// Release notes bundled in the app, newest first.
///
/// Shown once after an update ("Yang Baru") and from About. Kept in the app
/// instead of fetched from GitHub so it works offline. Keep CHANGELOG.md in
/// the repository root in step with this list.
class ChangelogEntry {
  const ChangelogEntry({
    required this.version,
    required this.date,
    required this.sections,
    this.sectionsEn,
  });

  final String version;

  /// ISO date, e.g. 2026-12-19.
  final String date;

  /// Section title -> bullet points (Indonesian).
  final Map<String, List<String>> sections;

  /// Optional English release notes matching [sections].
  final Map<String, List<String>>? sectionsEn;

  Map<String, List<String>> get localizedSections =>
      AppLang.isEnglish && sectionsEn != null ? sectionsEn! : sections;
}

const List<ChangelogEntry> kChangelog = [
  ChangelogEntry(
    version: '1.3.4',
    date: '2027-01-01',
    sections: {
      'Baru': [
        'Pemilih & autocomplete tag pada filter sumber berbasis kolom teks (Groups, Artists, Series, Characters, Male/Female Tags, Tags): ketik beberapa huruf untuk saran otomatis lengkap jumlah komik, atau buka menu Pilih (Populer & A–Z) untuk memilih sertakan/kecualikan tanpa mengetik manual.',
        'Tombol "Buat kategori baru" langsung di dalam dialog Pilih Kategori (dari tombol Tambah ke Koleksi di halaman detail komik maupun pindah kategori massal di Koleksi), otomatis tersimpan dan tercentang tanpa perlu bolak-balik ke Pengaturan.',
        'Potong chapter panjang otomatis per Bagian (default 40 halaman, dapat diatur di Pengaturan Cepat Reader & Pengaturan → Reader) untuk galeri ratusan halaman: Reader dan preview grid hanya merender 1 bagian aktif serta membersihkan cache gambar antar-bagian agar lebih ringan dan HP tidak cepat panas.',
      ],
    },
    sectionsEn: {
      'New': [
        'Tag picker and live autocomplete for text-based taxonomy filters (Groups, Artists, Series, Characters, Male/Female Tags, Tags): type a few letters for instant suggestions with counts, or open Browse (Popular & A–Z) to include/exclude tags without manual typing.',
        'Added inline "Create new category" directly inside the Choose Category dialog (from Add to Library on Comic Detail and bulk category move in Library), immediately saving and selecting the new category without leaving the screen.',
        'Automatic long-chapter splitting into bite-sized Parts (default 40 pages, configurable in Reader Quick Settings & Settings → Reader) for 100+ page single-chapter galleries: Reader and page preview grid render one active part at a time and clear decoded image caches between parts to reduce lag and device heat.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.3.3',
    date: '2026-12-25',
    sections: {
      'Perbaikan': [
        'Perbaiki filter multi-tag dan multi-genre pada beberapa sumber agar menampilkan hasil gabungan (AND) yang memiliki seluruh tag terpilih, bukan hasil terpisah (OR).',
        'Tambahkan penyaringan irisan tag otomatis dan penelusuran halaman lanjutan pada mesin ekstensi Android maupun tampilan daftar sumber agar hasil multi-tag tetap akurat dan tidak terlihat kosong.',
      ],
    },
    sectionsEn: {
      'Fixes': [
        'Fixed multi-tag and multi-genre filtering across sources to return strict intersection (AND) matches containing every selected tag instead of separate (OR) results.',
        'Added automatic tag-intersection filtering and follow-up pagination across both the Android extension engine and source browsing so multi-tag queries stay accurate without appearing empty.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.3.2',
    date: '2026-12-21',
    sections: {
      'Perbaikan': [
        'Perbaiki urutan daftar chapter yang sebelumnya terbalik di beberapa sumber: Chapter 1 kini tampil konsisten dari atas (tombol urut tetap tersedia) dengan pengenalan nomor chapter yang lebih akurat untuk angka di judul, desimal, prolog, maupun format CJK.',
        'Perbaiki chapter baru dan seri tertentu yang gagal dibuka, tidak muncul, atau berhenti di halaman kosong akibat cache HTTP basi, pengalihan halaman login, maupun pemanggilan pembaruan serentak pada mesin ekstensi Android.',
        'Sesi cookie WebView internal kini tersimpan permanen lintas sesi (termasuk HTTP/HTTPS dan subdomain www) serta otomatis menyegarkan cache saat kembali ke aplikasi.',
        'Tambahkan pesan yang jelas beserta tombol Buka di WebView dan Coba Lagi pada halaman Detail dan Reader saat sumber membutuhkan login/verifikasi atau halaman belum tersedia, serta perkuat proxy gambar terhadap URL berspasi, respons HTML non-gambar, dan kecocokan header Referer.',
      ],
    },
    sectionsEn: {
      'Fixes': [
        'Fixed reversed chapter ordering across sources: Chapter 1 now consistently starts at the top by default (sort toggle preserved) with accurate chapter number parsing for title numbers, decimals, prologues, and CJK formats.',
        'Fixed newly released chapters and gated series failing to load, disappearing, or showing empty pages due to stale HTTP caches, login redirects, or concurrent update requests in the Android extension engine.',
        'Built-in WebView cookies now persist across restarts (including HTTP/HTTPS and www/apex hosts) and automatically bypass stale caches upon returning to the app.',
        'Added clear guidance with Open in WebView and Retry actions on Detail and Reader screens when a source requires sign-in/verification or returns no pages, plus image proxy hardening for unencoded spaces, HTML responses, and Referer retries.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.3.1',
    date: '2026-12-21',
    sections: {
      'Perbaikan': [
        'Perbaiki WebView internal Android yang gagal memuat situs terblokir ISP (net::ERR_CONNECTION_CLOSED): WebView kini otomatis melewati proxy DoH lokal bawaan aplikasi (Cloudflare/Google/Quad9/AdGuard) tanpa perlu mengaktifkan Private DNS HP.',
      ],
    },
    sectionsEn: {
      'Fixes': [
        'Fixed Android built-in WebView failing with net::ERR_CONNECTION_CLOSED on ISP DNS-blocked sites: WebView now automatically routes through the app\'s local DoH proxy (Cloudflare/Google/Quad9/AdGuard) without requiring Android Private DNS.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.3.0',
    date: '2026-12-21',
    sections: {
      'Baru': [
        'WebView Internal (Android): buka halaman sumber langsung di dalam aplikasi (untuk melewati tantangan Cloudflare/403 atau login) dengan sinkronisasi cookie otomatis ke mesin ekstensi.',
        'Log Crash & Diagnostik: catat error aplikasi dan ekstensi secara otomatis, lengkap dengan halaman inspeksi, salin, ekspor (.txt), dan hapus di Pengaturan → Lanjutan.',
        'Filter Multi-Kategori, Multi-Tag & Urutan: dukung pilih banyak kategori/tag (sertakan & kecualikan) serta pengurutan pada sumber berbasis taksonomi (WP), plus bagian Filter & Urutkan Tambahan (Status, Urutkan, Multi-Tag) untuk sumber yang filternya terbatas.',
        'Impor Backup Mihon (.tachibk): pindahkan koleksi, kategori, status baca, bookmark, dan riwayat dari file .tachibk / .proto.gz di Pengaturan → Data dan penyimpanan.',
        'Manajemen Penyimpanan & Unduhan: lihat ukuran unduhan per judul komik, hapus unduhan per komik, dan bersihkan cache gambar dari satu halaman.',
        'Reader: kunci orientasi layar (Otomatis / Potret / Lanskap) dan opsi Ketuk Atas/Bawah untuk Gulir pada mode Webtoon.',
        'Riwayat Pencarian di Pencarian Global & Pencarian Sumber, serta aksi "Tandai chapter sebelumnya dibaca" di menu ⋮ chapter.',
      ],
      'Perbaikan & Tampilan': [
        'Muat filter dinamis lebih andal (tidak lagi terjebak filter kosong atau tag tidak lengkap pada sumber berbasis taksonomi maupun tag teks), lengkap dengan pemilih cari cepat dan penghilangan duplikat.',
        'Ketuk tag pada detail komik kini akurat untuk sumber filter dropdown, multi-tag, maupun filter teks bertanda gender.',
        'Hapus kotak pencarian besar duplikat di tab Jelajah (pencarian lintas sumber tetap lewat ikon bola dunia kanan atas), hapus tombol Filter ganda di AppBar sumber, hapus tombol Impor ganda di Local Source, dan pisahkan fungsi Reset dengan muat ulang filter.',
      ],
    },
    sectionsEn: {
      'New': [
        'Built-in Android WebView: open source pages inside the app (for Cloudflare/403 challenges or login) with automatic cookie sync back to the extension engine.',
        'Crash & Diagnostic Logs: automatically records app and extension errors with view, copy, export (.txt), and clear controls in Settings → Advanced.',
        'Multi-Category, Multi-Tag & Sort Filters: supports multi-select include/exclude categories, tags, and sorting on taxonomy-based (WP) sources, plus an Extra Filters & Sort fallback (Status, Sort, Multi-Tag) for sources with limited native filters.',
        'Mihon Backup Import (.tachibk): migrate library, categories, read progress, bookmarks, and history from .tachibk / .proto.gz files in Settings → Data & storage.',
        'Storage & Download Manager: inspect offline download size per comic, delete downloads per title, and clear image cache from one screen.',
        'Reader: screen orientation lock (Auto / Portrait / Landscape) and Tap Top/Bottom to Scroll in Webtoon mode.',
        'Recent Searches in Global Search and Source Search, plus "Mark previous chapters as read" in the chapter ⋮ menu.',
      ],
      'Fixes & Polish': [
        'More reliable dynamic filter loading (fixes empty filter lists and missing tags on taxonomy and text-tag sources), with searchable dropdown pickers and option deduplication.',
        'Tapping tags on comic details now accurately matches dropdown filters, multi-tag groups, and gender-symbol text filters.',
        'Removed the duplicate global search box in Browse (cross-source search stays on the top-right globe icon), removed duplicate AppBar Filter and Local Source Import buttons, and separated Reset from manual filter reload.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.2.2',
    date: '2026-12-20',
    sections: {
      'Performa': [
        'Atasi lag berat saat membuka komik 1 chapter ratusan halaman (seperti Hitomi.la): halaman yang belum tampil tidak lagi menyusut 0 px dan memicu pemuatan semua gambar sekaligus.',
        'Batasi decode AVIF (libavif) maksimal 2 gambar bersamaan, deteksi URL AVIF melalui proxy lokal secara langsung, dan hentikan preload berlebih saat menggulir cepat atau menggeser slider halaman.',
        'Resolusi URL gambar halaman di ekstensi native Android kini berjalan sesuai permintaan (on-demand) dengan cache LRU sehingga chapter besar terbuka jauh lebih cepat.',
        'Gulir webtoon kini memperbarui indikator halaman tanpa membangun ulang seluruh daftar halaman dan menunda penulisan progres ke database agar tidak tersendat.',
      ],
      'Perbaikan': [
        'Perbaiki tombol bawah (Reset / Batal / Terapkan) di sheet Filter Sumber dan Pemilih Bahasa agar tidak bertabrakan dengan bar navigasi 3 tombol Android, serta naik otomatis saat keyboard terbuka.',
        'Tambahkan ruang aman bawah pada Pengaturan Sumber, sheet Pindah Sumber, sheet Filter Pencarian Global, dan lencana nomor halaman reader agar tidak tertutup bar navigasi Android.',
      ],
    },
    sectionsEn: {
      'Performance': [
        'Fixed severe lag on single-chapter galleries with hundreds of pages (such as Hitomi.la): unloaded pages keep a stable placeholder height instead of collapsing to 0 px and mounting every page at once.',
        'Capped concurrent native AVIF (libavif) decodes to 2, detected proxied AVIF URLs directly without doomed decode attempts, and deduplicated/throttled preloading during fast scrolling and slider scrubbing.',
        'Native Android extensions now resolve lazy page image URLs on demand with an LRU cache so large chapters open immediately.',
        'Webtoon scrolling updates the page indicator without rebuilding the entire list and debounces database progress writes for smoother scrolling.',
      ],
      'Fixes': [
        'Fixed bottom footer buttons (Reset / Cancel / Apply) in Source Filter and Language Picker sheets colliding with Android\'s 3-button navigation bar, and added keyboard inset padding.',
        'Added bottom safe-area and keyboard insets to Source Settings, Migrate Search, Global Search Filters, and the floating reader page indicator.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.2.1',
    date: '2026-12-20',
    sections: {
      'Perbaikan': [
        'Perbaiki tambah repositori: mendukung tautan mihon:// & tachiyomi://, URL GitHub /blob/ & ?raw=true, repo.json, fallback otomatis dari index.min.json ke index.json, cek duplikat, dan tombol Tambah yang tetap terlihat saat keyboard HP terbuka.',
        'Bar navigasi Android kini edge-to-edge transparan menyatu dengan tampilan aplikasi (tidak lagi blok hitam pekat), lengkap dengan ruang scroll bawah agar item terakhir tidak tertutup tombol.',
        'Terjemahan bahasa Inggris dilengkapi: kategori bawaan (Reading & Favorites), subtitle sumber multi-bahasa, opsi DoH, isi dialog Yang Baru, notifikasi chapter baru di latar belakang, serta pesan unduhan dan backup.',
        'Tambahkan pintasan "Kelola / Tambah Repo…" di dropdown repo tab Pasang Sumber dan indikator muat ulang saat repo baru ditambahkan.',
      ],
    },
    sectionsEn: {
      'Fixes': [
        'Fixed adding repositories: supports mihon:// & tachiyomi:// links, GitHub /blob/ & ?raw=true URLs, repo.json, automatic fallback from index.min.json to index.json, duplicate checks, and keeping the Add button reachable with the mobile keyboard open.',
        'Android system navigation bar is now translucent edge-to-edge (no solid black bar), with bottom scroll insets so the last row clears navigation buttons cleanly.',
        'Completed English translations: built-in library categories (Reading & Favorites), multi-language source subtitle, DoH off option, What\'s new changelog, background chapter update notifications, and download/backup messages.',
        'Added a "Manage / add repos…" shortcut to the mobile Extensions repo dropdown and a refresh progress bar while newly added repos load.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.2.0',
    date: '2026-12-20',
    sections: {
      'Baru': [
        'Ganti bahasa aplikasi: Bahasa Indonesia atau English, lewat Lainnya → Bahasa / Language atau Pengaturan → Tampilan.',
        'Pengguna baru otomatis mendapat bahasa sesuai bahasa HP (HP berbahasa Indonesia → Bahasa Indonesia, lainnya → English).',
        'Kolom "Cari komik di semua sumber" yang besar di tab Jelajah, plus panduan "Mulai di sini" untuk pengguna baru.',
        'Tombol Sumber Lain kini bertuliskan dan ada di bawah tombol Tambah ke Koleksi.',
        'Komik yang tidak punya chapter di sumbernya menampilkan penjelasan dan tombol "Cari di sumber lain".',
      ],
      'Tampilan': [
        'Nama menu lebih mudah dipahami: Koleksi, Update, Riwayat, Jelajah, Lainnya, Pasang Sumber, Pindah Sumber.',
        'Tombol Chapter / Halaman / Bookmark di detail komik diberi label.',
        'Baris chapter lebih ringkas: preview dan bookmark pindah ke tombol ⋮.',
        'Panel bawah reader tidak tembus pandang lagi, dan label kecepatan gulir otomatis lebih jelas.',
        'Menu dobel di Lainnya dan Pengaturan dirapikan (Kategori dan Backup kini hanya di Pengaturan).',
      ],
      'Performa': [
        'Grid Halaman (preview) tidak patah-patah lagi saat memuat gambar: gambar dimuat bergiliran dan seukuran kotaknya.',
        'Strip webtoon yang sangat panjang di reader dibatasi ukurannya agar tidak menghabiskan RAM.',
        'Gambar AVIF ikut diperkecil saat ditampilkan sebagai thumbnail.',
        'Pencarian Sumber Lain menunggu maksimal 15 detik per sumber (sebelumnya 30 detik).',
      ],
      'Perbaikan': [
        'Tulisan tab "Pasang Sumber" dan "Pindah Sumber" tidak terpotong/blur lagi.',
        'Pesan "Tidak ada chapter yang sesuai filter" yang menyesatkan saat sumber memang kosong.',
      ],
    },
    sectionsEn: {
      'New': [
        'Switch app language between Bahasa Indonesia and English via More → Bahasa / Language or Settings → Appearance.',
        'Fresh installs automatically follow the device language (Indonesian devices get Bahasa Indonesia, others get English).',
        'Large "Search comics in all sources" bar in Browse, plus a "Start here" quick guide for new users.',
        'Other Sources button is now clearly labelled right below Add to Library.',
        'Comics with no chapters on their source now explain why and offer a "Search other sources" button.',
      ],
      'UI': [
        'Clearer navigation labels: Library, Updates, History, Browse, More, Extensions, Migrate.',
        'Chapter / Pages / Bookmarks buttons on comic details now carry text labels.',
        'Cleaner chapter rows: preview and bookmark actions moved to the ⋮ menu.',
        'Solid reader bottom bar and clearer auto-scroll speed label.',
        'Removed duplicate Category and Backup entries between More and Settings.',
      ],
      'Performance': [
        'Smooth Pages preview grid: thumbnails load in small batches at tile size.',
        'Very tall webtoon strips are decode-capped to keep RAM usage low.',
        'AVIF thumbnails are downscaled on decode.',
        'Other Sources search timeout reduced from 30 s to 15 s per source.',
      ],
      'Fixes': [
        'Browse tab labels are no longer clipped or faded on narrow phones.',
        'Fixed misleading "No chapters match the filter" message when a source has no chapters.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.1.0',
    date: '2026-12-19',
    sections: {
      'Baru': [
        'Sumber Lain: tombol di detail komik untuk melihat komik yang sama di semua source, lengkap dengan jumlah chapter dan chapter terbaru.',
        'Pindahkan komik di Library ke source lain langsung dari layar Sumber Lain.',
        'Global Search punya filter genre (sertakan/kecualikan), status, bahasa source, dan opsi sembunyikan source tanpa hasil.',
        'Cari berdasarkan genre saja tanpa mengetik judul.',
        'Dialog "Yang Baru" seperti ini setelah aplikasi diperbarui.',
      ],
      'Perbaikan': [
        'Notifikasi kecil (snackbar) setelah cek pembaruan tidak lagi menumpuk dan selalu hilang sendiri.',
      ],
    },
    sectionsEn: {
      'New': [
        'Other Sources: find the same comic across all active sources with chapter counts and latest chapters.',
        'Migrate library comics directly from the Other Sources screen.',
        'Global Search filters for include/exclude genres, status, source language, and hiding empty sources.',
        'Browse by genre alone without typing a title.',
        '"What\'s new" dialog shown automatically after updating the app.',
      ],
      'Fixes': [
        'Update-check snackbars no longer stack and always dismiss automatically.',
      ],
    },
  ),
  ChangelogEntry(
    version: '1.0.0',
    date: '2026-12-18',
    sections: {
      'Rilis perdana': [
        'Pemuat extension Mihon (.apk) langsung di Android tanpa PC.',
        'DNS over HTTPS multi-provider dengan fallback otomatis.',
        'Auto-update APK dari GitHub Releases dan notifikasi chapter baru di latar belakang.',
        'Reader webtoon & halaman, auto-scroll, filter malam, tombol volume.',
        'Library multi-select, statistik baca, unduhan .cbz, backup & restore.',
      ],
    },
    sectionsEn: {
      'Initial release': [
        'Native on-device Mihon (.apk) extension loader on Android without a PC.',
        'Multi-provider DNS over HTTPS with automatic failover.',
        'GitHub Releases APK auto-updater and background chapter update notifications.',
        'Webtoon and paged reader with auto-scroll, night filter, and volume-key paging.',
        'Multi-select library, reading stats, .cbz downloads, and backup & restore.',
      ],
    },
  ),
];

/// Entries newer than [lastSeen] and not newer than [current], newest first.
///
/// Returns an empty list on a fresh install ([lastSeen] empty) or when the
/// version did not change.
List<ChangelogEntry> changelogSince(
  String lastSeen,
  String current, {
  List<ChangelogEntry> entries = kChangelog,
}) {
  if (lastSeen.trim().isEmpty) return const [];
  if (compareVersions(current, lastSeen) <= 0) return const [];
  return entries
      .where(
        (e) =>
            compareVersions(e.version, lastSeen) > 0 &&
            compareVersions(e.version, current) <= 0,
      )
      .toList();
}

/// Compares dotted numeric versions ("1.10.0" > "1.9.2"). A leading "v" and
/// any "+build" or "-suffix" are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[+-]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final pa = parts(a);
  final pb = parts(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}
