import type { SQLiteDatabase } from 'expo-sqlite';
import {
  estimateVehiclesFromActiveTrips,
  getJakartaServiceTime,
  type JakartaServiceTime,
} from '../feed/schedule-estimator';
import type { DecodedPolyline } from '../feed/polyline';
import { computeBoundingBox, haversineDistanceMeters } from '../routing/haversine';
import type {
  ActiveTripForEstimation,
  ActiveTripStopTime,
  AgencyRecord,
  DatasetStatus,
  DepartureEstimate,
  FrequencyRecord,
  ModeCountSummary,
  NearbyStopRecord,
  NearbyStopsQuery,
  NextDeparturesQuery,
  RouteRecord,
  RoutingNetworkSnapshot,
  RoutingSnapshotQuery,
  ShapeRecord,
  ShapesInBoundsQuery,
  StopRecord,
  StopTimeRecord,
  StopsInBoundsQuery,
  TransferRecord,
  TransferSource,
  TransitFeedQuery,
  TransitMode,
  TransitRepository,
  TripRecord,
  VehicleEstimate,
} from '../types/transit';

export { getJakartaServiceTime, type JakartaServiceTime };

export type SqliteParam = string | number | null;

export interface SqliteExecutor {
  getAllAsync<T>(sql: string, params?: readonly SqliteParam[]): Promise<T[]>;
  getFirstAsync<T>(sql: string, params?: readonly SqliteParam[]): Promise<T | null>;
  closeAsync(): Promise<void>;
}

const DEFAULT_NEARBY_RADIUS_M = 1500;
const DEFAULT_NEARBY_LIMIT = 10;
const DEFAULT_DEPARTURE_LIMIT = 8;
const DEFAULT_DEPARTURE_WINDOW_SEC = 7200;
const DEFAULT_SEARCH_LIMIT = 20;
const DEFAULT_STOPS_IN_BOUNDS_LIMIT = 500;
// Beberapa rute TransJakarta/Transjabodetabek memiliki durasi trip hingga ~6.9 jam (24.763 detik).
const FREQUENCY_TAIL_BUFFER_SEC = 25_200;
const SECONDS_PER_DAY = 86_400;
const SQLITE_IN_CHUNK_SIZE = 450;

const VALID_MODES = new Set<string>([
  'tj_brt',
  'tj_non_brt',
  'mikrotrans',
  'krl',
  'mrt',
  'lrt_jkt',
  'lrt_jbk',
]);

interface MetaRow {
  readonly key: string;
  readonly value: string;
}

interface AgencyRow {
  readonly id: number;
  readonly gtfs_id: string;
  readonly name: string;
  readonly url: string | null;
  readonly timezone: string;
  readonly license: string;
  readonly attribution_text: string;
}

interface RouteRow {
  readonly id: number;
  readonly gtfs_id: string;
  readonly agency_id: number;
  readonly mode: string;
  readonly short_name: string;
  readonly long_name: string;
  readonly color: string;
  readonly text_color: string;
  readonly base_fare_idr: number;
  readonly min_zoom: number;
}

interface StopRouteRow extends RouteRow {
  readonly stop_id: number;
}

interface StopRow {
  readonly id: number;
  readonly gtfs_id: string;
  readonly name: string;
  readonly lat: number;
  readonly lon: number;
  readonly location_type: number;
  readonly parent_station_id: number | null;
  readonly primary_mode: string;
  readonly is_boarding: number;
  readonly is_pass_through_only: number;
  readonly min_zoom: number;
}

interface ShapeRow {
  readonly id: number;
  readonly gtfs_id: string;
  readonly mode: string;
  readonly encoded_polyline: string;
  readonly total_dist_m: number;
  readonly min_lat: number;
  readonly max_lat: number;
  readonly min_lon: number;
  readonly max_lon: number;
  readonly min_zoom: number;
}

interface ShapeRouteMetaRow {
  readonly shape_id: number;
  readonly route_id: number;
  readonly short_name: string;
  readonly color: string;
}

interface TripRow {
  readonly id: number;
  readonly gtfs_id: string;
  readonly route_id: number;
  readonly service_id: number;
  readonly shape_id: number | null;
  readonly headsign: string;
  readonly direction_id: number;
  readonly start_sec: number;
  readonly end_sec: number;
  readonly is_frequency_based: number;
}

interface StopTimeRow {
  readonly trip_id: number;
  readonly stop_sequence: number;
  readonly stop_id: number;
  readonly arrival_sec: number;
  readonly departure_sec: number;
  readonly pickup_type: number;
  readonly drop_off_type: number;
  readonly shape_dist_ratio: number;
  readonly timepoint: number;
}

interface FrequencyRow {
  readonly id: number;
  readonly trip_id: number;
  readonly start_sec: number;
  readonly end_sec: number;
  readonly headway_sec: number;
  readonly exact_times: number;
}

interface TransferRow {
  readonly from_stop_id: number;
  readonly to_stop_id: number;
  readonly walk_dist_m: number;
  readonly walk_sec: number;
  readonly source: string;
}

interface TimetableDepartureRow {
  readonly stop_id: number;
  readonly trip_id: number;
  readonly route_id: number;
  readonly route_gtfs_id: string;
  readonly route_short_name: string;
  readonly route_long_name: string;
  readonly route_color: string;
  readonly mode: string;
  readonly headsign: string;
  readonly departure_sec: number;
  readonly base_fare_idr: number;
  readonly pickup_type: number;
  readonly drop_off_type: number;
}

interface FrequencyDepartureRow extends TimetableDepartureRow {
  readonly trip_origin_dep_sec: number;
  readonly freq_start_sec: number;
  readonly freq_end_sec: number;
  readonly headway_sec: number;
}

interface ActiveTripHeaderRow {
  readonly trip_id: number;
  readonly route_id: number;
  readonly route_gtfs_id: string;
  readonly route_short_name: string;
  readonly route_long_name: string;
  readonly route_color: string;
  readonly mode: string;
  readonly base_fare_idr: number;
  readonly headsign: string;
  readonly shape_id: number;
  readonly encoded_polyline: string;
  readonly total_dist_m: number;
  readonly start_sec: number;
  readonly end_sec: number;
  readonly is_frequency_based: number;
}

interface ActiveStopTimeRow {
  readonly trip_id: number;
  readonly stop_sequence: number;
  readonly stop_id: number;
  readonly arrival_sec: number;
  readonly departure_sec: number;
  readonly shape_dist_ratio: number;
}

interface ModeCountRow {
  readonly mode: string;
  readonly count: number;
}

function asTransitMode(raw: string): TransitMode {
  return VALID_MODES.has(raw) ? (raw as TransitMode) : 'tj_non_brt';
}

function placeholders(count: number): string {
  return new Array<string>(count).fill('?').join(',');
}

function escapeLikePattern(raw: string): string {
  return raw.replace(/[\\%_]/g, '\\$&');
}

