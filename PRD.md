# PRD: TransumMap Jabodetabek (Android Mandiri)

Status: Draft menunggu review Phase 0 dan Phase 1 (Spec-Driven Development)
Target: v1 pemakaian pribadi (Android sideload `.apk`, tanpa server berjalan)

## 1. Tujuan dan Ruang Lingkup (Objective)

Proyek ini membangun aplikasi peta transportasi umum Jabodetabek mandiri untuk Android (file `.apk` yang dipasang langsung di HP) bagi pemakaian pribadi tanpa login dan tanpa biaya server bulanan.

Tujuannya adalah menghadirkan pengalaman pantauan peta dan pergerakan armada seperti `trafik.live` secara legal dan mandiri di atas sumber data terbuka (GTFS Static resmi, OpenStreetMap, dan jadwal kurasi). Posisi kendaraan di v1 dihitung dari interpolasi jadwal, sambil menyiapkan kontrak interface tipis agar sumber live feed dapat disambungkan di versi berikutnya tanpa membongkar lapisan UI.

Cakupan v1 mencakup enam moda sekaligus sejak rilis pertama: TransJakarta (BRT dan Non-BRT), JakLingko/Mikrotrans, KRL Commuter Line, MRT Jakarta, LRT Jakarta, dan LRT Jabodebek.

## 2. Asumsi Eksplisit (Surfaced Assumptions)

Koreksi daftar berikut sebelum kita lanjut menulis spesifikasi per modul.

1. Nama kerja proyek `transum-map` dengan application ID sementara `com.personal.transummap`.
2. Target minimum Android 10 (API 29) ke atas dengan ABI `arm64-v8a` saja, agar fokus pada HP Android modern pribadi dan ukuran APK tetap terkendali.
3. Tidak ada backend server aktif. Distribusi dataset (`transit.sqlite`, `manifest.json`) dan peta offline (`jabodetabek.pmtiles`) memanfaatkan GitHub Releases, sedangkan build APK berjalan di GitHub Actions.
4. Pencarian alamat dan nama tempat saat online memakai Photon atau Nominatim OSM sesuai batas pemakaian wajar (timeout 3 sampai 4 detik), lalu otomatis jatuh balik ke pencarian halte/stasiun offline ketika gagal atau tanpa sinyal.
5. Animasi kendaraan pada v1 murni hasil interpolasi jadwal dan headway statis, bukan koordinat GPS armada asli.
6. Estimasi tarif pada v1 berupa tarif dasar per moda atau segmen (dari `fare_attributes.txt` TransJakarta dan tabel tarif statis moda rel), bukan perhitungan tarif integrasi JakLingko penuh berbasis tap-in/tap-out.

## 3. Non-Goals v1

- Fitur favorit atau pin halte dan rute.
- Akun pengguna, login, sinkronisasi cloud, analitik, atau iklan.
- Backend WebSocket atau aggregator live sendiri.
- Layar pengaturan di aplikasi untuk menempel URL live feed kustom.
- Scraping atau bypass proteksi, WAF, maupun endpoint tertutup milik operator atau `trafik.live`.
- Build iOS dan publikasi ke Google Play Store.

## 4. Peta Kapabilitas (Spec-Driven Phase 0)

Satu proyek ini mencakup beberapa kapabilitas yang bisa diuji dan dibangun terpisah, sehingga dipecah menjadi lima modul dengan dependensi searah tanpa siklus.

