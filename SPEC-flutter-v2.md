# Spesifikasi TransumMap Jabodetabek v2 (Flutter)

Status: Aktif sebagai kontrak migrasi penuh dari React Native ke Flutter.
Target perangkat acuan: Samsung Galaxy A14 (Exynos 850, RAM 6 GB, Android 13+, ABI `arm64-v8a`).

## 1. Masalah (How Might We)

Bagaimana cara menyajikan peta transportasi umum Jabodetabek yang ringan, bersih seperti `trafik.live`, 100 persen offline di atas data GTFS resmi (TransJakarta, Mikrotrans, KRL, MRT, LRT Jakarta, LRT Jabodebek), serta nyaman dipakai mencari rute dan memantau perjalanan harian di HP kelas menengah tanpa server berbayar dan tanpa mengorbankan keterbacaan UI saat keyboard muncul?

## 2. Arsitektur dan Dependensi Utama

- Kerangka kerja: Flutter (`>=3.44.0`, Dart `>=3.12.0`), Material 3.
- Peta vektor offline: `maplibre_gl: ^0.28.2` membaca arsip `pmtiles://file://<filesDir>/jabodetabek.pmtiles` (`maxzoom=14`) dan glyph font lokal `assets/fonts/` tanpa server HTTP internal.
- Penyimpanan SQLite read-only: `sqflite: ^2.4.8` membuka salinan lokal `transit.sqlite` (skema 10 tabel pada `SPEC-data-pipeline.md`).
- Penyaluran aset perdana: `MethodChannel("com.personal.transummap/assets")` di `MainActivity.kt` menyalin `transit.sqlite` dan `jabodetabek.pmtiles` secara streaming memakai buffer 64 KB di background thread (menghindari OOM heap Dart dan jank UI), menulis ke `.tmp` lalu rename atomik.
- Lokasi dan pembaruan data: `geolocator: ^14.2.0` (foreground saja, tanpa `ACCESS_BACKGROUND_LOCATION`), `path_provider: ^2.1.7`, `http: ^1.7.0`, `crypto: ^3.0.8`, `path: ^1.9.1`.
- Kontrak lintas modul: `lib/models/transit_models.dart` menyediakan model immutable dan interface `TransitRepository` serta `TransitFeedProvider` agar lapisan UI dapat diuji memakai fake tanpa SQLite asli.
- Kejujuran sumber data: seluruh estimasi posisi kendaraan v1 diberi label `Estimasi Jadwal` (bukan GPS langsung operator).

## 3. Design Tokens dan Tema

- Tema default: Terang putih bersih (`#FFFFFF` surface, `#F8FAFC` background, `#0F172A` teks utama, `#2563EB` primary) menyerupai keterbacaan `trafik.live`.
- Tema alternatif: Gelap (`#0B1120` background, `#111827` surface, `#F8FAFC` teks utama, `#60A5FA` primary), dikendalikan melalui toggle manual di layar Info/Pengaturan Ringkas (tidak memaksa ikut gelap sistem pada peluncuran perdana).
- Warna koridor 7 moda (`tj_brt` `#00529B`, `tj_non_brt` `#0369A1`, `mikrotrans` `#0F766E`, `krl` `#D71920`, `mrt` `#0055A5`, `lrt_jkt` `#E50012`, `lrt_jbk` `#0E6938` Lini Bekasi dan `#20409A` Lini Cibubur). Seluruh label teks di atas badge koridor dijamin kontras minimal 4.5:1 lewat `contrastingOnColor`.
- Skala spasi 4/8 dp, target sentuh minimal 48 dp, dan `TransumThemeExt` (`ThemeExtension`) sebagai satu sumber warna semantik.

## 4. Visualisasi Kendaraan ala `trafik.live` (Tanpa Panah Arah)

