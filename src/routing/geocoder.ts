import type {
  GeocodingResult,
  TransitRepository,
  ViewportBounds,
} from '../types/transit';
import { isPointInBounds } from './haversine';

export const PHOTON_API_URL = 'https://photon.komoot.io/api';
export const PHOTON_TIMEOUT_MS = 3500;
export const PHOTON_USER_AGENT = 'TransumMap/0.1.0 (Android personal transit app)';

const JABODETABEK_BOUNDS: ViewportBounds = {
  west: 106.2,
  south: -6.66,
  east: 107.23,
  north: -5.98,
};

const JABODETABEK_BIAS_LAT = -6.1754;
const JABODETABEK_BIAS_LON = 106.8272;

export interface GeocodeOptions {
  readonly limit?: number;
  readonly timeoutMs?: number;
  readonly bounds?: ViewportBounds;
  readonly endpointUrl?: string;
  readonly userAgent?: string;
  readonly fetchImpl?: typeof fetch;
}

interface PhotonProperties {
  readonly osm_id?: number;
  readonly osm_type?: string;
  readonly name?: string;
  readonly street?: string;
  readonly housenumber?: string;
  readonly district?: string;
  readonly locality?: string;
  readonly city?: string;
  readonly county?: string;
  readonly state?: string;
}

interface PhotonFeature {
  readonly geometry?: {
    readonly type?: string;
    readonly coordinates?: readonly unknown[];
  };
  readonly properties?: PhotonProperties;
}

interface PhotonResponse {
  readonly features?: readonly PhotonFeature[];
}

function buildSubtitle(props: PhotonProperties): string {
  const parts: string[] = [];
  if (props.street) {
    parts.push(
      props.housenumber ? `${props.street} ${props.housenumber}` : props.street,
    );
  }
  if (props.district) {
    parts.push(props.district);
  } else if (props.locality) {
    parts.push(props.locality);
  }
  if (props.city) {
    parts.push(props.city);
  } else if (props.county) {
    parts.push(props.county);
  } else if (props.state) {
    parts.push(props.state);
  }
  return parts.join(', ') || 'Jabodetabek';
}

function parsePhotonFeatures(
  payload: unknown,
  bounds: ViewportBounds,
  limit: number,
): GeocodingResult[] {
  if (!payload || typeof payload !== 'object') {
    return [];
  }
  const features = (payload as PhotonResponse).features;
  if (!Array.isArray(features)) {
    return [];
  }

  const results: GeocodingResult[] = [];
  for (let i = 0; i < features.length && results.length < limit; i += 1) {
    const feature = features[i];
    const coords = feature?.geometry?.coordinates;
    if (!Array.isArray(coords) || coords.length < 2) {
      continue;
    }
    const lon = coords[0];
    const lat = coords[1];
    if (
      typeof lon !== 'number' ||
      typeof lat !== 'number' ||
      !Number.isFinite(lon) ||
      !Number.isFinite(lat)
    ) {
      continue;
    }
    if (!isPointInBounds(lat, lon, bounds)) {
      continue;
    }

    const props = feature?.properties ?? {};
    const name =
      (typeof props.name === 'string' && props.name.trim()) ||
      (typeof props.street === 'string' && props.street.trim()) ||
      'Lokasi Jabodetabek';
    const osmKey =
      props.osm_type && props.osm_id !== undefined
        ? `${props.osm_type}-${props.osm_id}`
        : `${lat.toFixed(5)}-${lon.toFixed(5)}-${i}`;

    results.push({
      id: `photon:${osmKey}`,
      name,
      subtitle: buildSubtitle(props),
      latitude: lat,
      longitude: lon,
      source: 'photon',
    });
  }

  return results;
}

// Geocoding online opsional memakai Photon OSM; selalu fallback ke array kosong tanpa throw saat offline.
export async function geocodePhoton(
  query: string,
  options?: GeocodeOptions,
): Promise<readonly GeocodingResult[]> {
  const trimmed = query.trim();
  if (trimmed.length < 2) {
    return [];
  }

  const limit = Math.max(1, Math.min(20, options?.limit ?? 6));
  const timeoutMs = Math.max(200, options?.timeoutMs ?? PHOTON_TIMEOUT_MS);
  const bounds = options?.bounds ?? JABODETABEK_BOUNDS;
  const endpointUrl = options?.endpointUrl ?? PHOTON_API_URL;
  const userAgent = options?.userAgent ?? PHOTON_USER_AGENT;
  const fetchFn = options?.fetchImpl ?? globalThis.fetch;

  if (typeof fetchFn !== 'function') {
    return [];
  }

  const url = new URL(endpointUrl);
  url.searchParams.set('q', trimmed);
  url.searchParams.set('limit', String(limit));
  url.searchParams.set('lat', String(JABODETABEK_BIAS_LAT));
  url.searchParams.set('lon', String(JABODETABEK_BIAS_LON));
  url.searchParams.set(
    'bbox',
    `${bounds.west},${bounds.south},${bounds.east},${bounds.north}`,
  );

  const controller = new AbortController();
  const timer = setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  try {
    const response = await fetchFn(url.toString(), {
      method: 'GET',
      headers: {
        Accept: 'application/json',
        'User-Agent': userAgent,
      },
      signal: controller.signal,
    });

    if (!response.ok) {
      return [];
    }

    const payload: unknown = await response.json();
    return parsePhotonFeatures(payload, bounds, limit);
  } catch {
    // Offline, timeout, atau kegagalan jaringan harus jatuh balik mulus tanpa error.
    return [];
  } finally {
    clearTimeout(timer);
  }
}

const MODE_LABELS: Readonly<Record<string, string>> = {
  tj_brt: 'Halte TJ BRT',
  tj_non_brt: 'Halte TJ Non-BRT',
  mikrotrans: 'Halte Mikrotrans',
  krl: 'Stasiun KRL',
  mrt: 'Stasiun MRT',
  lrt_jkt: 'Stasiun LRT Jakarta',
  lrt_jbk: 'Stasiun LRT Jabodebek',
};

// Mencari halte/stasiun offline lebih dulu, lalu melengkapi dengan hasil Photon jika online.
export async function searchPlacesWithOfflineFallback(
  query: string,
  repo: TransitRepository,
  options?: GeocodeOptions,
): Promise<readonly GeocodingResult[]> {
  const trimmed = query.trim();
  if (trimmed.length === 0) {
    return [];
  }

  const limit = Math.max(1, Math.min(25, options?.limit ?? 10));
  const [offlineStops, onlinePlaces] = await Promise.all([
    repo.searchStops(trimmed, limit),
    trimmed.length >= 3
      ? geocodePhoton(trimmed, { ...options, limit: Math.min(5, limit) })
      : Promise.resolve<readonly GeocodingResult[]>([]),
  ]);

  const combined: GeocodingResult[] = [];
  for (let i = 0; i < offlineStops.length; i += 1) {
    const stop = offlineStops[i];
    if (!stop) {
      continue;
    }
    const modeLabel = MODE_LABELS[stop.primaryMode] ?? 'Halte';
    const subtitle = stop.isPassThroughOnly
      ? `${modeLabel} (Hanya melintas)`
      : modeLabel;
    combined.push({
      id: `stop:${stop.id}`,
      name: stop.name,
      subtitle,
      latitude: stop.lat,
      longitude: stop.lon,
      source: 'offline_stop',
      stopId: stop.id,
    });
  }

  for (let i = 0; i < onlinePlaces.length; i += 1) {
    const place = onlinePlaces[i];
    if (place) {
      combined.push(place);
    }
  }

  return combined;
}