| Module id | Responsibility | Depends on |
|---|---|---|
| `data-pipeline` | Parser GTFS seragam untuk 5 feed zip (GTFS resmi TransJakarta + 4 zip rel ModaHub) dengan `pipeline/overrides.json` dan snapshot fallback lokal menjadi `transit.sqlite` dan `manifest.json`, serta ekstraksi `jabodetabek.pmtiles` (`maxzoom=14`, ~39 MB) via `go-pmtiles` dari Protomaps, lalu rilis ke GitHub Releases | - |
| `offline-storage` | Penyalinan perdana `transit.sqlite` dan `jabodetabek.pmtiles` dari aset APK ke `filesDir`, query SQLite read-only, serta tombol Update Data dengan verifikasi SHA-256 dan atomic file swap | `data-pipeline` |
| `map-and-vehicles` | Peta `@maplibre/maplibre-react-native` yang membaca `pmtiles://file://`, tema otomatis gelap/terang mengikuti sistem HP, zoom-based filtering 6 moda, GPS, daftar halte terdekat beserta estimasi keberangkatan, kepatuhan `pickup_type`/`drop_off_type`, tarif dasar, layar Info/Atribusi lisensi (TransJakarta CC BY 4.0, ModaHub by PetakPeta, kontributor OpenStreetMap ODbL 1.0), serta `TransitFeedProvider` dan `ScheduleEstimatorProvider` (animasi kendaraan dan badge Estimasi Jadwal/Live) | `offline-storage` |
| `trip-planner` | Routing multimodal offline A ke B memakai algoritma RAPTOR lokal di atas `transit.sqlite` (mematuhi `pickup_type=1` tidak boleh naik dan `drop_off_type=1` tidak boleh turun/transit) dan transfer jalan kaki Haversine (faktor rute 1,3x), pilih halte atau tap pin peta, ditambah geocoding online opsional lewat Photon/Nominatim | `offline-storage` |
| `android-release` | Konfigurasi Expo Development Build (`expo-dev-client` dan plugin `@maplibre/maplibre-react-native`), skrip bundel aset rilis ke dalam APK, dan workflow GitHub Actions untuk Dev Client APK dan Release APK | `data-pipeline`, `map-and-vehicles`, `trip-planner` |

Urutan build: `data-pipeline` -> `offline-storage` -> `map-and-vehicles`, `trip-planner` -> `android-release`.

Setelah `PRD.md` dan peta kapabilitas ini disetujui, tiap modul akan dibuatkan spesifikasi terpisah (`SPEC-<module-id>.md`) sesuai urutan dependensi, lalu dilanjutkan ke `tasks/plan.md` dan `tasks/todo.md`.

## 5. Spesifikasi Fungsional dan Alur Pengguna (v1)

### Inisialisasi offline pertama kali
Saat aplikasi dibuka pertama kali atau saat `asset_version` APK lebih baru dari salinan lokal, aplikasi menyalin `transit.sqlite` dan `jabodetabek.pmtiles` dari aset APK ke `filesDir` tanpa membutuhkan koneksi internet. Layar progres singkat ditampilkan sampai kedua file tervalidasi dan siap dibuka.

### Peta interaktif 6 moda dan zoom-based filtering
MapLibre memuat basemap vektor lokal dari `jabodetabek.pmtiles` dan otomatis menyesuaikan gaya gelap atau terang mengikuti tema sistem HP. Agar ribuan halte tidak menumpuk, layer mengikuti batas zoom:
- Zoom di bawah 12 hanya menampilkan jalur KRL, MRT, LRT, dan koridor utama TJ BRT.
- Zoom 12 sampai 13.9 menambahkan titik stasiun rel dan halte BRT.
- Zoom 14 ke atas menampilkan rute dan halte Mikrotrans serta Non-BRT dengan clustering.

Tersedia chip filter per moda dan tombol recenter ke lokasi GPS pengguna.

### Halte dan stasiun terdekat
Dari koordinat GPS pengguna, aplikasi menjalankan query bounding-box di SQLite lalu mengurutkan jarak Haversine untuk menampilkan 5 sampai 10 halte atau stasiun terdekat. Tiap item memperlihatkan rute yang melintas, estimasi kedatangan berikutnya berdasarkan waktu lokal `Asia/Jakarta` dan `calendar.txt`, serta estimasi tarif dasar. Stop atau stasiun yang seluruh jadwalnya bertanda `pickup_type=1` dan `drop_off_type=1` wajib ditandai jelas sebagai hanya melintas (tidak melayani naik-turun) dan tidak disarankan sebagai halte naik.

