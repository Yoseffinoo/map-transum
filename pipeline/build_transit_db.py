from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sqlite3
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

# Pastikan root proyek ada di sys.path saat dijalankan sebagai skrip langsung.
PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

from pipeline.gtfs_parser import VALID_MODES, ParsedFeed, parse_gtfs_zip
from pipeline.transfers import ExplicitTransfer, TransferStop, compute_transfers

SCHEMA_VERSION = 1
USER_AGENT = "TransumMap-DataPipeline/1.0 (+https://github.com)"

SCHEMA_DDL = """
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
"""

INDEX_DDL = """
CREATE INDEX idx_stops_boarding_lat_lon ON stops (is_boarding, lat, lon);
CREATE INDEX idx_stops_name ON stops (name COLLATE NOCASE);
CREATE INDEX idx_shapes_mode_bbox ON shapes (mode, min_lat, max_lat, min_lon, max_lon);
CREATE INDEX idx_trips_route ON trips (route_id);
CREATE INDEX idx_trips_service_window ON trips (service_id, start_sec, end_sec);
CREATE INDEX idx_stop_times_stop_dep ON stop_times (stop_id, departure_sec, trip_id);
CREATE INDEX idx_frequencies_trip ON frequencies (trip_id, start_sec, end_sec);
"""


def sha256_file(path: Path) -> str:
    """Hitung digest SHA-256 hex huruf kecil untuk file biner."""
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _build_download_headers(url: str, allow_github_token: bool) -> dict[str, str]:
    headers = {"User-Agent": USER_AGENT}
    if not allow_github_token:
        return headers
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    # Sertakan token GitHub hanya untuk URL fallback aset rilis sendiri, bukan sumber pihak ketiga.
    if token and (host == "github.com" or host.endswith(".github.com") or host.endswith(".githubusercontent.com")):
        headers["Authorization"] = f"Bearer {token}"
    return headers


def _download_zip(
    url: str,
    dest: Path,
    timeout_sec: int = 60,
    allow_github_token: bool = False,
) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    req = urllib.request.Request(url, headers=_build_download_headers(url, allow_github_token))
    try:
        with urllib.request.urlopen(req, timeout=timeout_sec) as resp, tmp.open("wb") as out:
            shutil.copyfileobj(resp, out, length=1 << 18)
        if not zipfile.is_zipfile(tmp):
            raise zipfile.BadZipFile(f"File unduhan bukan arsip zip valid: {url}")
        os.replace(tmp, dest)
    except Exception:
        if tmp.exists():
            tmp.unlink(missing_ok=True)
        raise


def _find_valid_zip_in_dir(directory: Path | None, aliases: list[str]) -> Path | None:
    if directory is None:
        return None
    for alias in aliases:
        candidate = directory / alias
        if candidate.is_file() and zipfile.is_zipfile(candidate):
            return candidate
    return None