function mapRouteRow(row: RouteRow): RouteRecord {
  return {
    id: row.id,
    gtfsId: row.gtfs_id,
    agencyId: row.agency_id,
    mode: asTransitMode(row.mode),
    shortName: row.short_name,
    longName: row.long_name,
    color: row.color,
    textColor: row.text_color,
    baseFareIdr: row.base_fare_idr,
    minZoom: row.min_zoom,
  };
}

function mapStopRow(row: StopRow): StopRecord {
  return {
    id: row.id,
    gtfsId: row.gtfs_id,
    name: row.name,
    lat: row.lat,
    lon: row.lon,
    locationType: row.location_type,
    parentStationId: row.parent_station_id,
    primaryMode: asTransitMode(row.primary_mode),
    isBoarding: row.is_boarding === 1,
    isPassThroughOnly: row.is_pass_through_only === 1,
    minZoom: row.min_zoom,
  };
}

function mapShapeRow(row: ShapeRow, meta?: ShapeRouteMetaRow): ShapeRecord {
  const base: ShapeRecord = {
    id: row.id,
    gtfsId: row.gtfs_id,
    mode: asTransitMode(row.mode),
    encodedPolyline: row.encoded_polyline,
    totalDistM: row.total_dist_m,
    minLat: row.min_lat,
    maxLat: row.max_lat,
    minLon: row.min_lon,
    maxLon: row.max_lon,
    minZoom: row.min_zoom,
  };
  if (!meta) {
    return base;
  }
  return {
    ...base,
    routeId: meta.route_id,
    routeShortName: meta.short_name,
    routeColor: meta.color,
  };
}

function mapTripRow(row: TripRow): TripRecord {
  return {
    id: row.id,
    gtfsId: row.gtfs_id,
    routeId: row.route_id,
    serviceId: row.service_id,
    shapeId: row.shape_id,
    headsign: row.headsign,
    directionId: row.direction_id,
    startSec: row.start_sec,
    endSec: row.end_sec,
    isFrequencyBased: row.is_frequency_based === 1,
  };
}

function mapStopTimeRow(row: StopTimeRow): StopTimeRecord {
  return {
    tripId: row.trip_id,
    stopSequence: row.stop_sequence,
    stopId: row.stop_id,
    arrivalSec: row.arrival_sec,
    departureSec: row.departure_sec,
    pickupType: row.pickup_type,
    dropOffType: row.drop_off_type,
    shapeDistRatio: row.shape_dist_ratio,
    timepoint: row.timepoint,
  };
}

function mapFrequencyRow(row: FrequencyRow): FrequencyRecord {
  return {
    id: row.id,
    tripId: row.trip_id,
    startSec: row.start_sec,
    endSec: row.end_sec,
    headwaySec: row.headway_sec,
    exactTimes: row.exact_times,
  };
}

function mapTransferRow(row: TransferRow): TransferRecord {
  const source: TransferSource = row.source === 'gtfs' ? 'gtfs' : 'spatial';
  return {
    fromStopId: row.from_stop_id,
    toStopId: row.to_stop_id,
    walkDistM: row.walk_dist_m,
    walkSec: row.walk_sec,
    source,
  };
}

function chunkNumbers(values: readonly number[], size: number): number[][] {
  const chunks: number[][] = [];
  for (let i = 0; i < values.length; i += size) {
    chunks.push(values.slice(i, i + size));
  }
  return chunks;
}

export class SqliteTransitRepository implements TransitRepository {
  private readonly polylineCache = new Map<number, DecodedPolyline>();
  private cachedMeta: Readonly<Record<string, string>> | null = null;
  private cachedShapeRouteMeta: Map<number, ShapeRouteMetaRow> | null = null;
  private cachedSnapshotKey: string | null = null;
  private cachedSnapshot: RoutingNetworkSnapshot | null = null;

  constructor(private readonly db: SqliteExecutor) {}

  async getMeta(): Promise<Readonly<Record<string, string>>> {
    if (this.cachedMeta) {
      return this.cachedMeta;
    }
    const rows = await this.db.getAllAsync<MetaRow>('SELECT key, value FROM meta');
    const result: Record<string, string> = {};
    for (let i = 0; i < rows.length; i += 1) {
      const row = rows[i];
      if (row) {
        result[row.key] = row.value;
      }
    }
    this.cachedMeta = result;
    return result;
  }

  async getAgencies(): Promise<readonly AgencyRecord[]> {
    const rows = await this.db.getAllAsync<AgencyRow>(
      'SELECT id, gtfs_id, name, url, timezone, license, attribution_text FROM agencies ORDER BY id ASC',
    );
    return rows.map((row) => ({
      id: row.id,
      gtfsId: row.gtfs_id,
      name: row.name,
      url: row.url,
      timezone: row.timezone,
      license: row.license,
      attributionText: row.attribution_text,
    }));
  }

  async getRoutes(modes?: readonly TransitMode[]): Promise<readonly RouteRecord[]> {
    if (modes && modes.length === 0) {
      return [];
    }
    const sql = modes
      ? `SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
         FROM routes
         WHERE mode IN (${placeholders(modes.length)})
         ORDER BY mode ASC, short_name ASC`
      : `SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
         FROM routes
         ORDER BY mode ASC, short_name ASC`;
    const rows = await this.db.getAllAsync<RouteRow>(sql, modes ? [...modes] : []);
    return rows.map(mapRouteRow);
  }

  async getRouteById(routeId: number): Promise<RouteRecord | null> {
    const row = await this.db.getFirstAsync<RouteRow>(
      `SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
       FROM routes
       WHERE id = ?`,
      [routeId],
    );
    return row ? mapRouteRow(row) : null;
  }

  async getStopById(stopId: number): Promise<StopRecord | null> {
    const row = await this.db.getFirstAsync<StopRow>(
      `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
              primary_mode, is_boarding, is_pass_through_only, min_zoom
       FROM stops
       WHERE id = ?`,
      [stopId],
    );
    return row ? mapStopRow(row) : null;
  }