### Animasi kendaraan berbasis estimasi jadwal
Posisi kendaraan diinterpolasi sepanjang polyline `shapes` memakai data `frequencies.txt` atau `stop_times.txt`. Pembaruan berjalan tiap 1 sampai 2 detik khusus untuk moda yang aktif dan berada di dalam viewport agar baterai tetap hemat. Ketika ikon kendaraan diketuk, panel ringkas menampilkan nama rute, headsign, estimasi tarif dasar, dan badge `Estimasi Jadwal`.

### Trip planner multimodal A ke B
Titik asal dan tujuan bisa dipilih dari Lokasi Saya, pencarian halte lokal, tap pin di peta, atau ketik alamat saat online lewat Photon/Nominatim. Algoritma RAPTOR lokal menghitung rute maksimal 2 sampai 3 kali transit dengan batas jalan kaki transfer 500 m (jarak Haversine dikali faktor rute 1,3x), serta wajib mematuhi `pickup_type` dan `drop_off_type` di `stop_times` (tidak boleh naik saat `pickup_type=1`, tidak boleh turun atau transit saat `drop_off_type=1`). Aturan ini kritis untuk 109 pola khusus TransJakarta dan stasiun rel yang hanya dilintasi. Hasil menampilkan urutan segmen, jumlah pemberhentian, estimasi waktu tempuh, estimasi tarif dasar total, dan highlight polyline rute di peta.

### Update data mandiri
Tombol `Periksa Pembaruan Data` mengambil `manifest.json` dari GitHub Releases, membandingkan versi dan SHA-256, mengunduh `transit.sqlite` baru ke file sementara, lalu menjalankan `PRAGMA integrity_check` sebelum melakukan swap atomik. Pembaruan `jabodetabek.pmtiles` dipisahkan sebagai opsi terpisah karena ukuran file jauh lebih besar.

### Info aplikasi dan atribusi lisensi
Layar info singkat menampilkan versi dataset `transit.sqlite`, versi basemap `jabodetabek.pmtiles`, status mode data (`Estimasi Jadwal` vs `Live`), serta kredit lisensi yang diwajibkan oleh sumber data: PT Transportasi Jakarta (CC BY 4.0), ModaHub by PetakPeta, dan kontributor OpenStreetMap (ODbL 1.0).

## 6. Arsitektur Data, Sumber 6 Moda, dan Kontrak Interface

### Sumber data 6 moda
Seluruh 6 moda dipasok oleh 5 arsip GTFS standar sehingga `data-pipeline` cukup memakai satu parser GTFS seragam ditambah `pipeline/overrides.json` dan snapshot fallback lokal di repo, tanpa perlu menulis parser Overpass/OSM mentah.

TransJakarta dan Mikrotrans diambil dari feed resmi `https://gtfs.transjakarta.co.id/files/file_gtfs.zip` (lisensi CC BY 4.0, sekitar 2,5 MB, pembaruan terakhir 20 Nov 2026). Audit langsung membuktikan seluruh 241 rute 100% lengkap memiliki `trips`, `shapes`, `stop_times`, dan `frequencies` (98 Mikrotrans, 64 Angkutan Umum Integrasi, 31 BRT, 18 Transjabodetabek, 14 Rusun, 13 Royaltrans, dan 3 Bus Wisata), mencakup 8.149 halte, 694 `shapes`, dan kalender aktif sampai `2027-12-31`. Pengujian jarak titik-ke-segmen pada 25.362 pasangan shape-halte menemukan 0 halte meleset di atas 250 m dan 0 segmen di atas 2 km, serta 109 pola `pickup_type`/`drop_off_type` non-zero (misalnya halte khusus hanya naik atau hanya turun di Cawang Sentral, St. MRT Lebak Bulus, Komdak, Polda Metro Jaya, dan Summitmas).

