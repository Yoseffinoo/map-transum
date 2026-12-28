from __future__ import annotations

import argparse
import json
import sqlite3
import statistics
import sys
import time
from pathlib import Path
from typing import Any

PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

from pipeline.build_transit_db import sha256_file
from pipeline.gtfs_parser import VALID_MODES, extract_version_prefix

MAX_SQLITE_BYTES = 12 * 1024 * 1024
MAX_PMTILES_BYTES = 50 * 1024 * 1024

EXPECTED_TABLES: frozenset[str] = frozenset(
    {
        "meta",
        "agencies",
        "routes",
        "stops",
        "shapes",
        "calendar",
        "trips",
        "stop_times",
        "frequencies",
        "transfers",
    }
)

EXPECTED_INDEXES: frozenset[str] = frozenset(
    {
        "idx_stops_boarding_lat_lon",
        "idx_stops_name",
        "idx_shapes_mode_bbox",
        "idx_trips_route",
        "idx_trips_service_window",
        "idx_stop_times_stop_dep",
        "idx_frequencies_trip",
    }
)

REQUIRED_META_KEYS: frozenset[str] = frozenset(
    {
        "schema_version",
        "dataset_version",
        "built_at_utc",
        "bbox",
        "overrides_applied_json",
        "attributions_json",
    }
)


def _explain_plan(conn: sqlite3.Connection, sql: str, params: tuple[Any, ...]) -> list[str]:
    rows = conn.execute(f"EXPLAIN QUERY PLAN {sql}", params).fetchall()
    return [str(row[3]) for row in rows]


def _benchmark_query_ms(
    conn: sqlite3.Connection,
    sql: str,
    params: tuple[Any, ...],
    runs: int = 30,
) -> tuple[float, float, int]:
    # Lakukan warmup sekali agar page cache SQLite stabil sebelum pengukuran.
    warmup_rows = conn.execute(sql, params).fetchall()
    samples_ms: list[float] = []
    for _ in range(runs):
        t0 = time.perf_counter()
        conn.execute(sql, params).fetchall()
        samples_ms.append((time.perf_counter() - t0) * 1000.0)
    return statistics.median(samples_ms), sum(samples_ms) / len(samples_ms), len(warmup_rows)


