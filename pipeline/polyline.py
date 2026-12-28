from __future__ import annotations

import math
from typing import Sequence

EARTH_RADIUS_M = 6_371_000.0
METERS_PER_DEG_LAT = 111_320.0


def haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Hitung jarak permukaan bumi dalam meter menggunakan rumus Haversine."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = phi2 - phi1
    d_lam = math.radians(lon2 - lon1)
    sin_dphi = math.sin(d_phi * 0.5)
    sin_dlam = math.sin(d_lam * 0.5)
    a = sin_dphi * sin_dphi + math.cos(phi1) * math.cos(phi2) * sin_dlam * sin_dlam
    return 2.0 * EARTH_RADIUS_M * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def _encode_signed_value(value: int) -> str:
    shifted = ~(value << 1) if value < 0 else (value << 1)
    chunks: list[str] = []
    while shifted >= 0x20:
        chunks.append(chr((0x20 | (shifted & 0x1F)) + 63))
        shifted >>= 5
    chunks.append(chr(shifted + 63))
    return "".join(chunks)


def encode_polyline(points: Sequence[tuple[float, float]]) -> str:
    """Encode daftar koordinat (lat, lon) menjadi Google Encoded Polyline presisi 5."""
    out: list[str] = []
    prev_lat = 0
    prev_lon = 0
    for lat, lon in points:
        # Bulatkan koordinat absolut lebih dulu agar galat tidak terakumulasi.
        cur_lat = int(round(lat * 1e5))
        cur_lon = int(round(lon * 1e5))
        out.append(_encode_signed_value(cur_lat - prev_lat))
        out.append(_encode_signed_value(cur_lon - prev_lon))
        prev_lat = cur_lat
        prev_lon = cur_lon
    return "".join(out)


def decode_polyline(encoded: str) -> list[tuple[float, float]]:
    """Decode Google Encoded Polyline presisi 5 kembali ke daftar (lat, lon)."""
    points: list[tuple[float, float]] = []
    index = 0
    length = len(encoded)
    lat = 0
    lon = 0

    while index < length:
        for is_lon in (False, True):
            result = 0
            shift = 0
            while True:
                if index >= length:
                    raise ValueError("String encoded polyline terpotong sebelum selesai.")
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if (result & 1) else (result >> 1)
            if is_lon:
                lon += delta
            else:
                lat += delta
        points.append((lat / 1e5, lon / 1e5))

    return points


def polyline_metrics(points: Sequence[tuple[float, float]]) -> tuple[float, float, float, float, float]:
    """Hitung total panjang meter serta kotak batas (min_lat, max_lat, min_lon, max_lon)."""
    if not points:
        return 0.0, 0.0, 0.0, 0.0, 0.0

    min_lat = max_lat = points[0][0]
    min_lon = max_lon = points[0][1]
    total_dist = 0.0
    prev_lat, prev_lon = points[0]

    for lat, lon in points[1:]:
        total_dist += haversine_m(prev_lat, prev_lon, lat, lon)
        if lat < min_lat:
            min_lat = lat
        elif lat > max_lat:
            max_lat = lat
        if lon < min_lon:
            min_lon = lon
        elif lon > max_lon:
            max_lon = lon
        prev_lat, prev_lon = lat, lon

    return total_dist, min_lat, max_lat, min_lon, max_lon


