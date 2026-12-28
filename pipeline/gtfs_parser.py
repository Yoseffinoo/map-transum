from __future__ import annotations

import csv
import io
import re
import zipfile
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

from pipeline.polyline import compute_shape_dist_ratios, encode_polyline, polyline_metrics

VALID_MODES: tuple[str, ...] = (
    "tj_brt",
    "tj_non_brt",
    "mikrotrans",
    "krl",
    "mrt",
    "lrt_jkt",
    "lrt_jbk",
)

# Urutan prioritas mode ketika satu halte atau stasiun melayani lebih dari satu mode.
MODE_PRIORITY: tuple[str, ...] = (
    "krl",
    "mrt",
    "lrt_jkt",
    "lrt_jbk",
    "tj_brt",
    "tj_non_brt",
    "mikrotrans",
)

HIGH_ZOOM_MODES: frozenset[str] = frozenset({"tj_non_brt", "mikrotrans"})
_MODAHUB_PREFIX_RE = re.compile(r"^(modahub-\d{8})\b")
_HEX_COLOR_RE = re.compile(r"^[0-9A-F]{6}$")


@dataclass(frozen=True)
class AgencyRow:
    gtfs_id: str
    name: str
    url: str | None
    timezone: str
    license: str
    attribution_text: str


@dataclass(frozen=True)
class RouteRow:
    gtfs_id: str
    agency_gtfs_id: str
    mode: str
    short_name: str
    long_name: str
    color: str
    text_color: str
    base_fare_idr: int
    min_zoom: int


@dataclass(frozen=True)
class StopRow:
    gtfs_id: str
    name: str
    lat: float
    lon: float
    location_type: int
    parent_gtfs_id: str | None
    primary_mode: str
    is_boarding: int
    is_pass_through_only: int
    min_zoom: int


@dataclass(frozen=True)
class ShapeRow:
    gtfs_id: str
    mode: str
    encoded_polyline: str
    total_dist_m: float
    min_lat: float
    max_lat: float
    min_lon: float
    max_lon: float
    min_zoom: int


@dataclass(frozen=True)
class CalendarRow:
    gtfs_id: str
    weekday_mask: int
    start_date: int
    end_date: int


@dataclass(frozen=True)
class TripRow:
    gtfs_id: str
    route_gtfs_id: str
    service_gtfs_id: str
    shape_gtfs_id: str | None
    headsign: str
    direction_id: int
    start_sec: int
    end_sec: int
    is_frequency_based: int


@dataclass(frozen=True)
class StopTimeRow:
    trip_gtfs_id: str
    stop_gtfs_id: str
    stop_sequence: int
    arrival_sec: int
    departure_sec: int
    pickup_type: int
    drop_off_type: int
    shape_dist_ratio: float
    timepoint: int


@dataclass(frozen=True)
class FrequencyRow:
    trip_gtfs_id: str
    start_sec: int
    end_sec: int
    headway_sec: int
    exact_times: int


@dataclass(frozen=True)
class GtfsTransferRow:
    from_stop_gtfs_id: str
    to_stop_gtfs_id: str
    transfer_type: int
    min_transfer_time: int | None


@dataclass(frozen=True)
class ParsedFeed:
    feed_key: str
    feed_version: str
    agencies: list[AgencyRow]
    routes: list[RouteRow]
    stops: list[StopRow]
    shapes: list[ShapeRow]
    calendars: list[CalendarRow]
    trips: list[TripRow]
    stop_times: list[StopTimeRow]
    frequencies: list[FrequencyRow]
    transfers: list[GtfsTransferRow]
    overrides_applied: list[dict[str, Any]]


def mode_min_zoom(mode: str) -> int:
    """Kembalikan batas zoom minimal tampil untuk mode tertentu."""
    return 14 if mode in HIGH_ZOOM_MODES else 12


def pick_primary_mode(modes: set[str], fallback: str) -> str:
    """Pilih mode dominan berdasarkan urutan prioritas rel lalu BRT."""
    for candidate in MODE_PRIORITY:
        if candidate in modes:
            return candidate
    return fallback


