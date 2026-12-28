import { describe, expect, it, vi } from 'vitest';
import {
  decodePolyline,
  decodePolylineToLngLat,
  encodePolyline,
  interpolateAlongPolyline,
  interpolateEncodedPolyline,
  preparePolyline,
} from '../../src/feed/polyline';
import {
  geocodePhoton,
  searchPlacesWithOfflineFallback,
} from '../../src/routing/geocoder';
import {
  WALK_ROUTE_FACTOR,
  computeBearingDegrees,
  computeBoundingBox,
  estimateWalkDistanceMeters,
  estimateWalkDurationSec,
  haversineDistanceMeters,
  isPointInBounds,
} from '../../src/routing/haversine';
import type { StopRecord, TransitRepository } from '../../src/types/transit';

describe('polyline presisi 5 & interpolasi koordinat', () => {
  it('melakukan round-trip encode dan decode dengan galat di bawah 2 meter', () => {
    const original = [
      { lat: -6.17539, lon: 106.82715 }, // Monas
      { lat: -6.19505, lon: 106.82301 }, // Bundaran HI
      { lat: -6.22462, lon: 106.80876 }, // Senayan
      { lat: -6.28941, lon: 106.77492 }, // Lebak Bulus
    ];

    const encoded = encodePolyline(original);
    expect(encoded.length).toBeGreaterThan(0);

    const decoded = decodePolyline(encoded);
    expect(decoded).toHaveLength(original.length);

    for (let i = 0; i < original.length; i += 1) {
      const a = original[i];
      const b = decoded[i];
      expect(a).toBeDefined();
      expect(b).toBeDefined();
      if (a && b) {
        const errM = haversineDistanceMeters(a.lat, a.lon, b.lat, b.lon);
        expect(errM).toBeLessThan(2);
      }
    }

    const lngLat = decodePolylineToLngLat(encoded);
    expect(lngLat).toHaveLength(original.length);
    expect(lngLat[0]?.[0]).toBeCloseTo(106.82715, 4);
    expect(lngLat[0]?.[1]).toBeCloseTo(-6.17539, 4);
  });

  it('menangani string kosong, terpotong, dan polyline satu titik tanpa crash', () => {
    expect(decodePolyline('')).toEqual([]);
    expect(interpolateEncodedPolyline('', 0.5)).toBeNull();
    // String terpotong tidak menghasilkan nilai NaN.
    expect(() => decodePolyline('_p~iF~')).not.toThrow();

    const singleEncoded = encodePolyline([{ lat: -6.2, lon: 106.8 }]);
    const pos = interpolateEncodedPolyline(singleEncoded, 0.5);
    expect(pos).not.toBeNull();
    expect(pos?.latitude).toBeCloseTo(-6.2, 4);
    expect(pos?.longitude).toBeCloseTo(106.8, 4);
    expect(pos?.bearing).toBe(0);
  });

  it('menginterpolasi posisi dan bearing secara presisi pada rasio 0.0, 0.5, 1.0 serta clamp out-of-range', () => {
    // Segmen lurus ke arah Timur (bearing sekitar 90 derajat).
    const eastPoints = [
      { lat: -6.2, lon: 106.8 },
      { lat: -6.2, lon: 106.82 },
      { lat: -6.2, lon: 106.84 },
    ];
    const decoded = preparePolyline(encodePolyline(eastPoints));
    expect(decoded.totalDistM).toBeGreaterThan(4000);

    const start = interpolateAlongPolyline(decoded, -0.5);
    const mid = interpolateAlongPolyline(decoded, 0.5);
    const end = interpolateAlongPolyline(decoded, 1.8);

    expect(start?.ratio).toBe(0);
    expect(start?.longitude).toBeCloseTo(106.8, 4);
    expect(start?.bearing).toBeGreaterThan(88);
    expect(start?.bearing).toBeLessThan(92);

    expect(mid?.ratio).toBe(0.5);
    expect(mid?.latitude).toBeCloseTo(-6.2, 4);
    expect(mid?.longitude).toBeCloseTo(106.82, 4);
    expect(mid?.bearing).toBeGreaterThan(88);
    expect(mid?.bearing).toBeLessThan(92);

    expect(end?.ratio).toBe(1);
    expect(end?.longitude).toBeCloseTo(106.84, 4);

    // Cek bearing empat mata angin utama.
    expect(computeBearingDegrees(-6.2, 106.8, -6.19, 106.8)).toBeCloseTo(0, 1);
    expect(computeBearingDegrees(-6.2, 106.8, -6.21, 106.8)).toBeCloseTo(180, 1);
    expect(computeBearingDegrees(-6.2, 106.8, -6.2, 106.79)).toBeCloseTo(270, 0);
  });
});

