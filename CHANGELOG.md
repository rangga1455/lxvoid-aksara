# Riwayat Perubahan

Catatan yang sama juga tampil di aplikasi: dialog **Yang Baru** setelah update, dan **Lainnya → Tentang → Riwayat Perubahan**.

## v1.2.2 — 2026-12-20

### Performa
- Atasi lag berat saat membuka komik 1 chapter ratusan halaman (seperti Hitomi.la): halaman yang belum tampil tidak lagi menyusut 0 px dan memicu pemuatan semua gambar sekaligus.
- Batasi decode AVIF (`libavif`) maksimal 2 gambar bersamaan, deteksi URL AVIF melalui proxy lokal secara langsung, dan hentikan preload berlebih saat menggulir cepat atau menggeser slider halaman.
- Resolusi URL gambar halaman di ekstensi native Android kini berjalan sesuai permintaan (*on-demand*) dengan cache LRU sehingga chapter besar terbuka jauh lebih cepat.
- Gulir webtoon kini memperbarui indikator halaman tanpa membangun ulang seluruh daftar halaman dan menunda penulisan progres ke database agar tidak tersendat.

### Perbaikan
- Perbaiki tombol bawah (**Reset / Batal / Terapkan**) di sheet Filter Sumber dan Pemilih Bahasa agar tidak bertabrakan dengan bar navigasi 3 tombol Android, serta naik otomatis saat keyboard terbuka.
- Tambah ruang aman bawah pada Pengaturan Sumber, sheet Pindah Sumber, sheet Filter Pencarian Global, dan lencana nomor halaman reader agar tidak tertutup bar navigasi Android.

## v1.2.1 — 2026-12-20

### Perbaikan
- Perbaiki tambah repositori: mendukung tautan `mihon://` & `tachiyomi://`, URL GitHub `/blob/` & `?raw=true`, `repo.json`, fallback otomatis dari `index.min.json` ke `index.json`, cek duplikat, dan tombol Tambah yang tetap terlihat saat keyboard HP terbuka.
- Bar navigasi Android kini **edge-to-edge transparan** menyatu dengan tampilan aplikasi (tidak lagi blok hitam pekat), lengkap dengan ruang scroll bawah agar item terakhir tidak tertutup tombol.
- Terjemahan bahasa Inggris dilengkapi: kategori bawaan (`Reading` & `Favorites`), subtitle sumber multi-bahasa, opsi DoH, isi dialog **Yang Baru**, notifikasi chapter baru di latar belakang, serta pesan unduhan dan backup.
- Tambah pintasan **Kelola / Tambah Repo…** di dropdown repo tab Pasang Sumber dan indikator muat ulang saat repo baru ditambahkan.

## v1.2.0 — 2026-12-20

### Baru
- **Ganti bahasa aplikasi**: Bahasa Indonesia atau English, lewat **Lainnya → Bahasa / Language** atau **Pengaturan → Tampilan**.
- Pengguna baru otomatis mendapat bahasa sesuai bahasa HP (HP berbahasa Indonesia → Bahasa Indonesia, lainnya → English).
- Kolom **Cari komik di semua sumber** yang besar di tab Jelajah, plus panduan **Mulai di sini** untuk pengguna baru.
- Tombol **Sumber Lain** kini bertuliskan dan ada di bawah tombol Tambah ke Koleksi.
- Komik yang tidak punya chapter di sumbernya menampilkan penjelasan dan tombol **Cari di sumber lain**.

### Tampilan
- Nama menu lebih mudah dipahami: Koleksi, Update, Riwayat, Jelajah, Lainnya, Pasang Sumber, Pindah Sumber.
- Tombol Chapter / Halaman / Bookmark di detail komik diberi label.
- Baris chapter lebih ringkas: preview dan bookmark pindah ke tombol ⋮.
- Panel bawah reader tidak tembus pandang lagi, dan label kecepatan gulir otomatis lebih jelas.
- Menu dobel di Lainnya dan Pengaturan dirapikan (Kategori dan Backup kini hanya di Pengaturan).

### Performa
- Grid **Halaman** (preview) tidak patah-patah lagi saat memuat gambar: gambar dimuat bergiliran dan seukuran kotaknya.
- Strip webtoon yang sangat panjang di reader dibatasi ukurannya agar tidak menghabiskan RAM.
- Gambar AVIF ikut diperkecil saat ditampilkan sebagai thumbnail.
- Pencarian Sumber Lain menunggu maksimal 15 detik per sumber (sebelumnya 30 detik).

### Perbaikan
- Tulisan tab "Pasang Sumber" dan "Pindah Sumber" tidak terpotong/blur lagi.
- Pesan "Tidak ada chapter yang sesuai filter" yang menyesatkan saat sumber memang kosong.

## v1.1.0 — 2026-12-19

### Baru
- **Sumber Lain**: tombol di detail komik untuk melihat komik yang sama di semua source, lengkap dengan jumlah chapter dan chapter terbaru.
- Pindahkan komik di Library ke source lain langsung dari layar Sumber Lain.
- **Global Search** punya filter genre (sertakan/kecualikan), status, bahasa source, dan opsi sembunyikan source tanpa hasil.
- Cari berdasarkan genre saja tanpa mengetik judul.
- Dialog **Yang Baru** setelah aplikasi diperbarui.

### Perbaikan
- Notifikasi kecil (snackbar) setelah cek pembaruan tidak lagi menumpuk dan selalu hilang sendiri.

## v1.0.0 — 2026-12-18

Rilis perdana.
- Pemuat extension Mihon (`.apk`) langsung di Android tanpa PC.
- DNS over HTTPS multi-provider dengan fallback otomatis.
- Auto-update APK dari GitHub Releases dan notifikasi chapter baru di latar belakang.
- Reader webtoon & halaman, auto-scroll, filter malam, tombol volume.
- Library multi-select, statistik baca, unduhan `.cbz`, backup & restore.