def parse_gtfs_seconds(raw: str) -> int:
    """Konversi waktu HH:MM:SS GTFS ke detik; mengizinkan jam >= 24 (misal 25:05:00 KRL)."""
    parts = raw.strip().split(":")
    if len(parts) != 3:
        raise ValueError(f"Format waktu GTFS tidak valid: {raw!r}")
    hours, minutes, seconds = (int(p) for p in parts)
    if hours < 0 or not (0 <= minutes < 60) or not (0 <= seconds < 60):
        raise ValueError(f"Nilai waktu GTFS di luar rentang: {raw!r}")
    return hours * 3600 + minutes * 60 + seconds


def normalize_hex_color(raw: str | None, default: str) -> str:
    """Normalisasi warna GTFS menjadi format #RRGGBB huruf besar."""
    cleaned = (raw or "").strip().lstrip("#").upper()
    if _HEX_COLOR_RE.match(cleaned):
        return f"#{cleaned}"
    return default


def map_route_mode(feed_key: str, route_desc: str | None) -> str:
    """Petakan rute ke 7 nilai mode terstandarisasi sesuai SPEC-data-pipeline.md."""
    if feed_key == "tj":
        desc = (route_desc or "").strip()
        if desc == "BRT":
            return "tj_brt"
        if desc == "Mikrotrans":
            return "mikrotrans"
        return "tj_non_brt"
    if feed_key in VALID_MODES:
        return feed_key
    raise ValueError(f"Feed key tidak dikenal untuk pemetaan mode: {feed_key!r}")


def extract_version_prefix(version: str) -> str:
    """Ambil prefix tanggal modahub-YYYYMMDD agar suffix hash tidak mengganggu perbandingan."""
    cleaned = version.strip()
    match = _MODAHUB_PREFIX_RE.match(cleaned)
    if match:
        return match.group(1)
    return cleaned


def read_csv_bytes(raw_bytes: bytes) -> list[dict[str, str]]:
    """Baca CSV mentah memakai utf-8-sig agar BOM dan header berpetik ganda aman."""
    text = raw_bytes.decode("utf-8-sig")
    reader = csv.DictReader(io.StringIO(text, newline=""))
    rows: list[dict[str, str]] = []
    for row in reader:
        cleaned = {
            (k.strip() if k is not None else ""): (v.strip() if v is not None else "")
            for k, v in row.items()
        }
        if any(cleaned.values()):
            rows.append(cleaned)
    return rows


def read_csv_from_zip(zf: zipfile.ZipFile, filename: str) -> list[dict[str, str]]:
    """Baca file CSV dari arsip zip GTFS, mengembalikan daftar kosong jika file tidak ada."""
    try:
        with zf.open(filename) as handle:
            return read_csv_bytes(handle.read())
    except KeyError:
        return []


def parse_weekday_mask(row: dict[str, str]) -> int:
    """Bangun bitmask hari layanan Mon=1..Sun=64 dari baris calendar.txt."""
    days = ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday")
    mask = 0
    for idx, day in enumerate(days):
        if row.get(day, "0") == "1":
            mask |= 1 << idx
    return mask


def _parse_int_optional(raw: str | None, default: int = 0) -> int:
    text = (raw or "").strip()
    if not text:
        return default
    return int(text)


def _parse_price_idr(raw: str | None) -> int | None:
    text = (raw or "").strip()
    if not text:
        return None
    val = int(round(float(text)))
    return val if val >= 0 else None