Empat moda rel diambil dari rilis terverifikasi `ModaHub-PetakPeta/indonesia-train-gtfs` versi `v2026.12.26` (lisensi ODbL 1.0, terdaftar di Mobility Database `mdb-3693`, `mdb-3723`, `mdb-3724`, lulus GTFS Validator 7.1.0 tanpa error). Keempat zip sudah memuat geometri rel `shapes.txt` dari OpenStreetMap dan `stop_times.txt` lengkap. Pengujian jarak titik-ke-segmen mencatat 0 stasiun meleset di atas 250 m, dan overlay visual di atas tile OpenStreetMap memastikan jalur rel serta jalan menempel presisi:
- `krl-jabodetabek.zip` (353 KB) memuat 6 rute (`BOG`, `NAM`, `CIK`, `RAN`, `TAN`, `TP`), 85 stasiun, 1.168/1.168 trip punya `shapes` (62 shapes, 0/804 pasangan meleset; ruas lurus 2,05 km Cikarang Klender Baru - Buaran dan 2,57 km Tangerang Poris - Kalideres terverifikasi tepat di badan rel OSM), jadwal GAPEKA 2026 aktif `2026-12-01` s/d `2027-12-31`. `fare_attributes.txt` kosong sehingga tarif dasar KRL diambil dari tabel statis di pipeline. Jam dengan `timepoint=0` merupakan interpolasi ModaHub (~1 sampai 2 menit), dan KA fakultatif berakhiran `F` dimasukkan ke `S_WEEKDAY`.
- `mrt-jakarta.zip` (53 KB) memuat 1 rute (`M1` Lebak Bulus - Bundaran HI, `#0055A5`), 13 stasiun, 504/504 trip punya `shapes` (0/26 pasangan meleset), 12 baris tarif, aktif sampai `2030-12-31`.
- `lrt-jakarta.zip` (28 KB) memuat 1 rute (`Kelapa Gading - Manggarai`, `#E50012`), 11 stasiun root, 167/167 trip punya `shapes` (0/22 pasangan meleset), 1 tarif, aktif sampai `2027-12-31`. Per Senin 28 Desember 2026 Stasiun Matraman dan Proklamasi resmi dibuka penuh melayani penumpang, sementara rilis ModaHub `v2026.12.26` (`feed_version=modahub-20261114-4baddbbf`) masih menandainya `pickup_type=1` dan `drop_off_type=1`. Karena itu pipeline menyertakan `pipeline/overrides.json` bersyarat versi (`feed_version <= modahub-20261114`) untuk membuka kedua stasiun tersebut sampai ModaHub merilis pembaruan.
- `lrt-jabodebek.zip` (212 KB) memuat 2 rute (`Lini Bekasi` `#0E6938` hijau dan `Lini Cibubur` `#20409A` biru), 18 stasiun, 700/700 trip punya `shapes` (0/52 pasangan meleset), 32 baris tarif, aktif sampai `2027-12-31`. Nama `route_id` di feed terbalik terhadap warna resminya (`LRT_BLUE` adalah Lini Bekasi hijau, `LRT_GREEN` adalah Lini Cibubur biru), sehingga parser wajib membaca `route_color` dan `route_short_name`, bukan menebak dari `route_id`.

### Skema ringkas `transit.sqlite`
Database SQLite berisi tabel `meta`, `agencies`, `routes`, `stops`, `shapes`, `trips`, `stop_times`, `frequencies`, `calendar`, dan `transfers`. Tabel `routes` memakai nilai kolom `mode` terstandarisasi (`tj_brt`, `tj_non_brt`, `mikrotrans`, `krl`, `mrt`, `lrt_jkt`, `lrt_jbk`) beserta `color` dan `base_fare_idr`. Tabel `stops` diberi indeks koordinat untuk query halte terdekat. Tabel `stop_times` wajib menyimpan kolom `pickup_type` dan `drop_off_type` (default `0`). Tabel `shapes` menyimpan encoded polyline per `shape_id`, sedangkan `transfers` menyimpan pasangan transfer jalan kaki <= 500 m hasil praperhitungan saat build pipeline.

