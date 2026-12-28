from __future__ import annotations

import math
from collections import defaultdict
from dataclasses import dataclass
from typing import Sequence

from pipeline.polyline import METERS_PER_DEG_LAT, haversine_m

MAX_TRANSFER_HAVERSINE_M = 500.0
WALK_ROUTE_FACTOR = 1.3
WALK_SPEED_MPS = 1.2
TRANSFER_OVERHEAD_SEC = 30
MIN_TRANSFER_SEC = 60


@dataclass(frozen=True)
class TransferStop:
    stop_id: int
    lat: float
    lon: float
    is_boarding: int
    is_pass_through_only: int
    parent_station_id: int | None = None


@dataclass(frozen=True)
class ExplicitTransfer:
    from_stop_id: int
    to_stop_id: int
    transfer_type: int
    min_transfer_time: int | None


@dataclass(frozen=True)
class TransferRow:
    from_stop_id: int
    to_stop_id: int
    walk_dist_m: int
    walk_sec: int
    source: str


def calc_walk_metrics(haversine_dist_m: float) -> tuple[int, int]:
    """Konversi jarak Haversine menjadi jarak jalan kaki (1.3x) dan estimasi detik."""
    walk_dist_m = int(round(haversine_dist_m * WALK_ROUTE_FACTOR))
    walk_sec = max(MIN_TRANSFER_SEC, math.ceil(walk_dist_m / WALK_SPEED_MPS) + TRANSFER_OVERHEAD_SEC)
    return walk_dist_m, walk_sec


def _resolve_boarding_targets(
    stop: TransferStop,
    children_by_parent: dict[int, list[TransferStop]],
) -> list[TransferStop]:
    # Stop boarding aktif dipakai langsung; parent_station (is_boarding=0) diekspansi ke anak boarding.
    if stop.is_boarding == 1:
        return [] if stop.is_pass_through_only == 1 else [stop]
    return children_by_parent.get(stop.stop_id, [])


def compute_transfers(
    stops: Sequence[TransferStop],
    explicit_transfers: Sequence[ExplicitTransfer] = (),
    max_dist_m: float = MAX_TRANSFER_HAVERSINE_M,
) -> list[TransferRow]:
    """Hitung pasangan transfer grid spasial O(N) <= 500 m lalu gabung transfers.txt GTFS."""
    stop_by_id: dict[int, TransferStop] = {s.stop_id: s for s in stops}
    eligible = [s for s in stops if s.is_boarding == 1 and s.is_pass_through_only == 0]

    children_by_parent: dict[int, list[TransferStop]] = defaultdict(list)
    for stop in eligible:
        if stop.parent_station_id is not None:
            children_by_parent[stop.parent_station_id].append(stop)

    transfers: dict[tuple[int, int], TransferRow] = {}

    if eligible and max_dist_m > 0.0:
        # Pakai lintang maksimum absolut agar ukuran sel bujur tidak pernah terlalu kecil.
        max_abs_lat = max(abs(s.lat) for s in eligible)
        cos_lat = max(0.05, math.cos(math.radians(max_abs_lat)))
        cell_lat = max_dist_m / METERS_PER_DEG_LAT
        cell_lon = max_dist_m / (METERS_PER_DEG_LAT * cos_lat)

        grid: dict[tuple[int, int], list[TransferStop]] = defaultdict(list)
        for stop in eligible:
            gx = int(math.floor(stop.lat / cell_lat))
            gy = int(math.floor(stop.lon / cell_lon))
            grid[(gx, gy)].append(stop)

        for (gx, gy), cell_stops in grid.items():
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    neighbors = grid.get((gx + dx, gy + dy))
                    if not neighbors:
                        continue
                    for src in cell_stops:
                        for dst in neighbors:
                            if src.stop_id == dst.stop_id:
                                continue
                            dist_m = haversine_m(src.lat, src.lon, dst.lat, dst.lon)
                            if dist_m <= max_dist_m:
                                walk_dist_m, walk_sec = calc_walk_metrics(dist_m)
                                transfers[(src.stop_id, dst.stop_id)] = TransferRow(
                                    from_stop_id=src.stop_id,
                                    to_stop_id=dst.stop_id,
                                    walk_dist_m=walk_dist_m,
                                    walk_sec=walk_sec,
                                    source="spatial",
                                )

    # Gabung transfer eksplisit GTFS (ekspansi parent_station -> anak boarding; transfer_type=3 menghapus edge).
    for tr in explicit_transfers:
        raw_src = stop_by_id.get(tr.from_stop_id)
        raw_dst = stop_by_id.get(tr.to_stop_id)
        if raw_src is None or raw_dst is None:
            continue

        src_targets = _resolve_boarding_targets(raw_src, children_by_parent)
        dst_targets = _resolve_boarding_targets(raw_dst, children_by_parent)
        if not src_targets or not dst_targets:
            continue

        is_explicit_self = tr.from_stop_id == tr.to_stop_id
        for src in src_targets:
            for dst in dst_targets:
                if not is_explicit_self and src.stop_id == dst.stop_id:
                    continue
                key = (src.stop_id, dst.stop_id)
                if tr.transfer_type == 3:
                    # GTFS transfer_type=3 secara eksplisit melarang transfer, termasuk hasil grid spasial.
                    transfers.pop(key, None)
                    continue

                dist_m = 0.0 if src.stop_id == dst.stop_id else haversine_m(src.lat, src.lon, dst.lat, dst.lon)
                walk_dist_m, default_walk_sec = calc_walk_metrics(dist_m)
                if tr.min_transfer_time is not None and tr.min_transfer_time > 0:
                    walk_sec = tr.min_transfer_time
                else:
                    walk_sec = default_walk_sec

                existing = transfers.get(key)
                if existing is None or (tr.min_transfer_time is not None and tr.min_transfer_time > 0):
                    transfers[key] = TransferRow(
                        from_stop_id=src.stop_id,
                        to_stop_id=dst.stop_id,
                        walk_dist_m=walk_dist_m,
                        walk_sec=walk_sec,
                        source="gtfs",
                    )
                else:
                    transfers[key] = TransferRow(
                        from_stop_id=src.stop_id,
                        to_stop_id=dst.stop_id,
                        walk_dist_m=existing.walk_dist_m,
                        walk_sec=existing.walk_sec,
                        source="gtfs",
                    )

    return sorted(transfers.values(), key=lambda row: (row.from_stop_id, row.to_stop_id))
