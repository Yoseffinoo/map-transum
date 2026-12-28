import { existsSync } from 'node:fs';
import path from 'node:path';
import { performance } from 'node:perf_hooks';
import { DatabaseSync, type SQLInputValue } from 'node:sqlite';
import { describe, expect, it } from 'vitest';
import {
  SqliteTransitRepository,
  type SqliteExecutor,
  type SqliteParam,
} from '../../src/data/transit-db';
import { encodePolyline } from '../../src/feed/polyline';
import { buildRaptorIndex, planTrip, runRaptor } from '../../src/routing/raptor';
import type {
  RouteRecord,
  RoutingNetworkSnapshot,
  StopRecord,
  TransitItineraryLeg,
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

function makeStop(
  id: number,
  name: string,
  lat: number,
  lon: number,
  primaryMode: StopRecord['primaryMode'] = 'tj_brt',
  isPassThroughOnly = false,
): StopRecord {
  return {
    id,
    gtfsId: `${primaryMode}:S${id}`,
    name,
    lat,
    lon,
    locationType: 0,
    parentStationId: null,
    primaryMode,
    isBoarding: true,
    isPassThroughOnly,
    minZoom: 12,
  };
}

function makeRoute(
  id: number,
  mode: RouteRecord['mode'],
  shortName: string,
  baseFareIdr: number,
): RouteRecord {
  return {
    id,
    gtfsId: `${mode}:R${id}`,
    agencyId: 1,
    mode,
    shortName,
    longName: `Rute ${shortName}`,
    color: '#00529B',
    textColor: '#FFFFFF',
    baseFareIdr,
    minZoom: 12,
  };
}

describe('RAPTOR multimodal offline', () => {
  it('merencanakan rute lintas moda (headway TransJakarta -> transfer <= 500 m -> timetable KRL) lengkap dengan tarif, segmen, dan polyline', () => {
    const tjPoly = encodePolyline([
      { lat: -6.24, lon: 106.8 },
      { lat: -6.22, lon: 106.82 },
    ]);
    const krlPoly = encodePolyline([
      { lat: -6.221, lon: 106.821 },
      { lat: -6.18, lon: 106.83 },
    ]);

    const snapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Blok M', -6.24, 106.8, 'tj_brt'),
        makeStop(2, 'Dukuh Atas TJ', -6.22, 106.82, 'tj_brt'),
        // ~157 m dari Dukuh Atas TJ (di bawah batas transfer 500 m).
        makeStop(3, 'Stasiun Sudirman', -6.221, 106.821, 'krl'),
        makeStop(4, 'Stasiun Gondangdia', -6.18, 106.83, 'krl'),
      ],
      routes: [
        makeRoute(1, 'tj_brt', '1', 3500),
        makeRoute(2, 'krl', 'BOG', 3000),
      ],
      trips: [
        {
          id: 10,
          gtfsId: 'tj:t10',
          routeId: 1,
          serviceId: 1,
          shapeId: 1,
          headsign: 'Kota',
          directionId: 0,
          startSec: 28800,
          endSec: 36000,
          isFrequencyBased: true,
        },
        {
          id: 20,
          gtfsId: 'krl:t20',
          routeId: 2,
          serviceId: 1,
          shapeId: 2,
          headsign: 'Jakarta Kota',
          directionId: 0,
          startSec: 30000,
          endSec: 30900,
          isFrequencyBased: false,
        },
      ],
      stopTimes: [
        // TJ template: durasi 10 menit (600 detik).
        { tripId: 10, stopSequence: 1, stopId: 1, arrivalSec: 18000, departureSec: 18000, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 10, stopSequence: 2, stopId: 2, arrivalSec: 18600, departureSec: 18600, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        // KRL timetable: berangkat 08:20 (30000), tiba 08:35 (30900).
        { tripId: 20, stopSequence: 1, stopId: 3, arrivalSec: 30000, departureSec: 30000, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 20, stopSequence: 2, stopId: 4, arrivalSec: 30900, departureSec: 30900, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [
        { id: 1, tripId: 10, startSec: 28800, endSec: 36000, headwaySec: 300, exactTimes: 0 },
      ],
      transfers: [
        { fromStopId: 2, toStopId: 3, walkDistM: 204, walkSec: 200, source: 'spatial' },
      ],
      shapes: [
        { id: 1, encodedPolyline: tjPoly },
        { id: 2, encodedPolyline: krlPoly },
      ],
    };

    const itineraries = runRaptor(snapshot, {
      origin: { label: 'Blok M', latitude: -6.24, longitude: 106.8, stopId: 1 },
      destination: { label: 'Gondangdia', latitude: -6.18, longitude: 106.83, stopId: 4 },
      departureSec: 28800, // 08:00:00
    });

    expect(itineraries.length).toBeGreaterThanOrEqual(1);
    const best = itineraries[0];
    expect(best).toBeDefined();
    expect(best?.transferCount).toBe(1);
    expect(best?.totalFareIdr).toBe(6500); // 3500 TJ + 3000 KRL
    expect(best?.arrivalSec).toBe(30900);
    expect(best?.freshness).toBe('schedule_estimate');

    const transitLegs = best?.legs.filter(
      (leg): leg is TransitItineraryLeg => leg.kind === 'transit',
    );
    expect(transitLegs).toHaveLength(2);
    expect(transitLegs?.[0]?.mode).toBe('tj_brt');
    expect(transitLegs?.[0]?.isFrequencyBased).toBe(true);
    expect(transitLegs?.[0]?.encodedPolyline).toBe(tjPoly);
    expect(transitLegs?.[1]?.mode).toBe('krl');
    expect(transitLegs?.[1]?.encodedPolyline).toBe(krlPoly);
    expect(transitLegs?.[1]?.stopCount).toBe(1);
  });

  it('WAJIB menolak naik saat pickup_type === 1 dan menolak turun/transit saat drop_off_type === 1', () => {
    const snapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Asal (Drop-off only di R1)', -6.24, 106.8, 'tj_brt'),
        makeStop(2, 'Tengah (No drop-off di R2)', -6.22, 106.81, 'tj_brt'),
        makeStop(3, 'Tujuan', -6.2, 106.82, 'tj_brt'),
        makeStop(4, 'Transit Alternatif Sah', -6.21, 106.815, 'tj_brt'),
      ],
      routes: [
        makeRoute(1, 'tj_brt', 'R1', 3500),
        makeRoute(2, 'tj_brt', 'R2', 3500),
        makeRoute(3, 'tj_brt', 'R3', 3500),
      ],
      trips: [
        // R1: stop 1 punya pickup_type = 1 -> DILARANG naik di stop 1!
        { id: 1, gtfsId: 'tj:r1', routeId: 1, serviceId: 1, shapeId: null, headsign: 'Cepat', directionId: 0, startSec: 28800, endSec: 29400, isFrequencyBased: false },
        // R2: boleh naik di stop 1, tetapi stop 2 punya drop_off_type = 1 (tidak boleh turun atau transit di stop 2), boleh turun di stop 4.
        { id: 2, gtfsId: 'tj:r2', routeId: 2, serviceId: 1, shapeId: null, headsign: 'Via 4', directionId: 0, startSec: 28900, endSec: 29700, isFrequencyBased: false },
        // R3: dari stop 2 ke stop 3 sangat cepat (tapi tidak bisa dijangkau karena R2 dilarang turun di stop 2!), dan juga berhenti di stop 4 -> stop 3.
        { id: 3, gtfsId: 'tj:r3_fast', routeId: 3, serviceId: 1, shapeId: null, headsign: 'Express 2->3', directionId: 0, startSec: 29250, endSec: 29350, isFrequencyBased: false },
        { id: 4, gtfsId: 'tj:r3_legal', routeId: 3, serviceId: 1, shapeId: null, headsign: 'Via 4->3', directionId: 0, startSec: 29800, endSec: 30100, isFrequencyBased: false },
      ],
      stopTimes: [
        // R1: stop 1 pickup_type=1!
        { tripId: 1, stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, pickupType: 1, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 1, stopSequence: 2, stopId: 3, arrivalSec: 29400, departureSec: 29400, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        // R2: stop 2 drop_off_type=1!
        { tripId: 2, stopSequence: 1, stopId: 1, arrivalSec: 28900, departureSec: 28900, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 2, stopSequence: 2, stopId: 2, arrivalSec: 29200, departureSec: 29200, pickupType: 0, dropOffType: 1, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 2, stopSequence: 3, stopId: 4, arrivalSec: 29700, departureSec: 29700, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        // R3 fast dari stop 2 -> stop 3 (tidak boleh dipakai karena tidak boleh turun di stop 2!).
        { tripId: 3, stopSequence: 1, stopId: 2, arrivalSec: 29250, departureSec: 29250, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 3, stopSequence: 2, stopId: 3, arrivalSec: 29350, departureSec: 29350, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        // R3 legal dari stop 4 -> stop 3.
        { tripId: 4, stopSequence: 1, stopId: 4, arrivalSec: 29800, departureSec: 29800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 4, stopSequence: 2, stopId: 3, arrivalSec: 30100, departureSec: 30100, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [],
      transfers: [],
      shapes: [],
    };

    const itineraries = runRaptor(snapshot, {
      origin: { label: 'Asal', latitude: -6.24, longitude: 106.8, stopId: 1 },
      destination: { label: 'Tujuan', latitude: -6.2, longitude: 106.82, stopId: 3 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });

    expect(itineraries).toHaveLength(1);
    const transitLegs = itineraries[0]?.legs.filter(
      (leg): leg is TransitItineraryLeg => leg.kind === 'transit',
    );
    expect(transitLegs).toHaveLength(2);
    // Wajib tidak memakai trip 1 (pickup_type=1) maupun transit di stop 2 (drop_off_type=1).
    expect(transitLegs?.[0]?.tripId).toBe(2);
    expect(transitLegs?.[0]?.toStopId).toBe(4);
    expect(transitLegs?.[1]?.tripId).toBe(4);
    expect(transitLegs?.[1]?.fromStopId).toBe(4);
    expect(transitLegs?.[1]?.toStopId).toBe(3);

    // Uji langsung: tujuan stop 2 dari stop 1 tidak boleh bisa dicapai jika drop_off_type=1.
    const toForbiddenAlight = runRaptor(snapshot, {
      origin: { label: 'Asal', latitude: -6.24, longitude: 106.8, stopId: 1 },
      destination: { label: 'Tengah', latitude: -6.22, longitude: 106.81, stopId: 2 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(toForbiddenAlight).toEqual([]);

    // Uji kepatuhan pickup_type=1 dan drop_off_type=1 pada trip berbasis frequencies (TransJakarta).
    const freqSnapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Cawang Sentral', -6.246, 106.873, 'tj_brt'),
        makeStop(2, 'Komdak (Drop-off forbidden)', -6.221, 106.814, 'tj_brt'),
        makeStop(3, 'Semanggi', -6.22, 106.813, 'tj_brt'),
      ],
      routes: [makeRoute(1, 'tj_brt', '9', 3500)],
      trips: [
        {
          id: 90,
          gtfsId: 'tj:9',
          routeId: 1,
          serviceId: 1,
          shapeId: null,
          headsign: 'Pluit',
          directionId: 0,
          startSec: 18000,
          endSec: 79200,
          isFrequencyBased: true,
        },
      ],
      stopTimes: [
        { tripId: 90, stopSequence: 1, stopId: 1, arrivalSec: 18000, departureSec: 18000, pickupType: 1, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 90, stopSequence: 2, stopId: 2, arrivalSec: 18600, departureSec: 18600, pickupType: 0, dropOffType: 1, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 90, stopSequence: 3, stopId: 3, arrivalSec: 19200, departureSec: 19200, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [
        { id: 1, tripId: 90, startSec: 18000, endSec: 79200, headwaySec: 300, exactTimes: 0 },
      ],
      transfers: [],
      shapes: [],
    };

    // Tidak boleh naik di stop 1 (pickup_type=1) pada trip frekuensi.
    expect(
      runRaptor(freqSnapshot, {
        origin: { label: 'Cawang', latitude: -6.246, longitude: 106.873, stopId: 1 },
        destination: { label: 'Semanggi', latitude: -6.22, longitude: 106.813, stopId: 3 },
        departureSec: 28800,
        maxAccessWalkMeters: 0,
        maxEgressWalkMeters: 0,
      }),
    ).toEqual([]);

    // Boleh naik di stop 2 (pickup_type=0) lalu turun di stop 3 (drop_off_type=0).
    const legalFreq = runRaptor(freqSnapshot, {
      origin: { label: 'Komdak', latitude: -6.221, longitude: 106.814, stopId: 2 },
      destination: { label: 'Semanggi', latitude: -6.22, longitude: 106.813, stopId: 3 },
      departureSec: 28800,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(legalFreq).toHaveLength(1);
    expect(legalFreq[0]?.totalFareIdr).toBe(3500);
  });

  it('memisahkan pola pickup/drop_off berbeda serta menangani overtaking (trip cepat menyalip trip lambat pada rute sama)', () => {
    // Kasus 1: Dua trip pada rute & urutan stop identik, tetapi Trip A (08:00) melarang turun di stop 2 (drop_off_type=1),
    // sedangkan Trip B (08:05) mengizinkan turun di stop 2 (drop_off_type=0). Trip A tidak boleh menutupi Trip B.
    const diffPermSnapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Stasiun A', -6.24, 106.8, 'krl'),
        makeStop(2, 'Stasiun X', -6.22, 106.81, 'krl'),
        makeStop(3, 'Stasiun C', -6.2, 106.82, 'krl'),
      ],
      routes: [makeRoute(1, 'krl', 'BOG', 3000)],
      trips: [
        { id: 101, gtfsId: 'krl:no_drop_x', routeId: 1, serviceId: 1, shapeId: null, headsign: 'C', directionId: 0, startSec: 28800, endSec: 29400, isFrequencyBased: false },
        { id: 102, gtfsId: 'krl:allow_drop_x', routeId: 1, serviceId: 1, shapeId: null, headsign: 'C', directionId: 0, startSec: 29100, endSec: 29700, isFrequencyBased: false },
      ],
      stopTimes: [
        { tripId: 101, stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 101, stopSequence: 2, stopId: 2, arrivalSec: 29100, departureSec: 29100, pickupType: 0, dropOffType: 1, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 101, stopSequence: 3, stopId: 3, arrivalSec: 29400, departureSec: 29400, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 102, stopSequence: 1, stopId: 1, arrivalSec: 29100, departureSec: 29100, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 102, stopSequence: 2, stopId: 2, arrivalSec: 29400, departureSec: 29400, pickupType: 0, dropOffType: 0, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 102, stopSequence: 3, stopId: 3, arrivalSec: 29700, departureSec: 29700, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [],
      transfers: [],
      shapes: [],
    };

    const reachedX = runRaptor(diffPermSnapshot, {
      origin: { label: 'A', latitude: -6.24, longitude: 106.8, stopId: 1 },
      destination: { label: 'X', latitude: -6.22, longitude: 106.81, stopId: 2 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(reachedX).toHaveLength(1);
    const xLeg = reachedX[0]?.legs[0];
    expect(xLeg?.kind).toBe('transit');
    if (xLeg?.kind === 'transit') {
      expect(xLeg.tripId).toBe(102);
      expect(xLeg.arrivalSec).toBe(29400);
    }

    // Kasus 2: Overtaking timetable pada rute & urutan stop identik.
    // Trip 201 berangkat 08:00 tiba 08:40 (lambat); Trip 202 berangkat 08:05 tiba 08:25 (cepat/menyalip).
    const overtakeSnapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Bogor', -6.59, 106.79, 'krl'),
        makeStop(2, 'Depok', -6.4, 106.82, 'krl'),
        makeStop(3, 'Manggarai', -6.21, 106.85, 'krl'),
      ],
      routes: [makeRoute(1, 'krl', 'BOG', 3000)],
      trips: [
        { id: 201, gtfsId: 'krl:slow', routeId: 1, serviceId: 1, shapeId: null, headsign: 'Manggarai', directionId: 0, startSec: 28800, endSec: 31200, isFrequencyBased: false },
        { id: 202, gtfsId: 'krl:fast', routeId: 1, serviceId: 1, shapeId: null, headsign: 'Manggarai', directionId: 0, startSec: 29100, endSec: 30300, isFrequencyBased: false },
      ],
      stopTimes: [
        { tripId: 201, stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 201, stopSequence: 2, stopId: 2, arrivalSec: 30000, departureSec: 30000, pickupType: 0, dropOffType: 0, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 201, stopSequence: 3, stopId: 3, arrivalSec: 31200, departureSec: 31200, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 202, stopSequence: 1, stopId: 1, arrivalSec: 29100, departureSec: 29100, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 202, stopSequence: 2, stopId: 2, arrivalSec: 29700, departureSec: 29700, pickupType: 0, dropOffType: 0, shapeDistRatio: 0.5, timepoint: 1 },
        { tripId: 202, stopSequence: 3, stopId: 3, arrivalSec: 30300, departureSec: 30300, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [],
      transfers: [],
      shapes: [],
    };

    const fastResult = runRaptor(overtakeSnapshot, {
      origin: { label: 'Bogor', latitude: -6.59, longitude: 106.79, stopId: 1 },
      destination: { label: 'Manggarai', latitude: -6.21, longitude: 106.85, stopId: 3 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(fastResult).toHaveLength(1);
    expect(fastResult[0]?.arrivalSec).toBe(30300); // Wajib memilih trip cepat 08:25, bukan 08:40!
    const fastLeg = fastResult[0]?.legs[0];
    expect(fastLeg?.kind).toBe('transit');
    if (fastLeg?.kind === 'transit') {
      expect(fastLeg.tripId).toBe(202);
    }
  });

  it('mendukung jam KRL lewat tengah malam >= 86400 (misal 25:05:00)', () => {
    const snapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'Stasiun Manggarai', -6.2099, 106.8502, 'krl'),
        makeStop(2, 'Stasiun Bekasi', -6.2362, 106.9993, 'krl'),
      ],
      routes: [makeRoute(1, 'krl', 'CIK', 3000)],
      trips: [
        {
          id: 501,
          gtfsId: 'krl:night501',
          routeId: 1,
          serviceId: 1,
          shapeId: null,
          headsign: 'Cikarang',
          directionId: 0,
          startSec: 88800, // 24:40:00
          endSec: 90300, // 25:05:00
          isFrequencyBased: false,
        },
      ],
      stopTimes: [
        { tripId: 501, stopSequence: 1, stopId: 1, arrivalSec: 88800, departureSec: 88800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 501, stopSequence: 2, stopId: 2, arrivalSec: 90300, departureSec: 90300, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [],
      transfers: [],
      shapes: [],
    };

    const result = runRaptor(snapshot, {
      origin: { label: 'Manggarai', latitude: -6.2099, longitude: 106.8502, stopId: 1 },
      destination: { label: 'Bekasi', latitude: -6.2362, longitude: 106.9993, stopId: 2 },
      departureSec: 86100, // 23:55:00
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });

    expect(result).toHaveLength(1);
    expect(result[0]?.arrivalSec).toBe(90300); // 25:05:00
    const leg = result[0]?.legs[0];
    expect(leg?.kind).toBe('transit');
    if (leg?.kind === 'transit') {
      expect(leg.departureSec).toBe(88800);
      expect(leg.arrivalSec).toBe(90300);
    }
  });

  it('planTrip end-to-end menemukan KRL 25:05:00 lewat SqliteTransitRepository saat berangkat dini hari 00:35 WIB', async () => {
    const db = new DatabaseSync(':memory:');
    db.exec(`
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
      CREATE TABLE agencies (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, name TEXT, url TEXT, timezone TEXT, license TEXT, attribution_text TEXT);
      CREATE TABLE routes (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, agency_id INTEGER, mode TEXT, short_name TEXT, long_name TEXT, color TEXT, text_color TEXT, base_fare_idr INTEGER, min_zoom INTEGER);
      CREATE TABLE stops (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, name TEXT, lat REAL, lon REAL, location_type INTEGER, parent_station_id INTEGER, primary_mode TEXT, is_boarding INTEGER, is_pass_through_only INTEGER, min_zoom INTEGER);
      CREATE TABLE shapes (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, mode TEXT, encoded_polyline TEXT, total_dist_m REAL, min_lat REAL, max_lat REAL, min_lon REAL, max_lon REAL, min_zoom INTEGER);
      CREATE TABLE calendar (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, weekday_mask INTEGER, start_date INTEGER, end_date INTEGER);
      CREATE TABLE trips (id INTEGER PRIMARY KEY, gtfs_id TEXT UNIQUE, route_id INTEGER, service_id INTEGER, shape_id INTEGER, headsign TEXT, direction_id INTEGER, start_sec INTEGER, end_sec INTEGER, is_frequency_based INTEGER);
      CREATE TABLE stop_times (trip_id INTEGER, stop_sequence INTEGER, stop_id INTEGER, arrival_sec INTEGER, departure_sec INTEGER, pickup_type INTEGER, drop_off_type INTEGER, shape_dist_ratio REAL, timepoint INTEGER, PRIMARY KEY (trip_id, stop_sequence)) WITHOUT ROWID;
      CREATE TABLE frequencies (id INTEGER PRIMARY KEY, trip_id INTEGER, start_sec INTEGER, end_sec INTEGER, headway_sec INTEGER, exact_times INTEGER);
      CREATE TABLE transfers (from_stop_id INTEGER, to_stop_id INTEGER, walk_dist_m INTEGER, walk_sec INTEGER, source TEXT, PRIMARY KEY (from_stop_id, to_stop_id)) WITHOUT ROWID;

      INSERT INTO agencies VALUES (1, 'krl:KCI', 'KAI Commuter', NULL, 'Asia/Jakarta', 'ODbL 1.0', 'ModaHub');
      INSERT INTO routes VALUES (1, 'krl:CIK', 1, 'krl', 'CIK', 'Cikarang', '#D71920', '#FFFFFF', 3000, 12);
      INSERT INTO stops VALUES
        (1, 'krl:MGR', 'Manggarai', -6.2099, 106.8502, 0, NULL, 'krl', 1, 0, 12),
        (2, 'krl:BKS', 'Bekasi', -6.2362, 106.9993, 0, NULL, 'krl', 1, 0, 12);
      INSERT INTO calendar VALUES (1, 'krl:MON', 1, 20261201, 20271231);
      INSERT INTO trips VALUES (501, 'krl:night', 1, 1, NULL, 'Cikarang', 0, 88800, 90300, 0);
      INSERT INTO stop_times VALUES
        (501, 1, 1, 88800, 88800, 0, 0, 0.0, 1),
        (501, 2, 2, 90300, 90300, 0, 0, 1.0, 1);
    `);
    const repo = new SqliteTransitRepository(wrapNodeSqlite(db));
    try {
      // Selasa 2026-12-29 00:35:00 WIB (2026-12-28T17:35:00Z): layanan Senin punya KRL 24:40 -> 25:05 (tergeser ke 00:40 -> 01:05).
      const itineraries = await planTrip(repo, {
        origin: { label: 'Manggarai', latitude: -6.2099, longitude: 106.8502, stopId: 1 },
        destination: { label: 'Bekasi', latitude: -6.2362, longitude: 106.9993, stopId: 2 },
        departureMs: Date.UTC(2026, 11, 28, 17, 35, 0),
        maxAccessWalkMeters: 0,
        maxEgressWalkMeters: 0,
      });

      expect(itineraries).toHaveLength(1);
      expect(itineraries[0]?.arrivalSec).toBe(3900); // 01:05:00
      const leg = itineraries[0]?.legs[0];
      expect(leg?.kind).toBe('transit');
      if (leg?.kind === 'transit') {
        expect(leg.tripId).toBe(501);
        expect(leg.departureSec).toBe(2400); // 00:40:00
      }
    } finally {
      await repo.close();
    }
  });

  it('menegakkan batas transfer spasial 500 m, mengizinkan skybridge GTFS, menghormati penalti intra-stasiun 300 s, dan batas maks 3 transit', () => {
    const snapshot: RoutingNetworkSnapshot = {
      stops: [
        makeStop(1, 'S1', -6.200, 106.800, 'tj_brt'),
        makeStop(2, 'S2', -6.200, 106.810, 'tj_brt'),
        // ~650 m dari S2 -> harus ditolak jika source='spatial'!
        makeStop(3, 'S3_Jauh', -6.2059, 106.810, 'tj_brt'),
        makeStop(4, 'S4', -6.2059, 106.820, 'tj_brt'),
        // Untuk uji penalti intra-stasiun 300 detik di Manggarai (S5)
        makeStop(5, 'Manggarai', -6.2099, 106.8502, 'krl'),
        makeStop(6, 'Bogor', -6.5950, 106.7900, 'krl'),
        makeStop(7, 'Tanah Abang', -6.1857, 106.8109, 'krl'),
      ],
      routes: [
        makeRoute(1, 'tj_brt', 'A', 3500),
        makeRoute(2, 'tj_brt', 'B', 3500),
        makeRoute(3, 'krl', 'BOG', 3000),
        makeRoute(4, 'krl', 'CIK', 3000),
      ],
      trips: [
        { id: 1, gtfsId: 't1', routeId: 1, serviceId: 1, shapeId: null, headsign: 'S2', directionId: 0, startSec: 28800, endSec: 29100, isFrequencyBased: false },
        { id: 2, gtfsId: 't2', routeId: 2, serviceId: 1, shapeId: null, headsign: 'S4', directionId: 0, startSec: 30000, endSec: 30300, isFrequencyBased: false },
        // KRL Bogor tiba di Manggarai 08:10:00 (29400).
        { id: 3, gtfsId: 'krl1', routeId: 3, serviceId: 1, shapeId: null, headsign: 'Manggarai', directionId: 0, startSec: 28800, endSec: 29400, isFrequencyBased: false },
        // KRL Cikarang 1 berangkat 08:12:00 (29520 -> hanya 120s, kurang dari min_transfer_time 300s -> harus terlewat!).
        { id: 4, gtfsId: 'krl2_tight', routeId: 4, serviceId: 1, shapeId: null, headsign: 'Tanah Abang', directionId: 0, startSec: 29520, endSec: 29820, isFrequencyBased: false },
        // KRL Cikarang 2 berangkat 08:16:00 (29760 -> 360s >= 300s -> sah dinaiki!).
        { id: 5, gtfsId: 'krl2_safe', routeId: 4, serviceId: 1, shapeId: null, headsign: 'Tanah Abang', directionId: 0, startSec: 29760, endSec: 30060, isFrequencyBased: false },
      ],
      stopTimes: [
        { tripId: 1, stopSequence: 1, stopId: 1, arrivalSec: 28800, departureSec: 28800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 1, stopSequence: 2, stopId: 2, arrivalSec: 29100, departureSec: 29100, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 2, stopSequence: 1, stopId: 3, arrivalSec: 30000, departureSec: 30000, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 2, stopSequence: 2, stopId: 4, arrivalSec: 30300, departureSec: 30300, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 3, stopSequence: 1, stopId: 6, arrivalSec: 28800, departureSec: 28800, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 3, stopSequence: 2, stopId: 5, arrivalSec: 29400, departureSec: 29400, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 4, stopSequence: 1, stopId: 5, arrivalSec: 29520, departureSec: 29520, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 4, stopSequence: 2, stopId: 7, arrivalSec: 29820, departureSec: 29820, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
        { tripId: 5, stopSequence: 1, stopId: 5, arrivalSec: 29760, departureSec: 29760, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
        { tripId: 5, stopSequence: 2, stopId: 7, arrivalSec: 30060, departureSec: 30060, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
      ],
      frequencies: [],
      transfers: [
        // Transfer spasial 650 m (> 500 m) -> WAJIB dibuang oleh RAPTOR!
        { fromStopId: 2, toStopId: 3, walkDistM: 845, walkSec: 740, source: 'spatial' },
        // Self-transfer resmi KRL 300 detik di Manggarai.
        { fromStopId: 5, toStopId: 5, walkDistM: 0, walkSec: 300, source: 'gtfs' },
      ],
      shapes: [],
    };

    // 1. Transfer spasial > 500 m ditolak -> tidak ada rute S1 -> S4.
    const blockedSpatial = runRaptor(snapshot, {
      origin: { label: 'S1', latitude: -6.2, longitude: 106.8, stopId: 1 },
      destination: { label: 'S4', latitude: -6.2059, longitude: 106.82, stopId: 4 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(blockedSpatial).toEqual([]);

    // 2. Jika edge 650 m itu adalah skybridge resmi GTFS (source='gtfs'), diizinkan!
    const withSkybridge: RoutingNetworkSnapshot = {
      ...snapshot,
      transfers: [
        { fromStopId: 2, toStopId: 3, walkDistM: 845, walkSec: 740, source: 'gtfs' },
      ],
    };
    const viaSkybridge = runRaptor(withSkybridge, {
      origin: { label: 'S1', latitude: -6.2, longitude: 106.8, stopId: 1 },
      destination: { label: 'S4', latitude: -6.2059, longitude: 106.82, stopId: 4 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(viaSkybridge).toHaveLength(1);
    expect(viaSkybridge[0]?.transferCount).toBe(1);

    // 3. Penalti intra-stasiun 300 s di Manggarai memaksa naik KRL 2 (tripId=5), bukan KRL 1 (tripId=4).
    const krlTransfer = runRaptor(snapshot, {
      origin: { label: 'Bogor', latitude: -6.595, longitude: 106.79, stopId: 6 },
      destination: { label: 'Tanah Abang', latitude: -6.1857, longitude: 106.8109, stopId: 7 },
      departureSec: 28700,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(krlTransfer).toHaveLength(1);
    const krlLegs = krlTransfer[0]?.legs.filter(
      (leg): leg is TransitItineraryLeg => leg.kind === 'transit',
    );
    expect(krlLegs?.[1]?.tripId).toBe(5);
  });

  it('mengembalikan array kosong jika tidak ada rute atau melebihi batas maksimal 3 kali transit', () => {
    // Rantai 5 rute (butuh 4 kali transit: S1->S2->S3->S4->S5->S6).
    const stops = [1, 2, 3, 4, 5, 6].map((id) =>
      makeStop(id, `Stop ${id}`, -6.2 - id * 0.02, 106.8, 'tj_brt'),
    );
    const routes = [1, 2, 3, 4, 5].map((id) => makeRoute(id, 'tj_brt', `L${id}`, 3500));
    const trips = routes.map((r, idx) => ({
      id: idx + 1,
      gtfsId: `t${idx + 1}`,
      routeId: r.id,
      serviceId: 1,
      shapeId: null,
      headsign: `Stop ${idx + 2}`,
      directionId: 0,
      startSec: 28800 + idx * 600,
      endSec: 28800 + idx * 600 + 300,
      isFrequencyBased: false,
    }));
    const stopTimes = trips.flatMap((t, idx) => [
      { tripId: t.id, stopSequence: 1, stopId: idx + 1, arrivalSec: t.startSec, departureSec: t.startSec, pickupType: 0, dropOffType: 0, shapeDistRatio: 0, timepoint: 1 },
      { tripId: t.id, stopSequence: 2, stopId: idx + 2, arrivalSec: t.endSec, departureSec: t.endSec, pickupType: 0, dropOffType: 0, shapeDistRatio: 1, timepoint: 1 },
    ]);

    const snapshot: RoutingNetworkSnapshot = {
      stops,
      routes,
      trips,
      stopTimes,
      frequencies: [],
      transfers: [],
      shapes: [],
    };

    // 4 transit (S1 -> S6) melebihi batas maksimal 3 kali transit -> kosong!
    const fourTransfers = runRaptor(snapshot, {
      origin: { label: 'S1', latitude: stops[0]?.lat ?? 0, longitude: 106.8, stopId: 1 },
      destination: { label: 'S6', latitude: stops[5]?.lat ?? 0, longitude: 106.8, stopId: 6 },
      departureSec: 28700,
      maxTransfers: 3,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(fourTransfers).toEqual([]);

    // 3 transit (S1 -> S5) tepat di batas 3 transit -> ditemukan!
    const threeTransfers = runRaptor(snapshot, {
      origin: { label: 'S1', latitude: stops[0]?.lat ?? 0, longitude: 106.8, stopId: 1 },
      destination: { label: 'S5', latitude: stops[4]?.lat ?? 0, longitude: 106.8, stopId: 5 },
      departureSec: 28700,
      maxTransfers: 3,
      maxAccessWalkMeters: 0,
      maxEgressWalkMeters: 0,
    });
    expect(threeTransfers).toHaveLength(1);
    expect(threeTransfers[0]?.transferCount).toBe(3);

    // Tujuan terisolasi di luar Jabodetabek -> kosong tanpa error.
    const isolated = runRaptor(snapshot, {
      origin: { label: 'S1', latitude: -6.22, longitude: 106.8, stopId: 1 },
      destination: { label: 'Laut', latitude: -5.5, longitude: 106.0 },
      departureSec: 28700,
    });
    expect(isolated).toEqual([]);
  });

  it('memenuhi anggaran performa RAPTOR < 500 ms pada jaringan penuh Jabodetabek (dist/transit.sqlite jika tersedia)', async () => {
    const realDbPath = path.resolve(process.cwd(), 'dist', 'transit.sqlite');
    if (!existsSync(realDbPath)) {
      return;
    }

    const realDb = new DatabaseSync(realDbPath, { readOnly: true });
    const repo = new SqliteTransitRepository(wrapNodeSqlite(realDb));
    try {
      // Senin 2026-12-28 08:00 WIB: rute multimodal Lebak Bulus -> Monas / Bundaran HI.
      const departureMs = Date.UTC(2026, 11, 28, 1, 0, 0);

      // Uji end-to-end planTrip (termasuk pembacaan snapshot SQLite & build index).
      const coldStart = performance.now();
      const firstResult = await planTrip(repo, {
        origin: { label: 'Lebak Bulus', latitude: -6.2894, longitude: 106.7749 },
        destination: { label: 'Bundaran HI', latitude: -6.1931, longitude: 106.823 },
        departureMs,
      });
      const coldMs = performance.now() - coldStart;

      expect(firstResult.length).toBeGreaterThan(0);
      expect(coldMs).toBeLessThan(1500);

      // Uji performa RAPTOR murni pada snapshot yang sudah diindeks (rute lintas moda Depok -> Kelapa Gading).
      const snapshot = await repo.getRoutingSnapshotForDate({
        dateYyyymmdd: 20261228,
        weekdayBit: 1,
        prevDateYyyymmdd: 20261227,
        prevWeekdayBit: 64,
      });
      buildRaptorIndex(snapshot);

      const t0 = performance.now();
      const multiModal = runRaptor(snapshot, {
        origin: { label: 'Depok Baru', latitude: -6.3911, longitude: 106.8217 },
        destination: { label: 'Bundaran HI', latitude: -6.1931, longitude: 106.823 },
        departureSec: 8 * 3600,
      });
      const raptorMs = performance.now() - t0;

      expect(multiModal.length).toBeGreaterThan(0);
      expect(raptorMs).toBeLessThan(500);

      // Uji rute melibatkan Stasiun LRT Jakarta Matraman yang telah dibuka via overrides.json.
      const t1 = performance.now();
      const lrtRoute = runRaptor(snapshot, {
        origin: { label: 'Pegangsaan Dua', latitude: -6.1683, longitude: 106.9147 },
        destination: { label: 'Matraman', latitude: -6.2007, longitude: 106.8576 },
        departureSec: 8 * 3600,
      });
      const lrtMs = performance.now() - t1;

      expect(lrtRoute.length).toBeGreaterThan(0);
      expect(lrtMs).toBeLessThan(500);
    } finally {
      await repo.close();
    }
  });
});