def acquire_feed_zip(
    feed_cfg: dict[str, Any],
    work_dir: Path,
    cache_dir: Path | None,
    fallback_base_url: str | None,
    fallback_dir: Path | None = None,
    timeout_sec: int = 60,
) -> tuple[Path, bool]:
    """Ambil zip feed dari cache lokal, URL sumber resmi, atau fallback aset rilis."""
    filename = str(feed_cfg["filename"])
    aliases = [str(a) for a in feed_cfg.get("cache_aliases", [filename])]
    if filename not in aliases:
        aliases.insert(0, filename)

    cached = _find_valid_zip_in_dir(cache_dir, aliases)
    if cached is not None:
        target = work_dir / filename
        if cached.resolve() != target.resolve():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(cached, target)
        return target, False

    dest = work_dir / filename
    primary_url = str(feed_cfg["url"])
    try:
        # Jangan pernah kirim GITHUB_TOKEN ke URL sumber primer pihak ketiga.
        _download_zip(primary_url, dest, timeout_sec=timeout_sec, allow_github_token=False)
        return dest, False
    except (urllib.error.URLError, TimeoutError, OSError, zipfile.BadZipFile) as primary_err:
        # Prioritaskan direktori fallback lokal (misal hasil gh release download pada repo privat).
        local_fallback = _find_valid_zip_in_dir(fallback_dir, aliases)
        if local_fallback is not None:
            if local_fallback.resolve() != dest.resolve():
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(local_fallback, dest)
            print(
                f"[PERINGATAN] Feed {feed_cfg['feed']} gagal dari sumber utama ({primary_err}); "
                f"memakai fallback lokal {local_fallback}.",
                file=sys.stderr,
            )
            return dest, True

        if not fallback_base_url:
            raise RuntimeError(
                f"Gagal mengunduh feed {feed_cfg['feed']} dari {primary_url} "
                f"dan tidak ada fallback-dir maupun fallback-base-url: {primary_err}"
            ) from primary_err
        fallback_url = f"{fallback_base_url.rstrip('/')}/{filename}"
        try:
            _download_zip(fallback_url, dest, timeout_sec=timeout_sec, allow_github_token=True)
            print(
                f"[PERINGATAN] Feed {feed_cfg['feed']} gagal dari sumber utama ({primary_err}); "
                f"memakai fallback {fallback_url}.",
                file=sys.stderr,
            )
            return dest, True
        except Exception as fb_err:
            raise RuntimeError(
                f"Gagal mengunduh feed {feed_cfg['feed']} dari sumber utama ({primary_err}) "
                f"maupun fallback {fallback_url} ({fb_err})."
            ) from fb_err


