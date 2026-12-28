from __future__ import annotations

import http.server
import json
import os
import tempfile
import threading
import unittest
import zipfile
from pathlib import Path
from unittest import mock

from pipeline.build_transit_db import (
    _build_download_headers,
    acquire_feed_zip,
    build_sqlite_from_feeds,
    sha256_file,
)
from pipeline.gtfs_parser import (
    StopTimeRow,
    apply_overrides,
    extract_version_prefix,
    map_route_mode,
    normalize_hex_color,
    parse_gtfs_seconds,
    parse_gtfs_zip,
    read_csv_bytes,
)
from pipeline.polyline import (
    compute_shape_dist_ratios,
    decode_polyline,
    encode_polyline,
    haversine_m,
)
from pipeline.transfers import (
    ExplicitTransfer,
    TransferStop,
    calc_walk_metrics,
    compute_transfers,
)
from pipeline.verify_transit_db import verify_artifacts


def _write_zip(path: Path, files: dict[str, str]) -> Path:
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        for name, content in files.items():
            zf.writestr(name, content.encode("utf-8"))
    return path


class TestGtfsTimeAndCsv(unittest.TestCase):
    def test_parse_gtfs_seconds_standard_and_overnight(self) -> None:
        self.assertEqual(parse_gtfs_seconds("00:00:00"), 0)
        self.assertEqual(parse_gtfs_seconds("05:30:15"), 5 * 3600 + 30 * 60 + 15)
        self.assertEqual(parse_gtfs_seconds("24:15:00"), 24 * 3600 + 15 * 60)
        self.assertEqual(parse_gtfs_seconds("25:05:00"), 25 * 3600 + 5 * 60)

    def test_parse_gtfs_seconds_rejects_invalid(self) -> None:
        for bad in ("", "12:30", "12:60:00", "12:00:60", "-1:00:00", "abc:00:00"):
            with self.assertRaises(ValueError):
                parse_gtfs_seconds(bad)

    def test_read_csv_bytes_handles_bom_and_double_quoted_headers(self) -> None:
        raw = '\ufeff"trip_id","arrival_time","departure_time","stop_id"\r\n"T1","06:05:00","06:05:00","S1"\r\n'
        rows = read_csv_bytes(raw.encode("utf-8"))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["trip_id"], "T1")
        self.assertEqual(rows[0]["arrival_time"], "06:05:00")
        self.assertEqual(rows[0]["stop_id"], "S1")


