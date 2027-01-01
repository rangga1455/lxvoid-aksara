# Riwayat Perubahan

Catatan yang sama juga tampil di aplikasi: dialog **Yang Baru** setelah update, dan **Lainnya → Tentang → Riwayat Perubahan**.

## v1.3.4 — 2027-01-01

### Baru
- **Pemilih & Autocomplete Filter Tag**: pada sumber dengan filter kolom teks (*Groups*, *Artists*, *Series*, *Characters*, *Male/Female Tags*, *Tags*), ketik sedikit untuk saran otomatis lengkap jumlah komik, atau buka menu **Pilih** (Populer & huruf A–Z) untuk menyertakan/mengecualikan tag tanpa mengetik manual.
- **Buat Kategori Baru di Tambah ke Koleksi**: tambah tombol **Buat kategori baru** langsung di dalam dialog **Pilih Kategori** pada halaman detail komik maupun pindah kategori massal di Koleksi — kategori baru langsung tersimpan dan otomatis tercentang.
- **Potong Chapter Panjang Otomatis (Anti-Lag & Anti-Panas)**: chapter ratusan halaman otomatis dibagi menjadi beberapa **Bagian** (default 40 halaman, bisa diatur di Pengaturan Reader) dengan pemilih Bagian cepat, kartu transisi antar-bagian, pembersihan cache gambar saat pindah bagian, serta pembagian grid preview halaman per bagian.

## v1.3.3 — 2026-12-25

### Perbaikan
- Perbaiki **filter multi-tag & multi-genre** pada beberapa sumber agar menampilkan hasil gabungan (**AND**) yang memiliki seluruh tag terpilih, bukan hasil terpisah (**OR**).
- Tambah penyaringan irisan tag otomatis dan penelusuran halaman lanjutan di mesin ekstensi Android maupun daftar sumber agar pencarian multi-tag tetap akurat dan tidak terlihat kosong.

## v1.3.2 — 2026-12-21

### Perbaikan
- Perbaiki **urutan daftar chapter** yang sebelumnya terbalik di beberapa sumber: Chapter 1 kini tampil konsisten dari atas (tombol urut tetap bisa dibalik kapan saja), didukung pengenalan nomor chapter akurat untuk angka di judul komik, angka desimal, prolog, dan format CJK.
- Perbaiki **chapter baru** dan seri tertentu yang gagal dibuka, tidak muncul, atau menampilkan halaman kosong akibat cache HTTP basi, pengalihan halaman login, atau pemanggilan pembaruan serentak di mesin ekstensi Android.
- **Sesi WebView internal** kini menyimpan cookie secara permanen lintas sesi (mencakup HTTP/HTTPS dan subdomain `www`) serta otomatis melewati cache lama saat kembali ke aplikasi.
- Tambah pesan informatif beserta tombol **Buka di WebView** dan **Coba Lagi** di halaman Detail maupun Reader ketika sumber memerlukan login/verifikasi atau chapter belum memuat gambar, serta perkuat proxy gambar terhadap URL berspasi, respons HTML non-gambar, dan percobaan ulang header `Referer`.

## v1.3.1 — 2026-12-21

### Perbaikan
- Perbaiki **WebView internal Android** yang sebelumnya menampilkan `net::ERR_CONNECTION_CLOSED` pada situs yang diblokir DNS ISP: WebView kini otomatis melewati proxy **DNS over HTTPS (DoH)** lokal bawaan aplikasi tanpa perlu menyalakan Private DNS perangkat.

## v1.3.0 — 2026-12-21

### Baru
- **WebView Internal (Android)**: buka halaman sumber langsung di dalam aplikasi (untuk melewati tantangan Cloudflare/403 atau login) dengan sinkronisasi cookie otomatis ke mesin ekstensi.
- **Log Crash & Diagnostik**: catat error aplikasi dan ekstensi secara otomatis, lengkap dengan halaman lihat, salin, ekspor (`.txt`), dan hapus di **Pengaturan → Lanjutan**.
- **Filter Multi-Kategori, Multi-Tag & Urutan**: dukung pilih banyak kategori/tag (sertakan & kecualikan) serta pengurutan pada sumber berbasis taksonomi (WP), plus **Filter & Urutkan Tambahan** (Status, Urutkan, Multi-Tag) bagi sumber dengan filter bawaan terbatas.
- **Impor Backup Mihon (`.tachibk`)**: pindahkan koleksi, kategori, progres baca, bookmark, dan riwayat dari file `.tachibk` / `.proto.gz` di **Pengaturan → Data dan penyimpanan**.
- **Manajemen Penyimpanan & Unduhan**: lihat ukuran unduhan per judul komik, hapus unduhan per judul, dan bersihkan cache gambar dari satu halaman.
- **Reader**: kunci orientasi layar (Otomatis / Potret / Lanskap) dan opsi **Ketuk Atas/Bawah untuk Gulir** di mode Webtoon.
- **Riwayat Pencarian** pada Pencarian Global & Pencarian Sumber, serta aksi **Tandai chapter sebelumnya dibaca** di menu ⋮ baris chapter.

### Perbaikan & Tampilan
- Muat filter dinamis lebih andal (atasi daftar filter kosong dan tag yang tidak muncul pada sumber berbasis taksonomi maupun tag teks), lengkap dengan pemilih cari cepat dan penghilangan opsi duplikat.
- Ketuk tag pada halaman detail komik kini akurat untuk sumber filter dropdown, grup multi-tag, maupun filter teks bertanda gender.
- Hapus kotak pencarian besar duplikat di tab Jelajah (pencarian lintas sumber tetap lewat ikon bola dunia kanan atas), hapus tombol Filter ganda di AppBar sumber, hapus tombol Impor ganda di Local Source, dan pisahkan fungsi tombol Reset dari muat ulang filter.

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