### Basemap vektor offline
OpenFreeMap membatasi unduhan offline publik maksimal 3.000 tile atau 50 MB sehingga tidak memadai untuk cakupan penuh Jabodetabek. Sebagai gantinya, pipeline di GitHub Actions memotong file `jabodetabek.pmtiles` dari build harian Protomaps (`https://build-metadata.protomaps.dev/builds.json`) memakai `go-pmtiles` (`v1.31.2`) dengan `bbox=106.20,-6.66,107.23,-5.98`, yang mencakup ujung barat KRL Rangkasbitung (`106.2513`) dan ujung timur Transjabodetabek (`107.1722`) dengan margin aman.

Pengukuran langsung `pmtiles extract --dry-run` pada build `20261227.pmtiles` menunjukkan `maxzoom=14` menghasilkan `2.056` tile dengan ukuran arsip hanya `39 MB` (sekitar 9 detik di CI), sedangkan `maxzoom=15` membengkak menjadi `7.833` tile atau `131 MB`. Karena itu v1 mengunci **`maxzoom=14`** dan mengandalkan overzoom vektor halus MapLibre untuk zoom detail jalan. MapLibre Native Android (`13.6.1`) membaca arsip ini langsung lewat URI `pmtiles://file://<filesDir>/jabodetabek.pmtiles` tanpa server HTTP lokal.

### Kewajiban atribusi lisensi
Aplikasi wajib menampilkan atribusi berikut pada layar Info/Tentang:
- TransJakarta (CC BY 4.0): "Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0."
- ModaHub dan OpenStreetMap (ODbL 1.0): "Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0."

### Kontrak tipis live feed (sekaligus acuan Code Style)

```ts
export type TransitMode =
  | "tj_brt"
  | "tj_non_brt"
  | "mikrotrans"
  | "krl"
  | "mrt"
  | "lrt_jkt"
  | "lrt_jbk";

export type DataFreshness = "schedule_estimate" | "live";

export interface ViewportBounds {
  west: number;
  south: number;
  east: number;
  north: number;
}

export interface VehicleEstimate {
  id: string;
  routeId: string;
  mode: TransitMode;
  headsign: string;
  latitude: number;
  longitude: number;
  bearing: number;
  baseFareIdr: number;
  freshness: DataFreshness;
  updatedAtMs: number;
}

export interface TransitFeedProvider {
  readonly freshness: DataFreshness;
  getVehicles(params: {
    nowMs: number;
    bounds: ViewportBounds;
    modes: readonly TransitMode[];
  }): Promise<readonly VehicleEstimate[]>;
}

export class ScheduleEstimatorProvider implements TransitFeedProvider {
  readonly freshness = "schedule_estimate" as const;

  constructor(private readonly db: TransitRepository) {}

  async getVehicles(params: {
    nowMs: number;
    bounds: ViewportBounds;
    modes: readonly TransitMode[];
  }): Promise<readonly VehicleEstimate[]> {
    // shortcut: interpolasi headway linear di sepanjang polyline shapes, ganti saat adapter live tersedia.
    return this.db.estimateVehiclesInBounds(params);
  }
}
```

## 7. Tech Stack, Commands, Project Structure, Code Style, Testing, dan Boundaries