class TestModeMappingAndOverrides(unittest.TestCase):
    def test_map_route_mode_seven_modes(self) -> None:
        self.assertEqual(map_route_mode("tj", "BRT"), "tj_brt")
        self.assertEqual(map_route_mode("tj", "Mikrotrans"), "mikrotrans")
        for desc in (
            "Angkutan Umum Integrasi",
            "Transjabodetabek",
            "Rusun",
            "Royaltrans",
            "Bus Wisata",
            "",
        ):
            self.assertEqual(map_route_mode("tj", desc), "tj_non_brt")
        for rail in ("krl", "mrt", "lrt_jkt", "lrt_jbk"):
            self.assertEqual(map_route_mode(rail, ""), rail)

    def test_lrt_jabodebek_color_comes_from_route_color_not_route_id(self) -> None:
        # Di feed ModaHub, route_id LRT_BLUE berwarna hijau (#0E6938) dan LRT_GREEN biru (#20409A).
        with tempfile.TemporaryDirectory() as tmp:
            zpath = _write_zip(
                Path(tmp) / "lrt_jbk.zip",
                {
                    "agency.txt": "agency_id,agency_name,agency_url,agency_timezone\nJBK,LRT Jabodebek,https://kai.id,Asia/Jakarta\n",
                    "routes.txt": (
                        "route_id,agency_id,route_short_name,route_long_name,route_type,route_color,route_text_color\n"
                        "LRT_BLUE,JBK,Lini Bekasi,Dukuh Atas - Jati Mulya,0,0e6938,ffffff\n"
                        "LRT_GREEN,JBK,Lini Cibubur,Dukuh Atas - Harjamukti,0,20409a,ffffff\n"
                    ),
                    "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nALL,1,1,1,1,1,1,1,20260101,20271231\n",
                    "stops.txt": "stop_id,stop_name,stop_lat,stop_lon,location_type\nS1,Dukuh Atas,-6.2048,106.8255,0\nS2,Cawang,-6.2463,106.8712,0\n",
                    "shapes.txt": "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\nSH1,-6.2048,106.8255,0\nSH1,-6.2463,106.8712,1\n",
                    "trips.txt": '"route_id","service_id","trip_id","trip_headsign","direction_id","shape_id"\n"LRT_BLUE","ALL","T1","Jati Mulya","0","SH1"\n"LRT_GREEN","ALL","T2","Harjamukti","0","SH1"\n',
                    "stop_times.txt": '"trip_id","arrival_time","departure_time","stop_id","stop_sequence"\n"T1","06:00:00","06:00:00","S1","1"\n"T1","06:10:00","06:10:00","S2","2"\n"T2","06:05:00","06:05:00","S1","1"\n"T2","06:15:00","06:15:00","S2","2"\n',
                    "fare_attributes.txt": "fare_id,price,currency_type,payment_method,transfers,agency_id\nF5,5000,IDR,0,,JBK\nF10,10000,IDR,0,,JBK\n",
                    "fare_rules.txt": "fare_id,route_id,origin_id,destination_id\nF5,,S1,S2\n",
                },
            )
            parsed = parse_gtfs_zip("lrt_jbk", zpath, "ODbL 1.0", "attr", [], {"mode_fallbacks": {}})
            by_name = {r.short_name: r for r in parsed.routes}
            self.assertEqual(by_name["Lini Bekasi"].color, "#0E6938")
            self.assertEqual(by_name["Lini Cibubur"].color, "#20409A")
            self.assertEqual(by_name["Lini Bekasi"].base_fare_idr, 5000)

    def test_apply_overrides_prefix_condition(self) -> None:
        self.assertEqual(extract_version_prefix("modahub-20261114-4baddbbf"), "modahub-20261114")
        rules = [
            {
                "id": "open_lrt",
                "feed": "lrt_jkt",
                "max_feed_version": "modahub-20261114",
                "stop_ids": ["ST_LJ_MATRAMAN", "ST_LJ_PROKLAMASI"],
                "set": {"pickup_type": 0, "drop_off_type": 0},
            }
        ]
        sample_rows = [
            StopTimeRow("lrt_jkt:T1", "lrt_jkt:ST_LJ_MATRAMAN", 1, 20000, 20000, 1, 1, 0.5, 1),
            StopTimeRow("lrt_jkt:T1", "lrt_jkt:ST_LJ_VELODROME", 2, 20300, 20300, 0, 0, 0.8, 1),
        ]

        # Harus aktif saat prefix tanggal sama persis meski ada suffix hash.
        patched, applied = apply_overrides("lrt_jkt", "modahub-20261114-4baddbbf", sample_rows, rules)
        self.assertEqual(len(applied), 1)
        self.assertEqual(applied[0]["rows_patched"], 1)
        self.assertEqual(patched[0].pickup_type, 0)
        self.assertEqual(patched[0].drop_off_type, 0)
        self.assertEqual(patched[1].pickup_type, 0)

        # Harus dilewati bila tanggal feed lebih baru.
        unpatched, applied_newer = apply_overrides("lrt_jkt", "modahub-20261229-abcdef01", sample_rows, rules)
        self.assertEqual(applied_newer, [])
        self.assertEqual(unpatched[0].pickup_type, 1)
        self.assertEqual(unpatched[0].drop_off_type, 1)

    def test_pass_through_only_and_drop_location_type_2(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            zpath = _write_zip(
                Path(tmp) / "test.zip",
                {
                    "agency.txt": "agency_id,agency_name,agency_timezone\nA,Test,Asia/Jakarta\n",
                    "routes.txt": "route_id,agency_id,route_short_name,route_long_name,route_color,route_text_color\nR1,A,R1,Line 1,E50012,FFFFFF\n",
                    "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nALL,1,1,1,1,1,1,1,20260101,20271231\n",
                    "stops.txt": (
                        "stop_id,stop_name,stop_lat,stop_lon,location_type,parent_station\n"
                        "P1,Stasiun A,-6.2000,106.8000,1,\n"
                        "S_OK,Peron A,-6.2000,106.8000,0,P1\n"
                        "S_PTO,Stasiun Lewat,-6.2100,106.8100,0,\n"
                        "S_MIX,Stasiun Campur,-6.2200,106.8200,0,\n"
                        "E_DROP,Pintu Keluar,-6.2001,106.8001,2,P1\n"
                    ),
                    "shapes.txt": "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\nSH,-6.20,106.80,0\nSH,-6.22,106.82,1\n",
                    "trips.txt": "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\nR1,ALL,T1,End,0,SH\nR1,ALL,T2,End,0,SH\n",
                    "stop_times.txt": (
                        "trip_id,stop_sequence,stop_id,arrival_time,departure_time,pickup_type,drop_off_type\n"
                        "T1,1,S_OK,06:00:00,06:00:00,0,0\n"
                        "T1,2,S_PTO,06:05:00,06:05:00,1,1\n"
                        "T1,3,S_MIX,06:10:00,06:10:00,1,1\n"
                        "T2,1,S_OK,07:00:00,07:00:00,0,0\n"
                        "T2,2,S_PTO,07:05:00,07:05:00,1,1\n"
                        "T2,3,S_MIX,07:10:00,07:10:00,0,1\n"
                    ),
                },
            )
            parsed = parse_gtfs_zip("lrt_jkt", zpath, "ODbL 1.0", "attr", [], {"mode_fallbacks": {"lrt_jkt": 5000}})
            by_id = {s.gtfs_id: s for s in parsed.stops}
            self.assertNotIn("lrt_jkt:E_DROP", by_id)
            self.assertEqual(by_id["lrt_jkt:P1"].is_boarding, 0)
            self.assertEqual(by_id["lrt_jkt:P1"].is_pass_through_only, 0)
            self.assertEqual(by_id["lrt_jkt:S_OK"].is_boarding, 1)
            self.assertEqual(by_id["lrt_jkt:S_OK"].is_pass_through_only, 0)
            self.assertEqual(by_id["lrt_jkt:S_PTO"].is_boarding, 1)
            self.assertEqual(by_id["lrt_jkt:S_PTO"].is_pass_through_only, 1)
            self.assertEqual(by_id["lrt_jkt:S_MIX"].is_pass_through_only, 0)

    def test_normalize_hex_color(self) -> None:
        self.assertEqual(normalize_hex_color("0e6938", "#000000"), "#0E6938")
        self.assertEqual(normalize_hex_color("#20409a", "#000000"), "#20409A")
        self.assertEqual(normalize_hex_color("", "#FFFFFF"), "#FFFFFF")


class TestPolylineAndRatios(unittest.TestCase):
    def test_encode_decode_roundtrip_under_2m(self) -> None:
        coords = [
            (-6.2892957, 106.7749323),
            (-6.2442110, 106.7981234),
            (-6.1931255, 106.8230456),
            (-6.1378550, 106.8148540),
        ]
        encoded = encode_polyline(coords)
        decoded = decode_polyline(encoded)
        self.assertEqual(len(decoded), len(coords))
        for orig, dec in zip(coords, decoded):
            self.assertLess(haversine_m(orig[0], orig[1], dec[0], dec[1]), 2.0)

    def test_shape_dist_ratio_monotonic_on_linear_and_loop_routes(self) -> None:
        # Rute bolak-balik A -> B -> C -> B -> A untuk memastikan tidak melompat ke ujung akhir.
        shape = [
            (-6.2000, 106.8000),
            (-6.2100, 106.8000),
            (-6.2200, 106.8000),
            (-6.2100, 106.8000),
            (-6.2000, 106.8000),
        ]
        stops = [
            (-6.2000, 106.8000),
            (-6.2100, 106.8001),
            (-6.2200, 106.8000),
            (-6.2100, 106.8001),
            (-6.2000, 106.8000),
        ]
        ratios = compute_shape_dist_ratios(shape, stops)
        self.assertEqual(len(ratios), 5)
        for idx in range(len(ratios)):
            self.assertGreaterEqual(ratios[idx], 0.0)
            self.assertLessEqual(ratios[idx], 1.0)
            if idx > 0:
                self.assertGreaterEqual(ratios[idx], ratios[idx - 1])
        self.assertAlmostEqual(ratios[0], 0.0, delta=0.05)
        self.assertAlmostEqual(ratios[1], 0.25, delta=0.05)
        self.assertAlmostEqual(ratios[2], 0.50, delta=0.05)
        self.assertAlmostEqual(ratios[3], 0.75, delta=0.05)
        self.assertAlmostEqual(ratios[4], 1.0, delta=0.05)


class TestSpatialTransfers(unittest.TestCase):
    def test_spatial_grid_matches_bruteforce_and_excludes_pass_through(self) -> None:
        stops = [
            TransferStop(1, -6.20000, 106.82000, 1, 0),
            TransferStop(2, -6.20200, 106.82000, 1, 0),  # ~222 m dari 1
            TransferStop(3, -6.20400, 106.82100, 1, 0),  # ~458 m dari 1, ~248 m dari 2
            TransferStop(4, -6.21000, 106.82000, 1, 0),  # > 500 m dari semua di atas
            TransferStop(5, -6.20010, 106.82005, 1, 1),  # pass-through-only, wajib dikecualikan
            TransferStop(6, -6.20010, 106.82005, 0, 0),  # non-boarding, wajib dikecualikan dari spatial
        ]
        # Bandingkan langsung dengan brute force.
        expected: dict[tuple[int, int], tuple[int, int, str]] = {}
        for a in stops:
            if a.is_boarding != 1 or a.is_pass_through_only != 0:
                continue
            for b in stops:
                if b.is_boarding != 1 or b.is_pass_through_only != 0 or a.stop_id == b.stop_id:
                    continue
                d = haversine_m(a.lat, a.lon, b.lat, b.lon)
                if d <= 500.0:
                    wd, ws = calc_walk_metrics(d)
                    expected[(a.stop_id, b.stop_id)] = (wd, ws, "spatial")

        # Tambah explicit transfer dengan min_transfer_time=300 pada stop 1 -> 1 (seperti KRL),
        # serta transfer_type=3 yang wajib menghapus pasangan (2, 3) yang sebelumnya ada dari grid spasial.
        explicit = [
            ExplicitTransfer(1, 1, 2, 300),
            ExplicitTransfer(1, 2, 2, 240),
            ExplicitTransfer(1, 5, 2, 120),  # pass-through-only harus diabaikan
            ExplicitTransfer(2, 3, 3, None),  # transfer_type=3 wajib menghapus edge spasial (2, 3)
        ]
        expected[(1, 1)] = (0, 300, "gtfs")
        wd_12, _ = calc_walk_metrics(haversine_m(stops[0].lat, stops[0].lon, stops[1].lat, stops[1].lon))
        expected[(1, 2)] = (wd_12, 240, "gtfs")
        expected.pop((2, 3), None)

        rows = compute_transfers(stops, explicit, max_dist_m=500.0)
        actual = {(r.from_stop_id, r.to_stop_id): (r.walk_dist_m, r.walk_sec, r.source) for r in rows}
        self.assertNotIn((2, 3), actual)
        self.assertIn((3, 2), actual)
        self.assertEqual(actual, expected)

    def test_parent_station_transfer_expansion_and_prohibition(self) -> None:
        # Skybridge dua parent station (is_boarding=0) berjarak ~650 m (> 500 m spatial)
        # diekspansi ke seluruh anak boarding aktif, dan parent tidak boleh muncul di hasil transfers.
        stops = [
            TransferStop(10, -6.22000, 106.81300, 0, 0, None),  # Parent A
            TransferStop(11, -6.22005, 106.81305, 1, 0, 10),    # Anak A1 (boarding aktif)
            TransferStop(12, -6.22010, 106.81310, 1, 1, 10),    # Anak A2 (pass-through-only, dikecualikan)
            TransferStop(20, -6.22585, 106.81300, 0, 0, None),  # Parent B (~650 m dari A)
            TransferStop(21, -6.22580, 106.81305, 1, 0, 20),    # Anak B1 (boarding aktif)
            TransferStop(22, -6.22590, 106.81310, 1, 0, 20),    # Anak B2 (boarding aktif)
            TransferStop(30, -6.22015, 106.81305, 0, 0, None),  # Parent C (sangat dekat Parent A, < 50 m)
            TransferStop(31, -6.22020, 106.81305, 1, 0, 30),    # Anak C1 (masuk grid spasial dengan A1)
        ]
        explicit = [
            ExplicitTransfer(10, 20, 0, None),  # Skybridge A -> B
            ExplicitTransfer(10, 30, 3, None),  # Larang transfer A -> C, wajib hapus edge spasial (11, 31)
        ]
        rows = compute_transfers(stops, explicit, max_dist_m=500.0)
        pairs = {(r.from_stop_id, r.to_stop_id): r for r in rows}

        # Parent station (is_boarding=0) dan anak pass-through-only tidak boleh muncul.
        for r in rows:
            self.assertNotIn(r.from_stop_id, (10, 20, 30, 12))
            self.assertNotIn(r.to_stop_id, (10, 20, 30, 12))

        # Skybridge > 500 m hadir antar anak boarding aktif dengan source='gtfs'.
        self.assertIn((11, 21), pairs)
        self.assertIn((11, 22), pairs)
        self.assertEqual(pairs[(11, 21)].source, "gtfs")
        self.assertEqual(pairs[(11, 22)].source, "gtfs")
        self.assertGreater(pairs[(11, 21)].walk_dist_m, 700)

        # Larangan transfer_type=3 pada parent (10 -> 30) menghapus edge spasial anak (11 -> 31).
        self.assertNotIn((11, 31), pairs)
        self.assertIn((31, 11), pairs)


class TestEndToEndMiniBuild(unittest.TestCase):
    def test_mini_database_passes_verify(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            feeds_spec = [
                ("tj", "CC BY 4.0"),
                ("krl", "ODbL 1.0"),
                ("mrt", "ODbL 1.0"),
                ("lrt_jkt", "ODbL 1.0"),
                ("lrt_jbk", "ODbL 1.0"),
            ]
            parsed = []
            manifest_sources = []
            fares_cfg = {"feed_defaults": {"krl": 3000}, "mode_fallbacks": {"tj_brt": 3500, "tj_non_brt": 3500, "mikrotrans": 0, "krl": 3000, "mrt": 3000, "lrt_jkt": 5000, "lrt_jbk": 5000}}
            overrides = [
                {
                    "id": "open_lrt",
                    "feed": "lrt_jkt",
                    "max_feed_version": "modahub-20261114",
                    "stop_ids": ["ST_LJ_MATRAMAN", "ST_LJ_PROKLAMASI"],
                    "set": {"pickup_type": 0, "drop_off_type": 0},
                }
            ]

            for idx, (fkey, lic) in enumerate(feeds_spec):
                lat_base = -6.200 + idx * 0.0005
                if fkey == "tj":
                    routes_csv = (
                        "route_id,agency_id,route_short_name,route_long_name,route_desc,route_color,route_text_color\n"
                        "R1,A,1,Blok M - Kota,BRT,D91F26,FFFFFF\n"
                        "R2,A,6H,Senen - Lebak Bulus,Angkutan Umum Integrasi,00609C,FFFFFF\n"
                        "R3,A,JAK01,Tanjung Priok,Mikrotrans,00AEEF,FFFFFF\n"
                    )
                    stops_csv = (
                        "stop_id,stop_name,stop_lat,stop_lon,location_type\n"
                        f"S1,Halte BRT,{lat_base},106.8200,0\n"
                        f"S2,Halte NonBRT,{lat_base + 0.001},106.8200,0\n"
                        f"S3,Halte Jak,{lat_base + 0.002},106.8200,0\n"
                    )
                    trips_csv = (
                        "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\n"
                        "R1,ALL,T1,Kota,0,SH1\nR2,ALL,T2,Lebak Bulus,0,SH2\nR3,ALL,T3,Priok,0,SH3\n"
                    )
                    st_csv = (
                        "trip_id,stop_sequence,stop_id,arrival_time,departure_time,pickup_type,drop_off_type\n"
                        "T1,1,S1,05:00:00,05:00:10,0,0\nT2,1,S2,05:00:00,05:00:10,0,0\nT3,1,S3,05:00:00,05:00:10,0,0\n"
                    )
                    shapes_csv = (
                        "shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\n"
                        f"SH1,{lat_base},106.8200,0\nSH1,{lat_base + 0.003},106.8210,1\n"
                        f"SH2,{lat_base},106.8200,0\nSH2,{lat_base + 0.003},106.8210,1\n"
                        f"SH3,{lat_base},106.8200,0\nSH3,{lat_base + 0.003},106.8210,1\n"
                    )
                    freqs_csv = "trip_id,start_time,end_time,headway_secs,exact_times\nT1,05:00:00,22:00:00,600,0\n"
                    feed_info = ""
                elif fkey == "lrt_jbk":
                    routes_csv = (
                        "route_id,agency_id,route_short_name,route_long_name,route_color,route_text_color\n"
                        "LRT_BLUE,A,Lini Bekasi,Dukuh Atas - Jati Mulya,0E6938,FFFFFF\n"
                        "LRT_GREEN,A,Lini Cibubur,Dukuh Atas - Harjamukti,20409A,FFFFFF\n"
                    )
                    stops_csv = f"stop_id,stop_name,stop_lat,stop_lon,location_type\nS1,Dukuh Atas,{lat_base},106.8205,0\n"
                    trips_csv = "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\nLRT_BLUE,ALL,T1,Jati Mulya,0,SH1\nLRT_GREEN,ALL,T2,Harjamukti,0,SH1\n"
                    st_csv = "trip_id,stop_sequence,stop_id,arrival_time,departure_time\nT1,1,S1,06:00:00,06:00:00\nT2,1,S1,06:10:00,06:10:00\n"
                    shapes_csv = f"shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\nSH1,{lat_base},106.8205,0\nSH1,{lat_base + 0.005},106.8250,1\n"
                    freqs_csv = ""
                    feed_info = "feed_version\nmodahub-20261103-9d9f557f\n"
                elif fkey == "lrt_jkt":
                    routes_csv = "route_id,agency_id,route_short_name,route_long_name,route_color,route_text_color\nLJ,A,LRT Jakarta,Kelapa Gading - Manggarai,E50012,FFFFFF\n"
                    stops_csv = (
                        "stop_id,stop_name,stop_lat,stop_lon,location_type\n"
                        f"ST_LJ_MATRAMAN,Matraman,{lat_base},106.8208,0\n"
                        f"ST_LJ_PROKLAMASI,Proklamasi,{lat_base + 0.001},106.8208,0\n"
                    )
                    trips_csv = "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\nLJ,ALL,T1,Manggarai,0,SH1\n"
                    st_csv = (
                        "trip_id,stop_sequence,stop_id,arrival_time,departure_time,pickup_type,drop_off_type\n"
                        "T1,1,ST_LJ_MATRAMAN,06:00:00,06:00:00,1,1\n"
                        "T1,2,ST_LJ_PROKLAMASI,06:05:00,06:05:00,1,1\n"
                    )
                    shapes_csv = f"shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\nSH1,{lat_base},106.8208,0\nSH1,{lat_base + 0.002},106.8210,1\n"
                    freqs_csv = ""
                    feed_info = "feed_version\nmodahub-20261114-4baddbbf\n"
                else:
                    routes_csv = f"route_id,agency_id,route_short_name,route_long_name,route_color,route_text_color\nR1,A,{fkey.upper()},{fkey.upper()},0055A5,FFFFFF\n"
                    stops_csv = f"stop_id,stop_name,stop_lat,stop_lon,location_type\nS1,Stasiun {fkey},{lat_base},106.8202,0\n"
                    trips_csv = "route_id,service_id,trip_id,trip_headsign,direction_id,shape_id\nR1,ALL,T1,Tujuan,0,SH1\n"
                    st_csv = "trip_id,stop_sequence,stop_id,arrival_time,departure_time\nT1,1,S1,25:05:00,25:05:00\n"
                    shapes_csv = f"shape_id,shape_pt_lat,shape_pt_lon,shape_pt_sequence\nSH1,{lat_base},106.8202,0\nSH1,{lat_base + 0.002},106.8220,1\n"
                    freqs_csv = ""
                    feed_info = "feed_version\nmodahub-20261222-2eab93de\n"

                files = {
                    "agency.txt": "agency_id,agency_name,agency_timezone\nA,Operator,Asia/Jakarta\n",
                    "routes.txt": routes_csv,
                    "calendar.txt": "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\nALL,1,1,1,1,1,1,1,20260101,20271231\n",
                    "stops.txt": stops_csv,
                    "shapes.txt": shapes_csv,
                    "trips.txt": trips_csv,
                    "stop_times.txt": st_csv,
                }
                if freqs_csv:
                    files["frequencies.txt"] = freqs_csv
                if feed_info:
                    files["feed_info.txt"] = feed_info
                zpath = _write_zip(root / f"{fkey}.zip", files)
                pf = parse_gtfs_zip(fkey, zpath, lic, f"Lisensi {lic}", overrides, fares_cfg)
                parsed.append(pf)
                manifest_sources.append({"feed": fkey, "version": pf.feed_version, "url": f"https://example.invalid/{fkey}.zip", "used_fallback": False})

            db_path = root / "transit.sqlite"
            attributions = [
                "Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.",
                "Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0.",
            ]
            counts = build_sqlite_from_feeds(
                parsed_feeds=parsed,
                out_path=db_path,
                dataset_version="2026.12.28",
                built_at_utc="2026-12-28T08:00:00Z",
                bbox=[106.2, -6.66, 107.23, -5.98],
                attributions=attributions,
            )
            manifest_path = root / "manifest.json"
            manifest_path.write_text(
                json.dumps(
                    {
                        "schema_version": 1,
                        "dataset_version": "2026.12.28",
                        "built_at_utc": "2026-12-28T08:00:00Z",
                        "sqlite": {
                            "filename": "transit.sqlite",
                            "size_bytes": db_path.stat().st_size,
                            "sha256": sha256_file(db_path),
                            "counts_by_mode": counts,
                        },
                        "pmtiles": {
                            "filename": "jabodetabek.pmtiles",
                            "size_bytes": 0,
                            "sha256": "",
                            "bbox": [106.2, -6.66, 107.23, -5.98],
                            "maxzoom": 14,
                            "protomaps_build": "",
                        },
                        "sources": manifest_sources,
                        "attributions": attributions,
                    }
                ),
                encoding="utf-8",
            )
            ok, errors, _ = verify_artifacts(db_path=db_path, manifest_path=manifest_path)
            self.assertTrue(ok, f"Verifikasi gagal pada DB mini: {errors}")


class TestAcquireFeedFallback(unittest.TestCase):
    def test_download_primary_and_fallback_on_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            valid_zip = _write_zip(root / "sample.zip", {"agency.txt": "agency_id,agency_name\nA,Test\n"})
            valid_bytes = valid_zip.read_bytes()

            class Handler(http.server.BaseHTTPRequestHandler):
                def do_GET(self) -> None:
                    if self.path == "/primary/ok.zip":
                        self.send_response(200)
                        self.end_headers()
                        self.wfile.write(valid_bytes)
                    elif self.path == "/primary/corrupt.zip":
                        self.send_response(200)
                        self.end_headers()
                        self.wfile.write(b"bukan file zip")
                    elif self.path == "/fallback/broken.zip" or self.path == "/fallback/corrupt.zip":
                        self.send_response(200)
                        self.end_headers()
                        self.wfile.write(valid_bytes)
                    else:
                        self.send_response(404)
                        self.end_headers()

                def log_message(self, format: str, *args: object) -> None:
                    return

            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
            port = server.server_address[1]
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            try:
                base = f"http://127.0.0.1:{port}"
                work = root / "work"

                # 1. Unduhan primer sukses.
                p_ok, used_fb_ok = acquire_feed_zip(
                    {"feed": "tj", "filename": "ok.zip", "url": f"{base}/primary/ok.zip"},
                    work_dir=work,
                    cache_dir=None,
                    fallback_base_url=f"{base}/fallback",
                )
                self.assertFalse(used_fb_ok)
                self.assertTrue(zipfile.is_zipfile(p_ok))

                # 2. Primer 404 -> otomatis fallback ke aset rilis sebelumnya.
                p_fb, used_fb = acquire_feed_zip(
                    {"feed": "krl", "filename": "broken.zip", "url": f"{base}/primary/missing.zip"},
                    work_dir=work,
                    cache_dir=None,
                    fallback_base_url=f"{base}/fallback",
                )
                self.assertTrue(used_fb)
                self.assertTrue(zipfile.is_zipfile(p_fb))

                # 3. Primer mengembalikan konten rusak bukan zip -> otomatis fallback.
                p_corrupt, used_fb_corrupt = acquire_feed_zip(
                    {"feed": "mrt", "filename": "corrupt.zip", "url": f"{base}/primary/corrupt.zip"},
                    work_dir=work,
                    cache_dir=None,
                    fallback_base_url=f"{base}/fallback",
                )
                self.assertTrue(used_fb_corrupt)
                self.assertTrue(zipfile.is_zipfile(p_corrupt))

                # 4. Primer gagal -> memakai fallback_dir lokal (mendukung repo privat via gh release download).
                fb_dir = root / "fb_local"
                fb_dir.mkdir()
                (fb_dir / "local_fb.zip").write_bytes(valid_bytes)
                p_local_fb, used_local_fb = acquire_feed_zip(
                    {"feed": "lrt_jkt", "filename": "local_fb.zip", "url": f"{base}/primary/missing.zip"},
                    work_dir=work,
                    cache_dir=None,
                    fallback_base_url=None,
                    fallback_dir=fb_dir,
                )
                self.assertTrue(used_local_fb)
                self.assertTrue(zipfile.is_zipfile(p_local_fb))
            finally:
                server.shutdown()
                server.server_close()

    def test_github_token_only_attached_for_fallback_not_primary(self) -> None:
        third_party = "https://github.com/ModaHub-PetakPeta/indonesia-train-gtfs/releases/download/v2026.12.26/krl-jabodetabek.zip"
        own_fallback = "https://github.com/owner/transum-map/releases/download/data-latest/krl-jabodetabek.zip"
        non_github = "https://gtfs.transjakarta.co.id/files/file_gtfs.zip"

        with mock.patch.dict(os.environ, {"GITHUB_TOKEN": "ghs_secret_test_token"}, clear=False):
            # Sumber primer pihak ketiga tidak boleh menerima Authorization header.
            h_primary = _build_download_headers(third_party, allow_github_token=False)
            self.assertNotIn("Authorization", h_primary)

            # Fallback aset rilis milik sendiri pada host GitHub boleh menerima token.
            h_fallback = _build_download_headers(own_fallback, allow_github_token=True)
            self.assertEqual(h_fallback.get("Authorization"), "Bearer ghs_secret_test_token")

            # Host non-GitHub tidak pernah menerima GITHUB_TOKEN meski allow_github_token=True.
            h_other = _build_download_headers(non_github, allow_github_token=True)
            self.assertNotIn("Authorization", h_other)


if __name__ == "__main__":
    unittest.main()
