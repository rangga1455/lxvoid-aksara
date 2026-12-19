# Lxvoid Aksara

Aplikasi pembaca **Manga / Manhwa / Komik** lintas platform (**Android & Windows**) yang ringan bagian dari ekosistem **Lxvoid**, terinspirasi dari **Mihon**, dibangun menggunakan **Flutter (Dart)** + **SQLite** + **Extension Engine modular lintas platform** + **DNS over HTTPS (DoH)**.

## Fitur Utama
- **Library & Categories:** Tab kategori kustom, pencarian real-time, filter (*Belum Dibaca*, *Terunduh*, *Tamat*, *Sudah Dimulai*), sortir lengkap, tampilan *Compact Grid / Comfortable Grid / List*, badge unread & download, serta **Global Library Update**.
- **Sistem Extension Modular (Android & Windows):**
  - Mendukung repo eksternal berbasis URL `index.json` (GitHub Raw / HTTPS / file lokal) dan impor file `.json` langsung.
  - 3 engine lintas platform: `mangadex_api` (bawaan contoh legal menggunakan MangaDex Public API v5), `html_css` (CSS selector scraper), dan `json_api` (REST API generik).
  - Instal, update, aktif/nonaktifkan, dan hapus extension langsung dari tab **Browse → Extensions**.
- **Local Source:** Membaca folder komik lokal, `.cbz`, `.zip`, `cover.jpg/png/webp`, serta `details.json` yang kompatibel dengan format Mihon.
- **Global Search & Migrate:** Cari di semua source aktif sekaligus, serta migrasi judul di Library dari satu source ke source lain tanpa kehilangan progress baca & kategori.
- **Reader Lintas Platform:**
  - 5 mode baca: **Webtoon (Long Strip)**, **Manga (RTL)**, **Komik (LTR)**, **2 Halaman (RTL)**, dan **2 Halaman (LTR)** — bisa diatur default maupun per judul.
  - **Kontrol Android:** Tap zones kiri/tengah/kanan, swipe, pinch-to-zoom.
  - **Kontrol Windows:** Shortcut keyboard (`Panah`/`A-D` pindah halaman, `W-S` scroll, `PageUp`/`PageDown` pindah chapter, `Space`/`F`/`H` HUD, `+`/`-`/`0` zoom, `Esc` keluar) + scroll mouse.
- **Offline Download Queue:** Unduh chapter satu per satu atau massal (multi-select), lengkap dengan antrean *Pause / Resume / Retry / Cancel* dan pembacaan offline otomatis.
- **Updates, History & Incognito:** Feed chapter terbaru, riwayat baca dengan tombol **Lanjut** ke halaman terakhir, dan **Mode Incognito**.
- **Backup & Restore:** Ekspor/impor file `.json` untuk memindahkan seluruh library, kategori, progress, repo, dan pengaturan antara **Android ↔ Windows**.
- **Penghematan RAM:** Pengaturan batas maksimal RAM cache gambar (40–250 MB), optimasi decode sesuai resolusi layar, dan tombol bersihkan cache.

---

## Cara Menjalankan & Build

### 1. Windows (EXE)
Karena Flutter di Windows memerlukan izin symlink untuk plugin desktop:
1. Aktifkan **Developer Mode** sekali saja di Windows:
   - Tekan `Win + R`, ketik `ms-settings:developers`, tekan Enter, lalu aktifkan **Developer Mode**.
2. Jalankan aplikasi langsung:
   ```powershell
   cd "D:\prompting ai\komiflow"
   flutter run -d windows
   ```
3. Atau compile menjadi aplikasi `.exe` rilis:
   ```powershell
   flutter build windows --release
   ```
   Hasil build berada di: `build\windows\x64\runner\Release\LxvoidAksara.exe`.

### 2. Android (APK)
1. Pasang **Android Studio** (atau Android SDK Command-Line Tools), lalu jalankan `flutter doctor --android-licenses`.
2. Build APK rilis (split per ABI agar ukuran APK lebih kecil):
   ```powershell
   cd "D:\prompting ai\komiflow"
   flutter build apk --release --split-per-abi
   ```
   Hasil APK berada di: `build\app\outputs\flutter-apk\`.

---

## Membuat & Menambahkan Repo Extension Sendiri
Lihat contoh lengkap dan dokumentasi schema di folder [`extension_repo_example/`](extension_repo_example/README.md).