describe('haversine & estimasi jalan kaki 1.3x', () => {
  it('menghitung jarak Haversine, faktor jalan kaki 1.3x, dan bounding box', () => {
    const monasToHi = haversineDistanceMeters(-6.17539, 106.82715, -6.19505, 106.82301);
    expect(monasToHi).toBeGreaterThan(2100);
    expect(monasToHi).toBeLessThan(2400);

    expect(estimateWalkDistanceMeters(500)).toBe(Math.round(500 * WALK_ROUTE_FACTOR));
    expect(estimateWalkDurationSec(500)).toBe(Math.ceil(650 / 1.2));
    expect(
      estimateWalkDurationSec(50, { transferBufferSec: 30, minSec: 60 }),
    ).toBeGreaterThanOrEqual(60);

    const bbox = computeBoundingBox(-6.2, 106.82, 1000);
    expect(isPointInBounds(-6.2, 106.82, bbox)).toBe(true);
    expect(isPointInBounds(-6.25, 106.82, bbox)).toBe(false);
  });
});

describe('geocoder Photon online dengan fallback offline mulus', () => {
  it('memparse hasil Photon di dalam bbox Jabodetabek dan membuang hasil luar bbox', async () => {
    const mockFetch = vi.fn<typeof fetch>().mockResolvedValue(
      new Response(
        JSON.stringify({
          features: [
            {
              geometry: { type: 'Point', coordinates: [106.823, -6.195] },
              properties: {
                osm_type: 'N',
                osm_id: 101,
                name: 'Bundaran HI',
                street: 'Jalan MH Thamrin',
                city: 'Jakarta Pusat',
              },
            },
            {
              // Di luar Jabodetabek (Bandung), harus dibuang.
              geometry: { type: 'Point', coordinates: [107.6191, -6.9175] },
              properties: {
                osm_type: 'N',
                osm_id: 202,
                name: 'Gedung Sate',
                city: 'Bandung',
              },
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      ),
    );

    const results = await geocodePhoton('Bundaran HI', { fetchImpl: mockFetch });
    expect(results).toHaveLength(1);
    expect(results[0]?.name).toBe('Bundaran HI');
    expect(results[0]?.source).toBe('photon');
    expect(results[0]?.subtitle).toContain('Jakarta Pusat');

    const callInit = mockFetch.mock.calls[0]?.[1];
    const headers = callInit?.headers as Record<string, string> | undefined;
    expect(headers?.['User-Agent']).toContain('TransumMap');
  });

  it('jatuh balik ke array kosong tanpa throw saat jaringan offline atau timeout', async () => {
    const failingFetch = vi
      .fn<typeof fetch>()
      .mockRejectedValue(new Error('Network request failed'));

    const res = await geocodePhoton('Sudirman', { fetchImpl: failingFetch });
    expect(res).toEqual([]);

    const slowFetch = vi.fn<typeof fetch>().mockImplementation(
      (_input, init) =>
        new Promise((_resolve, reject) => {
          init?.signal?.addEventListener('abort', () => {
            reject(new Error('Aborted'));
          });
        }),
    );

    const timedOut = await geocodePhoton('Sudirman', {
      fetchImpl: slowFetch,
      timeoutMs: 200,
    });
    expect(timedOut).toEqual([]);
  });

  it('searchPlacesWithOfflineFallback tetap mengembalikan halte offline saat Photon offline', async () => {
    const offlineStop: StopRecord = {
      id: 7,
      gtfsId: 'mrt:BHI',
      name: 'Bundaran HI',
      lat: -6.193,
      lon: 106.823,
      locationType: 0,
      parentStationId: null,
      primaryMode: 'mrt',
      isBoarding: true,
      isPassThroughOnly: false,
      minZoom: 12,
    };

    const fakeRepo = {
      searchStops: vi.fn().mockResolvedValue([offlineStop]),
    } as unknown as TransitRepository;

    const failingFetch = vi
      .fn<typeof fetch>()
      .mockRejectedValue(new Error('Offline'));

    const combined = await searchPlacesWithOfflineFallback('Bundaran', fakeRepo, {
      fetchImpl: failingFetch,
    });

    expect(combined).toHaveLength(1);
    expect(combined[0]?.source).toBe('offline_stop');
    expect(combined[0]?.stopId).toBe(7);
  });
});