def apply_overrides(
    feed_key: str,
    feed_version: str,
    stop_times: list[StopTimeRow],
    rules: Sequence[dict[str, Any]],
) -> tuple[list[StopTimeRow], list[dict[str, Any]]]:
    """Terapkan patch pickup_type/drop_off_type bersyarat prefix tanggal feed_version."""
    feed_prefix = extract_version_prefix(feed_version)
    active_stops: dict[str, tuple[str, int, int]] = {}
    matched_rules: dict[str, dict[str, Any]] = {}

    for rule in rules:
        if rule.get("feed") != feed_key:
            continue
        max_ver_raw = str(rule.get("max_feed_version", "")).strip()
        if not max_ver_raw:
            continue
        max_prefix = extract_version_prefix(max_ver_raw)
        if not feed_prefix or feed_prefix > max_prefix:
            continue

        rule_id = str(rule["id"])
        patch_pickup = int(rule["set"]["pickup_type"])
        patch_drop_off = int(rule["set"]["drop_off_type"])
        matched_rules[rule_id] = {
            "id": rule_id,
            "feed": feed_key,
            "feed_version": feed_version,
            "max_feed_version": max_ver_raw,
            "stop_ids": [str(s) for s in rule["stop_ids"]],
            "rows_patched": 0,
        }
        for stop_id in rule["stop_ids"]:
            namespaced = stop_id if ":" in str(stop_id) else f"{feed_key}:{stop_id}"
            active_stops[namespaced] = (rule_id, patch_pickup, patch_drop_off)

    if not active_stops:
        return stop_times, []

    patched: list[StopTimeRow] = []
    for row in stop_times:
        override = active_stops.get(row.stop_gtfs_id)
        if override is None:
            patched.append(row)
        else:
            rule_id, pickup_type, drop_off_type = override
            matched_rules[rule_id]["rows_patched"] += 1
            patched.append(
                StopTimeRow(
                    trip_gtfs_id=row.trip_gtfs_id,
                    stop_gtfs_id=row.stop_gtfs_id,
                    stop_sequence=row.stop_sequence,
                    arrival_sec=row.arrival_sec,
                    departure_sec=row.departure_sec,
                    pickup_type=pickup_type,
                    drop_off_type=drop_off_type,
                    shape_dist_ratio=row.shape_dist_ratio,
                    timepoint=row.timepoint,
                )
            )

    return patched, list(matched_rules.values())


def resolve_route_base_fare(
    feed_key: str,
    route_id: str,
    agency_id: str,
    mode: str,
    route_prices: dict[str, list[int]],
    agency_positive_prices: dict[str, list[int]],
    feed_has_route_rules: bool,
    fares_config: dict[str, Any],
) -> int:
    """Hitung tarif dasar rute dari GTFS fare_rules/fare_attributes atau fallback fares.json."""
    prices = route_prices.get(route_id)
    if prices:
        positives = [p for p in prices if p > 0]
        return min(positives) if positives else 0

    # Untuk feed berbasis zona tanpa route_id di fare_rules (misal LRT Jabodebek).
    if not feed_has_route_rules:
        ag_prices = agency_positive_prices.get(agency_id) or agency_positive_prices.get("")
        if ag_prices:
            return min(ag_prices)

    feed_defaults = fares_config.get("feed_defaults", {})
    if feed_key in feed_defaults:
        return int(feed_defaults[feed_key])

    mode_fallbacks = fares_config.get("mode_fallbacks", {})
    if mode in mode_fallbacks:
        return int(mode_fallbacks[mode])

    return 0


def _detect_feed_version(zf: zipfile.ZipFile, feed_info_rows: list[dict[str, str]]) -> str:
    if feed_info_rows:
        ver = feed_info_rows[0].get("feed_version", "").strip()
        if ver:
            return ver
    # Bila feed_info.txt tidak tersedia (misal TransJakarta), gunakan tanggal terbaru file arsip.
    dates = [info.date_time for info in zf.infolist() if info.date_time[0] >= 2000]
    if dates:
        latest = max(dates)
        return f"{latest[0]:04d}-{latest[1]:02d}-{latest[2]:02d}"
    return "unknown"