### Tech Stack
Node.js 24.x (`24.22.3` terpasang di mesin ini), TypeScript mode `strict`, `expo` (`58.1.5`), `expo-dev-client` (`58.0.23`), `expo-sqlite` (`58.0.20`), `expo-file-system`, `expo-location`, serta `@maplibre/maplibre-react-native` (`11.5.2`). Paket MapLibre tersebut terverifikasi di `gradle.properties` membawa MapLibre Native Android `13.6.1` (`compileSdkVersion=35`, `minSdkVersion=24`, `kotlinVersion=2.0.21`), jauh di atas syarat minimal `11.7.0` untuk `pmtiles://file://`. Pipeline data di GitHub Actions memakai Node.js `24.22.3` atau Python `3.13` bersama `go-pmtiles` (`v1.31.2`).

### Commands
Daftar perintah berikut adalah kontrak target yang aktif setelah scaffolding proyek pada tahap implementasi.

```text
Dev client:     npx expo start --dev-client
Typecheck:      npm run typecheck
Lint:           npm run lint
Test:           npm test
Pipeline data:  npm run pipeline:build
Build APK (CI): gh workflow run build-apk.yml
```

### Project Structure

```text
src/screens/         Layar utama (Peta, Halte Terdekat, Trip Planner, Status Data)
src/map/             Komponen MapLibre, style gelap/terang, filter zoom
src/data/            Salinan aset perdana, akses SQLite read-only, atomic update
src/routing/         Algoritma RAPTOR lokal, kalkulasi Haversine, geocoding opsional
src/feed/            Kontrak TransitFeedProvider dan ScheduleEstimatorProvider
pipeline/            Parser GTFS seragam (TJ + ModaHub), overrides.json, fallback lokal, build SQLite dan PMTiles
.github/workflows/   Workflow pipeline data/rilis dan build APK Android
tests/               Unit test pipeline, routing, estimator, dan storage
PRD.md               Dokumen ini
SPEC-*.md            Spesifikasi per modul setelah Phase 0 disetujui
tasks/               Rencana dan daftar tugas implementasi (plan.md, todo.md)
```

### Code Style
Acuan utama mengikuti contoh TypeScript di bagian 6. Gunakan mode `strict` tanpa `any`, penamaan `kebab-case` untuk file utilitas/modul dan `PascalCase` untuk komponen React, fungsi murni untuk RAPTOR serta estimator jadwal, dan komentar satu baris hanya untuk menjelaskan alasan (`why`). Kompromi sementara wajib ditandai format `shortcut: <batas>, <kapan upgrade>`.

### Testing Strategy
Pengujian dibagi menjadi tiga lapis:
- Unit test (Vitest atau Jest) untuk parser dan normalizer pipeline (termasuk pembacaan `route_color` LRT Jabodebek tanpa menebak dari `route_id` dan penerapan `pipeline/overrides.json` bersyarat `feed_version`), RAPTOR (rute lintas moda, batas transfer 500 m, penolakan naik pada `pickup_type=1` dan turun/transit pada `drop_off_type=1`, serta kasus tidak ada rute), `ScheduleEstimatorProvider` (interpolasi headway dan pergantian hari/tengah malam), serta validasi SHA-256 dan atomic swap.
- Validasi otomatis di CI pada artefak `transit.sqlite`: `PRAGMA integrity_check` wajib lulus dan setiap moda dari enam moda wajib memiliki jumlah rute serta halte/stasiun di atas nol.
- Uji manual di HP Android fisik: pembukaan perdana dalam mode pesawat penuh, akurasi GPS halte terdekat, perpindahan tema gelap/terang sistem, dan kelancaran pan/zoom peta.

### Boundaries
- Always: validasi semua input eksternal (GTFS, OSM, `manifest.json`, SHA-256), jalankan unit test dan typecheck sebelum commit, tampilkan label sumber data secara jujur (`Estimasi Jadwal` vs `Live`), dan perbarui `PRD.md` atau `SPEC-*.md` sebelum mengubah skema atau kontrak modul.
- Ask first: menambah dependency baru di `package.json`, mengubah skema tabel `transit.sqlite`, mengubah `maxzoom` PMTiles yang memengaruhi ukuran APK, mengubah workflow GitHub Actions, atau menambah fitur di luar Non-Goals v1.
- Never: commit file biner `.pmtiles` atau `.sqlite` berukuran besar ke repo Git, commit secret/keystore/API key, melakukan scraping atau bypass proteksi/WAF/endpoint tertutup milik operator atau `trafik.live`, atau menghapus test yang gagal tanpa persetujuan.

