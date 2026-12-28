import { computeBearingDegrees, haversineDistanceMeters } from '../routing/haversine';

export interface PolylinePoint {
  readonly lat: number;
  readonly lon: number;
}

export interface DecodedPolyline {
  readonly points: readonly PolylinePoint[];
  readonly cumulativeDistM: Float64Array;
  readonly totalDistM: number;
}

export interface InterpolatedPosition {
  readonly latitude: number;
  readonly longitude: number;
  readonly bearing: number;
  readonly ratio: number;
}

const POLYLINE_SCALE = 1e5;

// Mendekode string Google Encoded Polyline presisi 5 menjadi daftar koordinat.
export function decodePolyline(encoded: string): readonly PolylinePoint[] {
  if (!encoded) {
    return [];
  }

  const points: PolylinePoint[] = [];
  let index = 0;
  const length = encoded.length;
  let lat = 0;
  let lon = 0;

  while (index < length) {
    let shift = 0;
    let result = 0;
    let completed = false;

    while (index < length) {
      const byte = encoded.charCodeAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) {
      break;
    }
    const deltaLat = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lat += deltaLat;

    shift = 0;
    result = 0;
    completed = false;

    while (index < length) {
      const byte = encoded.charCodeAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) {
      break;
    }
    const deltaLon = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lon += deltaLon;

    points.push({
      lat: lat / POLYLINE_SCALE,
      lon: lon / POLYLINE_SCALE,
    });
  }

  return points;
}

function encodeSignedNumber(value: number): string {
  let shifted = value < 0 ? ~(value << 1) : value << 1;
  let out = '';
  while (shifted >= 0x20) {
    out += String.fromCharCode((0x20 | (shifted & 0x1f)) + 63);
    shifted >>>= 5;
  }
  out += String.fromCharCode(shifted + 63);
  return out;
}

// Mengodekan daftar titik ke format Google Encoded Polyline presisi 5.
export function encodePolyline(points: readonly PolylinePoint[]): string {
  if (points.length === 0) {
    return '';
  }

  let prevLat = 0;
  let prevLon = 0;
  let encoded = '';

  for (let i = 0; i < points.length; i += 1) {
    const point = points[i];
    if (!point) {
      continue;
    }
    const latInt = Math.round(point.lat * POLYLINE_SCALE);
    const lonInt = Math.round(point.lon * POLYLINE_SCALE);
    encoded += encodeSignedNumber(latInt - prevLat);
    encoded += encodeSignedNumber(lonInt - prevLon);
    prevLat = latInt;
    prevLon = lonInt;
  }

  return encoded;
}

// Mengonversi Google Encoded Polyline langsung menjadi koordinat GeoJSON [lon, lat].
export function decodePolylineToLngLat(encoded: string): readonly [number, number][] {
  const points = decodePolyline(encoded);
  const coords: [number, number][] = new Array(points.length);
  for (let i = 0; i < points.length; i += 1) {
    const pt = points[i];
    if (pt) {
      coords[i] = [pt.lon, pt.lat];
    }
  }
  return coords;
}

// Praperhitungan jarak kumulatif agar interpolasi berulang berjalan O(log N) tanpa alokasi baru.
export function preparePolyline(encoded: string): DecodedPolyline {
  const points = decodePolyline(encoded);
  const count = points.length;
  const cumulativeDistM = new Float64Array(count);

  let total = 0;
  for (let i = 1; i < count; i += 1) {
    const prev = points[i - 1];
    const curr = points[i];
    if (prev && curr) {
      total += haversineDistanceMeters(prev.lat, prev.lon, curr.lat, curr.lon);
    }
    cumulativeDistM[i] = total;
  }

  return {
    points,
    cumulativeDistM,
    totalDistM: total,
  };
}

// Menginterpolasi posisi dan arah (bearing) sepanjang polyline untuk rasio 0.0 sampai 1.0.
export function interpolateAlongPolyline(
  decoded: DecodedPolyline,
  ratio: number,
): InterpolatedPosition | null {
  const { points, cumulativeDistM, totalDistM } = decoded;
  const count = points.length;
  if (count === 0) {
    return null;
  }

  const first = points[0];
  if (!first) {
    return null;
  }

  const clampedRatio = Number.isFinite(ratio)
    ? ratio < 0
      ? 0
      : ratio > 1
        ? 1
        : ratio
    : 0;

  if (count === 1 || totalDistM <= 0) {
    return {
      latitude: first.lat,
      longitude: first.lon,
      bearing: 0,
      ratio: clampedRatio,
    };
  }

  if (clampedRatio === 0) {
    const second = points[1] ?? first;
    return {
      latitude: first.lat,
      longitude: first.lon,
      bearing: computeBearingDegrees(first.lat, first.lon, second.lat, second.lon),
      ratio: 0,
    };
  }

  if (clampedRatio === 1) {
    const last = points[count - 1] ?? first;
    const prev = points[count - 2] ?? first;
    return {
      latitude: last.lat,
      longitude: last.lon,
      bearing: computeBearingDegrees(prev.lat, prev.lon, last.lat, last.lon),
      ratio: 1,
    };
  }

  const targetDist = clampedRatio * totalDistM;

  // Binary search untuk menemukan segmen i dengan cumulativeDistM[i] <= targetDist <= cumulativeDistM[i + 1].
  let lo = 0;
  let hi = count - 2;
  while (lo < hi) {
    const mid = (lo + hi + 1) >>> 1;
    const midDist = cumulativeDistM[mid] ?? 0;
    if (midDist <= targetDist) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }

  const p0 = points[lo] ?? first;
  const p1 = points[lo + 1] ?? p0;
  const d0 = cumulativeDistM[lo] ?? 0;
  const d1 = cumulativeDistM[lo + 1] ?? d0;
  const segLen = d1 - d0;
  const segFraction = segLen > 0 ? (targetDist - d0) / segLen : 0;

  return {
    latitude: p0.lat + (p1.lat - p0.lat) * segFraction,
    longitude: p0.lon + (p1.lon - p0.lon) * segFraction,
    bearing: computeBearingDegrees(p0.lat, p0.lon, p1.lat, p1.lon),
    ratio: clampedRatio,
  };
}

export function interpolateEncodedPolyline(
  encoded: string,
  ratio: number,
): InterpolatedPosition | null {
  return interpolateAlongPolyline(preparePolyline(encoded), ratio);
}
