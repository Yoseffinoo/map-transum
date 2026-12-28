import { existsSync } from 'node:fs';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { DatabaseSync, type SQLInputValue } from 'node:sqlite';
import { describe, expect, it } from 'vitest';
import {
  SqliteTransitRepository,
  buildDatasetStatus,
  getJakartaServiceTime,
  type SqliteExecutor,
  type SqliteParam,
} from '../../src/data/transit-db';
import { encodePolyline } from '../../src/feed/polyline';

function wrapNodeSqlite(db: DatabaseSync): SqliteExecutor {
  return {
    async getAllAsync<T>(sql: string, params: readonly SqliteParam[] = []): Promise<T[]> {
      const stmt = db.prepare(sql);
      return stmt.all(...(params as SQLInputValue[])) as T[];
    },
    async getFirstAsync<T>(
      sql: string,
      params: readonly SqliteParam[] = [],
    ): Promise<T | null> {
      const stmt = db.prepare(sql);
      const row = stmt.get(...(params as SQLInputValue[])) as T | undefined;
      return row ?? null;
    },
    async closeAsync(): Promise<void> {
      db.close();
    },
  };
}

function createFixtureDatabase(): DatabaseSync {
  const db = new DatabaseSync(':memory:');
  db.exec(`
    PRAGMA foreign_keys = ON;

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
      mode TEXT NOT NULL,
      short_name TEXT NOT NULL,
      long_name TEXT NOT NULL,
      color TEXT NOT NULL,
      text_color TEXT NOT NULL,
      base_fare_idr INTEGER NOT NULL,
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
      is_boarding INTEGER NOT NULL,
      is_pass_through_only INTEGER NOT NULL,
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
      is_frequency_based INTEGER NOT NULL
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
      headway_sec INTEGER NOT NULL,
      exact_times INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE transfers (
      from_stop_id INTEGER NOT NULL REFERENCES stops(id),
      to_stop_id INTEGER NOT NULL REFERENCES stops(id),
      walk_dist_m INTEGER NOT NULL,
      walk_sec INTEGER NOT NULL,
      source TEXT NOT NULL,
      PRIMARY KEY (from_stop_id, to_stop_id)
    ) WITHOUT ROWID;

    CREATE INDEX idx_stops_boarding_lat_lon ON stops (is_boarding, lat, lon);
    CREATE INDEX idx_stops_name ON stops (name COLLATE NOCASE);
    CREATE INDEX idx_shapes_mode_bbox ON shapes (mode, min_lat, max_lat, min_lon, max_lon);
    CREATE INDEX idx_trips_route ON trips (route_id);
    CREATE INDEX idx_trips_service_window ON trips (service_id, start_sec, end_sec);
    CREATE INDEX idx_stop_times_stop_dep ON stop_times (stop_id, departure_sec, trip_id);
    CREATE INDEX idx_frequencies_trip ON frequencies (trip_id, start_sec, end_sec);
  `);

  const tjPoly = encodePolyline([
    { lat: -6.202, lon: 106.822 },
    { lat: -6.195, lon: 106.823 },
  ]);
  const krlPoly = encodePolyline([
    { lat: -6.209, lon: 106.85 },
    { lat: -6.202, lon: 106.823 },
  ]);
  const mikPoly = encodePolyline([
    { lat: -6.201, lon: 106.824 },
    { lat: -6.205, lon: 106.83 },
  ]);
  const lrtJbkBekasi = encodePolyline([
    { lat: -6.204, lon: 106.826 },
    { lat: -6.245, lon: 106.99 },
  ]);

  db.exec(`
    INSERT INTO meta VALUES
      ('schema_version', '1'),
      ('dataset_version', '2026.12.28'),
      ('built_at_utc', '2026-12-28T07:50:00Z'),
      ('overrides_applied_json', '["lrt_jkt_open_matraman_proklamasi_20261228"]'),
      ('attributions_json', '["Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.","Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0."]');

    INSERT INTO agencies VALUES
      (1, 'tj:TJ', 'PT Transportasi Jakarta', 'https://transjakarta.co.id', 'Asia/Jakarta', 'CC BY 4.0', 'Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.'),
      (2, 'krl:KCI', 'KAI Commuter', 'https://commuterline.id', 'Asia/Jakarta', 'ODbL 1.0', 'Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0.');

    INSERT INTO routes VALUES
      (1, 'tj:1', 1, 'tj_brt', '1', 'Blok M - Kota', '#00529B', '#FFFFFF', 3500, 12),
      (2, 'krl:CIK', 2, 'krl', 'CIK', 'Cikarang Loop', '#D71920', '#FFFFFF', 3000, 12),
      (3, 'tj:JAK01', 1, 'mikrotrans', 'JAK.01', 'Mikrotrans Uji', '#0F766E', '#FFFFFF', 0, 14),
      (4, 'lrt_jbk:LRT_BLUE', 2, 'lrt_jbk', 'BK', 'Lini Bekasi', '#0E6938', '#FFFFFF', 5000, 12);

    INSERT INTO stops VALUES
      (1, 'tj:DUKUH_ATAS', 'Dukuh Atas 1', -6.2020, 106.8220, 0, NULL, 'tj_brt', 1, 0, 12),
      (2, 'krl:SUD', 'Stasiun Sudirman', -6.2024, 106.8235, 0, NULL, 'krl', 1, 0, 12),
      (3, 'tj:PASS_ONLY', 'Halte Melintas Saja', -6.2022, 106.8225, 0, NULL, 'tj_brt', 1, 1, 12),
      (4, 'tj:MIK_STOP', 'Pengumpan Dukuh Atas', -6.2015, 106.8240, 0, NULL, 'mikrotrans', 1, 0, 14),
      (5, 'krl:MGR', 'Stasiun Manggarai', -6.2099, 106.8502, 0, NULL, 'krl', 1, 0, 12),
      (6, 'tj:BHI', 'Bundaran HI Astra', -6.1950, 106.8230, 0, NULL, 'tj_brt', 1, 0, 12);

    INSERT INTO shapes VALUES
      (1, 'tj:sh1', 'tj_brt', '${tjPoly}', 800, -6.202, -6.195, 106.822, 106.823, 12),
      (2, 'krl:sh2', 'krl', '${krlPoly}', 3100, -6.210, -6.202, 106.823, 106.851, 12),
      (3, 'tj:sh3', 'mikrotrans', '${mikPoly}', 900, -6.205, -6.201, 106.824, 106.830, 14),
      (4, 'lrt_jbk:sh4', 'lrt_jbk', '${lrtJbkBekasi}', 18000, -6.245, -6.204, 106.826, 106.990, 12);

    -- Calendar 1: Senin saja (weekday_mask = 1), Calendar 2: Setiap hari (weekday_mask = 127).
    INSERT INTO calendar VALUES
      (1, 'krl:MON', 1, 20261201, 20271231),
      (2, 'tj:ALL', 127, 20261201, 20271231);

    INSERT INTO trips VALUES
      (1, 'tj:t1', 1, 2, 1, 'Kota', 0, 18000, 79200, 1),
      (2, 'krl:t_day', 2, 1, 2, 'Angke', 0, 28800, 29400, 0),
      (3, 'krl:t_night', 2, 1, 2, 'Kampung Bandan', 0, 89700, 90300, 0),
      (4, 'tj:t_mik', 3, 2, 3, 'Tanah Abang', 0, 21600, 72000, 1),
      (5, 'lrt_jbk:t_bk', 4, 2, 4, 'Jatimulya', 0, 21600, 79200, 0);

    INSERT INTO stop_times VALUES
      -- TJ Koridor 1 (template mulai 05:00 = 18000; halte pass-through punya pickup=1, drop_off=1).
      (1, 1, 1, 18000, 18000, 0, 0, 0.0, 1),
      (1, 2, 3, 18120, 18120, 1, 1, 0.5, 1),
      (1, 3, 6, 18300, 18300, 1, 0, 1.0, 1),
      -- KRL siang (Senin): Manggarai 08:00 -> Sudirman 08:10 (29400).
      (2, 1, 5, 28800, 28800, 0, 0, 0.0, 1),
      (2, 2, 2, 29400, 29400, 0, 0, 1.0, 1),
      -- KRL lintas tengah malam (Senin): Manggarai 24:55 (89700) -> Sudirman 25:05 (90300).
      (3, 1, 5, 89700, 89700, 0, 0, 0.0, 1),
      (3, 2, 2, 90300, 90300, 0, 0, 1.0, 1),
      -- Mikrotrans
      (4, 1, 4, 21600, 21600, 0, 0, 0.0, 1),
      (4, 2, 1, 21900, 21900, 0, 0, 1.0, 1),
      -- LRT Jabodebek
      (5, 1, 2, 28800, 28800, 0, 0, 0.0, 1),
      (5, 2, 5, 29400, 29400, 0, 0, 1.0, 1);

    INSERT INTO frequencies VALUES
      (1, 1, 18000, 79200, 600, 0),
      (2, 4, 21600, 72000, 900, 0);

    INSERT INTO transfers VALUES
      (1, 2, 215, 210, 'spatial'),
      (2, 1, 215, 210, 'spatial');
  `);

  return db;
}