  async getNearbyStops(params: NearbyStopsQuery): Promise<readonly NearbyStopRecord[]> {
    if (params.modes && params.modes.length === 0) {
      return [];
    }

    const radiusMeters = Math.max(50, params.radiusMeters ?? DEFAULT_NEARBY_RADIUS_M);
    const limit = Math.max(1, params.limit ?? DEFAULT_NEARBY_LIMIT);
    const includePassThrough = params.includePassThrough ?? true;
    const nowMs = params.nowMs ?? Date.now();

    const bbox = computeBoundingBox(params.latitude, params.longitude, radiusMeters);
    const sqlParams: SqliteParam[] = [bbox.south, bbox.north, bbox.west, bbox.east];
    let filterSql = '';
    if (!includePassThrough) {
      filterSql += ' AND is_pass_through_only = 0';
    }

    const rows = await this.db.getAllAsync<StopRow>(
      `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
              primary_mode, is_boarding, is_pass_through_only, min_zoom
       FROM stops
       WHERE is_boarding = 1
         AND lat BETWEEN ? AND ?
         AND lon BETWEEN ? AND ?${filterSql}`,
      sqlParams,
    );

    const candidates: Array<{ stop: StopRecord; distanceMeters: number }> = [];
    for (let i = 0; i < rows.length; i += 1) {
      const row = rows[i];
      if (!row) {
        continue;
      }
      const dist = haversineDistanceMeters(
        params.latitude,
        params.longitude,
        row.lat,
        row.lon,
      );
      if (dist <= radiusMeters) {
        candidates.push({ stop: mapStopRow(row), distanceMeters: dist });
      }
    }

    if (candidates.length === 0) {
      return [];
    }

    candidates.sort((a, b) => a.distanceMeters - b.distanceMeters);

    const modeSet = params.modes ? new Set<TransitMode>(params.modes) : null;
    const filtered: Array<{
      stop: StopRecord;
      distanceMeters: number;
      routes: RouteRecord[];
    }> = [];

    if (!modeSet) {
      const topSlice = candidates.slice(0, limit);
      const routesByStop = await this.fetchRoutesForStops(topSlice.map((c) => c.stop.id));
      for (let i = 0; i < topSlice.length; i += 1) {
        const item = topSlice[i];
        if (!item) {
          continue;
        }
        filtered.push({
          stop: item.stop,
          distanceMeters: item.distanceMeters,
          routes: routesByStop.get(item.stop.id) ?? [],
        });
      }
    } else {
      // Proses kandidat secara bertahap per batch sampai limit terpenuhi atau seluruh kandidat dalam radius habis.
      const batchSize = Math.max(40, limit * 4);
      for (
        let offset = 0;
        offset < candidates.length && filtered.length < limit;
        offset += batchSize
      ) {
        const batch = candidates.slice(offset, offset + batchSize);
        const routesByStop = await this.fetchRoutesForStops(batch.map((c) => c.stop.id));
        for (let i = 0; i < batch.length && filtered.length < limit; i += 1) {
          const item = batch[i];
          if (!item) {
            continue;
          }
          const stopRoutes = routesByStop.get(item.stop.id) ?? [];
          const matchingRoutes = stopRoutes.filter((route) => modeSet.has(route.mode));
          if (matchingRoutes.length === 0 && !modeSet.has(item.stop.primaryMode)) {
            continue;
          }
          filtered.push({
            stop: item.stop,
            distanceMeters: item.distanceMeters,
            routes: matchingRoutes,
          });
        }
      }
    }

    if (filtered.length === 0) {
      return [];
    }

    const selectedStopIds = filtered.map((item) => item.stop.id);
    const departuresByStop = await this.fetchNextDeparturesForStops(
      selectedStopIds,
      nowMs,
      DEFAULT_DEPARTURE_LIMIT,
      DEFAULT_DEPARTURE_WINDOW_SEC,
    );

    return filtered.map((item) => {
      const allDeps = departuresByStop.get(item.stop.id) ?? [];
      const modeFilteredDeps = modeSet
        ? allDeps.filter((dep) => modeSet.has(dep.mode))
        : allDeps;
      return {
        ...item.stop,
        distanceMeters: Math.round(item.distanceMeters),
        routes: item.routes,
        // Halte hanya melintas tidak pernah menyarankan keberangkatan naik.
        nextDepartures: item.stop.isPassThroughOnly ? [] : modeFilteredDeps,
      };
    });
  }

  async searchStops(query: string, limit = DEFAULT_SEARCH_LIMIT): Promise<readonly StopRecord[]> {
    const trimmed = query.trim();
    if (trimmed.length === 0) {
      return [];
    }

    const safeLimit = Math.max(1, limit);
    const escaped = escapeLikePattern(trimmed);
    const prefixPattern = `${escaped}%`;
    const containsPattern = `%${escaped}%`;

    const prefixRows = await this.db.getAllAsync<StopRow>(
      `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
              primary_mode, is_boarding, is_pass_through_only, min_zoom
       FROM stops
       WHERE is_boarding = 1
         AND name LIKE ? ESCAPE '\\' COLLATE NOCASE
       ORDER BY is_pass_through_only ASC, min_zoom ASC, name COLLATE NOCASE ASC
       LIMIT ?`,
      [prefixPattern, safeLimit],
    );

    if (prefixRows.length >= safeLimit) {
      return prefixRows.map(mapStopRow);
    }

    const seenIds = new Set<number>();
    const results: StopRecord[] = [];
    for (let i = 0; i < prefixRows.length; i += 1) {
      const row = prefixRows[i];
      if (row) {
        seenIds.add(row.id);
        results.push(mapStopRow(row));
      }
    }

    const containsRows = await this.db.getAllAsync<StopRow>(
      `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
              primary_mode, is_boarding, is_pass_through_only, min_zoom
       FROM stops
       WHERE is_boarding = 1
         AND name LIKE ? ESCAPE '\\' COLLATE NOCASE
       ORDER BY is_pass_through_only ASC, min_zoom ASC, name COLLATE NOCASE ASC
       LIMIT ?`,
      [containsPattern, safeLimit * 2],
    );

    for (let i = 0; i < containsRows.length && results.length < safeLimit; i += 1) {
      const row = containsRows[i];
      if (row && !seenIds.has(row.id)) {
        seenIds.add(row.id);
        results.push(mapStopRow(row));
      }
    }

    return results;
  }

  async getStopsInBounds(params: StopsInBoundsQuery): Promise<readonly StopRecord[]> {
    if (params.modes.length === 0 || params.zoom < 12) {
      return [];
    }

    const maxMinZoom = Math.floor(params.zoom);
    const limit = Math.max(1, params.limit ?? DEFAULT_STOPS_IN_BOUNDS_LIMIT);
    const sqlParams: SqliteParam[] = [
      params.bounds.south,
      params.bounds.north,
      params.bounds.west,
      params.bounds.east,
      maxMinZoom,
      ...params.modes,
      limit,
    ];

    const rows = await this.db.getAllAsync<StopRow>(
      `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
              primary_mode, is_boarding, is_pass_through_only, min_zoom
       FROM stops
       WHERE is_boarding = 1
         AND lat BETWEEN ? AND ?
         AND lon BETWEEN ? AND ?
         AND min_zoom <= ?
         AND primary_mode IN (${placeholders(params.modes.length)})
       ORDER BY min_zoom ASC, id ASC
       LIMIT ?`,
      sqlParams,
    );

    return rows.map(mapStopRow);
  }