def build_sqlite_from_feeds(
    parsed_feeds: list[ParsedFeed],
    out_path: Path,
    dataset_version: str,
    built_at_utc: str,
    bbox: list[float],
    attributions: list[str],
) -> dict[str, dict[str, int]]:
    """Bangun database SQLite terindeks secara atomik dan kembalikan ringkasan per mode."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = out_path.with_name(out_path.name + ".tmp")
    if tmp_path.exists():
        tmp_path.unlink()

    agency_id_map: dict[str, int] = {}
    route_id_map: dict[str, int] = {}
    stop_id_map: dict[str, int] = {}
    shape_id_map: dict[str, int] = {}
    calendar_id_map: dict[str, int] = {}
    trip_id_map: dict[str, int] = {}

    agency_rows: list[tuple[Any, ...]] = []
    route_rows: list[tuple[Any, ...]] = []
    stop_rows_initial: list[tuple[Any, ...]] = []
    stop_parent_updates: list[tuple[int, int]] = []
    shape_rows: list[tuple[Any, ...]] = []
    calendar_rows: list[tuple[Any, ...]] = []
    trip_rows: list[tuple[Any, ...]] = []
    stop_time_rows: list[tuple[Any, ...]] = []
    frequency_rows: list[tuple[Any, ...]] = []

    transfer_stops: list[TransferStop] = []
    explicit_transfers: list[ExplicitTransfer] = []
    overrides_applied_all: list[dict[str, Any]] = []

    # Tetapkan surrogate integer key secara deterministik sebelum menulis ke SQLite.
    for feed in parsed_feeds:
        overrides_applied_all.extend(feed.overrides_applied)

        for ag in feed.agencies:
            aid = len(agency_id_map) + 1
            agency_id_map[ag.gtfs_id] = aid
            agency_rows.append(
                (aid, ag.gtfs_id, ag.name, ag.url, ag.timezone, ag.license, ag.attribution_text)
            )

        for rt in feed.routes:
            rid = len(route_id_map) + 1
            route_id_map[rt.gtfs_id] = rid
            route_rows.append(
                (
                    rid,
                    rt.gtfs_id,
                    agency_id_map[rt.agency_gtfs_id],
                    rt.mode,
                    rt.short_name,
                    rt.long_name,
                    rt.color,
                    rt.text_color,
                    rt.base_fare_idr,
                    rt.min_zoom,
                )
            )

        for st in feed.stops:
            sid = len(stop_id_map) + 1
            stop_id_map[st.gtfs_id] = sid
            stop_rows_initial.append(
                (
                    sid,
                    st.gtfs_id,
                    st.name,
                    st.lat,
                    st.lon,
                    st.location_type,
                    None,
                    st.primary_mode,
                    st.is_boarding,
                    st.is_pass_through_only,
                    st.min_zoom,
                )
            )

        for st in feed.stops:
            sid = stop_id_map[st.gtfs_id]
            parent_sid = stop_id_map.get(st.parent_gtfs_id) if st.parent_gtfs_id else None
            if parent_sid is not None:
                stop_parent_updates.append((parent_sid, sid))
            transfer_stops.append(
                TransferStop(
                    stop_id=sid,
                    lat=st.lat,
                    lon=st.lon,
                    is_boarding=st.is_boarding,
                    is_pass_through_only=st.is_pass_through_only,
                    parent_station_id=parent_sid,
                )
            )

        for sh in feed.shapes:
            shid = len(shape_id_map) + 1
            shape_id_map[sh.gtfs_id] = shid
            shape_rows.append(
                (
                    shid,
                    sh.gtfs_id,
                    sh.mode,
                    sh.encoded_polyline,
                    sh.total_dist_m,
                    sh.min_lat,
                    sh.max_lat,
                    sh.min_lon,
                    sh.max_lon,
                    sh.min_zoom,
                )
            )

        for cal in feed.calendars:
            cid = len(calendar_id_map) + 1
            calendar_id_map[cal.gtfs_id] = cid
            calendar_rows.append((cid, cal.gtfs_id, cal.weekday_mask, cal.start_date, cal.end_date))

        for tr in feed.trips:
            tid = len(trip_id_map) + 1
            trip_id_map[tr.gtfs_id] = tid
            trip_rows.append(
                (
                    tid,
                    tr.gtfs_id,
                    route_id_map[tr.route_gtfs_id],
                    calendar_id_map[tr.service_gtfs_id],
                    shape_id_map[tr.shape_gtfs_id] if tr.shape_gtfs_id else None,
                    tr.headsign,
                    tr.direction_id,
                    tr.start_sec,
                    tr.end_sec,
                    tr.is_frequency_based,
                )
            )

        for st_row in feed.stop_times:
            stop_time_rows.append(
                (
                    trip_id_map[st_row.trip_gtfs_id],
                    st_row.stop_sequence,
                    stop_id_map[st_row.stop_gtfs_id],
                    st_row.arrival_sec,
                    st_row.departure_sec,
                    st_row.pickup_type,
                    st_row.drop_off_type,
                    st_row.shape_dist_ratio,
                    st_row.timepoint,
                )
            )

        for freq in feed.frequencies:
            frequency_rows.append(
                (
                    trip_id_map[freq.trip_gtfs_id],
                    freq.start_sec,
                    freq.end_sec,
                    freq.headway_sec,
                    freq.exact_times,
                )
            )

        for gtfs_tr in feed.transfers:
            from_id = stop_id_map.get(gtfs_tr.from_stop_gtfs_id)
            to_id = stop_id_map.get(gtfs_tr.to_stop_gtfs_id)
            if from_id is not None and to_id is not None:
                explicit_transfers.append(
                    ExplicitTransfer(
                        from_stop_id=from_id,
                        to_stop_id=to_id,
                        transfer_type=gtfs_tr.transfer_type,
                        min_transfer_time=gtfs_tr.min_transfer_time,
                    )
                )

    computed_transfers = compute_transfers(transfer_stops, explicit_transfers)
    transfer_rows = [
        (t.from_stop_id, t.to_stop_id, t.walk_dist_m, t.walk_sec, t.source)
        for t in computed_transfers
    ]

    meta_rows = [
        ("schema_version", str(SCHEMA_VERSION)),
        ("dataset_version", dataset_version),
        ("built_at_utc", built_at_utc),
        ("bbox", json.dumps(bbox, separators=(",", ":"))),
        (
            "overrides_applied_json",
            json.dumps([str(item["id"]) for item in overrides_applied_all], ensure_ascii=False),
        ),
        ("attributions_json", json.dumps(attributions, ensure_ascii=False)),
    ]

    conn = sqlite3.connect(str(tmp_path), isolation_level=None)
    try:
        conn.execute("PRAGMA page_size = 4096;")
        conn.execute("PRAGMA journal_mode = DELETE;")
        # Nonaktifkan fsync sementara pada file .tmp agar bulk insert selesai cepat.
        conn.execute("PRAGMA synchronous = OFF;")
        conn.execute("PRAGMA foreign_keys = ON;")

        conn.execute("BEGIN;")
        for stmt in (s.strip() for s in SCHEMA_DDL.split(";") if s.strip()):
            conn.execute(stmt)

        conn.executemany("INSERT INTO meta (key, value) VALUES (?, ?);", meta_rows)
        conn.executemany(
            "INSERT INTO agencies (id, gtfs_id, name, url, timezone, license, attribution_text) "
            "VALUES (?, ?, ?, ?, ?, ?, ?);",
            agency_rows,
        )
        conn.executemany(
            "INSERT INTO routes (id, gtfs_id, agency_id, mode, short_name, long_name, color, "
            "text_color, base_fare_idr, min_zoom) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
            route_rows,
        )
        conn.executemany(
            "INSERT INTO stops (id, gtfs_id, name, lat, lon, location_type, parent_station_id, "
            "primary_mode, is_boarding, is_pass_through_only, min_zoom) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
            stop_rows_initial,
        )
        if stop_parent_updates:
            conn.executemany(
                "UPDATE stops SET parent_station_id = ? WHERE id = ?;",
                stop_parent_updates,
            )
        conn.executemany(
            "INSERT INTO shapes (id, gtfs_id, mode, encoded_polyline, total_dist_m, "
            "min_lat, max_lat, min_lon, max_lon, min_zoom) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
            shape_rows,
        )
        conn.executemany(
            "INSERT INTO calendar (id, gtfs_id, weekday_mask, start_date, end_date) "
            "VALUES (?, ?, ?, ?, ?);",
            calendar_rows,
        )
        conn.executemany(
            "INSERT INTO trips (id, gtfs_id, route_id, service_id, shape_id, headsign, "
            "direction_id, start_sec, end_sec, is_frequency_based) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);",
            trip_rows,
        )
        conn.executemany(
            "INSERT INTO stop_times (trip_id, stop_sequence, stop_id, arrival_sec, departure_sec, "
            "pickup_type, drop_off_type, shape_dist_ratio, timepoint) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);",
            stop_time_rows,
        )
        conn.executemany(
            "INSERT INTO frequencies (trip_id, start_sec, end_sec, headway_sec, exact_times) "
            "VALUES (?, ?, ?, ?, ?);",
            frequency_rows,
        )
        conn.executemany(
            "INSERT INTO transfers (from_stop_id, to_stop_id, walk_dist_m, walk_sec, source) "
            "VALUES (?, ?, ?, ?, ?);",
            transfer_rows,
        )

        # Buat indeks setelah bulk insert agar struktur B-tree lebih padat dan cepat.
        for stmt in (s.strip() for s in INDEX_DDL.split(";") if s.strip()):
            conn.execute(stmt)
        conn.execute("COMMIT;")

        fk_errors = conn.execute("PRAGMA foreign_key_check;").fetchall()
        if fk_errors:
            raise RuntimeError(f"Pelanggaran foreign key ditemukan saat build: {fk_errors[:5]}")

        conn.execute("PRAGMA synchronous = FULL;")
        conn.execute("ANALYZE;")
        conn.execute("VACUUM;")

        counts_by_mode: dict[str, dict[str, int]] = {
            mode: {"routes": 0, "boarding_stops": 0} for mode in VALID_MODES
        }
        for mode, count in conn.execute("SELECT mode, COUNT(*) FROM routes GROUP BY mode;"):
            if mode in counts_by_mode:
                counts_by_mode[mode]["routes"] = int(count)
        for mode, count in conn.execute(
            "SELECT primary_mode, COUNT(*) FROM stops WHERE is_boarding = 1 GROUP BY primary_mode;"
        ):
            if mode in counts_by_mode:
                counts_by_mode[mode]["boarding_stops"] = int(count)
    except Exception:
        conn.close()
        tmp_path.unlink(missing_ok=True)
        raise
    else:
        conn.close()

    os.replace(tmp_path, out_path)
    return counts_by_mode


def build_pipeline(
    sources_path: Path,
    overrides_path: Path,
    fares_path: Path,
    out_path: Path,
    manifest_path: Path,
    cache_dir: Path | None = None,
    download_dir: Path | None = None,
    fallback_dir: Path | None = None,
    fallback_base_url: str | None = None,
    pmtiles_path: Path | None = None,
    protomaps_build: str = "",
    dataset_version: str | None = None,
) -> dict[str, Any]:
    """Jalankan orkestrasi lengkap unduh/parse GTFS, bangun SQLite, dan tulis manifest.json."""
    t_start = time.perf_counter()

    sources_cfg = json.loads(sources_path.read_text(encoding="utf-8"))
    overrides_cfg = json.loads(overrides_path.read_text(encoding="utf-8"))
    fares_cfg = json.loads(fares_path.read_text(encoding="utf-8"))

    override_rules = overrides_cfg.get("rules", [])
    bbox = [float(v) for v in sources_cfg["dataset_bbox"]]
    attributions = [str(a) for a in sources_cfg["attributions"]]
    pmtiles_maxzoom = int(sources_cfg.get("pmtiles_maxzoom", 14))

    now_utc = datetime.now(timezone.utc)
    resolved_version = dataset_version or now_utc.strftime("%Y.%m.%d")
    built_at_utc = now_utc.strftime("%Y-%m-%dT%H:%M:%SZ")

    parsed_feeds: list[ParsedFeed] = []
    manifest_sources: list[dict[str, Any]] = []

    temp_ctx = (
        tempfile.TemporaryDirectory(prefix="transum_gtfs_")
        if download_dir is None
        else None
    )
    work_dir = Path(temp_ctx.name) if temp_ctx is not None else download_dir
    assert work_dir is not None
    work_dir.mkdir(parents=True, exist_ok=True)

    try:
        for feed_cfg in sources_cfg["feeds"]:
            zip_path, used_fallback = acquire_feed_zip(
                feed_cfg=feed_cfg,
                work_dir=work_dir,
                cache_dir=cache_dir,
                fallback_base_url=fallback_base_url,
                fallback_dir=fallback_dir,
            )
            parsed = parse_gtfs_zip(
                feed_key=str(feed_cfg["feed"]),
                zip_path=zip_path,
                license_name=str(feed_cfg["license"]),
                attribution_text=str(feed_cfg["attribution_text"]),
                override_rules=override_rules,
                fares_config=fares_cfg,
            )
            parsed_feeds.append(parsed)
            manifest_sources.append(
                {
                    "feed": parsed.feed_key,
                    "version": parsed.feed_version,
                    "url": str(feed_cfg["url"]),
                    "used_fallback": used_fallback,
                }
            )

        counts_by_mode = build_sqlite_from_feeds(
            parsed_feeds=parsed_feeds,
            out_path=out_path,
            dataset_version=resolved_version,
            built_at_utc=built_at_utc,
            bbox=bbox,
            attributions=attributions,
        )
    finally:
        if temp_ctx is not None:
            temp_ctx.cleanup()

    sqlite_size = out_path.stat().st_size
    sqlite_sha = sha256_file(out_path)

    pmtiles_entry: dict[str, Any] = {
        "filename": pmtiles_path.name if pmtiles_path else "jabodetabek.pmtiles",
        "size_bytes": 0,
        "sha256": "",
        "bbox": bbox,
        "maxzoom": pmtiles_maxzoom,
        "protomaps_build": protomaps_build,
    }
    if pmtiles_path is not None and pmtiles_path.is_file():
        pmtiles_entry["size_bytes"] = pmtiles_path.stat().st_size
        pmtiles_entry["sha256"] = sha256_file(pmtiles_path)

    manifest = {
        "schema_version": SCHEMA_VERSION,
        "dataset_version": resolved_version,
        "built_at_utc": built_at_utc,
        "sqlite": {
            "filename": out_path.name,
            "size_bytes": sqlite_size,
            "sha256": sqlite_sha,
            "counts_by_mode": counts_by_mode,
        },
        "pmtiles": pmtiles_entry,
        "sources": manifest_sources,
        "attributions": attributions,
    }

    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_tmp = manifest_path.with_name(manifest_path.name + ".tmp")
    manifest_tmp.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    os.replace(manifest_tmp, manifest_path)

    elapsed = time.perf_counter() - t_start
    print(
        f"Build selesai dalam {elapsed:.2f} s | {out_path} ({sqlite_size:,} byte, "
        f"{sqlite_size / (1024 * 1024):.2f} MB) | sha256={sqlite_sha[:12]}..."
    )
    for pf in parsed_feeds:
        for ov in pf.overrides_applied:
            print(
                f"  [override] {ov['id']} ({ov['feed']} {ov['feed_version']} <= "
                f"{ov['max_feed_version']}): {ov['rows_patched']} baris stop_times diperbarui"
            )
    for mode in VALID_MODES:
        c = counts_by_mode[mode]
        print(f"  {mode:11s}: routes={c['routes']:3d}, boarding_stops={c['boarding_stops']:4d}")
    return manifest


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Bangun transit.sqlite dan manifest.json dari 5 feed GTFS Jabodetabek."
    )
    parser.add_argument("--sources", type=Path, default=Path("pipeline/sources.json"))
    parser.add_argument("--overrides", type=Path, default=Path("pipeline/overrides.json"))
    parser.add_argument("--fares", type=Path, default=Path("pipeline/fares.json"))
    parser.add_argument("--out", type=Path, default=Path("dist/transit.sqlite"))
    parser.add_argument("--manifest", type=Path, default=Path("dist/manifest.json"))
    parser.add_argument(
        "--cache-dir",
        type=Path,
        default=None,
        help="Direktori arsip zip GTFS lokal (misal %TEMP%) untuk uji lokal tanpa unduh ulang.",
    )
    parser.add_argument(
        "--download-dir",
        type=Path,
        default=None,
        help="Direktori penyimpanan zip hasil unduhan agar bisa diterbitkan sebagai aset fallback.",
    )
    parser.add_argument(
        "--fallback-dir",
        type=Path,
        default=None,
        help="Direktori lokal zip fallback (misal hasil gh release download) bila unduhan hulu gagal.",
    )
    parser.add_argument(
        "--fallback-base-url",
        type=str,
        default=None,
        help="Base URL aset GitHub Releases sebelumnya sebagai fallback bila unduhan hulu gagal.",
    )
    parser.add_argument("--pmtiles", type=Path, default=None)
    parser.add_argument("--protomaps-build", type=str, default="")
    parser.add_argument("--dataset-version", type=str, default=None)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    build_pipeline(
        sources_path=args.sources,
        overrides_path=args.overrides,
        fares_path=args.fares,
        out_path=args.out,
        manifest_path=args.manifest,
        cache_dir=args.cache_dir,
        download_dir=args.download_dir,
        fallback_dir=args.fallback_dir,
        fallback_base_url=args.fallback_base_url,
        pmtiles_path=args.pmtiles,
        protomaps_build=args.protomaps_build,
        dataset_version=args.dataset_version,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