describe('SqliteTransitRepository query terindeks, WIB, dan kepatuhan pickup/drop_off', () => {
  it('mengonversi epoch UTC ke waktu lokal Asia/Jakarta (WIB) dan bitmask hari layanan dengan benar', () => {
    // Senin 2026-12-28 pukul 08:05:00 WIB = 2026-12-28T01:05:00Z.
    const mondayMorning = getJakartaServiceTime(Date.UTC(2026, 11, 28, 1, 5, 0));
    expect(mondayMorning.dateYyyymmdd).toBe(20261228);
    expect(mondayMorning.weekdayBit).toBe(1); // Mon
    expect(mondayMorning.secondsSinceMidnight).toBe(8 * 3600 + 5 * 60);
    expect(mondayMorning.prevDateYyyymmdd).toBe(20261227);
    expect(mondayMorning.prevWeekdayBit).toBe(64); // Sun

    // Selasa 2026-12-29 pukul 00:50:00 WIB = 2026-12-28T17:50:00Z -> prevServiceSeconds = 24:50:00 (89400).
    const tuesdayEarly = getJakartaServiceTime(Date.UTC(2026, 11, 28, 17, 50, 0));
    expect(tuesdayEarly.dateYyyymmdd).toBe(20261229);
    expect(tuesdayEarly.weekdayBit).toBe(2); // Tue
    expect(tuesdayEarly.prevDateYyyymmdd).toBe(20261228);
    expect(tuesdayEarly.prevWeekdayBit).toBe(1); // Mon
    expect(tuesdayEarly.prevServiceSeconds).toBe(24 * 3600 + 50 * 60);
  });

  it('mengembalikan halte terdekat berurutan Haversine, mematuhi pickup_type=1, dan menandai halte pass-through', async () => {
    const db = createFixtureDatabase();
    const repo = new SqliteTransitRepository(wrapNodeSqlite(db));

    try {
      // Senin 2026-12-28 08:02 WIB (28920 s).
      const nowMs = Date.UTC(2026, 11, 28, 1, 2, 0);
      const nearby = await repo.getNearbyStops({
        latitude: -6.202,
        longitude: 106.822,
        radiusMeters: 600,
        limit: 5,
        nowMs,
      });

      expect(nearby.length).toBeGreaterThanOrEqual(4);
      // Terdekat adalah Dukuh Atas 1 (0 m).
      expect(nearby[0]?.gtfsId).toBe('tj:DUKUH_ATAS');
      expect(nearby[0]?.distanceMeters).toBe(0);
      // Urut menaik berdasarkan jarak.
      for (let i = 1; i < nearby.length; i += 1) {
        expect(nearby[i]?.distanceMeters).toBeGreaterThanOrEqual(
          nearby[i - 1]?.distanceMeters ?? 0,
        );
      }

      // Halte hanya melintas ditandai isPassThroughOnly=true dan tidak menyarankan keberangkatan naik.
      const passThrough = nearby.find((s) => s.gtfsId === 'tj:PASS_ONLY');
      expect(passThrough?.isPassThroughOnly).toBe(true);
      expect(passThrough?.nextDepartures).toEqual([]);

      // Halte drop-off only (Bundaran HI Astra di fixture: pickup_type=1) tidak menyarankan keberangkatan naik.
      const dropOffOnlyDeps = await repo.getNextDeparturesForStop({
        stopId: 6,
        nowMs,
      });
      expect(dropOffOnlyDeps).toEqual([]);

      // Halte Dukuh Atas 1 (frequencies headway 10 menit mulai 05:00): pada 08:02 bus berikutnya 08:10 (ETA 8 menit).
      const dukuhDeps = await repo.getNextDeparturesForStop({
        stopId: 1,
        nowMs,
      });
      const tj1 = dukuhDeps.find((d) => d.routeGtfsId === 'tj:1');
      expect(tj1).toBeDefined();
      expect(tj1?.isFrequencyBased).toBe(true);
      expect(tj1?.departureSec).toBe(29400); // 08:10:00
      expect(tj1?.etaMinutes).toBe(8);
    } finally {
      await repo.close();
    }
  });

  it('menampilkan KRL lewat tengah malam (25:05:00) pada Selasa 00:50 WIB berdasarkan layanan Senin', async () => {
    const db = createFixtureDatabase();
    const repo = new SqliteTransitRepository(wrapNodeSqlite(db));

    try {
      // Selasa 2026-12-29 00:50 WIB -> prev layanan Senin (weekday_mask=1) punya KRL berangkat Manggarai 24:55 (89700).
      const tuesday0050 = Date.UTC(2026, 11, 28, 17, 50, 0);
      const deps = await repo.getNextDeparturesForStop({
        stopId: 5,
        nowMs: tuesday0050,
      });
      const overnightKrl = deps.find((d) => d.tripId === 3);
      expect(overnightKrl).toBeDefined();
      expect(overnightKrl?.departureSec).toBe(89700); // 24:55:00
      expect(overnightKrl?.etaMinutes).toBe(5);

      // Pada Rabu 00:50 WIB, hari sebelumnya adalah Selasa (bit=2) sehingga jadwal Senin-only TIDAK muncul.
      const wednesday0050 = Date.UTC(2026, 11, 29, 17, 50, 0);
      const wedDeps = await repo.getNextDeparturesForStop({
        stopId: 5,
        nowMs: wednesday0050,
      });
      expect(wedDeps.find((d) => d.tripId === 3)).toBeUndefined();
    } finally {
      await repo.close();
    }
  });

  it('menerapkan zoom-based filtering pada stops & shapes, membawa warna rute LRT Jabodebek, serta atribusi DatasetStatus', async () => {
    const db = createFixtureDatabase();
    const repo = new SqliteTransitRepository(wrapNodeSqlite(db));

    try {
      const bounds = { west: 106.8, south: -6.25, east: 107.0, north: -6.18 };
      const allModes = ['tj_brt', 'mikrotrans', 'krl', 'lrt_jbk'] as const;

      // Zoom 11 (< 12): stops kosong, shapes hanya moda utama (min_zoom = 12, tanpa mikrotrans).
      expect(await repo.getStopsInBounds({ bounds, zoom: 11, modes: allModes })).toEqual([]);
      const shapesZ11 = await repo.getShapesInBounds({ bounds, zoom: 11, modes: allModes });
      expect(shapesZ11.some((s) => s.mode === 'mikrotrans')).toBe(false);
      expect(shapesZ11.some((s) => s.mode === 'krl')).toBe(true);
      const lrtShape = shapesZ11.find((s) => s.mode === 'lrt_jbk');
      expect(lrtShape?.routeColor).toBe('#0E6938');

      // Zoom 13: stops utama muncul, mikrotrans belum muncul.
      const stopsZ13 = await repo.getStopsInBounds({ bounds, zoom: 13, modes: allModes });
      expect(stopsZ13.some((s) => s.primaryMode === 'krl')).toBe(true);
      expect(stopsZ13.some((s) => s.primaryMode === 'mikrotrans')).toBe(false);

      // Zoom 14: mikrotrans stops & shapes muncul.
      const stopsZ14 = await repo.getStopsInBounds({ bounds, zoom: 14, modes: allModes });
      const shapesZ14 = await repo.getShapesInBounds({ bounds, zoom: 14, modes: allModes });
      expect(stopsZ14.some((s) => s.primaryMode === 'mikrotrans')).toBe(true);
      expect(shapesZ14.some((s) => s.mode === 'mikrotrans')).toBe(true);

      // Pencarian halte offline case-insensitive.
      const searchRes = await repo.searchStops('dukuh');
      expect(searchRes.length).toBeGreaterThanOrEqual(2);
      expect(searchRes[0]?.name).toBe('Dukuh Atas 1');

      // Metadata & atribusi wajib.
      const status = await buildDatasetStatus(repo, {
        sqlitePath: '/files/transit.sqlite',
        pmtilesUri: 'pmtiles://file:///files/jabodetabek.pmtiles',
      });
      expect(status.datasetVersion).toBe('2026.12.28');
      expect(status.freshness).toBe('schedule_estimate');
      expect(status.overridesApplied).toContain('lrt_jkt_open_matraman_proklamasi_20261228');
      expect(status.attributions.some((a) => a.includes('CC BY 4.0'))).toBe(true);
      expect(status.attributions.some((a) => a.includes('ODbL 1.0'))).toBe(true);
    } finally {
      await repo.close();
    }
  });

  it('tidak memotong stasiun rel terfilter moda di area padat Mikrotrans dan tetap menangkap trip frekuensi panjang > 2 jam setelah end_sec', async () => {
    const db = createFixtureDatabase();
    // Tambahkan 55 halte mikrotrans sangat dekat (-6.2020..), jauh lebih dekat dari stasiun MRT (jarak ~900 m).
    const insertStop = db.prepare(`
      INSERT INTO stops (id, gtfs_id, name, lat, lon, location_type, parent_station_id, primary_mode, is_boarding, is_pass_through_only, min_zoom)
      VALUES (?, ?, ?, ?, ?, 0, NULL, ?, 1, 0, ?)
    `);
    for (let i = 0; i < 55; i += 1) {
      insertStop.run(
        100 + i,
        `tj:MIK_DENSE_${i}`,
        `Pengumpan Padat ${i}`,
        -6.202 + i * 0.00005,
        106.822 + i * 0.00005,
        'mikrotrans',
        14,
      );
    }
    insertStop.run(200, 'mrt:SETIABUDI', 'Setiabudi Astra', -6.209, 106.8217, 'mrt', 12);
    insertStop.run(201, 'mrt:BHI', 'Bundaran HI', -6.1931, 106.823, 'mrt', 12);
    db.exec(`
      INSERT INTO routes VALUES (10, 'mrt:M1', 2, 'mrt', 'M1', 'Lebak Bulus - Bundaran HI', '#0055A5', '#FFFFFF', 3000, 12);
      INSERT INTO trips VALUES (10, 'mrt:t10', 10, 2, 1, 'Bundaran HI', 0, 18000, 79200, 0);
      INSERT INTO stop_times VALUES
        (10, 1, 200, 28800, 28800, 0, 0, 0.0, 1),
        (10, 2, 201, 29100, 29100, 0, 0, 1.0, 1);

      -- Trip frekuensi berdurasi 4 jam (14400 s), end_sec = 36000 (10:00 WIB):
      -- Bus berangkat 09:50 (35400) masih berjalan di koridor pada 12:50 WIB (46200, yaitu 2 jam 50 menit setelah end_sec).
      INSERT INTO trips VALUES (11, 'tj:long_freq', 1, 2, 1, 'Kota Jauh', 0, 18000, 36000, 1);
      INSERT INTO stop_times VALUES
        (11, 1, 1, 18000, 18000, 0, 0, 0.0, 1),
        (11, 2, 6, 32400, 32400, 0, 0, 1.0, 1);
      INSERT INTO frequencies VALUES (11, 11, 18000, 36000, 600, 0);
    `);

    const repo = new SqliteTransitRepository(wrapNodeSqlite(db));
    try {
      const mrtNearby = await repo.getNearbyStops({
        latitude: -6.202,
        longitude: 106.822,
        radiusMeters: 1500,
        limit: 5,
        modes: ['mrt'],
        nowMs: Date.UTC(2026, 11, 28, 1, 0, 0),
      });

      expect(mrtNearby.map((s) => s.gtfsId)).toEqual(['mrt:SETIABUDI', 'mrt:BHI']);

      // Cek trip frekuensi panjang pada 12:50 WIB (2026-12-28T05:50:00Z, 2 jam 50 menit setelah end_sec=36000).
      const at1250Ms = Date.UTC(2026, 11, 28, 5, 50, 0);
      const activeLong = await repo.getActiveTripsInBounds({
        nowMs: at1250Ms,
        bounds: { west: 106.8, south: -6.22, east: 106.85, north: -6.18 },
        modes: ['tj_brt'],
      });
      expect(activeLong.some((t) => t.tripId === 11)).toBe(true);

      const estLong = await repo.estimateVehiclesInBounds({
        nowMs: at1250Ms,
        bounds: { west: 106.8, south: -6.22, east: 106.85, north: -6.18 },
        modes: ['tj_brt'],
      });
      expect(estLong.some((v) => v.tripId === 11)).toBe(true);
    } finally {
      await repo.close();
    }
  });

  it('uji integrasi dan latensi nyata di atas dist/transit.sqlite bila tersedia', async () => {
    const realDbPath = path.resolve(process.cwd(), 'dist', 'transit.sqlite');
    if (!existsSync(realDbPath)) {
      return;
    }

    const realDb = new DatabaseSync(realDbPath, { readOnly: true });
    const repo = new SqliteTransitRepository(wrapNodeSqlite(realDb));
    try {
      const t0 = performance.now();
      const nearby = await repo.getNearbyStops({
        latitude: -6.202,
        longitude: 106.823,
        radiusMeters: 800,
        limit: 10,
        nowMs: Date.UTC(2026, 11, 28, 1, 30, 0),
      });
      const nearbyMs = performance.now() - t0;

      expect(nearby.length).toBeGreaterThan(0);
      expect(nearbyMs).toBeLessThan(100);

      // Verifikasi filter moda MRT di sekitar Dukuh Atas (117 halte dalam 1500 m, padat Mikrotrans).
      const mrtOnly = await repo.getNearbyStops({
        latitude: -6.202,
        longitude: 106.823,
        radiusMeters: 1500,
        limit: 5,
        modes: ['mrt'],
        nowMs: Date.UTC(2026, 11, 28, 1, 30, 0),
      });
      expect(mrtOnly.length).toBeGreaterThanOrEqual(2);
      expect(mrtOnly.every((s) => s.primaryMode === 'mrt' || s.routes.some((r) => r.mode === 'mrt'))).toBe(true);

      const t1 = performance.now();
      const shapes = await repo.getShapesInBounds({
        bounds: { west: 106.78, south: -6.26, east: 106.88, north: -6.15 },
        zoom: 12,
        modes: ['krl', 'mrt', 'lrt_jkt', 'lrt_jbk', 'tj_brt'],
      });
      const shapesMs = performance.now() - t1;

      expect(shapes.length).toBeGreaterThan(0);
      expect(shapesMs).toBeLessThan(50);

      const status = await buildDatasetStatus(repo, {
        sqlitePath: realDbPath,
        pmtilesUri: 'pmtiles://file:///files/jabodetabek.pmtiles',
      });
      expect(status.countsByMode.krl?.routes).toBeGreaterThan(0);
      expect(status.countsByMode.mikrotrans?.routes).toBeGreaterThan(0);
    } finally {
      await repo.close();
    }
  });
});