def verify_artifacts(
    db_path: Path,
    manifest_path: Path,
    pmtiles_path: Path | None = None,
    max_sqlite_bytes: int = MAX_SQLITE_BYTES,
    max_pmtiles_bytes: int = MAX_PMTILES_BYTES,
) -> tuple[bool, list[str], dict[str, Any]]:
    """Verifikasi integritas, cakupan 7 mode, warna LRT, override, query plan, dan latensi."""
    errors: list[str] = []
    report: dict[str, Any] = {}

    if not db_path.is_file():
        return False, [f"File SQLite tidak ditemukan: {db_path}"], report
    if not manifest_path.is_file():
        return False, [f"File manifest.json tidak ditemukan: {manifest_path}"], report

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    db_size = db_path.stat().st_size
    db_sha = sha256_file(db_path)
    report["sqlite_size_bytes"] = db_size
    report["sqlite_sha256"] = db_sha

    if db_size > max_sqlite_bytes:
        errors.append(
            f"Ukuran transit.sqlite {db_size:,} byte melebihi batas {max_sqlite_bytes:,} byte."
        )

    m_sqlite = manifest.get("sqlite", {})
    if m_sqlite.get("size_bytes") != db_size:
        errors.append(
            f"size_bytes di manifest ({m_sqlite.get('size_bytes')}) tidak cocok dengan file ({db_size})."
        )
    if m_sqlite.get("sha256") != db_sha:
        errors.append("Checksum SHA-256 transit.sqlite tidak cocok dengan manifest.json.")

    if pmtiles_path is not None and pmtiles_path.is_file():
        pm_size = pmtiles_path.stat().st_size
        pm_sha = sha256_file(pmtiles_path)
        report["pmtiles_size_bytes"] = pm_size
        if pm_size > max_pmtiles_bytes:
            errors.append(
                f"Ukuran PMTiles {pm_size:,} byte melebihi batas {max_pmtiles_bytes:,} byte."
            )
        m_pm = manifest.get("pmtiles", {})
        if m_pm.get("size_bytes") != pm_size or m_pm.get("sha256") != pm_sha:
            errors.append("Metadata ukuran atau SHA-256 PMTiles tidak cocok dengan manifest.json.")

    conn = sqlite3.connect(f"file:{db_path.resolve()}?mode=ro", uri=True)
    try:
        integrity = [r[0] for r in conn.execute("PRAGMA integrity_check;").fetchall()]
        report["integrity_check"] = integrity
        if integrity != ["ok"]:
            errors.append(f"PRAGMA integrity_check gagal: {integrity}")

        fk_rows = conn.execute("PRAGMA foreign_key_check;").fetchall()
        report["foreign_key_check_count"] = len(fk_rows)
        if fk_rows:
            errors.append(f"PRAGMA foreign_key_check menemukan {len(fk_rows)} pelanggaran.")

        page_size = conn.execute("PRAGMA page_size;").fetchone()[0]
        journal_mode = str(conn.execute("PRAGMA journal_mode;").fetchone()[0]).lower()
        report["page_size"] = page_size
        report["journal_mode"] = journal_mode
        if page_size != 4096:
            errors.append(f"PRAGMA page_size harus 4096, ditemukan {page_size}.")
        if journal_mode != "delete":
            errors.append(f"PRAGMA journal_mode harus DELETE, ditemukan {journal_mode}.")

        tables = {
            r[0]
            for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table';").fetchall()
        }
        missing_tables = EXPECTED_TABLES - tables
        if missing_tables:
            errors.append(f"Tabel wajib tidak ditemukan: {sorted(missing_tables)}")

        indexes = {
            r[0]
            for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'index';").fetchall()
        }
        missing_indexes = EXPECTED_INDEXES - indexes
        if missing_indexes:
            errors.append(f"Indeks wajib tidak ditemukan: {sorted(missing_indexes)}")

        meta = dict(conn.execute("SELECT key, value FROM meta;").fetchall())
        missing_meta = REQUIRED_META_KEYS - set(meta.keys())
        if missing_meta:
            errors.append(f"Kunci meta wajib tidak ditemukan: {sorted(missing_meta)}")
        attr_text = meta.get("attributions_json", "")
        if "CC BY 4.0" not in attr_text or "ODbL 1.0" not in attr_text:
            errors.append("Atribusi lisensi CC BY 4.0 dan ODbL 1.0 wajib ada di tabel meta.")
        try:
            ov_parsed = json.loads(meta.get("overrides_applied_json", "[]"))
            if not isinstance(ov_parsed, list) or not all(isinstance(x, str) for x in ov_parsed):
                errors.append("meta.overrides_applied_json harus berupa array JSON berisi string ID aturan.")
        except json.JSONDecodeError as exc:
            errors.append(f"meta.overrides_applied_json bukan JSON valid: {exc}")

        loc2_count = conn.execute("SELECT COUNT(*) FROM stops WHERE location_type = 2;").fetchone()[0]
        if loc2_count != 0:
            errors.append(f"Ditemukan {loc2_count} baris location_type=2 yang seharusnya dibuang.")

        # Cek cakupan 7 mode terhadap SQLite dan manifest.json.
        db_routes = dict(conn.execute("SELECT mode, COUNT(*) FROM routes GROUP BY mode;").fetchall())
        db_stops = dict(
            conn.execute(
                "SELECT primary_mode, COUNT(*) FROM stops WHERE is_boarding = 1 GROUP BY primary_mode;"
            ).fetchall()
        )
        counts_report: dict[str, dict[str, int]] = {}
        manifest_counts = m_sqlite.get("counts_by_mode", {})
        for mode in VALID_MODES:
            r_cnt = int(db_routes.get(mode, 0))
            s_cnt = int(db_stops.get(mode, 0))
            counts_report[mode] = {"routes": r_cnt, "boarding_stops": s_cnt}
            if r_cnt <= 0:
                errors.append(f"Mode {mode} memiliki routes = 0.")
            if s_cnt <= 0:
                errors.append(f"Mode {mode} memiliki boarding_stops = 0.")
            m_mode = manifest_counts.get(mode, {})
            if m_mode.get("routes") != r_cnt or m_mode.get("boarding_stops") != s_cnt:
                errors.append(
                    f"counts_by_mode[{mode}] di manifest ({m_mode}) tidak cocok dengan DB ({counts_report[mode]})."
                )
        report["counts_by_mode"] = counts_report

        # Cek warna resmi LRT Jabodebek (wajib dari route_color, bukan route_id).
        jbk_routes = {
            short_name: color
            for short_name, color in conn.execute(
                "SELECT short_name, color FROM routes WHERE mode = 'lrt_jbk';"
            ).fetchall()
        }
        report["lrt_jbk_colors"] = jbk_routes
        if jbk_routes.get("Lini Bekasi") != "#0E6938":
            errors.append(
                f"Warna Lini Bekasi harus #0E6938, ditemukan {jbk_routes.get('Lini Bekasi')!r}."
            )
        if jbk_routes.get("Lini Cibubur") != "#20409A":
            errors.append(
                f"Warna Lini Cibubur harus #20409A, ditemukan {jbk_routes.get('Lini Cibubur')!r}."
            )

        # Cek override LRT Jakarta bila feed_version <= modahub-20261114.
        lrt_jkt_source = next(
            (s for s in manifest.get("sources", []) if s.get("feed") == "lrt_jkt"),
            None,
        )
        if lrt_jkt_source:
            ver_prefix = extract_version_prefix(str(lrt_jkt_source.get("version", "")))
            if ver_prefix and ver_prefix <= "modahub-20261114":
                for raw_stop_id in ("ST_LJ_MATRAMAN", "ST_LJ_PROKLAMASI"):
                    gtfs_id = f"lrt_jkt:{raw_stop_id}"
                    stop_row = conn.execute(
                        "SELECT id, is_boarding, is_pass_through_only FROM stops WHERE gtfs_id = ?;",
                        (gtfs_id,),
                    ).fetchone()
                    if stop_row is None:
                        errors.append(f"Stasiun override tidak ditemukan di stops: {gtfs_id}")
                        continue
                    stop_pk, is_boarding, is_pto = stop_row
                    if is_boarding != 1 or is_pto != 0:
                        errors.append(
                            f"Status stop {gtfs_id} salah setelah override: "
                            f"is_boarding={is_boarding}, is_pass_through_only={is_pto}."
                        )
                    st_total, st_blocked = conn.execute(
                        "SELECT COUNT(*), SUM(CASE WHEN pickup_type != 0 OR drop_off_type != 0 THEN 1 ELSE 0 END) "
                        "FROM stop_times WHERE stop_id = ?;",
                        (stop_pk,),
                    ).fetchone()
                    if not st_total or int(st_blocked or 0) > 0:
                        errors.append(
                            f"stop_times untuk {gtfs_id} masih memiliki pickup/drop_off non-zero "
                            f"(total={st_total}, blocked={st_blocked})."
                        )

        bad_ratios = conn.execute(
            "SELECT COUNT(*) FROM stop_times WHERE shape_dist_ratio < 0.0 OR shape_dist_ratio > 1.0;"
        ).fetchone()[0]
        if bad_ratios != 0:
            errors.append(f"Ditemukan {bad_ratios} baris shape_dist_ratio di luar rentang 0.0..1.0.")

        non_mono_ratios = conn.execute(
            "SELECT COUNT(*) FROM ("
            "  SELECT trip_id, shape_dist_ratio, "
            "         LAG(shape_dist_ratio) OVER (PARTITION BY trip_id ORDER BY stop_sequence) AS prev_r "
            "  FROM stop_times"
            ") WHERE prev_r IS NOT NULL AND shape_dist_ratio < prev_r;"
        ).fetchone()[0]
        if non_mono_ratios != 0:
            errors.append(
                f"Ditemukan {non_mono_ratios} baris shape_dist_ratio tidak monoton dalam satu trip."
            )

        invalid_transfer_endpoints = conn.execute(
            "SELECT COUNT(*) "
            "FROM transfers t "
            "JOIN stops sf ON sf.id = t.from_stop_id "
            "JOIN stops st ON st.id = t.to_stop_id "
            "WHERE sf.is_boarding = 0 OR st.is_boarding = 0 "
            "   OR sf.is_pass_through_only = 1 OR st.is_pass_through_only = 1;"
        ).fetchone()[0]
        if invalid_transfer_endpoints != 0:
            errors.append(
                f"Ditemukan {invalid_transfer_endpoints} baris transfers merujuk stop non-boarding atau pass-through-only."
            )

        # Pilih halte/stasiun tersibuk untuk benchmark realistis kasus terpadat.
        busy_dep_row = conn.execute(
            "SELECT stop_id FROM stop_times GROUP BY stop_id ORDER BY COUNT(*) DESC LIMIT 1;"
        ).fetchone()
        busy_dep_stop_id = int(busy_dep_row[0]) if busy_dep_row else 1

        busy_tr_row = conn.execute(
            "SELECT from_stop_id FROM transfers GROUP BY from_stop_id ORDER BY COUNT(*) DESC LIMIT 1;"
        ).fetchone()
        busy_tr_stop_id = int(busy_tr_row[0]) if busy_tr_row else busy_dep_stop_id

        checks: list[tuple[str, str, tuple[Any, ...], str, float]] = [
            (
                "nearby_stops",
                "SELECT id, name, lat, lon, primary_mode FROM stops "
                "WHERE is_boarding = 1 AND lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?",
                (-6.210, -6.190, 106.812, 106.832),
                "SEARCH stops USING INDEX idx_stops_boarding_lat_lon",
                10.0,
            ),
            (
                "next_departures",
                "SELECT trip_id, departure_sec, pickup_type, drop_off_type FROM stop_times "
                "WHERE stop_id = ? AND departure_sec >= ? ORDER BY departure_sec LIMIT 20",
                (busy_dep_stop_id, 28800),
                "SEARCH stop_times USING INDEX idx_stop_times_stop_dep",
                10.0,
            ),
            (
                "raptor_transfers",
                "SELECT to_stop_id, walk_dist_m, walk_sec FROM transfers WHERE from_stop_id = ?",
                (busy_tr_stop_id,),
                "SEARCH transfers USING PRIMARY KEY",
                5.0,
            ),
            (
                "viewport_shapes",
                "SELECT id, encoded_polyline FROM shapes "
                "WHERE mode = ? AND min_lat <= ? AND max_lat >= ? AND min_lon <= ? AND max_lon >= ?",
                ("tj_brt", -6.15, -6.26, 106.88, 106.78),
                "SEARCH shapes USING INDEX idx_shapes_mode_bbox",
                5.0,
            ),
        ]

        plan_report: dict[str, Any] = {}
        for name, sql, params, required_snippet, budget_ms in checks:
            plan_lines = _explain_plan(conn, sql, params)
            plan_joined = " | ".join(plan_lines)
            med_ms, avg_ms, row_count = _benchmark_query_ms(conn, sql, params)
            plan_report[name] = {
                "plan": plan_lines,
                "median_ms": round(med_ms, 3),
                "avg_ms": round(avg_ms, 3),
                "rows": row_count,
                "budget_ms": budget_ms,
            }
            if required_snippet not in plan_joined:
                errors.append(
                    f"Query {name} tidak memakai indeks yang diharapkan "
                    f"({required_snippet!r}); plan aktual: {plan_joined!r}"
                )
            if any(line.startswith("SCAN ") or " SCAN " in line for line in plan_lines):
                errors.append(f"Query {name} memicu full table SCAN: {plan_joined!r}")
            if med_ms >= budget_ms:
                errors.append(
                    f"Latensi median query {name} ({med_ms:.3f} ms) melebihi batas {budget_ms:.1f} ms."
                )

        report["query_plans"] = plan_report
        report["row_counts"] = {
            tbl: conn.execute(f"SELECT COUNT(*) FROM {tbl};").fetchone()[0]
            for tbl in sorted(EXPECTED_TABLES)
        }
    finally:
        conn.close()

    return len(errors) == 0, errors, report


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Verifikasi integritas dan performa transit.sqlite.")
    parser.add_argument("--db", type=Path, required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--pmtiles", type=Path, default=None)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    ok, errors, report = verify_artifacts(
        db_path=args.db,
        manifest_path=args.manifest,
        pmtiles_path=args.pmtiles,
    )

    print("=== Ringkasan Verifikasi transit.sqlite ===")
    if "sqlite_size_bytes" in report:
        sz = report["sqlite_size_bytes"]
        print(f"Ukuran DB     : {sz:,} byte ({sz / (1024 * 1024):.2f} MB)")
    if "integrity_check" in report:
        print(
            f"Integritas    : integrity_check={report['integrity_check']}, "
            f"fk_errors={report['foreign_key_check_count']}, "
            f"page_size={report['page_size']}, journal_mode={report['journal_mode']}"
        )
    if "lrt_jbk_colors" in report:
        print(f"LRT Jabodebek : {report['lrt_jbk_colors']}")
    if "counts_by_mode" in report:
        print("Cakupan 7 mode:")
        for mode in VALID_MODES:
            c = report["counts_by_mode"][mode]
            print(f"  {mode:11s}: routes={c['routes']:3d}, boarding_stops={c['boarding_stops']:4d}")
    if "query_plans" in report:
        print("EXPLAIN QUERY PLAN & Latensi:")
        for name, info in report["query_plans"].items():
            print(
                f"  {name:16s}: median={info['median_ms']:.3f} ms "
                f"(batas < {info['budget_ms']} ms, rows={info['rows']}) | "
                f"{' | '.join(info['plan'])}"
            )

    if not ok:
        print("\nVERIFIKASI GAGAL:", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    print("\nVERIFIKASI LULUS.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