  async getShapesInBounds(params: ShapesInBoundsQuery): Promise<readonly ShapeRecord[]> {
    if (params.modes.length === 0) {
      return [];
    }

    // Sesuai PRD: zoom < 14 hanya jalur rel & TJ BRT (min_zoom = 12); zoom >= 14 tambah Mikrotrans & Non-BRT.
    const maxMinZoom = params.zoom >= 14 ? 14 : 12;
    const rows = await this.db.getAllAsync<ShapeRow>(
      `SELECT id, gtfs_id, mode, encoded_polyline, total_dist_m,
              min_lat, max_lat, min_lon, max_lon, min_zoom
       FROM shapes
       WHERE mode IN (${placeholders(params.modes.length)})
         AND min_lat <= ?
         AND max_lat >= ?
         AND min_lon <= ?
         AND max_lon >= ?
         AND min_zoom <= ?
       ORDER BY min_zoom ASC, id ASC`,
      [
        ...params.modes,
        params.bounds.north,
        params.bounds.south,
        params.bounds.east,
        params.bounds.west,
        maxMinZoom,
      ],
    );

    if (rows.length === 0) {
      return [];
    }

    // Ambil metadata warna & nama rute representatif (di-cache per koneksi agar pan/zoom tidak scan ulang trips).
    const metaByShapeId = await this.getShapeRouteMetaMap();
    return rows.map((row) => mapShapeRow(row, metaByShapeId.get(row.id)));
  }

  private async getShapeRouteMetaMap(): Promise<Map<number, ShapeRouteMetaRow>> {
    if (this.cachedShapeRouteMeta) {
      return this.cachedShapeRouteMeta;
    }
    const metaRows = await this.db.getAllAsync<ShapeRouteMetaRow>(
      `SELECT t.shape_id, r.id AS route_id, r.short_name, r.color
       FROM trips t
       JOIN routes r ON r.id = t.route_id
       WHERE t.shape_id IS NOT NULL
       GROUP BY t.shape_id`,
    );
    const map = new Map<number, ShapeRouteMetaRow>();
    for (let i = 0; i < metaRows.length; i += 1) {
      const meta = metaRows[i];
      if (meta && !map.has(meta.shape_id)) {
        map.set(meta.shape_id, meta);
      }
    }
    this.cachedShapeRouteMeta = map;
    return map;
  }

  async getShapeById(shapeId: number): Promise<ShapeRecord | null> {
    const row = await this.db.getFirstAsync<ShapeRow>(
      `SELECT id, gtfs_id, mode, encoded_polyline, total_dist_m,
              min_lat, max_lat, min_lon, max_lon, min_zoom
       FROM shapes
       WHERE id = ?`,
      [shapeId],
    );
    return row ? mapShapeRow(row) : null;
  }

  async getNextDeparturesForStop(
    params: NextDeparturesQuery,
  ): Promise<readonly DepartureEstimate[]> {
    const limit = Math.max(1, params.limit ?? DEFAULT_DEPARTURE_LIMIT);
    const windowSec = Math.max(60, params.windowSec ?? DEFAULT_DEPARTURE_WINDOW_SEC);
    const map = await this.fetchNextDeparturesForStops(
      [params.stopId],
      params.nowMs,
      limit,
      windowSec,
    );
    return map.get(params.stopId) ?? [];
  }

  async getActiveServiceIds(
    dateYyyymmdd: number,
    weekdayBit: number,
  ): Promise<readonly number[]> {
    const rows = await this.db.getAllAsync<{ readonly id: number }>(
      `SELECT id
       FROM calendar
       WHERE start_date <= ?
         AND end_date >= ?
         AND (weekday_mask & ?) != 0`,
      [dateYyyymmdd, dateYyyymmdd, weekdayBit],
    );
    return rows.map((row) => row.id);
  }