- Tidak memakai ikon panah segitiga untuk arah kendaraan.
- Zoom out (`zoom < 13`): armada bus (`tj_brt`, `tj_non_brt`, `mikrotrans`) tampil sebagai titik lingkaran kecil diameter 2.8 sampai 3.8 px berwarna koridor. Armada rel (`krl`, `mrt`, `lrt_jkt`, `lrt_jbk`) tampil sebagai kapsul memanjang yang sejajar sumbu rel (`bearing`).
- Zoom in (`zoom >= 13`): seluruh kendaraan berubah menjadi ikon vektor kompak yang membedakan Bus vs Kereta sesuai warna koridor.
- Tap kendaraan: menyorot polyline rute terkait di peta, meredupkan rute lain, dan membuka panel daftar halte ke depan beserta ETA tiap halte.
- Tap halte atau stasiun: menampilkan jadwal keberangkatan berikutnya, tarif dasar, status khusus hanya melintas (`is_pass_through_only`), serta tombol cepat `Jadikan Asal` dan `Jadikan Tujuan`.

## 5. Tata Letak, Pencarian, dan Mode Pantau Perjalanan

- Peta layar penuh ala Google Maps dengan kolom pencarian mengambang di atas, chip filter moda di bawah kolom pencarian, tombol recenter GPS, tombol toggle tema/info, dan draggable sheet ringkas untuk halte terdekat atau detail pilihan.
- Pencarian layar penuh anti-keyboard: menggunakan `Scaffold(resizeToAvoidBottomInset: true)` dan daftar hasil `ListView` terpisah dari peta sehingga tidak ada input yang tertutup keyboard lunak di layar 6.6 inci.
- Timeline rute ala Google Maps: setiap `TransitLeg` menampilkan halte naik, daftar `intermediateStops` yang dapat diperluas, `nextDepartures` (maksimal 3 keberangkatan berikutnya), estimasi durasi, tarif dasar, dan jarak jalan kaki transfer.
- Mode Pantau GPS foreground: memantau posisi pengguna saat navigasi rute aktif, menghitung `ActiveTripProgress` (sisa halte pada leg aktif, jarak ke titik turun), dan memicu getar `HapticFeedback.heavyImpact()` tepat ketika `isOneStopBeforeAlight` (1 halte sebelum turun).

## 6. Anggaran Performa (Samsung A14 Exynos 850, RAM 6 GB)

- Penyalinan aset perdana ke `filesDir` (~45 sampai 50 MB): target di bawah 5 detik, batas keras di bawah 10 detik.
- Query 10 halte terdekat: di bawah 100 ms menggunakan indeks `idx_stops_boarding_lat_lon`.
- Perhitungan RAPTOR multimodal A ke B (maksimal 3 transfer, batas jalan kaki 500 m faktor rute 1.3x, mematuhi `pickup_type` dan `drop_off_type`): di bawah 500 ms.
- Tick interpolasi kendaraan: setiap 1.5 detik hanya untuk moda aktif di dalam `ViewportBounds`, dengan batas objek layer yang dijaga agar frame peta tetap stabil pada 45 sampai 60 fps.
- Izin Android dibatasi ketat pada `INTERNET`, `ACCESS_COARSE_LOCATION`, `ACCESS_FINE_LOCATION`, dan `VIBRATE`.
- Ukuran APK `arm64-v8a`: target 75 sampai 95 MB dengan `jabodetabek.pmtiles` `maxzoom=14` tidak dikompresi ulang (`noCompress`).

## 7. Daftar Tidak Dikerjakan (Not Doing)

- Tracking lokasi di latar belakang (`ACCESS_BACKGROUND_LOCATION`), foreground notification service, atau alarm geofence saat layar terkunci.
- Akun pengguna, login, favorit cloud, iklan, analitik, atau backend WebSocket.
- Ikon panah arah pada kendaraan di peta.
- Scraping atau bypass endpoint tertutup milik operator maupun `trafik.live`.
- Tarif integrasi JakLingko penuh berbasis tap-in/tap-out (v1 hanya memakai tarif dasar per moda/rute).
- Build iOS dan publikasi Google Play Store.
