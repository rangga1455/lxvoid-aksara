<p align="center">
  <img src="assets/branding/lxvoid_aksara_logo.png" alt="Logo Lxvoid Aksara" width="112">
</p>

<h1 align="center">Lxvoid Aksara</h1>

<p align="center">
  Pembaca manga, manhwa, dan komik yang ringan untuk <b>Android</b> dan <b>Windows</b>.<br>
  Terinspirasi Mihon, dibangun dengan Flutter.
</p>

<p align="center">
  <a href="https://github.com/rangga1455/lxvoid-aksara/releases/latest"><img alt="Rilis terbaru" src="https://img.shields.io/github/v/release/rangga1455/lxvoid-aksara?label=rilis&color=6f5bd3"></a>
  <img alt="Platform" src="https://img.shields.io/badge/platform-Android%20%7C%20Windows-3b82f6">
  <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter">
</p>

---

## Unduh

Ambil APK terbaru di halaman **[Releases](https://github.com/rangga1455/lxvoid-aksara/releases/latest)**. Pilih sesuai prosesor HP:

| File | Untuk |
|---|---|
| `Lxvoid-Aksara-v…-arm64-v8a-release.apk` | Hampir semua HP Android modern (**pilih ini kalau ragu**) |
| `Lxvoid-Aksara-v…-armeabi-v7a-release.apk` | HP Android lama (32-bit) |
| `Lxvoid-Aksara-v…-x86_64-release.apk` | Emulator dan perangkat x86 |

Butuh **Android 7.0** atau lebih baru. Setelah terpasang, aplikasi memberi tahu sendiri saat ada versi baru dan bisa langsung mengunduh serta memasangnya.

## Fitur

### Membaca
- **5 mode baca**: Webtoon (long strip), Manga (kanan ke kiri), Komik (kiri ke kanan), dan 2 halaman (RTL/LTR). Bisa diatur default atau per judul.
- **Auto-scroll** webtoon dengan 10 tingkat kecepatan.
- **Filter malam**: peredup layar dan warna hangat.
- **Kartu transisi** antar-chapter, dengan peringatan kalau ada chapter yang terlewat.
- Android: zona ketuk, geser, pinch-to-zoom, **tombol volume** untuk pindah halaman, dan layar penuh imersif.
- Windows: shortcut keyboard lengkap dan scroll mouse.

### Mencari komik
- **Extension Mihon (`.apk`) langsung di Android**, tanpa PC atau server. Kompatibel dengan repo populer berbasis `extensions-lib` 1.4 dan 1.6.
- **Cari di semua sumber** sekaligus langsung dari tab Jelajah, dengan filter **genre** (sertakan/kecualikan), **status**, dan **bahasa**.
- **Sumber Lain**: dari detail komik, lihat komik yang sama di semua sumber beserta jumlah chapter dan chapter terbarunya, lalu pindahkan ke sumber yang paling lengkap. Komik yang chapternya kosong langsung menawarkan pencarian ini.
- Panduan **Mulai di sini** untuk pengguna baru.
- **Pin source** favorit dan atur preferensi tiap extension.
- **Local Source**: baca folder, `.cbz`, dan `.zip` dari penyimpanan sendiri.

### Koleksi
- **Koleksi** dengan kategori, filter, sortir, dan tampilan grid/list. Tekan lama untuk memilih banyak komik sekaligus.
- **Update** chapter baru, dengan pengecekan otomatis di latar belakang (6/12/24 jam, opsi khusus Wi-Fi atau saat mengisi daya).
- **Riwayat** dengan tombol lanjut baca, plus **Mode Incognito**.
- **Statistik baca**: chapter dibaca, komik selesai, progres, status koleksi, dan genre favorit.
- **Unduhan offline** dengan antrean, bisa disimpan sebagai `.cbz`.
- **Backup & restore** `.json`, bisa dipindah antara Android dan Windows.

### Bahasa
- Tampilan aplikasi tersedia dalam **Bahasa Indonesia** dan **English**. Saat pertama dipasang, bahasanya mengikuti bahasa HP, dan bisa diganti kapan saja dari **Lainnya → Bahasa / Language**.

### Jaringan & privasi
- **DNS over HTTPS** multi-provider (Cloudflare, Google, Quad9, AdGuard) dengan fallback otomatis. Tidak perlu mengatur Private DNS di HP.
- Mendukung gambar **AVIF**.
- Opsi kunci aplikasi dan blokir screenshot.

## Membangun dari kode sumber

Kebutuhan: **Flutter 3.50+** (Dart 3.14+). Untuk Android juga perlu Android SDK dan **JDK 21**.

```powershell
git clone https://github.com/rangga1455/lxvoid-aksara.git
cd lxvoid-aksara
flutter pub get
```

**Android**

```powershell
flutter build apk --release --split-per-abi
```

Hasilnya ada di `build/app/outputs/flutter-apk/`. Tanpa file `android/key.properties`, APK ditandatangani dengan kunci debug, jadi tidak bisa dipasang sebagai update di atas APK resmi.

**Windows**

Aktifkan **Developer Mode** Windows sekali (`Win + R` → `ms-settings:developers`), lalu:

```powershell
flutter build windows --release
```

Hasilnya `build/windows/x64/runner/Release/LxvoidAksara.exe`.

**Tes**

```powershell
dart analyze
flutter test
```

## Repo extension sendiri

Selain extension Mihon, aplikasi juga mendukung repo extension berbasis `index.json` (engine `html_css`, `json_api`, dan MangaDex). Contoh dan skemanya ada di [`extension_repo_example/`](extension_repo_example/README.md).

## Riwayat perubahan

Lihat [CHANGELOG.md](CHANGELOG.md).

## Catatan

Lxvoid Aksara tidak menyediakan atau meng-hosting konten apa pun. Semua komik berasal dari source pihak ketiga yang dipasang sendiri oleh pengguna. Aplikasi ini tidak berafiliasi dengan Mihon maupun pengelola extension mana pun.