  async getTransfersFromStops(
    stopIds: readonly number[],
  ): Promise<readonly TransferRecord[]> {
    if (stopIds.length === 0) {
      return [];
    }
    const results: TransferRecord[] = [];
    const chunks = chunkNumbers(stopIds, SQLITE_IN_CHUNK_SIZE);
    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<TransferRow>(
        `SELECT from_stop_id, to_stop_id, walk_dist_m, walk_sec, source
         FROM transfers
         WHERE from_stop_id IN (${placeholders(chunk.length)})`,
        chunk,
      );
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (row) {
          results.push(mapTransferRow(row));
        }
      }
    }
    return results;
  }

  async getActiveTripsInBounds(
    params: TransitFeedQuery,
  ): Promise<readonly ActiveTripForEstimation[]> {
    if (params.modes.length === 0) {
      return [];
    }

    const jst = getJakartaServiceTime(params.nowMs);
    const [todayServiceIds, prevServiceIds] = await Promise.all([
      this.getActiveServiceIds(jst.dateYyyymmdd, jst.weekdayBit),
      this.getActiveServiceIds(jst.prevDateYyyymmdd, jst.prevWeekdayBit),
    ]);

    const headers: Array<{ row: ActiveTripHeaderRow; serviceDayOffset: 0 | -1 }> = [];

    if (todayServiceIds.length > 0) {
      const todayRows = await this.queryActiveTripHeaders(
        todayServiceIds,
        jst.secondsSinceMidnight,
        params,
        false,
      );
      for (let i = 0; i < todayRows.length; i += 1) {
        const row = todayRows[i];
        if (row) {
          headers.push({ row, serviceDayOffset: 0 });
        }
      }
    }

    if (prevServiceIds.length > 0) {
      const prevRows = await this.queryActiveTripHeaders(
        prevServiceIds,
        jst.prevServiceSeconds,
        params,
        true,
      );
      for (let i = 0; i < prevRows.length; i += 1) {
        const row = prevRows[i];
        if (row) {
          headers.push({ row, serviceDayOffset: -1 });
        }
      }
    }

    if (headers.length === 0) {
      return [];
    }

    const uniqueTripIdSet = new Set<number>();
    const freqTripIdSet = new Set<number>();
    for (let i = 0; i < headers.length; i += 1) {
      const item = headers[i];
      if (!item) {
        continue;
      }
      uniqueTripIdSet.add(item.row.trip_id);
      if (item.row.is_frequency_based === 1) {
        freqTripIdSet.add(item.row.trip_id);
      }
    }

    const uniqueTripIds = Array.from(uniqueTripIdSet);
    const freqTripIds = Array.from(freqTripIdSet);

    const [stopTimesByTrip, frequenciesByTrip] = await Promise.all([
      this.fetchActiveStopTimesByTripIds(uniqueTripIds),
      this.fetchFrequenciesByTripIds(freqTripIds),
    ]);

    const results: ActiveTripForEstimation[] = [];
    for (let i = 0; i < headers.length; i += 1) {
      const item = headers[i];
      if (!item) {
        continue;
      }
      const row = item.row;
      const stopTimes = stopTimesByTrip.get(row.trip_id) ?? [];
      if (stopTimes.length < 2) {
        continue;
      }
      results.push({
        tripId: row.trip_id,
        routeId: row.route_id,
        routeGtfsId: row.route_gtfs_id,
        routeShortName: row.route_short_name,
        routeLongName: row.route_long_name,
        routeColor: row.route_color,
        mode: asTransitMode(row.mode),
        baseFareIdr: row.base_fare_idr,
        headsign: row.headsign,
        shapeId: row.shape_id,
        encodedPolyline: row.encoded_polyline,
        totalDistM: row.total_dist_m,
        startSec: row.start_sec,
        endSec: row.end_sec,
        isFrequencyBased: row.is_frequency_based === 1,
        serviceDayOffset: item.serviceDayOffset,
        frequencies:
          row.is_frequency_based === 1
            ? (frequenciesByTrip.get(row.trip_id) ?? [])
            : [],
        stopTimes,
      });
    }

    return results;
  }

  async estimateVehiclesInBounds(
    params: TransitFeedQuery,
  ): Promise<readonly VehicleEstimate[]> {
    const activeTrips = await this.getActiveTripsInBounds(params);
    return estimateVehiclesFromActiveTrips(activeTrips, params, this.polylineCache);
  }

  async getRoutingSnapshotForDate(
    params: RoutingSnapshotQuery,
  ): Promise<RoutingNetworkSnapshot> {
    if (params.modes && params.modes.length === 0) {
      return {
        stops: [],
        routes: [],
        trips: [],
        stopTimes: [],
        frequencies: [],
        transfers: [],
        shapes: [],
      };
    }

    const modesKey = params.modes ? [...params.modes].sort().join(',') : 'all';
    const cacheKey = `${params.dateYyyymmdd}:${params.weekdayBit}:${params.prevDateYyyymmdd}:${params.prevWeekdayBit}:${modesKey}`;
    if (this.cachedSnapshotKey === cacheKey && this.cachedSnapshot) {
      return this.cachedSnapshot;
    }

    const [todayServiceIds, prevServiceIds, stopRows, routeRows, transferRows] =
      await Promise.all([
        this.getActiveServiceIds(params.dateYyyymmdd, params.weekdayBit),
        this.getActiveServiceIds(params.prevDateYyyymmdd, params.prevWeekdayBit),
        this.db.getAllAsync<StopRow>(
          `SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                  primary_mode, is_boarding, is_pass_through_only, min_zoom
           FROM stops
           WHERE is_boarding = 1`,
        ),
        params.modes
          ? this.db.getAllAsync<RouteRow>(
              `SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes
               WHERE mode IN (${placeholders(params.modes.length)})`,
              [...params.modes],
            )
          : this.db.getAllAsync<RouteRow>(
              `SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes`,
            ),
        this.db.getAllAsync<TransferRow>(
          'SELECT from_stop_id, to_stop_id, walk_dist_m, walk_sec, source FROM transfers',
        ),
      ]);

    const routes = routeRows.map(mapRouteRow);
    const allowedRouteIds = new Set<number>(routes.map((r) => r.id));

    const todayTripsRaw =
      todayServiceIds.length > 0
        ? await this.queryTripsByServices(todayServiceIds, false)
        : [];
    const prevOvernightTripsRaw =
      prevServiceIds.length > 0
        ? await this.queryTripsByServices(prevServiceIds, true)
        : [];

    const todayTrips = todayTripsRaw.filter((t) => allowedRouteIds.has(t.route_id));
    const prevOvernightTrips = prevOvernightTripsRaw.filter((t) =>
      allowedRouteIds.has(t.route_id),
    );

    const allSourceTripIds = Array.from(
      new Set<number>([
        ...todayTrips.map((t) => t.id),
        ...prevOvernightTrips.map((t) => t.id),
      ]),
    );

    const freqSourceTripIds = Array.from(
      new Set<number>([
        ...todayTrips.filter((t) => t.is_frequency_based === 1).map((t) => t.id),
        ...prevOvernightTrips.filter((t) => t.is_frequency_based === 1).map((t) => t.id),
      ]),
    );

    const shapeIds = Array.from(
      new Set<number>(
        [...todayTrips, ...prevOvernightTrips]
          .map((t) => t.shape_id)
          .filter((id): id is number => id !== null),
      ),
    );

    const [stopTimeMap, freqMap, shapes] = await Promise.all([
      this.fetchFullStopTimesByTripIds(allSourceTripIds),
      this.fetchFrequenciesByTripIds(freqSourceTripIds),
      this.fetchShapePolylinesByIds(shapeIds),
    ]);

    const trips: TripRecord[] = [];
    const stopTimes: StopTimeRecord[] = [];
    const frequencies: FrequencyRecord[] = [];

    for (let i = 0; i < todayTrips.length; i += 1) {
      const row = todayTrips[i];
      if (!row) {
        continue;
      }
      trips.push(mapTripRow(row));
      const sts = stopTimeMap.get(row.id);
      if (sts) {
        for (let j = 0; j < sts.length; j += 1) {
          const st = sts[j];
          if (st) {
            stopTimes.push(st);
          }
        }
      }
      if (row.is_frequency_based === 1) {
        const freqs = freqMap.get(row.id);
        if (freqs) {
          for (let j = 0; j < freqs.length; j += 1) {
            const fq = freqs[j];
            if (fq) {
              frequencies.push(fq);
            }
          }
        }
      }
    }

    // Geser trip lintas tengah malam dari hari sebelumnya sebesar -86400 detik agar cocok dengan jam dini hari (00:xx-02:xx).
    for (let i = 0; i < prevOvernightTrips.length; i += 1) {
      const row = prevOvernightTrips[i];
      if (!row) {
        continue;
      }
      const shiftedTripId = -row.id;
      trips.push({
        ...mapTripRow(row),
        id: shiftedTripId,
        startSec: row.start_sec - SECONDS_PER_DAY,
        endSec: row.end_sec - SECONDS_PER_DAY,
      });

      const sts = stopTimeMap.get(row.id);
      if (sts) {
        for (let j = 0; j < sts.length; j += 1) {
          const st = sts[j];
          if (st) {
            stopTimes.push({
              ...st,
              tripId: shiftedTripId,
              arrivalSec: st.arrivalSec - SECONDS_PER_DAY,
              departureSec: st.departureSec - SECONDS_PER_DAY,
            });
          }
        }
      }

      if (row.is_frequency_based === 1) {
        const freqs = freqMap.get(row.id);
        if (freqs) {
          for (let j = 0; j < freqs.length; j += 1) {
            const fq = freqs[j];
            if (fq) {
              frequencies.push({
                ...fq,
                id: -fq.id,
                tripId: shiftedTripId,
                startSec: fq.startSec - SECONDS_PER_DAY,
                endSec: fq.endSec - SECONDS_PER_DAY,
              });
            }
          }
        }
      }
    }

    const snapshot: RoutingNetworkSnapshot = {
      stops: stopRows.map(mapStopRow),
      routes,
      trips,
      stopTimes,
      frequencies,
      transfers: transferRows.map(mapTransferRow),
      shapes,
    };

    this.cachedSnapshotKey = cacheKey;
    this.cachedSnapshot = snapshot;
    return snapshot;
  }

  async getCountsByMode(): Promise<Partial<Readonly<Record<TransitMode, ModeCountSummary>>>> {
    const [routeCounts, stopCounts] = await Promise.all([
      this.db.getAllAsync<ModeCountRow>(
        'SELECT mode, COUNT(*) AS count FROM routes GROUP BY mode',
      ),
      this.db.getAllAsync<ModeCountRow>(
        'SELECT primary_mode AS mode, COUNT(*) AS count FROM stops WHERE is_boarding = 1 GROUP BY primary_mode',
      ),
    ]);

    const result: Partial<Record<TransitMode, ModeCountSummary>> = {};
    const routeMap = new Map<TransitMode, number>();
    const stopMap = new Map<TransitMode, number>();

    for (let i = 0; i < routeCounts.length; i += 1) {
      const row = routeCounts[i];
      if (row && VALID_MODES.has(row.mode)) {
        routeMap.set(row.mode as TransitMode, row.count);
      }
    }
    for (let i = 0; i < stopCounts.length; i += 1) {
      const row = stopCounts[i];
      if (row && VALID_MODES.has(row.mode)) {
        stopMap.set(row.mode as TransitMode, row.count);
      }
    }

    for (const mode of VALID_MODES) {
      const typed = mode as TransitMode;
      const routes = routeMap.get(typed) ?? 0;
      const stops = stopMap.get(typed) ?? 0;
      if (routes > 0 || stops > 0) {
        result[typed] = { routes, boarding_stops: stops };
      }
    }

    return result;
  }

  async close(): Promise<void> {
    this.cachedMeta = null;
    this.cachedShapeRouteMeta = null;
    this.cachedSnapshotKey = null;
    this.cachedSnapshot = null;
    this.polylineCache.clear();
    await this.db.closeAsync();
  }

  private async fetchRoutesForStops(
    stopIds: readonly number[],
  ): Promise<Map<number, RouteRecord[]>> {
    const map = new Map<number, RouteRecord[]>();
    if (stopIds.length === 0) {
      return map;
    }

    const seenPerStop = new Map<number, Set<number>>();
    const chunks = chunkNumbers(stopIds, SQLITE_IN_CHUNK_SIZE);

    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<StopRouteRow>(
        `SELECT DISTINCT st.stop_id, r.id, r.gtfs_id, r.agency_id, r.mode,
                r.short_name, r.long_name, r.color, r.text_color, r.base_fare_idr, r.min_zoom
         FROM stop_times st
         JOIN trips t ON t.id = st.trip_id
         JOIN routes r ON r.id = t.route_id
         WHERE st.stop_id IN (${placeholders(chunk.length)})
         ORDER BY r.mode ASC, r.short_name ASC`,
        chunk,
      );

      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (!row) {
          continue;
        }
        let seen = seenPerStop.get(row.stop_id);
        if (!seen) {
          seen = new Set<number>();
          seenPerStop.set(row.stop_id, seen);
        }
        if (seen.has(row.id)) {
          continue;
        }
        seen.add(row.id);

        let list = map.get(row.stop_id);
        if (!list) {
          list = [];
          map.set(row.stop_id, list);
        }
        list.push(mapRouteRow(row));
      }
    }

    return map;
  }

  private async fetchNextDeparturesForStops(
    stopIds: readonly number[],
    nowMs: number,
    limitPerStop: number,
    windowSec: number,
  ): Promise<Map<number, DepartureEstimate[]>> {
    const resultMap = new Map<number, DepartureEstimate[]>();
    if (stopIds.length === 0) {
      return resultMap;
    }

    const jst = getJakartaServiceTime(nowMs);
    const [todayServiceIds, prevServiceIds] = await Promise.all([
      this.getActiveServiceIds(jst.dateYyyymmdd, jst.weekdayBit),
      this.getActiveServiceIds(jst.prevDateYyyymmdd, jst.prevWeekdayBit),
    ]);

    const perStopCandidates = new Map<
      number,
      Array<{ waitSec: number; estimate: DepartureEstimate }>
    >();

    const pushCandidate = (
      stopId: number,
      waitSec: number,
      estimate: DepartureEstimate,
    ): void => {
      let list = perStopCandidates.get(stopId);
      if (!list) {
        list = [];
        perStopCandidates.set(stopId, list);
      }
      list.push({ waitSec, estimate });
    };

    const collectWindow = async (
      serviceIds: readonly number[],
      nowServiceSec: number,
      overnightOnly: boolean,
    ): Promise<void> => {
      if (serviceIds.length === 0) {
        return;
      }

      const maxDepSec = nowServiceSec + windowSec;
      const stopChunks = chunkNumbers(stopIds, SQLITE_IN_CHUNK_SIZE);

      for (let c = 0; c < stopChunks.length; c += 1) {
        const chunk = stopChunks[c];
        if (!chunk || chunk.length === 0) {
          continue;
        }

        // 1. Trip berbasis timetable (KRL, MRT, LRT). Wajib pickup_type != 1.
        const ttRows = await this.db.getAllAsync<TimetableDepartureRow>(
          `SELECT st.stop_id, st.trip_id, r.id AS route_id, r.gtfs_id AS route_gtfs_id,
                  r.short_name AS route_short_name, r.long_name AS route_long_name,
                  r.color AS route_color, r.mode, t.headsign, st.departure_sec,
                  r.base_fare_idr, st.pickup_type, st.drop_off_type
           FROM stop_times st
           JOIN trips t ON t.id = st.trip_id
           JOIN routes r ON r.id = t.route_id
           WHERE st.stop_id IN (${placeholders(chunk.length)})
             AND st.departure_sec BETWEEN ? AND ?
             AND st.pickup_type != 1
             AND t.is_frequency_based = 0
             AND t.service_id IN (${placeholders(serviceIds.length)})
           ORDER BY st.departure_sec ASC`,
          [...chunk, nowServiceSec, maxDepSec, ...serviceIds],
        );

        for (let i = 0; i < ttRows.length; i += 1) {
          const row = ttRows[i];
          if (!row) {
            continue;
          }
          const waitSec = row.departure_sec - nowServiceSec;
          if (waitSec < 0 || waitSec > windowSec) {
            continue;
          }
          pushCandidate(row.stop_id, waitSec, {
            tripId: row.trip_id,
            routeId: row.route_id,
            routeGtfsId: row.route_gtfs_id,
            routeShortName: row.route_short_name,
            routeLongName: row.route_long_name,
            routeColor: row.route_color,
            mode: asTransitMode(row.mode),
            headsign: row.headsign,
            departureSec: row.departure_sec,
            etaMinutes: waitSec <= 0 ? 0 : Math.ceil(waitSec / 60),
            baseFareIdr: row.base_fare_idr,
            pickupType: row.pickup_type,
            dropOffType: row.drop_off_type,
            isFrequencyBased: false,
            headwaySec: null,
            freshness: 'schedule_estimate',
          });
        }

        // 2. Trip berbasis frekuensi (TransJakarta & Mikrotrans). Wajib pickup_type != 1.
        const overnightClause = overnightOnly
          ? ` AND (f.end_sec + ${FREQUENCY_TAIL_BUFFER_SEC}) >= ${SECONDS_PER_DAY}`
          : '';
        const fqRows = await this.db.getAllAsync<FrequencyDepartureRow>(
          `SELECT st.stop_id, st.trip_id, r.id AS route_id, r.gtfs_id AS route_gtfs_id,
                  r.short_name AS route_short_name, r.long_name AS route_long_name,
                  r.color AS route_color, r.mode, t.headsign, st.departure_sec,
                  r.base_fare_idr, st.pickup_type, st.drop_off_type,
                  (SELECT st0.departure_sec FROM stop_times st0 WHERE st0.trip_id = t.id ORDER BY st0.stop_sequence ASC LIMIT 1) AS trip_origin_dep_sec,
                  f.start_sec AS freq_start_sec,
                  f.end_sec AS freq_end_sec,
                  f.headway_sec
           FROM stop_times st
           JOIN trips t ON t.id = st.trip_id
           JOIN routes r ON r.id = t.route_id
           JOIN frequencies f ON f.trip_id = t.id
           WHERE st.stop_id IN (${placeholders(chunk.length)})
             AND st.pickup_type != 1
             AND t.is_frequency_based = 1
             AND t.service_id IN (${placeholders(serviceIds.length)})${overnightClause}`,
          [...chunk, ...serviceIds],
        );

        for (let i = 0; i < fqRows.length; i += 1) {
          const row = fqRows[i];
          if (!row || row.headway_sec <= 0) {
            continue;
          }
          const offsetSec = Math.max(0, row.departure_sec - row.trip_origin_dep_sec);
          const minDispatch = nowServiceSec - offsetSec;
          const dispatchSec =
            minDispatch <= row.freq_start_sec
              ? row.freq_start_sec
              : row.freq_start_sec +
                Math.ceil((minDispatch - row.freq_start_sec) / row.headway_sec) *
                  row.headway_sec;

          if (dispatchSec > row.freq_end_sec) {
            continue;
          }

          const stopDepSec = dispatchSec + offsetSec;
          const waitSec = stopDepSec - nowServiceSec;
          if (waitSec < 0 || waitSec > windowSec) {
            continue;
          }

          pushCandidate(row.stop_id, waitSec, {
            tripId: row.trip_id,
            routeId: row.route_id,
            routeGtfsId: row.route_gtfs_id,
            routeShortName: row.route_short_name,
            routeLongName: row.route_long_name,
            routeColor: row.route_color,
            mode: asTransitMode(row.mode),
            headsign: row.headsign,
            departureSec: stopDepSec,
            etaMinutes: waitSec <= 0 ? 0 : Math.ceil(waitSec / 60),
            baseFareIdr: row.base_fare_idr,
            pickupType: row.pickup_type,
            dropOffType: row.drop_off_type,
            isFrequencyBased: true,
            headwaySec: row.headway_sec,
            freshness: 'schedule_estimate',
          });
        }
      }
    };

    await collectWindow(todayServiceIds, jst.secondsSinceMidnight, false);
    await collectWindow(prevServiceIds, jst.prevServiceSeconds, true);

    for (const [stopId, candidates] of perStopCandidates.entries()) {
      candidates.sort((a, b) => a.waitSec - b.waitSec);
      const deduped: DepartureEstimate[] = [];
      const seenKeys = new Set<string>();

      for (let i = 0; i < candidates.length && deduped.length < limitPerStop; i += 1) {
        const item = candidates[i];
        if (!item) {
          continue;
        }
        const key = `${item.estimate.routeId}|${item.estimate.headsign}|${item.estimate.departureSec}`;
        if (seenKeys.has(key)) {
          continue;
        }
        seenKeys.add(key);
        deduped.push(item.estimate);
      }

      resultMap.set(stopId, deduped);
    }

    return resultMap;
  }

  private async queryActiveTripHeaders(
    serviceIds: readonly number[],
    serviceSec: number,
    params: TransitFeedQuery,
    overnightOnly: boolean,
  ): Promise<ActiveTripHeaderRow[]> {
    const overnightClause = overnightOnly
      ? ` AND (t.end_sec >= ${SECONDS_PER_DAY} OR (t.is_frequency_based = 1 AND t.end_sec + ${FREQUENCY_TAIL_BUFFER_SEC} >= ${SECONDS_PER_DAY}))`
      : '';

    return this.db.getAllAsync<ActiveTripHeaderRow>(
      `SELECT t.id AS trip_id,
              r.id AS route_id,
              r.gtfs_id AS route_gtfs_id,
              r.short_name AS route_short_name,
              r.long_name AS route_long_name,
              r.color AS route_color,
              r.mode,
              r.base_fare_idr,
              t.headsign,
              s.id AS shape_id,
              s.encoded_polyline,
              s.total_dist_m,
              t.start_sec,
              t.end_sec,
              t.is_frequency_based
       FROM trips t
       JOIN routes r ON r.id = t.route_id
       JOIN shapes s ON s.id = t.shape_id
       WHERE t.service_id IN (${placeholders(serviceIds.length)})
         AND t.start_sec <= ?
         AND t.end_sec >= ?
         AND (t.is_frequency_based = 1 OR t.end_sec >= ?)
         AND r.mode IN (${placeholders(params.modes.length)})
         AND s.min_lat <= ?
         AND s.max_lat >= ?
         AND s.min_lon <= ?
         AND s.max_lon >= ?${overnightClause}`,
      [
        ...serviceIds,
        serviceSec,
        serviceSec - FREQUENCY_TAIL_BUFFER_SEC,
        serviceSec,
        ...params.modes,
        params.bounds.north,
        params.bounds.south,
        params.bounds.east,
        params.bounds.west,
      ],
    );
  }

  private async fetchActiveStopTimesByTripIds(
    tripIds: readonly number[],
  ): Promise<Map<number, ActiveTripStopTime[]>> {
    const map = new Map<number, ActiveTripStopTime[]>();
    const chunks = chunkNumbers(tripIds, SQLITE_IN_CHUNK_SIZE);

    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<ActiveStopTimeRow>(
        `SELECT trip_id, stop_sequence, stop_id, arrival_sec, departure_sec, shape_dist_ratio
         FROM stop_times
         WHERE trip_id IN (${placeholders(chunk.length)})
         ORDER BY trip_id ASC, stop_sequence ASC`,
        chunk,
      );
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (!row) {
          continue;
        }
        let list = map.get(row.trip_id);
        if (!list) {
          list = [];
          map.set(row.trip_id, list);
        }
        list.push({
          stopSequence: row.stop_sequence,
          stopId: row.stop_id,
          arrivalSec: row.arrival_sec,
          departureSec: row.departure_sec,
          shapeDistRatio: row.shape_dist_ratio,
        });
      }
    }

    return map;
  }

  private async fetchFullStopTimesByTripIds(
    tripIds: readonly number[],
  ): Promise<Map<number, StopTimeRecord[]>> {
    const map = new Map<number, StopTimeRecord[]>();
    const chunks = chunkNumbers(tripIds, SQLITE_IN_CHUNK_SIZE);

    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<StopTimeRow>(
        `SELECT trip_id, stop_sequence, stop_id, arrival_sec, departure_sec,
                pickup_type, drop_off_type, shape_dist_ratio, timepoint
         FROM stop_times
         WHERE trip_id IN (${placeholders(chunk.length)})
         ORDER BY trip_id ASC, stop_sequence ASC`,
        chunk,
      );
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (!row) {
          continue;
        }
        let list = map.get(row.trip_id);
        if (!list) {
          list = [];
          map.set(row.trip_id, list);
        }
        list.push(mapStopTimeRow(row));
      }
    }

    return map;
  }

  private async fetchFrequenciesByTripIds(
    tripIds: readonly number[],
  ): Promise<Map<number, FrequencyRecord[]>> {
    const map = new Map<number, FrequencyRecord[]>();
    const chunks = chunkNumbers(tripIds, SQLITE_IN_CHUNK_SIZE);

    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<FrequencyRow>(
        `SELECT id, trip_id, start_sec, end_sec, headway_sec, exact_times
         FROM frequencies
         WHERE trip_id IN (${placeholders(chunk.length)})
         ORDER BY trip_id ASC, start_sec ASC`,
        chunk,
      );
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (!row) {
          continue;
        }
        let list = map.get(row.trip_id);
        if (!list) {
          list = [];
          map.set(row.trip_id, list);
        }
        list.push(mapFrequencyRow(row));
      }
    }

    return map;
  }

  private async fetchShapePolylinesByIds(
    shapeIds: readonly number[],
  ): Promise<Array<Pick<ShapeRecord, 'id' | 'encodedPolyline'>>> {
    const results: Array<Pick<ShapeRecord, 'id' | 'encodedPolyline'>> = [];
    const chunks = chunkNumbers(shapeIds, SQLITE_IN_CHUNK_SIZE);

    for (let c = 0; c < chunks.length; c += 1) {
      const chunk = chunks[c];
      if (!chunk || chunk.length === 0) {
        continue;
      }
      const rows = await this.db.getAllAsync<{
        readonly id: number;
        readonly encoded_polyline: string;
      }>(
        `SELECT id, encoded_polyline
         FROM shapes
         WHERE id IN (${placeholders(chunk.length)})`,
        chunk,
      );
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (row) {
          results.push({ id: row.id, encodedPolyline: row.encoded_polyline });
        }
      }
    }

    return results;
  }

  private async queryTripsByServices(
    serviceIds: readonly number[],
    overnightOnly: boolean,
  ): Promise<TripRow[]> {
    const overnightClause = overnightOnly
      ? ` AND (end_sec >= ${SECONDS_PER_DAY} OR (is_frequency_based = 1 AND end_sec + ${FREQUENCY_TAIL_BUFFER_SEC} >= ${SECONDS_PER_DAY}))`
      : '';
    return this.db.getAllAsync<TripRow>(
      `SELECT id, gtfs_id, route_id, service_id, shape_id, headsign, direction_id,
              start_sec, end_sec, is_frequency_based
       FROM trips
       WHERE service_id IN (${placeholders(serviceIds.length)})${overnightClause}`,
      [...serviceIds],
    );
  }
}

