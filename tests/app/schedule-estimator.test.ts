import { existsSync } from 'node:fs';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { DatabaseSync, type SQLInputValue } from 'node:sqlite';
import { describe, expect, it, vi } from 'vitest';
import {
  SqliteTransitRepository,
  type SqliteExecutor,
  type SqliteParam,
} from '../../src/data/transit-db';
import { encodePolyline } from '../../src/feed/polyline';
import {
  ScheduleEstimatorProvider,
  estimateVehiclesFromActiveTrips,
} from '../../src/feed/schedule-estimator';
import type {
  ActiveTripForEstimation,
  TransitRepository,
  ViewportBounds,
} from '../../src/types/transit';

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

const CENTRAL_JAKARTA_BOUNDS: ViewportBounds = {
  west: 106.79,
  south: -6.25,
  east: 106.86,
  north: -6.16,
};

describe('ScheduleEstimatorProvider & interpolasi jadwal', () => {
  it('menginterpolasi posisi kendaraan timetable (stop_times) dan headway (frequencies) dengan freshness schedule_estimate', async () => {
    const mrtLine = encodePolyline([
      { lat: -6.24, lon: 106.82 },
      { lat: -6.22, lon: 106.82 },
      { lat: -6.2, lon: 106.82 },
    ]);

    const tjLine = encodePolyline([
      { lat: -6.23, lon: 106.81 },
      { lat: -6.21, lon: 106.83 },
      { lat: -6.19, lon: 106.85 },
    ]);

    // Senin 2026-12-28 pukul 08:15:00 WIB = 2026-12-28T01:15:00Z (secondsSinceMidnight = 29700).
    const nowMs = Date.UTC(2026, 11, 28, 1, 15, 0);

    const activeTrips: ActiveTripForEstimation[] = [
      {
        tripId: 10,
        routeId: 1,
        routeGtfsId: 'mrt:M1',
        routeShortName: 'M1',
        routeLongName: 'Lebak Bulus - Bundaran HI',
        routeColor: '#0055A5',
        mode: 'mrt',
        baseFareIdr: 3000,
        headsign: 'Bundaran HI',
        shapeId: 100,
        encodedPolyline: mrtLine,
        totalDistM: 4440,
        startSec: 28800, // 08:00:00
        endSec: 30600, // 08:30:00
        isFrequencyBased: false,
        serviceDayOffset: 0,
        frequencies: [],
        stopTimes: [
          { stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, shapeDistRatio: 0 },
          { stopSequence: 2, stopId: 2, arrivalSec: 29700, departureSec: 29760, shapeDistRatio: 0.5 },
          { stopSequence: 3, stopId: 3, arrivalSec: 30600, departureSec: 30600, shapeDistRatio: 1 },
        ],
      },
      {
        tripId: 20,
        routeId: 2,
        routeGtfsId: 'tj:1',
        routeShortName: '1',
        routeLongName: 'Blok M - Kota',
        routeColor: '#00529B',
        mode: 'tj_brt',
        baseFareIdr: 3500,
        headsign: 'Kota',
        shapeId: 200,
        encodedPolyline: tjLine,
        totalDistM: 6000,
        startSec: 28800,
        endSec: 32400,
        isFrequencyBased: true,
        serviceDayOffset: 0,
        // Headway 600 detik (10 menit), durasi perjalanan 1800 detik (30 menit): pada 08:15 ada bus berangkat 08:00 dan 08:10.
        frequencies: [
          { id: 1, tripId: 20, startSec: 28800, endSec: 32400, headwaySec: 600, exactTimes: 0 },
        ],
        stopTimes: [
          { stopSequence: 1, stopId: 11, arrivalSec: 18000, departureSec: 18000, shapeDistRatio: 0 },
          { stopSequence: 2, stopId: 12, arrivalSec: 18900, departureSec: 18900, shapeDistRatio: 0.5 },
          { stopSequence: 3, stopId: 13, arrivalSec: 19800, departureSec: 19800, shapeDistRatio: 1 },
        ],
      },
    ];

    const fakeRepo = {
      getActiveTripsInBounds: vi.fn().mockResolvedValue(activeTrips),
    } as unknown as TransitRepository;

    const provider = new ScheduleEstimatorProvider(fakeRepo);
    expect(provider.freshness).toBe('schedule_estimate');

    const vehicles = await provider.getVehicles({
      nowMs,
      bounds: CENTRAL_JAKARTA_BOUNDS,
      modes: ['mrt', 'tj_brt'],
    });

    const mrtVehicles = vehicles.filter((v) => v.mode === 'mrt');
    const tjVehicles = vehicles.filter((v) => v.mode === 'tj_brt');

    expect(mrtVehicles).toHaveLength(1);
    // Pada 08:15:00 kereta tepat di stasiun tengah (shapeDistRatio = 0.5 -> lat -6.22).
    expect(mrtVehicles[0]?.latitude).toBeCloseTo(-6.22, 3);
    expect(mrtVehicles[0]?.longitude).toBeCloseTo(106.82, 3);
    expect(mrtVehicles[0]?.freshness).toBe('schedule_estimate');
    expect(mrtVehicles[0]?.baseFareIdr).toBe(3000);

    // Bus TJ berangkat 08:00 (elapsed 15m -> ratio 0.5) dan 08:10 (elapsed 5m -> ratio 0.167).
    expect(tjVehicles).toHaveLength(2);
    expect(tjVehicles.every((v) => v.freshness === 'schedule_estimate')).toBe(true);
    expect(tjVehicles[0]?.id).not.toBe(tjVehicles[1]?.id);
  });

  it('membatasi ketat ke modes aktif dan koordinat akhir di dalam ViewportBounds', () => {
    // Rute panjang yang membentang dari luar viewport (Bogor -6.59) sampai Jakarta (-6.17).
    const longLine = encodePolyline([
      { lat: -6.59, lon: 106.79 },
      { lat: -6.38, lon: 106.81 },
      { lat: -6.17, lon: 106.83 },
    ]);

    // Pukul 08:05:00 WIB -> kereta masih dekat Bogor (di luar CENTRAL_JAKARTA_BOUNDS!).
    const nowMs = Date.UTC(2026, 11, 28, 1, 5, 0);

    const activeTrips: ActiveTripForEstimation[] = [
      {
        tripId: 30,
        routeId: 3,
        routeGtfsId: 'krl:BOG',
        routeShortName: 'BOG',
        routeLongName: 'Bogor - Jakarta Kota',
        routeColor: '#D71920',
        mode: 'krl',
        baseFareIdr: 3000,
        headsign: 'Jakarta Kota',
        shapeId: 300,
        encodedPolyline: longLine,
        totalDistM: 47_000,
        startSec: 28800,
        endSec: 32400,
        isFrequencyBased: false,
        serviceDayOffset: 0,
        frequencies: [],
        stopTimes: [
          { stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, shapeDistRatio: 0 },
          { stopSequence: 2, stopId: 2, arrivalSec: 32400, departureSec: 32400, shapeDistRatio: 1 },
        ],
      },
    ];

    // Di luar viewport Jakarta Pusat -> harus kosong!
    const outOfBounds = estimateVehiclesFromActiveTrips(activeTrips, {
      nowMs,
      bounds: CENTRAL_JAKARTA_BOUNDS,
      modes: ['krl'],
    });
    expect(outOfBounds).toHaveLength(0);

    // Pukul 08:55:00 WIB -> kereta sudah masuk Jakarta Pusat, tapi mode 'krl' tidak aktif -> tetap kosong!
    const nowInJakartaMs = Date.UTC(2026, 11, 28, 1, 55, 0);
    const filteredMode = estimateVehiclesFromActiveTrips(activeTrips, {
      nowMs: nowInJakartaMs,
      bounds: CENTRAL_JAKARTA_BOUNDS,
      modes: ['mrt'],
    });
    expect(filteredMode).toHaveLength(0);

    // Ketika mode 'krl' aktif -> muncul tepat di dalam viewport.
    const visible = estimateVehiclesFromActiveTrips(activeTrips, {
      nowMs: nowInJakartaMs,
      bounds: CENTRAL_JAKARTA_BOUNDS,
      modes: ['krl'],
    });
    expect(visible).toHaveLength(1);
    expect(visible[0]?.latitude).toBeGreaterThanOrEqual(CENTRAL_JAKARTA_BOUNDS.south);
    expect(visible[0]?.latitude).toBeLessThanOrEqual(CENTRAL_JAKARTA_BOUNDS.north);
  });

  it('mendukung trip KRL lintas tengah malam >= 86400 (misal 25:05:00 pada pukul 00:50 WIB)', () => {
    const krlLine = encodePolyline([
      { lat: -6.22, lon: 106.85 },
      { lat: -6.18, lon: 106.83 },
    ]);

    // Selasa 2026-12-29 pukul 00:50:00 WIB = 2026-12-28T17:50:00Z -> prevServiceSeconds = 89400 (24:50:00).
    const nowMs = Date.UTC(2026, 11, 28, 17, 50, 0);

    const overnightTrip: ActiveTripForEstimation = {
      tripId: 99,
      routeId: 4,
      routeGtfsId: 'krl:CIK',
      routeShortName: 'CIK',
      routeLongName: 'Cikarang Loop',
      routeColor: '#D71920',
      mode: 'krl',
      baseFareIdr: 3000,
      headsign: 'Manggarai',
      shapeId: 999,
      encodedPolyline: krlLine,
      totalDistM: 5000,
      startSec: 88500, // 24:35:00
      endSec: 90300, // 25:05:00
      isFrequencyBased: false,
      serviceDayOffset: -1,
      frequencies: [],
      stopTimes: [
        { stopSequence: 1, stopId: 1, arrivalSec: 88500, departureSec: 88500, shapeDistRatio: 0 },
        { stopSequence: 2, stopId: 2, arrivalSec: 90300, departureSec: 90300, shapeDistRatio: 1 },
      ],
    };

    const vehicles = estimateVehiclesFromActiveTrips([overnightTrip], {
      nowMs,
      bounds: CENTRAL_JAKARTA_BOUNDS,
      modes: ['krl'],
    });

    expect(vehicles).toHaveLength(1);
    expect(vehicles[0]?.id).toBe('tt-99-prev');
    // 24:50:00 tepat di tengah 24:35:00 .. 25:05:00 -> lat sekitar -6.20.
    expect(vehicles[0]?.latitude).toBeCloseTo(-6.2, 2);
  });

  it('memenuhi anggaran performa estimasi viewport < 50 ms (benchmark sintetis dan DB nyata jika tersedia)', async () => {
    const samplePolyline = encodePolyline([
      { lat: -6.24, lon: 106.8 },
      { lat: -6.22, lon: 106.81 },
      { lat: -6.2, lon: 106.82 },
      { lat: -6.18, lon: 106.83 },
      { lat: -6.16, lon: 106.84 },
    ]);
    const nowMs = Date.UTC(2026, 11, 28, 1, 30, 0); // 08:30 WIB

    const syntheticTrips: ActiveTripForEstimation[] = Array.from({ length: 180 }, (_, idx) => ({
      tripId: 1000 + idx,
      routeId: (idx % 30) + 1,
      routeGtfsId: `tj:${idx % 30}`,
      routeShortName: String((idx % 30) + 1),
      routeLongName: `Koridor ${(idx % 30) + 1}`,
      routeColor: '#00529B',
      mode: idx % 3 === 0 ? 'tj_brt' : 'mikrotrans',
      baseFareIdr: idx % 3 === 0 ? 3500 : 0,
      headsign: 'Kota',
      shapeId: (idx % 40) + 1,
      encodedPolyline: samplePolyline,
      totalDistM: 10_000,
      startSec: 18000,
      endSec: 79200,
      isFrequencyBased: true,
      serviceDayOffset: 0,
      frequencies: [
        { id: idx + 1, tripId: 1000 + idx, startSec: 18000, endSec: 79200, headwaySec: 600, exactTimes: 0 },
      ],
      stopTimes: [
        { stopSequence: 1, stopId: 1, arrivalSec: 18000, departureSec: 18000, shapeDistRatio: 0 },
        { stopSequence: 2, stopId: 2, arrivalSec: 18900, departureSec: 18900, shapeDistRatio: 0.5 },
        { stopSequence: 3, stopId: 3, arrivalSec: 19800, departureSec: 19800, shapeDistRatio: 1 },
      ],
    }));

    const cache = new Map();
    // Pemanasan cache polyline (mensimulasikan tick animasi peta berikutnya).
    estimateVehiclesFromActiveTrips(
      syntheticTrips,
      { nowMs, bounds: CENTRAL_JAKARTA_BOUNDS, modes: ['tj_brt', 'mikrotrans'] },
      cache,
    );

    const start = performance.now();
    const estimated = estimateVehiclesFromActiveTrips(
      syntheticTrips,
      { nowMs: nowMs + 1500, bounds: CENTRAL_JAKARTA_BOUNDS, modes: ['tj_brt', 'mikrotrans'] },
      cache,
    );
    const elapsedMs = performance.now() - start;

    expect(estimated.length).toBeGreaterThan(100);
    expect(elapsedMs).toBeLessThan(50);

    // Benchmark langsung di atas dist/transit.sqlite bila tersedia secara lokal.
    const realDbPath = path.resolve(process.cwd(), 'dist', 'transit.sqlite');
    if (existsSync(realDbPath)) {
      const realDb = new DatabaseSync(realDbPath, { readOnly: true });
      const repo = new SqliteTransitRepository(wrapNodeSqlite(realDb));
      const provider = new ScheduleEstimatorProvider(repo);
      try {
        // Warmup pertama
        await provider.getVehicles({
          nowMs,
          bounds: CENTRAL_JAKARTA_BOUNDS,
          modes: ['krl', 'mrt', 'lrt_jkt', 'lrt_jbk', 'tj_brt'],
        });

        const t0 = performance.now();
        const realVehicles = await provider.getVehicles({
          nowMs: nowMs + 1500,
          bounds: CENTRAL_JAKARTA_BOUNDS,
          modes: ['krl', 'mrt', 'lrt_jkt', 'lrt_jbk', 'tj_brt'],
        });
        const realElapsedMs = performance.now() - t0;

        expect(realVehicles.length).toBeGreaterThan(0);
        expect(realVehicles.every((v) => v.freshness === 'schedule_estimate')).toBe(true);
        expect(realElapsedMs).toBeLessThan(50);
      } finally {
        await repo.close();
      }
    }
  });
});
