# KomiFlow Extension Repository Guide

KomiFlow menggunakan sistem extension lintas platform berbasis JSON deklaratif sehingga **1 file repo dapat langsung berjalan di Android dan Windows** tanpa perlu kompilasi `.apk` khusus.

## Cara Menambah Repo di KomiFlow
1. Host file `index.json` Anda (misalnya via GitHub Raw URL, GitHub Pages, atau file `.json` lokal).
2. Buka **Browse → Extensions → Kelola Repo** di dalam aplikasi KomiFlow.
3. Tempel URL repo (atau impor file `.json` lokal), lalu tekan **Install** pada extension yang diinginkan.

## Engine yang Didukung
| Engine | Kegunaan |
| :--- | :--- |
| `mangadex_api` | Terhubung ke API REST v5 gaya MangaDex dengan filter bahasa, rating, dan mode Data Saver. |
| `html_css` | Mengambil daftar komik, detail, chapter, dan gambar halaman dari situs HTML menggunakan CSS selector. |
| `json_api` | Mengambil data dari REST API JSON mana pun menggunakan dot-path (`data.items`, `attributes.title`, dll.) dan URL template (`{{baseUrl}}`, `{{query}}`, `{{page}}`, `{{mangaId}}`, `{{chapterId}}`). |

## Local Source (Tanpa Internet)
Anda juga dapat membaca koleksi komik lokal dengan mengatur folder **Local Source** di **More → Settings → Storage**:
```text
LocalMangaFolder/
├── Judul Komik A/
│   ├── cover.jpg            (opsional)
│   ├── details.json         (opsional, kompatibel format Mihon)
│   ├── Chapter 01.cbz
│   ├── Chapter 02.zip
│   └── Chapter 03/
│       ├── 001.jpg
│       └── 002.png
└── Judul Komik B.cbz        (single-archive comic juga didukung!)
```