## 8. Kriteria Keberhasilan (Success Criteria)

- Penyalinan aset perdana dari APK ke `filesDir` (~45 sampai 50 MB: `jabodetabek.pmtiles` `39 MB` ditambah `transit.sqlite` sekitar 5 sampai 10 MB) ditargetkan selesai di bawah 5 detik (batas keras di bawah 10 detik) di HP Android mid-range dan tidak diulang selama `asset_version` sama.
- Dalam mode pesawat penuh sejak pembukaan pertama, basemap Jabodetabek, 6 moda, daftar halte terdekat, trip planner A ke B, dan animasi estimasi kendaraan seluruhnya berjalan tanpa error jaringan.
- Query 10 halte terdekat selesai di bawah 100 ms; perhitungan rute multimodal RAPTOR A ke B selesai di bawah 500 ms.
- RAPTOR tidak pernah mengarahkan pengguna naik di stop bertanda `pickup_type=1` atau turun/transit di stop bertanda `drop_off_type=1`.
- Interaksi pan dan zoom peta bertahan mulus (target 45 sampai 60 fps di HP mid-range) berkat zoom-based filtering dan pembatasan render kendaraan ke viewport aktif.
- Pipeline CI meloloskan seluruh 6 moda dengan jumlah rute > 0 dan halte/stasiun > 0 serta lulus `PRAGMA integrity_check` sebelum aset masuk ke GitHub Releases.
- Kegagalan update data (koneksi putus atau SHA-256 tidak cocok) selalu meninggalkan database lama dalam keadaan utuh dan bisa dipakai.
- Dev Client APK dan Release APK berhasil dibuat otomatis di GitHub Actions tanpa perlu Android Studio atau Android SDK lokal.

## 9. Risiko Teknis dan Pertanyaan Terbuka (Open Questions)

### Risiko teknis utama
Karena MapLibre Native membaca `pmtiles://file://` dan SQLite melalui akses file langsung, aset yang dibundel di dalam APK wajib disalin sekali ke `filesDir`. Dengan `jabodetabek.pmtiles` `maxzoom=14` berukuran `39 MB`, perkiraan APK berada di kisaran 75 sampai 90 MB dan total pemakaian ruang penyimpanan HP (APK terpasang ditambah salinan `filesDir`) sekitar 125 sampai 150 MB. Risiko kedua adalah ketergantungan jadwal 4 moda rel pada repo pihak ketiga tidak resmi ModaHub yang sewaktu-waktu bisa tertinggal atau berhenti diperbarui (dimitigasi dengan snapshot fallback lokal, `pipeline/overrides.json` bersyarat versi, dan tombol Update Data), ditambah potensi selisih 1 sampai 2 menit pada jam KRL bertanda `timepoint=0`.

### Pertanyaan terbuka sebelum scaffolding
Seluruh ketidakpastian teknis (daftar 98 rute Mikrotrans, keaktifan dan overlay OSM 4 moda rel, pembukaan penuh Stasiun LRT Matraman dan Proklamasi per 28 Desember 2026, perbandingan ukuran PMTiles `maxzoom=14` vs `maxzoom=15`, serta kecocokan versi Expo dengan MapLibre Native Android `13.6.1`) sudah diverifikasi dan ditutup.

Keputusan non-teknis yang tersisa sebelum scaffolding proyek: nama final aplikasi, desain ikon, dan visibilitas repo GitHub (publik gratis tanpa batas menit GitHub Actions vs privat dengan kuota 2.000 menit/bulan pada paket gratis).
