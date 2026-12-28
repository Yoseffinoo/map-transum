import { isPointInBounds } from '../routing/haversine';
import type {
  ActiveTripForEstimation,
  ActiveTripStopTime,
  TransitFeedProvider,
  TransitFeedQuery,
  TransitMode,
  TransitRepository,
  VehicleEstimate,
} from '../types/transit';
import {
  interpolateAlongPolyline,
  preparePolyline,
  type DecodedPolyline,
} from './polyline';

const JAKARTA_UTC_OFFSET_MS = 7 * 3600 * 1000;
const SECONDS_PER_DAY = 86_400;
const MS_PER_DAY = SECONDS_PER_DAY * 1000;
// Urutan indeks mengikuti Date.getUTCDay(): 0=Minggu .. 6=Sabtu -> bitmask SPEC (Mon=1..Sun=64).
const WEEKDAY_MASK_BY_UTC_DAY = [64, 1, 2, 4, 8, 16, 32] as const;
const MAX_VEHICLES_PER_FREQUENCY_WINDOW = 80;

export interface JakartaServiceTime {
  readonly dateYyyymmdd: number;
  readonly weekdayBit: number;
  readonly secondsSinceMidnight: number;
  readonly prevDateYyyymmdd: number;
  readonly prevWeekdayBit: number;
  readonly prevServiceSeconds: number;
}

function formatYyyymmddUtc(date: Date): number {
  return (
    date.getUTCFullYear() * 10_000 +
    (date.getUTCMonth() + 1) * 100 +
    date.getUTCDate()
  );
}

// Mengonversi epoch ms ke tanggal layanan dan detik lokal WIB (Asia/Jakarta, UTC+7 tetap).
export function getJakartaServiceTime(nowMs: number): JakartaServiceTime {
  const wibNow = new Date(nowMs + JAKARTA_UTC_OFFSET_MS);
  const wibPrev = new Date(nowMs + JAKARTA_UTC_OFFSET_MS - MS_PER_DAY);

  const secondsSinceMidnight =
    wibNow.getUTCHours() * 3600 +
    wibNow.getUTCMinutes() * 60 +
    wibNow.getUTCSeconds();

  const todayDay = wibNow.getUTCDay();
  const prevDay = wibPrev.getUTCDay();

  return {
    dateYyyymmdd: formatYyyymmddUtc(wibNow),
    weekdayBit: WEEKDAY_MASK_BY_UTC_DAY[todayDay] ?? 1,
    secondsSinceMidnight,
    prevDateYyyymmdd: formatYyyymmddUtc(wibPrev),
    prevWeekdayBit: WEEKDAY_MASK_BY_UTC_DAY[prevDay] ?? 1,
    prevServiceSeconds: secondsSinceMidnight + SECONDS_PER_DAY,
  };
}

// Mencari rasio jarak polyline (0.0..1.0) pada waktu target menggunakan binary search O(log S).
export function interpolateStopTimeRatio(
  stopTimes: readonly ActiveTripStopTime[],
  targetSec: number,
): number | null {
  const count = stopTimes.length;
  if (count < 2) {
    return null;
  }

  const first = stopTimes[0];
  const last = stopTimes[count - 1];
  if (!first || !last) {
    return null;
  }

  if (targetSec < first.departureSec || targetSec > last.arrivalSec) {
    return null;
  }

  // Cari indeks terbesar i dengan stopTimes[i].arrivalSec <= targetSec.
  let lo = 0;
  let hi = count - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >>> 1;
    const item = stopTimes[mid];
    if (item && item.arrivalSec <= targetSec) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }

  const curr = stopTimes[lo];
  if (!curr) {
    return null;
  }

  // Jika sedang berhenti di halte/stasiun, posisi tetap di shapeDistRatio halte tersebut.
  if (targetSec <= curr.departureSec || lo >= count - 1) {
    return curr.shapeDistRatio;
  }

  const next = stopTimes[lo + 1];
  if (!next) {
    return curr.shapeDistRatio;
  }

  const segDuration = next.arrivalSec - curr.departureSec;
  if (segDuration <= 0) {
    return next.shapeDistRatio;
  }

  const fraction = (targetSec - curr.departureSec) / segDuration;
  const clamped = fraction < 0 ? 0 : fraction > 1 ? 1 : fraction;
  return curr.shapeDistRatio + clamped * (next.shapeDistRatio - curr.shapeDistRatio);
}