def parse_gtfs_zip(
    feed_key: str,
    zip_path: Path,
    license_name: str,
    attribution_text: str,
    override_rules: Sequence[dict[str, Any]],
    fares_config: dict[str, Any],
) -> ParsedFeed:
    """Parse satu arsip zip GTFS menjadi struktur data ternormalisasi siap simpan."""
    with zipfile.ZipFile(zip_path, "r") as zf:
        feed_info_rows = read_csv_from_zip(zf, "feed_info.txt")
        feed_version = _detect_feed_version(zf, feed_info_rows)

        agency_raw = read_csv_from_zip(zf, "agency.txt")
        routes_raw = read_csv_from_zip(zf, "routes.txt")
        stops_raw = read_csv_from_zip(zf, "stops.txt")
        shapes_raw = read_csv_from_zip(zf, "shapes.txt")
        calendar_raw = read_csv_from_zip(zf, "calendar.txt")
        trips_raw = read_csv_from_zip(zf, "trips.txt")
        stop_times_raw = read_csv_from_zip(zf, "stop_times.txt")
        frequencies_raw = read_csv_from_zip(zf, "frequencies.txt")
        fare_attr_raw = read_csv_from_zip(zf, "fare_attributes.txt")
        fare_rules_raw = read_csv_from_zip(zf, "fare_rules.txt")
        transfers_raw = read_csv_from_zip(zf, "transfers.txt")

    # 1. Agencies
    agencies: list[AgencyRow] = []
    default_agency_raw_id = ""
    for row in agency_raw:
        raw_id = row.get("agency_id") or feed_key
        if not default_agency_raw_id:
            default_agency_raw_id = raw_id
        agencies.append(
            AgencyRow(
                gtfs_id=f"{feed_key}:{raw_id}",
                name=row.get("agency_name") or feed_key.upper(),
                url=row.get("agency_url") or None,
                timezone=row.get("agency_timezone") or "Asia/Jakarta",
                license=license_name,
                attribution_text=attribution_text,
            )
        )
    if not agencies:
        default_agency_raw_id = feed_key
        agencies.append(
            AgencyRow(
                gtfs_id=f"{feed_key}:{feed_key}",
                name=feed_key.upper(),
                url=None,
                timezone="Asia/Jakarta",
                license=license_name,
                attribution_text=attribution_text,
            )
        )

    # 2. Fares lookup
    fare_price_by_id: dict[str, int] = {}
    agency_positive_prices: dict[str, list[int]] = defaultdict(list)
    for row in fare_attr_raw:
        fid = row.get("fare_id", "")
        price = _parse_price_idr(row.get("price"))
        if fid and price is not None:
            fare_price_by_id[fid] = price
            if price > 0:
                ag_id = row.get("agency_id", "")
                agency_positive_prices[ag_id].append(price)
                agency_positive_prices[""].append(price)

    route_prices: dict[str, list[int]] = defaultdict(list)
    feed_has_route_rules = False
    for row in fare_rules_raw:
        rid = row.get("route_id", "")
        fid = row.get("fare_id", "")
        if rid:
            feed_has_route_rules = True
            price = fare_price_by_id.get(fid)
            if price is not None:
                route_prices[rid].append(price)

    # 3. Routes (warna selalu diambil dari route_color, tidak pernah ditebak dari route_id)
    routes: list[RouteRow] = []
    route_mode_by_gtfs: dict[str, str] = {}
    route_long_by_gtfs: dict[str, str] = {}
    for row in routes_raw:
        raw_rid = row["route_id"]
        route_gtfs_id = f"{feed_key}:{raw_rid}"
        ag_raw_id = row.get("agency_id") or default_agency_raw_id
        mode = map_route_mode(feed_key, row.get("route_desc"))
        short_name = row.get("route_short_name") or row.get("route_long_name") or raw_rid
        long_name = row.get("route_long_name") or short_name
        color = normalize_hex_color(row.get("route_color"), "#1E40AF")
        text_color = normalize_hex_color(row.get("route_text_color"), "#FFFFFF")
        base_fare = resolve_route_base_fare(
            feed_key=feed_key,
            route_id=raw_rid,
            agency_id=ag_raw_id,
            mode=mode,
            route_prices=route_prices,
            agency_positive_prices=agency_positive_prices,
            feed_has_route_rules=feed_has_route_rules,
            fares_config=fares_config,
        )
        routes.append(
            RouteRow(
                gtfs_id=route_gtfs_id,
                agency_gtfs_id=f"{feed_key}:{ag_raw_id}",
                mode=mode,
                short_name=short_name,
                long_name=long_name,
                color=color,
                text_color=text_color,
                base_fare_idr=base_fare,
                min_zoom=mode_min_zoom(mode),
            )
        )
        route_mode_by_gtfs[route_gtfs_id] = mode
        route_long_by_gtfs[route_gtfs_id] = long_name

    # 4. Calendar
    calendars: list[CalendarRow] = []
    valid_services: set[str] = set()
    for row in calendar_raw:
        sid = f"{feed_key}:{row['service_id']}"
        valid_services.add(sid)
        calendars.append(
            CalendarRow(
                gtfs_id=sid,
                weekday_mask=parse_weekday_mask(row),
                start_date=int(row["start_date"]),
                end_date=int(row["end_date"]),
            )
        )

    # 5. Stops mentah (buang location_type == 2 sesuai spesifikasi)
    kept_stops_raw: dict[str, dict[str, str]] = {}
    stop_coords_by_gtfs: dict[str, tuple[float, float]] = {}
    for row in stops_raw:
        loc_type = _parse_int_optional(row.get("location_type"), 0)
        if loc_type == 2:
            continue
        stop_gtfs_id = f"{feed_key}:{row['stop_id']}"
        kept_stops_raw[stop_gtfs_id] = row
        stop_coords_by_gtfs[stop_gtfs_id] = (float(row["stop_lat"]), float(row["stop_lon"]))

    # 6. Shapes mentah dikelompokkan per shape_id
    shape_points_map: dict[str, list[tuple[int, float, float]]] = defaultdict(list)
    for row in shapes_raw:
        sh_gtfs_id = f"{feed_key}:{row['shape_id']}"
        seq = int(row["shape_pt_sequence"])
        shape_points_map[sh_gtfs_id].append((seq, float(row["shape_pt_lat"]), float(row["shape_pt_lon"])))

    ordered_shape_points: dict[str, list[tuple[float, float]]] = {}
    for sh_gtfs_id, pts in shape_points_map.items():
        pts.sort(key=lambda item: item[0])
        ordered_shape_points[sh_gtfs_id] = [(lat, lon) for _, lat, lon in pts]

    # 7. Frequencies mentah per trip
    freq_by_trip: dict[str, list[FrequencyRow]] = defaultdict(list)
    for row in frequencies_raw:
        trip_gtfs_id = f"{feed_key}:{row['trip_id']}"
        headway_sec = int(row["headway_secs"])
        if headway_sec <= 0:
            continue
        freq_by_trip[trip_gtfs_id].append(
            FrequencyRow(
                trip_gtfs_id=trip_gtfs_id,
                start_sec=parse_gtfs_seconds(row["start_time"]),
                end_sec=parse_gtfs_seconds(row["end_time"]),
                headway_sec=headway_sec,
                exact_times=_parse_int_optional(row.get("exact_times"), 0),
            )
        )

    # 8. Validasi trips awal untuk mendapatkan pemetaan shape/mode/route
    valid_trip_meta: dict[str, dict[str, Any]] = {}
    shape_modes: dict[str, set[str]] = defaultdict(set)
    for row in trips_raw:
        route_gtfs_id = f"{feed_key}:{row['route_id']}"
        service_gtfs_id = f"{feed_key}:{row['service_id']}"
        if route_gtfs_id not in route_mode_by_gtfs or service_gtfs_id not in valid_services:
            continue
        trip_gtfs_id = f"{feed_key}:{row['trip_id']}"
        raw_shape_id = row.get("shape_id", "")
        shape_gtfs_id = f"{feed_key}:{raw_shape_id}" if raw_shape_id else None
        if shape_gtfs_id is not None and shape_gtfs_id not in ordered_shape_points:
            shape_gtfs_id = None
        mode = route_mode_by_gtfs[route_gtfs_id]
        if shape_gtfs_id is not None:
            shape_modes[shape_gtfs_id].add(mode)
        valid_trip_meta[trip_gtfs_id] = {
            "route_gtfs_id": route_gtfs_id,
            "service_gtfs_id": service_gtfs_id,
            "shape_gtfs_id": shape_gtfs_id,
            "headsign": row.get("trip_headsign") or route_long_by_gtfs[route_gtfs_id],
            "direction_id": _parse_int_optional(row.get("direction_id"), 0),
            "mode": mode,
        }

    # 9. Stop times mentah + overrides bersyarat feed_version
    raw_st_rows: list[StopTimeRow] = []
    for row in stop_times_raw:
        trip_gtfs_id = f"{feed_key}:{row['trip_id']}"
        stop_gtfs_id = f"{feed_key}:{row['stop_id']}"
        if trip_gtfs_id not in valid_trip_meta or stop_gtfs_id not in kept_stops_raw:
            continue
        arr_sec = parse_gtfs_seconds(row["arrival_time"])
        dep_sec = parse_gtfs_seconds(row["departure_time"])
        raw_st_rows.append(
            StopTimeRow(
                trip_gtfs_id=trip_gtfs_id,
                stop_gtfs_id=stop_gtfs_id,
                stop_sequence=int(row["stop_sequence"]),
                arrival_sec=arr_sec,
                departure_sec=dep_sec,
                pickup_type=_parse_int_optional(row.get("pickup_type"), 0),
                drop_off_type=_parse_int_optional(row.get("drop_off_type"), 0),
                shape_dist_ratio=0.0,
                timepoint=_parse_int_optional(row.get("timepoint"), 1),
            )
        )

    patched_st_rows, overrides_applied = apply_overrides(
        feed_key=feed_key,
        feed_version=feed_version,
        stop_times=raw_st_rows,
        rules=override_rules,
    )

    # 10. Kelompokkan stop_times per trip, hitung shape_dist_ratio dengan cache pola unik
    st_by_trip: dict[str, list[StopTimeRow]] = defaultdict(list)
    for st in patched_st_rows:
        st_by_trip[st.trip_gtfs_id].append(st)

    ratio_cache: dict[tuple[str | None, tuple[str, ...]], list[float]] = {}
    final_stop_times: list[StopTimeRow] = []
    trips: list[TripRow] = []
    frequencies: list[FrequencyRow] = []

    stop_served_modes: dict[str, set[str]] = defaultdict(set)
    stop_boarding_flags: dict[str, list[tuple[int, int]]] = defaultdict(list)

    for trip_gtfs_id, meta in valid_trip_meta.items():
        trip_sts = st_by_trip.get(trip_gtfs_id)
        if not trip_sts:
            continue
        trip_sts.sort(key=lambda r: r.stop_sequence)

        shape_gtfs_id: str | None = meta["shape_gtfs_id"]
        stop_pattern = tuple(r.stop_gtfs_id for r in trip_sts)
        cache_key = (shape_gtfs_id, stop_pattern)
        ratios = ratio_cache.get(cache_key)
        if ratios is None:
            pts = ordered_shape_points.get(shape_gtfs_id, []) if shape_gtfs_id else []
            coords = [stop_coords_by_gtfs[sid] for sid in stop_pattern]
            ratios = compute_shape_dist_ratios(pts, coords)
            ratio_cache[cache_key] = ratios

        mode = meta["mode"]
        for st, ratio in zip(trip_sts, ratios):
            stop_served_modes[st.stop_gtfs_id].add(mode)
            stop_boarding_flags[st.stop_gtfs_id].append((st.pickup_type, st.drop_off_type))
            final_stop_times.append(
                StopTimeRow(
                    trip_gtfs_id=st.trip_gtfs_id,
                    stop_gtfs_id=st.stop_gtfs_id,
                    stop_sequence=st.stop_sequence,
                    arrival_sec=st.arrival_sec,
                    departure_sec=st.departure_sec,
                    pickup_type=st.pickup_type,
                    drop_off_type=st.drop_off_type,
                    shape_dist_ratio=ratio,
                    timepoint=st.timepoint,
                )
            )

        trip_freqs = freq_by_trip.get(trip_gtfs_id, [])
        if trip_freqs:
            is_freq = 1
            start_sec = min(f.start_sec for f in trip_freqs)
            end_sec = max(f.end_sec for f in trip_freqs)
            frequencies.extend(trip_freqs)
        else:
            is_freq = 0
            start_sec = min(min(r.arrival_sec, r.departure_sec) for r in trip_sts)
            end_sec = max(max(r.arrival_sec, r.departure_sec) for r in trip_sts)

        trips.append(
            TripRow(
                gtfs_id=trip_gtfs_id,
                route_gtfs_id=meta["route_gtfs_id"],
                service_gtfs_id=meta["service_gtfs_id"],
                shape_gtfs_id=shape_gtfs_id,
                headsign=meta["headsign"],
                direction_id=meta["direction_id"],
                start_sec=start_sec,
                end_sec=end_sec,
                is_frequency_based=is_freq,
            )
        )

    # 11. Bangun Shapes final
    default_feed_mode = "tj_non_brt" if feed_key == "tj" else feed_key
    shapes: list[ShapeRow] = []
    for sh_gtfs_id, pts in ordered_shape_points.items():
        if not pts:
            continue
        sh_mode = pick_primary_mode(shape_modes.get(sh_gtfs_id, set()), default_feed_mode)
        total_dist, min_lat, max_lat, min_lon, max_lon = polyline_metrics(pts)
        shapes.append(
            ShapeRow(
                gtfs_id=sh_gtfs_id,
                mode=sh_mode,
                encoded_polyline=encode_polyline(pts),
                total_dist_m=total_dist,
                min_lat=min_lat,
                max_lat=max_lat,
                min_lon=min_lon,
                max_lon=max_lon,
                min_zoom=mode_min_zoom(sh_mode),
            )
        )

    # 12. Bangun Stops final (parent station mewarisi mode dominan anak boarding-nya)
    parent_child_modes: dict[str, set[str]] = defaultdict(set)
    for stop_gtfs_id, row in kept_stops_raw.items():
        raw_parent = row.get("parent_station", "")
        if raw_parent:
            parent_gtfs_id = f"{feed_key}:{raw_parent}"
            if parent_gtfs_id in kept_stops_raw:
                parent_child_modes[parent_gtfs_id].update(stop_served_modes.get(stop_gtfs_id, set()))

    stops: list[StopRow] = []
    for stop_gtfs_id, row in kept_stops_raw.items():
        loc_type = _parse_int_optional(row.get("location_type"), 0)
        raw_parent = row.get("parent_station", "")
        parent_gtfs_id = f"{feed_key}:{raw_parent}" if raw_parent else None
        if parent_gtfs_id is not None and parent_gtfs_id not in kept_stops_raw:
            parent_gtfs_id = None

        flags = stop_boarding_flags.get(stop_gtfs_id)
        is_boarding = 1 if flags else 0
        is_pass_through_only = 1 if (flags and all(p == 1 and d == 1 for p, d in flags)) else 0

        modes_for_stop = stop_served_modes.get(stop_gtfs_id) or parent_child_modes.get(stop_gtfs_id) or set()
        primary_mode = pick_primary_mode(modes_for_stop, default_feed_mode)
        lat, lon = stop_coords_by_gtfs[stop_gtfs_id]

        stops.append(
            StopRow(
                gtfs_id=stop_gtfs_id,
                name=row["stop_name"],
                lat=lat,
                lon=lon,
                location_type=loc_type,
                parent_gtfs_id=parent_gtfs_id,
                primary_mode=primary_mode,
                is_boarding=is_boarding,
                is_pass_through_only=is_pass_through_only,
                min_zoom=mode_min_zoom(primary_mode),
            )
        )

    # 13. Transfers eksplisit GTFS
    gtfs_transfers: list[GtfsTransferRow] = []
    for row in transfers_raw:
        from_gtfs_id = f"{feed_key}:{row['from_stop_id']}"
        to_gtfs_id = f"{feed_key}:{row['to_stop_id']}"
        if from_gtfs_id not in kept_stops_raw or to_gtfs_id not in kept_stops_raw:
            continue
        tr_type = _parse_int_optional(row.get("transfer_type"), 0)
        raw_min_t = row.get("min_transfer_time", "")
        min_time = int(raw_min_t) if raw_min_t else None
        gtfs_transfers.append(
            GtfsTransferRow(
                from_stop_gtfs_id=from_gtfs_id,
                to_stop_gtfs_id=to_gtfs_id,
                transfer_type=tr_type,
                min_transfer_time=min_time,
            )
        )

    return ParsedFeed(
        feed_key=feed_key,
        feed_version=feed_version,
        agencies=agencies,
        routes=routes,
        stops=stops,
        shapes=shapes,
        calendars=calendars,
        trips=trips,
        stop_times=final_stop_times,
        frequencies=frequencies,
        transfers=gtfs_transfers,
        overrides_applied=overrides_applied,
    )