def compute_shape_dist_ratios(
    shape_points: Sequence[tuple[float, float]],
    stop_coords: Sequence[tuple[float, float]],
) -> list[float]:
    """Proyeksikan urutan halte ke polyline secara monoton dalam rentang 0.0..1.0."""
    n_stops = len(stop_coords)
    if n_stops == 0:
        return []
    if n_stops == 1:
        return [0.0]
    if len(shape_points) < 2:
        return [i / (n_stops - 1) for i in range(n_stops)]

    ref_lat, ref_lon = shape_points[0]
    cos_lat = math.cos(math.radians(ref_lat))
    scale_x = METERS_PER_DEG_LAT * cos_lat

    # Konversi ke bidang meter lokal sekali agar proyeksi segmen jauh lebih cepat.
    sx: list[float] = []
    sy: list[float] = []
    for lat, lon in shape_points:
        sx.append((lon - ref_lon) * scale_x)
        sy.append((lat - ref_lat) * METERS_PER_DEG_LAT)

    n_seg = len(shape_points) - 1
    seg_dx: list[float] = [0.0] * n_seg
    seg_dy: list[float] = [0.0] * n_seg
    seg_len: list[float] = [0.0] * n_seg
    seg_len_sq: list[float] = [0.0] * n_seg
    cum_dist: list[float] = [0.0] * (n_seg + 1)

    for i in range(n_seg):
        dx = sx[i + 1] - sx[i]
        dy = sy[i + 1] - sy[i]
        l_sq = dx * dx + dy * dy
        length = math.sqrt(l_sq)
        seg_dx[i] = dx
        seg_dy[i] = dy
        seg_len_sq[i] = l_sq
        seg_len[i] = length
        cum_dist[i + 1] = cum_dist[i] + length

    total_len = cum_dist[-1]
    if total_len <= 1e-6:
        return [i / (n_stops - 1) for i in range(n_stops)]

    ratios: list[float] = []
    prev_seg = 0
    prev_dist = 0.0

    for stop_lat, stop_lon in stop_coords:
        px = (stop_lon - ref_lon) * scale_x
        py = (stop_lat - ref_lat) * METERS_PER_DEG_LAT

        # Evaluasi kandidat proyeksi maju mulai dari segmen terakhir.
        min_err_sq = float("inf")
        candidates: list[tuple[int, float, float]] = []

        for s in range(prev_seg, n_seg):
            ax = sx[s]
            ay = sy[s]
            l_sq = seg_len_sq[s]
            if l_sq > 1e-12:
                t = ((px - ax) * seg_dx[s] + (py - ay) * seg_dy[s]) / l_sq
                if t < 0.0:
                    t = 0.0
                elif t > 1.0:
                    t = 1.0
            else:
                t = 0.0

            proj_x = ax + t * seg_dx[s]
            proj_y = ay + t * seg_dy[s]
            proj_dist = cum_dist[s] + t * seg_len[s]

            if proj_dist < prev_dist - 1e-6:
                if cum_dist[s + 1] < prev_dist - 1e-6:
                    continue
                if seg_len[s] > 1e-9:
                    t_clamped = min(1.0, max(0.0, (prev_dist - cum_dist[s]) / seg_len[s]))
                    proj_x = ax + t_clamped * seg_dx[s]
                    proj_y = ay + t_clamped * seg_dy[s]
                    proj_dist = prev_dist

            ex = px - proj_x
            ey = py - proj_y
            err_sq = ex * ex + ey * ey
            candidates.append((s, proj_dist, err_sq))
            if err_sq < min_err_sq:
                min_err_sq = err_sq

        if not candidates:
            ratios.append(min(1.0, max(0.0, prev_dist / total_len)))
            continue

        # Pilih lembah lokal pertama agar rute melingkar atau PP tidak melompat ke ujung akhir.
        min_err = math.sqrt(min_err_sq)
        tol = max(min_err * 1.5, min_err + 40.0, 50.0)
        tol_sq = tol * tol

        in_valley = False
        chosen_seg = candidates[0][0]
        chosen_dist = candidates[0][1]
        best_valley_err_sq = float("inf")

        for s, proj_dist, err_sq in candidates:
            if err_sq <= tol_sq:
                in_valley = True
                if err_sq < best_valley_err_sq:
                    best_valley_err_sq = err_sq
                    chosen_seg = s
                    chosen_dist = proj_dist
            elif in_valley:
                break

        prev_seg = chosen_seg
        if chosen_dist > prev_dist:
            prev_dist = chosen_dist
        ratio = prev_dist / total_len
        if ratio < 0.0:
            ratio = 0.0
        elif ratio > 1.0:
            ratio = 1.0
        if ratios and ratio < ratios[-1]:
            ratio = ratios[-1]
        ratios.append(ratio)

    return ratios