// Fungsi murni penginterpolasi kendaraan untuk trip timetable (stop_times) dan headway (frequencies).
export function estimateVehiclesFromActiveTrips(
  activeTrips: readonly ActiveTripForEstimation[],
  params: TransitFeedQuery,
  polylineCache?: Map<number, DecodedPolyline>,
): VehicleEstimate[] {
  if (activeTrips.length === 0 || params.modes.length === 0) {
    return [];
  }

  const modeSet = new Set<TransitMode>(params.modes);
  const serviceTime = getJakartaServiceTime(params.nowMs);
  const cache = polylineCache ?? new Map<number, DecodedPolyline>();
  const seenIds = new Set<string>();
  const results: VehicleEstimate[] = [];

  for (let i = 0; i < activeTrips.length; i += 1) {
    const trip = activeTrips[i];
    if (!trip || !modeSet.has(trip.mode)) {
      continue;
    }
    if (trip.stopTimes.length < 2 || trip.encodedPolyline.length === 0) {
      continue;
    }

    let decoded = cache.get(trip.shapeId);
    if (!decoded) {
      decoded = preparePolyline(trip.encodedPolyline);
      cache.set(trip.shapeId, decoded);
    }
    if (decoded.points.length === 0) {
      continue;
    }

    const nowServiceSec =
      trip.serviceDayOffset === -1
        ? serviceTime.prevServiceSeconds
        : serviceTime.secondsSinceMidnight;
    const daySuffix = trip.serviceDayOffset === -1 ? '-prev' : '';

    if (!trip.isFrequencyBased) {
      const ratio = interpolateStopTimeRatio(trip.stopTimes, nowServiceSec);
      if (ratio === null) {
        continue;
      }

      const pos = interpolateAlongPolyline(decoded, ratio);
      if (!pos || !isPointInBounds(pos.latitude, pos.longitude, params.bounds)) {
        continue;
      }

      const id = `tt-${trip.tripId}${daySuffix}`;
      if (seenIds.has(id)) {
        continue;
      }
      seenIds.add(id);

      results.push({
        id,
        routeId: trip.routeGtfsId,
        mode: trip.mode,
        headsign: trip.headsign,
        latitude: pos.latitude,
        longitude: pos.longitude,
        bearing: pos.bearing,
        baseFareIdr: trip.baseFareIdr,
        freshness: 'schedule_estimate',
        updatedAtMs: params.nowMs,
        routeShortName: trip.routeShortName,
        routeLongName: trip.routeLongName,
        routeColor: trip.routeColor,
        tripId: trip.tripId,
      });
      continue;
    }

    const firstStop = trip.stopTimes[0];
    const lastStop = trip.stopTimes[trip.stopTimes.length - 1];
    if (!firstStop || !lastStop) {
      continue;
    }

    const templateOriginDep = firstStop.departureSec;
    const tripDuration = lastStop.arrivalSec - templateOriginDep;
    if (tripDuration <= 0 || trip.frequencies.length === 0) {
      continue;
    }

    for (let fIdx = 0; fIdx < trip.frequencies.length; fIdx += 1) {
      const freq = trip.frequencies[fIdx];
      if (!freq || freq.headwaySec <= 0) {
        continue;
      }

      const earliestDispatch = Math.max(freq.startSec, nowServiceSec - tripDuration);
      const latestDispatch = Math.min(freq.endSec, nowServiceSec);
      if (earliestDispatch > latestDispatch) {
        continue;
      }

      const kMin = Math.max(
        0,
        Math.ceil((earliestDispatch - freq.startSec) / freq.headwaySec),
      );
      const kMax = Math.floor((latestDispatch - freq.startSec) / freq.headwaySec);
      if (kMin > kMax) {
        continue;
      }

      const boundedMax = Math.min(kMax, kMin + MAX_VEHICLES_PER_FREQUENCY_WINDOW - 1);
      for (let k = kMin; k <= boundedMax; k += 1) {
        const dispatchSec = freq.startSec + k * freq.headwaySec;
        const elapsed = nowServiceSec - dispatchSec;
        if (elapsed < 0 || elapsed > tripDuration) {
          continue;
        }

        const ratio = interpolateStopTimeRatio(
          trip.stopTimes,
          templateOriginDep + elapsed,
        );
        if (ratio === null) {
          continue;
        }

        const pos = interpolateAlongPolyline(decoded, ratio);
        if (!pos || !isPointInBounds(pos.latitude, pos.longitude, params.bounds)) {
          continue;
        }

        const id = `fq-${trip.tripId}-${dispatchSec}${daySuffix}`;
        if (seenIds.has(id)) {
          continue;
        }
        seenIds.add(id);

        results.push({
          id,
          routeId: trip.routeGtfsId,
          mode: trip.mode,
          headsign: trip.headsign,
          latitude: pos.latitude,
          longitude: pos.longitude,
          bearing: pos.bearing,
          baseFareIdr: trip.baseFareIdr,
          freshness: 'schedule_estimate',
          updatedAtMs: params.nowMs,
          routeShortName: trip.routeShortName,
          routeLongName: trip.routeLongName,
          routeColor: trip.routeColor,
          tripId: trip.tripId,
        });
      }
    }
  }

  return results;
}

export class ScheduleEstimatorProvider implements TransitFeedProvider {
  readonly freshness = 'schedule_estimate' as const;
  private readonly polylineCache = new Map<number, DecodedPolyline>();

  constructor(private readonly db: TransitRepository) {}

  async getVehicles(params: TransitFeedQuery): Promise<readonly VehicleEstimate[]> {
    // shortcut: interpolasi jadwal & headway linear sepanjang polyline shapes, ganti saat adapter live tersedia.
    if (params.modes.length === 0) {
      return [];
    }
    const activeTrips = await this.db.getActiveTripsInBounds(params);
    return estimateVehiclesFromActiveTrips(activeTrips, params, this.polylineCache);
  }

  clearCache(): void {
    this.polylineCache.clear();
  }
}