function wrapExpoDatabase(db: SQLiteDatabase): SqliteExecutor {
  return {
    getAllAsync<T>(sql: string, params: readonly SqliteParam[] = []): Promise<T[]> {
      return db.getAllAsync<T>(sql, [...params]);
    },
    getFirstAsync<T>(
      sql: string,
      params: readonly SqliteParam[] = [],
    ): Promise<T | null> {
      return db.getFirstAsync<T>(sql, [...params]);
    },
    closeAsync(): Promise<void> {
      return db.closeAsync();
    },
  };
}

function normalizePathAndDirectory(
  sqliteFilenameOrPath: string,
  directory?: string,
): { readonly databaseName: string; readonly resolvedDirectory?: string } {
  const stripScheme = (value: string): string =>
    value.startsWith('file://') ? decodeURIComponent(value.slice('file://'.length)) : value;

  if (directory) {
    return {
      databaseName: sqliteFilenameOrPath,
      resolvedDirectory: stripScheme(directory),
    };
  }

  const clean = stripScheme(sqliteFilenameOrPath);
  const slashIdx = clean.lastIndexOf('/');
  if (slashIdx > 0) {
    return {
      databaseName: clean.slice(slashIdx + 1),
      resolvedDirectory: clean.slice(0, slashIdx),
    };
  }
  return { databaseName: clean };
}

