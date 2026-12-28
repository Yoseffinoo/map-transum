# Spec: data-pipeline

Module ID: `data-pipeline`
Depends on: `-` (modul akar pada Peta Kapabilitas [PRD.md](file:///c:/Users/yosef/Documents/Kerjaan%20Fino/Bikin%20Apps%20map/PRD.md))
Status: Draft menunggu review sebelum `tasks/plan.md`, `tasks/todo.md`, dan implementasi

## 1. Objective & Scope

Modul ini membangun pipeline deterministik berbasis Python 3.13 (library standar saja, nol dependency `pip`) bersama `go-pmtiles v1.31.2` di GitHub Actions. Hasilnya berupa tiga artefak siap konsumsi oleh `offline-storage`, `map-and-vehicles`, `trip-planner`, dan `android-release`:

- `transit.sqlite`: database terpadu 6 moda Jabodetabek (7 nilai `mode` terstandarisasi) yang dioptimalkan untuk pembacaan cepat dan ukuran kecil di Android.
- `jabodetabek.pmtiles`: arsip potongan peta vektor offline Protomaps pada `bbox=106.20,-6.66,107.23,-5.98` dengan `maxzoom=14` (sekitar 39 MB).
- `manifest.json`: indeks versi, ukuran byte, checksum SHA-256, jumlah rute/halte per `mode`, metadata sumber, dan atribusi lisensi.

Di luar scope modul ini: kode aplikasi mobile React Native, penyalinan perdana aset di HP, query runtime SQLite di Android, dan workflow build APK (semuanya ditangani modul hilir sesuai Peta Kapabilitas).

## 2. Asumsi Eksplisit

1. Python 3.13 stdlib (`sqlite3`, `csv`, `zipfile`, `json`, `hashlib`, `urllib.request`, `math`, `datetime`) sudah memadai sehingga pipeline tidak butuh `pip install` di lokal maupun CI.
2. Semua ID GTFS diberi namespace `<feed>:` pada kolom `gtfs_id` (`tj:`, `krl:`, `mrt:`, `lrt_jkt:`, `lrt_jbk:`) dan dipetakan ke surrogate key `INTEGER PRIMARY KEY` (`id`) agar ukuran SQLite ringkas dan pencarian array RAPTOR di HP cepat.
3. Seluruh CSV dibaca memakai `encoding="utf-8-sig"` dan `csv.DictReader` untuk menangani BOM serta header berpetik ganda seperti pada `lrt-jabodebek.zip`.
4. Waktu GTFS dikonversi ke detik integer sejak tengah malam layanan (`arrival_sec`, `departure_sec`), sehingga jam di atas 24 seperti `24:xx` pada MRT Jakarta dan `25:xx` pada KRL tetap utuh terikat pada hari layanan asalnya.
5. Ketika satu feed hulu gagal diunduh di CI, pipeline jatuh balik ke arsip zip terakhir yang lulus dari GitHub Releases sebelumnya. Tidak ada arsip zip, `.sqlite`, atau `.pmtiles` yang di-commit ke repo Git.

## 3. Kontrak Input

### 5 feed GTFS dan pemetaan `mode`

| Feed key | Sumber | Lisensi | Aturan pemetaan `mode` |
|---|---|---|---|
| `tj` | `https://gtfs.transjakarta.co.id/files/file_gtfs.zip` | CC BY 4.0 | `route_desc == "BRT"` -> `tj_brt`; `route_desc == "Mikrotrans"` -> `mikrotrans`; selain itu (`Angkutan Umum Integrasi`, `Transjabodetabek`, `Rusun`, `Royaltrans`, `Bus Wisata`) -> `tj_non_brt` |
| `krl` | `ModaHub-PetakPeta/indonesia-train-gtfs` rilis dipin `v2026.12.26` (`krl-jabodetabek.zip`) | ODbL 1.0 | `krl` |
| `mrt` | `ModaHub-PetakPeta/indonesia-train-gtfs` (`mrt-jakarta.zip`) | ODbL 1.0 | `mrt` |
| `lrt_jkt` | `ModaHub-PetakPeta/indonesia-train-gtfs` (`lrt-jakarta.zip`) | ODbL 1.0 | `lrt_jkt` |
| `lrt_jbk` | `ModaHub-PetakPeta/indonesia-train-gtfs` (`lrt-jabodebek.zip`) | ODbL 1.0 | `lrt_jbk` (warna wajib diambil dari `route_color`: `#0E6938` Lini Bekasi dan `#20409A` Lini Cibubur; label dari `route_short_name`; dilarang menebak dari `route_id`) |

### File konfigurasi di `pipeline/`

- `pipeline/sources.json` menyimpan URL resmi TransJakarta, tag rilis ModaHub yang dipin (default `v2026.12.26`), nama file zip, URL atribusi, dan teks lisensi.
- `pipeline/overrides.json` menyimpan patch bersyarat `feed_version`. Aturan aktif v1 menargetkan `lrt_jkt` ketika `feed_version <= "modahub-20261114"` untuk mengubah `pickup_type=0` dan `drop_off_type=0` pada `ST_LJ_MATRAMAN` dan `ST_LJ_PROKLAMASI` (keduanya resmi dibuka 28 Desember 2026). Hasil penerapan dicatat di kolom `overrides_applied_json` pada tabel `meta`.
- `pipeline/fares.json` menyimpan tarif dasar statis untuk feed tanpa `fare_attributes.txt` (`krl`: `3000` IDR) serta nilai fallback per `mode`. Untuk feed yang memuat `fare_attributes.txt` dan `fare_rules.txt` (TJ, MRT, LRT Jakarta, LRT Jabodebek), tarif dasar dihitung sebagai nilai minimum positif rute terkait dari GTFS.

### Ekstraksi Protomaps

Pipeline membaca metadata build harian dari `https://build-metadata.protomaps.dev/builds.json`, memilih key terbaru, lalu mengekstrak `jabodetabek.pmtiles`:

```bash
pmtiles extract "https://build.protomaps.com/<key>" dist/jabodetabek.pmtiles \
  --bbox=106.20,-6.66,107.23,-5.98 --maxzoom=14
```

## 4. Kontrak Output dan Skema `transit.sqlite`

### Build pragmas

Database dibuat di file sementara (`dist/transit.sqlite.tmp`), diisi dalam satu transaksi, lalu diganti ke `dist/transit.sqlite` setelah verifikasi selesai.

```sql
PRAGMA page_size = 4096;
PRAGMA journal_mode = DELETE;
PRAGMA foreign_keys = ON;
```

Di akhir build pipeline wajib menjalankan `ANALYZE; VACUUM;` agar query planner SQLite memiliki statistik distribusi indeks yang akurat.

### DDL 10 tabel inti

```sql
CREATE TABLE meta (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
) WITHOUT ROWID;

CREATE TABLE agencies (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  url TEXT,
  timezone TEXT NOT NULL,
  license TEXT NOT NULL,
  attribution_text TEXT NOT NULL
);

CREATE TABLE routes (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  agency_id INTEGER NOT NULL REFERENCES agencies(id),
  mode TEXT NOT NULL CHECK (mode IN (
    'tj_brt', 'tj_non_brt', 'mikrotrans', 'krl', 'mrt', 'lrt_jkt', 'lrt_jbk'
  )),
  short_name TEXT NOT NULL,
  long_name TEXT NOT NULL,
  color TEXT NOT NULL,
  text_color TEXT NOT NULL,
  base_fare_idr INTEGER NOT NULL CHECK (base_fare_idr >= 0),
  min_zoom INTEGER NOT NULL
);

CREATE TABLE stops (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  lat REAL NOT NULL,
  lon REAL NOT NULL,
  location_type INTEGER NOT NULL,
  parent_station_id INTEGER REFERENCES stops(id),
  primary_mode TEXT NOT NULL,
  is_boarding INTEGER NOT NULL CHECK (is_boarding IN (0, 1)),
  is_pass_through_only INTEGER NOT NULL CHECK (is_pass_through_only IN (0, 1)),
  min_zoom INTEGER NOT NULL
);

CREATE TABLE shapes (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  mode TEXT NOT NULL,
  encoded_polyline TEXT NOT NULL,
  total_dist_m REAL NOT NULL,
  min_lat REAL NOT NULL,
  max_lat REAL NOT NULL,
  min_lon REAL NOT NULL,
  max_lon REAL NOT NULL,
  min_zoom INTEGER NOT NULL
);

CREATE TABLE calendar (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  weekday_mask INTEGER NOT NULL,
  start_date INTEGER NOT NULL,
  end_date INTEGER NOT NULL
);

CREATE TABLE trips (
  id INTEGER PRIMARY KEY,
  gtfs_id TEXT NOT NULL UNIQUE,
  route_id INTEGER NOT NULL REFERENCES routes(id),
  service_id INTEGER NOT NULL REFERENCES calendar(id),
  shape_id INTEGER REFERENCES shapes(id),
  headsign TEXT NOT NULL,
  direction_id INTEGER NOT NULL DEFAULT 0,
  start_sec INTEGER NOT NULL,
  end_sec INTEGER NOT NULL,
  is_frequency_based INTEGER NOT NULL CHECK (is_frequency_based IN (0, 1))
);

CREATE TABLE stop_times (
  trip_id INTEGER NOT NULL REFERENCES trips(id),
  stop_sequence INTEGER NOT NULL,
  stop_id INTEGER NOT NULL REFERENCES stops(id),
  arrival_sec INTEGER NOT NULL,
  departure_sec INTEGER NOT NULL,
  pickup_type INTEGER NOT NULL DEFAULT 0,
  drop_off_type INTEGER NOT NULL DEFAULT 0,
  shape_dist_ratio REAL NOT NULL DEFAULT 0.0,
  timepoint INTEGER NOT NULL DEFAULT 1,
  PRIMARY KEY (trip_id, stop_sequence)
) WITHOUT ROWID;

CREATE TABLE frequencies (
  id INTEGER PRIMARY KEY,
  trip_id INTEGER NOT NULL REFERENCES trips(id),
  start_sec INTEGER NOT NULL,
  end_sec INTEGER NOT NULL,
  headway_sec INTEGER NOT NULL CHECK (headway_sec > 0),
  exact_times INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE transfers (
  from_stop_id INTEGER NOT NULL REFERENCES stops(id),
  to_stop_id INTEGER NOT NULL REFERENCES stops(id),
  walk_dist_m INTEGER NOT NULL,
  walk_sec INTEGER NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('gtfs', 'spatial')),
  PRIMARY KEY (from_stop_id, to_stop_id)
) WITHOUT ROWID;

CREATE INDEX idx_stops_boarding_lat_lon ON stops (is_boarding, lat, lon);
CREATE INDEX idx_stops_name ON stops (name COLLATE NOCASE);
CREATE INDEX idx_shapes_mode_bbox ON shapes (mode, min_lat, max_lat, min_lon, max_lon);
CREATE INDEX idx_trips_route ON trips (route_id);
CREATE INDEX idx_trips_service_window ON trips (service_id, start_sec, end_sec);
CREATE INDEX idx_stop_times_stop_dep ON stop_times (stop_id, departure_sec, trip_id);
CREATE INDEX idx_frequencies_trip ON frequencies (trip_id, start_sec, end_sec);
```

### Aturan normalisasi data

- `stops` membuang seluruh baris `location_type = 2` (pintu masuk/keluar) agar ukuran kecil dan query halte terdekat bersih. `is_boarding = 1` jika stop dirujuk minimal satu baris `stop_times`. `is_pass_through_only = 1` hanya bila seluruh baris `stop_times` di stop tersebut memiliki `pickup_type = 1 AND drop_off_type = 1`.
- `min_zoom` bernilai `12` untuk `krl`, `mrt`, `lrt_jkt`, `lrt_jbk`, dan `tj_brt`; bernilai `14` untuk `tj_non_brt` dan `mikrotrans`.
- `shapes` menyimpan Google Encoded Polyline presisi 5 (akurasi sekitar 1,1 m) agar penyimpanan jauh lebih padat dibanding ribuan baris titik mentah.
- `trips.start_sec` dan `trips.end_sec` dihitung saat build dari rentang `frequencies` (jika `is_frequency_based = 1`) atau min/max `stop_times` (jika `0`).
- `stop_times.shape_dist_ratio` (rentang monoton `0.0..1.0`) dihitung saat build dengan memproyeksikan setiap stop ke segmen polyline `shapes`, sehingga `ScheduleEstimatorProvider` di HP bisa menginterpolasi posisi kendaraan dalam `O(1)` per trip tanpa memindai ulang jarak.
- `calendar.weekday_mask` memakai bitmask `Mon=1, Tue=2, Wed=4, Thu=8, Fri=16, Sat=32, Sun=64`. `start_date` dan `end_date` berupa integer `YYYYMMDD`.
- `transfers` dihitung menggunakan grid spasial `O(N)` (ukuran sel sekitar 500 m, bukan loop `O(N^2)`) khusus untuk stop dengan `is_boarding = 1 AND is_pass_through_only = 0`. Pasangan dengan jarak Haversine `<= 500 m` disimpan memakai `walk_dist_m = round(haversine_m * 1.3)` dan `walk_sec = max(60, ceil(walk_dist_m / 1.2) + 30)`. Entri eksplisit `transfers.txt` dari GTFS digabung dan diprioritaskan jika memiliki `min_transfer_time` (misalnya 300 detik pada stasiun KRL).
- Tabel `meta` wajib memuat `schema_version`, `dataset_version`, `built_at_utc`, `bbox`, `overrides_applied_json`, dan `attributions_json`.

### Skema `manifest.json`

```json
{
  "schema_version": 1,
  "dataset_version": "2026.12.28",
  "built_at_utc": "2026-12-28T07:50:00Z",
  "sqlite": {
    "filename": "transit.sqlite",
    "size_bytes": 6291456,
    "sha256": "<hex-64>",
    "counts_by_mode": {
      "tj_brt": { "routes": 31, "boarding_stops": 0 },
      "tj_non_brt": { "routes": 112, "boarding_stops": 0 },
      "mikrotrans": { "routes": 98, "boarding_stops": 0 },
      "krl": { "routes": 6, "boarding_stops": 84 },
      "mrt": { "routes": 1, "boarding_stops": 13 },
      "lrt_jkt": { "routes": 1, "boarding_stops": 11 },
      "lrt_jbk": { "routes": 2, "boarding_stops": 18 }
    }
  },
  "pmtiles": {
    "filename": "jabodetabek.pmtiles",
    "size_bytes": 40894464,
    "sha256": "<hex-64>",
    "bbox": [106.20, -6.66, 107.23, -5.98],
    "maxzoom": 14,
    "protomaps_build": "20261227.pmtiles"
  },
  "sources": [
    {
      "feed": "tj",
      "version": "2026-11-20",
      "url": "https://gtfs.transjakarta.co.id/files/file_gtfs.zip",
      "used_fallback": false
    }
  ],
  "attributions": [
    "Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.",
    "Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0."
  ]
}
```

Nilai `counts_by_mode` di atas adalah ilustrasi format; angka sebenarnya diisi otomatis oleh `build_transit_db.py` saat build.

## 5. Tech Stack, Commands, Project Structure, dan Code Style

### Tech Stack
Python 3.13 (stdlib saja), SQLite 3 bawaan Python, `go-pmtiles v1.31.2`, dan GitHub Actions (`ubuntu-latest`).

### Commands

```bash
# Bangun transit.sqlite dan manifest.json dari sumber konfigurasi
python pipeline/build_transit_db.py \
  --sources pipeline/sources.json \
  --overrides pipeline/overrides.json \
  --fares pipeline/fares.json \
  --out dist/transit.sqlite \
  --manifest dist/manifest.json

# Verifikasi integritas, cakupan 7 mode, query plan, anggaran ukuran, dan SHA-256
python pipeline/verify_transit_db.py \
  --db dist/transit.sqlite \
  --manifest dist/manifest.json

# Jalankan unit test pipeline
python -m unittest discover -s tests/pipeline -v

# Ekstraksi peta vektor offline Protomaps
pmtiles extract "https://build.protomaps.com/<key>" dist/jabodetabek.pmtiles \
  --bbox=106.20,-6.66,107.23,-5.98 --maxzoom=14
```

### Project Structure

```text
pipeline/sources.json            Daftar URL GTFS, pin rilis ModaHub, lisensi
pipeline/overrides.json          Aturan patch bersyarat feed_version
pipeline/fares.json              Tarif dasar statis (KRL) dan fallback per mode
pipeline/gtfs_parser.py          Pembaca CSV/ZIP seragam, waktu GTFS, overrides, mode
pipeline/polyline.py             Google Encoded Polyline presisi 5 dan shape_dist_ratio
pipeline/transfers.py            Praperhitungan transfer grid spasial O(N) <= 500 m
pipeline/build_transit_db.py     Orkestrator unduh/fallback, insert SQLite, manifest
pipeline/verify_transit_db.py    Integrity check, mode smoke test, EXPLAIN QUERY PLAN, SHA-256
tests/pipeline/test_pipeline.py  Unit test seluruh fungsi murni pipeline
.github/workflows/release-data.yml Workflow CI/CD rilis GitHub Releases
```

### Code Style

Gunakan Python 3.13 dengan type hints lengkap, fungsi murni untuk parsing dan transformasi, `snake_case` untuk nama modul dan fungsi, tanpa dependency eksternal, serta komentar satu baris hanya untuk menjelaskan alasan teknis. Contoh gaya kode:

```python
from __future__ import annotations

from dataclasses import dataclass
from typing import Any


@dataclass(frozen=True)
class StopTimeRow:
    trip_gtfs_id: str
    stop_gtfs_id: str
    stop_sequence: int
    arrival_sec: int
    departure_sec: int
    pickup_type: int
    drop_off_type: int
    timepoint: int


def parse_gtfs_seconds(raw: str) -> int:
    # Izinkan jam >= 24 (misal 25:05:00 pada KRL) agar tetap terikat hari layanan.
    parts = raw.strip().split(":")
    if len(parts) != 3:
        raise ValueError(f"Format waktu GTFS tidak valid: {raw!r}")
    hours, minutes, seconds = (int(p) for p in parts)
    if hours < 0 or not (0 <= minutes < 60) or not (0 <= seconds < 60):
        raise ValueError(f"Nilai waktu GTFS di luar rentang: {raw!r}")
    return hours * 3600 + minutes * 60 + seconds


def apply_overrides(
    feed_key: str,
    feed_version: str,
    stop_times: list[StopTimeRow],
    rules: list[dict[str, Any]],
) -> tuple[list[StopTimeRow], list[str]]:
    applied: list[str] = []
    active_stops: dict[str, dict[str, int]] = {}
    for rule in rules:
        if rule.get("feed") != feed_key:
            continue
        max_ver = str(rule.get("max_feed_version", ""))
        if not max_ver or feed_version > max_ver:
            continue
        patch = {
            "pickup_type": int(rule["set"]["pickup_type"]),
            "drop_off_type": int(rule["set"]["drop_off_type"]),
        }
        for stop_id in rule["stop_ids"]:
            active_stops[str(stop_id)] = patch
        applied.append(str(rule["id"]))

    if not active_stops:
        return stop_times, applied

    patched: list[StopTimeRow] = []
    for row in stop_times:
        override = active_stops.get(row.stop_gtfs_id)
        if override is None:
            patched.append(row)
        else:
            patched.append(
                StopTimeRow(
                    trip_gtfs_id=row.trip_gtfs_id,
                    stop_gtfs_id=row.stop_gtfs_id,
                    stop_sequence=row.stop_sequence,
                    arrival_sec=row.arrival_sec,
                    departure_sec=row.departure_sec,
                    pickup_type=override["pickup_type"],
                    drop_off_type=override["drop_off_type"],
                    timepoint=row.timepoint,
                )
            )
    return patched, applied
```

Catatan penting: perbandingan `feed_version > max_ver` untuk format `modahub-YYYYMMDD` aman secara leksikografis selama tanggal mengikuti ISO 8 digit (`YYYYMMDD`); bandingkan hanya prefix tanggal 8 digit (`modahub-YYYYMMDD`) pada implementasi akhir agar suffix hash tidak memicu salah urut pada tanggal yang sama.

## 6. Performance Budgets, Optimization Rules, dan Testing Strategy

### Anggaran performa terukur (dijaga `verify_transit_db.py`)

| Metrik | Target | Batas gagal CI |
|---|---|---|
| Ukuran `transit.sqlite` | 4 sampai 8 MB | `> 12 MB` |
| Ukuran `jabodetabek.pmtiles` (`maxzoom=14`) | ~39 MB | `> 50 MB` |
| Waktu build `transit.sqlite` (5 zip lokal) | `< 10 s` | `>= 15 s` |
| `EXPLAIN QUERY PLAN` query halte terdekat | `SEARCH stops USING INDEX idx_stops_boarding_lat_lon` | `SCAN stop_times` atau `SCAN stops` |
| `EXPLAIN QUERY PLAN` query keberangkatan berikutnya | `SEARCH stop_times USING INDEX idx_stop_times_stop_dep` | `SCAN stop_times` |
| `EXPLAIN QUERY PLAN` query transfer RAPTOR | `SEARCH transfers USING PRIMARY KEY` | `SCAN transfers` |
| Latensi query benchmark (SQLite lokal/CI) | nearby `< 10 ms`, departures `< 10 ms`, viewport shapes `< 5 ms` | melebihi batas target |

### Aturan optimasi
Ikuti siklus Measure -> Identify -> Fix -> Verify -> Guard. Setiap perubahan optimasi wajib diukur ulang dengan kondisi dan dataset yang sama, dibandingkan terhadap variasi antar-run, lalu di-revert bila hasilnya netral atau dalam batas noise. Eksperimen optimasi yang disimpan maupun yang di-revert dicatat singkat di `PERF.md` saat implementasi dimulai.

### Unit test (`tests/pipeline/test_pipeline.py`)

- `parse_gtfs_seconds` menangani waktu standar dan lewat tengah malam (`24:15:00`, `25:05:00`) serta menolak format rusak.
- Reader CSV membaca header berpetik ganda (`"trip_id"`) dan BOM UTF-8.
- Pemetaan 7 nilai `mode` TransJakarta serta 4 moda rel, termasuk aturan warna LRT Jabodebek dari `route_color` (bukan `route_id`).
- `apply_overrides` aktif saat prefix tanggal `feed_version <= modahub-20261114` dan otomatis dilewati saat `feed_version` lebih baru.
- `is_pass_through_only` bernilai `1` hanya jika seluruh `stop_times` di stop tersebut memiliki `pickup_type=1` dan `drop_off_type=1`; baris `location_type=2` terbuang.
- Polyline encoder/decoder presisi 5 round-trip dengan galat `< 2 m`, dan `shape_dist_ratio` monoton dalam rentang `0.0..1.0`.
- Grid spasial `transfers` menghasilkan himpunan pasangan dan `walk_sec` yang identik dengan kalkulasi brute-force pada fixture kecil, serta mengecualikan stop `is_pass_through_only=1`.

### Verifikasi artefak CI (`verify_transit_db.py`)

- `PRAGMA integrity_check` mengembalikan `ok` dan `PRAGMA foreign_key_check` kosong.
- Seluruh 7 nilai `mode` (`tj_brt`, `tj_non_brt`, `mikrotrans`, `krl`, `mrt`, `lrt_jkt`, `lrt_jbk`) masing-masing memiliki `routes > 0` dan `boarding_stops > 0`.
- Warna rute LRT Jabodebek terverifikasi (`Lini Bekasi` = `#0E6938`, `Lini Cibubur` = `#20409A`).
- Bila `lrt_jkt` berasal dari `modahub-20261114`, `ST_LJ_MATRAMAN` dan `ST_LJ_PROKLAMASI` wajib berstatus `pickup_type=0` dan `drop_off_type=0` pada `stop_times` dan `is_pass_through_only=0` pada `stops`.
- Checksum SHA-256 dan ukuran byte di `manifest.json` cocok persis dengan `dist/transit.sqlite` dan `dist/jabodetabek.pmtiles` (bila PMTiles ikut diperiksa).

## 7. Boundaries

- Always: validasi seluruh file zip dan CSV dengan `utf-8-sig`, jalankan `verify_transit_db.py` dan `unittest` sebelum menerbitkan rilis, pertahankan atribusi CC BY 4.0 serta ODbL 1.0 di tabel `meta` dan `manifest.json`, dan catat log penerapan `overrides.json`.
- Ask first: menambah dependency Python (`pip`), mengubah skema tabel `transit.sqlite` atau struktur `manifest.json`, menaikkan `maxzoom` PMTiles di atas 14, atau menambah sumber/moda baru di luar 6 moda v1.
- Never: men-commit `dist/`, `.sqlite`, `.pmtiles`, atau `.zip` GTFS ke Git; mengubah pipeline menjadi scraping endpoint tertutup operator; atau menerbitkan GitHub Release jika satu dari 7 `mode` kosong atau `EXPLAIN QUERY PLAN` memicu full scan pada tabel besar.

## 8. Success Criteria & Open Questions

### Success Criteria

- Perintah `build_transit_db.py`, `verify_transit_db.py`, dan `python -m unittest discover -s tests/pipeline -v` seluruhnya keluar dengan exit code `0`.
- Seluruh anggaran ukuran, waktu build, `EXPLAIN QUERY PLAN`, dan benchmark latensi pada Bagian 6 terpenuhi.
- Workflow `.github/workflows/release-data.yml` berjalan di GitHub Actions dan menerbitkan aset `transit.sqlite`, `jabodetabek.pmtiles`, dan `manifest.json` ke GitHub Releases tanpa commit file biner ke repo.

### Open Questions

- Jadwal pembaruan otomatis GitHub Actions: usulan default cron mingguan setiap Senin pukul 02:00 WIB (Minggu 19:00 UTC) ditambah pemicu manual `workflow_dispatch`.
- Kesiapan repositori GitHub target (nama repo dan visibilitas publik vs privat) untuk penerbitan GitHub Releases pertama.
