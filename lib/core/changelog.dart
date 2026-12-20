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
  });

  final String version;

  /// ISO date, e.g. 2026-12-19.
  final String date;

  /// Section title -> bullet points.
  final Map<String, List<String>> sections;
}

const List<ChangelogEntry> kChangelog = [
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