// Membuka transit.sqlite lokal dalam mode read-only di atas expo-sqlite.
export async function openExpoTransitRepository(
  sqliteFilenameOrPath: string,
  directory?: string,
): Promise<SqliteTransitRepository> {
  const SQLite = await import('expo-sqlite');
  const { databaseName, resolvedDirectory } = normalizePathAndDirectory(
    sqliteFilenameOrPath,
    directory,
  );
  const db = await SQLite.openDatabaseAsync(
    databaseName,
    { useNewConnection: true },
    resolvedDirectory,
  );
  try {
    await db.execAsync('PRAGMA query_only = ON;');
  } catch {
    // Beberapa lingkungan mungkin mengabaikan PRAGMA query_only; tetap lanjutkan read-only.
  }
  return new SqliteTransitRepository(wrapExpoDatabase(db));
}

function parseJsonStringArray(raw: string | undefined): string[] {
  if (!raw) {
    return [];
  }
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!Array.isArray(parsed)) {
      return [];
    }
    return parsed.filter((item): item is string => typeof item === 'string');
  } catch {
    return [];
  }
}

const DEFAULT_ATTRIBUTIONS: readonly string[] = [
  'Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.',
  'Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0.',
];

// Membangun ringkasan DatasetStatus siap pakai untuk layar Info/Atribusi dan Status Data.
export async function buildDatasetStatus(
  repo: TransitRepository,
  paths: {
    readonly sqlitePath: string;
    readonly pmtilesUri: string;
    readonly pmtilesVersion?: string | null;
    readonly lastCheckedAtMs?: number | null;
  },
): Promise<DatasetStatus> {
  const [meta, agencies] = await Promise.all([repo.getMeta(), repo.getAgencies()]);
  const metaAttributions = parseJsonStringArray(meta.attributions_json);
  const agencyAttributions = agencies
    .map((agency) => agency.attributionText)
    .filter((text) => text.length > 0);
  const attributions =
    metaAttributions.length > 0
      ? metaAttributions
      : agencyAttributions.length > 0
        ? Array.from(new Set(agencyAttributions))
        : [...DEFAULT_ATTRIBUTIONS];

  const overridesApplied = parseJsonStringArray(meta.overrides_applied_json);

  let countsByMode: Partial<Readonly<Record<TransitMode, ModeCountSummary>>> = {};
  if (repo instanceof SqliteTransitRepository) {
    countsByMode = await repo.getCountsByMode();
  }

  return {
    readiness: 'ready',
    datasetVersion: meta.dataset_version ?? 'unknown',
    builtAtUtc: meta.built_at_utc ?? null,
    pmtilesVersion: paths.pmtilesVersion ?? meta.pmtiles_version ?? null,
    sqlitePath: paths.sqlitePath,
    pmtilesUri: paths.pmtilesUri,
    freshness: 'schedule_estimate',
    attributions,
    overridesApplied,
    countsByMode,
    lastCheckedAtMs: paths.lastCheckedAtMs ?? null,
    errorMessage: null,
  };
}
