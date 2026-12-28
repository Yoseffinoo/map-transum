import { getJakartaServiceTime } from '../feed/schedule-estimator';
import type {
  FrequencyRecord,
  Itinerary,
  ItineraryLeg,
  RouteRecord,
  RoutingNetworkSnapshot,
  StopRecord,
  StopTimeRecord,
  TransferSource,
  TransitItineraryLeg,
  TransitMode,
  TransitRepository,
  TripEndpoint,
  TripRecord,
  WalkItineraryLeg,
} from '../types/transit';
import {
  DEFAULT_TRANSFER_BUFFER_SEC,
  MAX_TRANSFER_WALK_METERS,
  MIN_TRANSFER_WALK_SEC,
  estimateWalkDistanceMeters,
  estimateWalkDurationSec,
  haversineDistanceMeters,
} from './haversine';

const INF_TIME = 0x3fffffff;
const DEFAULT_MAX_TRANSFERS = 3;
const DEFAULT_MAX_ACCESS_WALK_M = 800;
const DEFAULT_MAX_EGRESS_WALK_M = 800;
const DEFAULT_MAX_ITINERARIES = 5;

interface PreparedTimetableTrip {
  readonly tripId: number;
  readonly headsign: string;
  readonly shapeId: number | null;
  readonly arrivalSecs: Int32Array;
  readonly departureSecs: Int32Array;
  readonly pickupTypes: Uint8Array;
  readonly dropOffTypes: Uint8Array;
}

interface PreparedFrequencyTrip {
  readonly tripId: number;
  readonly headsign: string;
  readonly shapeId: number | null;
  readonly originDepSec: number;
  readonly arrivalOffsets: Int32Array;
  readonly departureOffsets: Int32Array;
  readonly pickupTypes: Uint8Array;
  readonly dropOffTypes: Uint8Array;
  readonly frequencies: readonly FrequencyRecord[];
}

interface RaptorPattern {
  readonly route: RouteRecord;
  readonly stopIndices: Int32Array;
  readonly timetableTrips: readonly PreparedTimetableTrip[];
  readonly frequencyTrips: readonly PreparedFrequencyTrip[];
}

interface StopPatternRef {
  readonly patternIdx: number;
  readonly stopPos: number;
}

interface PreparedTransfer {
  readonly toStopIdx: number;
  readonly walkDistM: number;
  readonly walkSec: number;
  readonly source: TransferSource;
}

export interface RaptorIndex {
  readonly stops: readonly StopRecord[];
  readonly stopIdToIdx: ReadonlyMap<number, number>;
  readonly patterns: readonly RaptorPattern[];
  readonly patternsAtStop: readonly (readonly StopPatternRef[])[];
  readonly transfersFromStop: readonly (readonly PreparedTransfer[])[];
  readonly minSameStopTransferSec: Int32Array;
  readonly shapeById: ReadonlyMap<number, string>;
}

export interface RunRaptorParams {
  readonly origin: TripEndpoint;
  readonly destination: TripEndpoint;
  readonly departureSec: number;
  readonly maxTransfers?: number;
  readonly maxTransferWalkMeters?: number;
  readonly maxAccessWalkMeters?: number;
  readonly maxEgressWalkMeters?: number;
  readonly maxItineraries?: number;
}

export interface PlanTripParams {
  readonly origin: TripEndpoint;
  readonly destination: TripEndpoint;
  readonly departureMs?: number;
  readonly modes?: readonly TransitMode[];
  readonly maxTransfers?: number;
  readonly maxTransferWalkMeters?: number;
  readonly maxAccessWalkMeters?: number;
  readonly maxEgressWalkMeters?: number;
  readonly maxItineraries?: number;
}

interface AccessParent {
  readonly kind: 'access';
  readonly walkDistM: number;
  readonly walkSec: number;
  readonly departSec: number;
  readonly arriveSec: number;
}

interface TransitParent {
  readonly kind: 'transit';
  readonly patternIdx: number;
  readonly tripId: number;
  readonly headsign: string;
  readonly shapeId: number | null;
  readonly boardStopIdx: number;
  readonly boardPos: number;
  readonly boardSec: number;
  readonly alightStopIdx: number;
  readonly alightPos: number;
  readonly alightSec: number;
  readonly prevRound: number;
  readonly isFrequencyBased: boolean;
  readonly headwaySec: number | null;
}

interface TransferParent {
  readonly kind: 'transfer';
  readonly fromStopIdx: number;
  readonly walkDistM: number;
  readonly walkSec: number;
  readonly departSec: number;
  readonly arriveSec: number;
  readonly round: number;
}

type StepParent = AccessParent | TransitParent | TransferParent;

const indexCache = new WeakMap<RoutingNetworkSnapshot, RaptorIndex>();

// Membangun indeks padat berbasis TypedArray agar pemindaian RAPTOR berjalan cepat di HP.
export function buildRaptorIndex(snapshot: RoutingNetworkSnapshot): RaptorIndex {
  const cached = indexCache.get(snapshot);
  if (cached) {
    return cached;
  }

  const stops = snapshot.stops;
  const numStops = stops.length;
  const stopIdToIdx = new Map<number, number>();
  for (let i = 0; i < numStops; i += 1) {
    const stop = stops[i];
    if (stop) {
      stopIdToIdx.set(stop.id, i);
    }
  }

  const routeById = new Map<number, RouteRecord>();
  for (let i = 0; i < snapshot.routes.length; i += 1) {
    const route = snapshot.routes[i];
    if (route) {
      routeById.set(route.id, route);
    }
  }

  const shapeById = new Map<number, string>();
  for (let i = 0; i < snapshot.shapes.length; i += 1) {
    const shape = snapshot.shapes[i];
    if (shape) {
      shapeById.set(shape.id, shape.encodedPolyline);
    }
  }

  const stopTimesByTrip = new Map<number, StopTimeRecord[]>();
  for (let i = 0; i < snapshot.stopTimes.length; i += 1) {
    const st = snapshot.stopTimes[i];
    if (!st) {
      continue;
    }
    let list = stopTimesByTrip.get(st.tripId);
    if (!list) {
      list = [];
      stopTimesByTrip.set(st.tripId, list);
    }
    list.push(st);
  }

  const freqsByTrip = new Map<number, FrequencyRecord[]>();
  for (let i = 0; i < snapshot.frequencies.length; i += 1) {
    const fq = snapshot.frequencies[i];
    if (!fq || fq.headwaySec <= 0) {
      continue;
    }
    let list = freqsByTrip.get(fq.tripId);
    if (!list) {
      list = [];
      freqsByTrip.set(fq.tripId, list);
    }
    list.push(fq);
  }

  interface PatternBucket {
    readonly route: RouteRecord;
    readonly stopIndices: Int32Array;
    readonly timetableTrips: PreparedTimetableTrip[];
    readonly frequencyTrips: PreparedFrequencyTrip[];
  }

  const patternBuckets = new Map<string, PatternBucket>();

  for (let i = 0; i < snapshot.trips.length; i += 1) {
    const trip: TripRecord | undefined = snapshot.trips[i];
    if (!trip) {
      continue;
    }
    const route = routeById.get(trip.routeId);
    if (!route) {
      continue;
    }
    const rawStopTimes = stopTimesByTrip.get(trip.id);
    if (!rawStopTimes || rawStopTimes.length < 2) {
      continue;
    }

    // Pastikan terurut berdasarkan stopSequence jika input fixture belum urut.
    let needsSort = false;
    for (let j = 1; j < rawStopTimes.length; j += 1) {
      const prev = rawStopTimes[j - 1];
      const curr = rawStopTimes[j];
      if (prev && curr && curr.stopSequence < prev.stopSequence) {
        needsSort = true;
        break;
      }
    }
    if (needsSort) {
      rawStopTimes.sort((a, b) => a.stopSequence - b.stopSequence);
    }

    const len = rawStopTimes.length;
    const stopIndices = new Int32Array(len);
    const arrivalSecs = new Int32Array(len);
    const departureSecs = new Int32Array(len);
    const pickupTypes = new Uint8Array(len);
    const dropOffTypes = new Uint8Array(len);

    let allStopsValid = true;
    const keyParts: number[] = new Array<number>(len);
    const permParts: number[] = new Array<number>(len);
    for (let j = 0; j < len; j += 1) {
      const st = rawStopTimes[j];
      if (!st) {
        allStopsValid = false;
        break;
      }
      const stopIdx = stopIdToIdx.get(st.stopId);
      if (stopIdx === undefined) {
        allStopsValid = false;
        break;
      }
      stopIndices[j] = stopIdx;
      arrivalSecs[j] = st.arrivalSec;
      departureSecs[j] = st.departureSec;
      pickupTypes[j] = st.pickupType;
      dropOffTypes[j] = st.dropOffType;
      keyParts[j] = stopIdx;
      permParts[j] = (st.pickupType === 1 ? 1 : 0) | (st.dropOffType === 1 ? 2 : 0);
    }

    if (!allStopsValid) {
      continue;
    }

    // Sertakan profil pickup_type/drop_off_type agar trip dengan izin naik/turun berbeda tidak saling menutupi.
    const signature = `${route.id}|${keyParts.join(',')}|${permParts.join('')}`;
    let bucket = patternBuckets.get(signature);
    if (!bucket) {
      bucket = {
        route,
        stopIndices,
        timetableTrips: [],
        frequencyTrips: [],
      };
      patternBuckets.set(signature, bucket);
    }

    if (trip.isFrequencyBased) {
      const freqs = freqsByTrip.get(trip.id);
      if (!freqs || freqs.length === 0) {
        continue;
      }
      freqs.sort((a, b) => a.startSec - b.startSec);
      const originDep = departureSecs[0] ?? 0;
      const arrivalOffsets = new Int32Array(len);
      const departureOffsets = new Int32Array(len);
      for (let j = 0; j < len; j += 1) {
        arrivalOffsets[j] = (arrivalSecs[j] ?? originDep) - originDep;
        departureOffsets[j] = (departureSecs[j] ?? originDep) - originDep;
      }
      bucket.frequencyTrips.push({
        tripId: trip.id,
        headsign: trip.headsign,
        shapeId: trip.shapeId,
        originDepSec: originDep,
        arrivalOffsets,
        departureOffsets,
        pickupTypes,
        dropOffTypes,
        frequencies: freqs,
      });
    } else {
      bucket.timetableTrips.push({
        tripId: trip.id,
        headsign: trip.headsign,
        shapeId: trip.shapeId,
        arrivalSecs,
        departureSecs,
        pickupTypes,
        dropOffTypes,
      });
    }
  }

  const patterns: RaptorPattern[] = [];
  const patternsAtStop: StopPatternRef[][] = Array.from({ length: numStops }, () => []);

  const registerPattern = (pattern: RaptorPattern): void => {
    const patternIdx = patterns.length;
    patterns.push(pattern);

    // Catat posisi pertama kemunculan tiap stop dalam pola; rute loop dipindai dari posisi pertama.
    const seenInPattern = new Set<number>();
    for (let pos = 0; pos < pattern.stopIndices.length; pos += 1) {
      const stopIdx = pattern.stopIndices[pos];
      if (stopIdx === undefined || seenInPattern.has(stopIdx)) {
        continue;
      }
      seenInPattern.add(stopIdx);
      patternsAtStop[stopIdx]?.push({ patternIdx, stopPos: pos });
    }
  };

  for (const bucket of patternBuckets.values()) {
    if (bucket.timetableTrips.length === 0 && bucket.frequencyTrips.length === 0) {
      continue;
    }

    if (bucket.timetableTrips.length > 0) {
      // Pecah trip timetable menjadi rantai FIFO agar trip cepat yang menyalip tidak tertutup trip lambat.
      const fifoChains = splitIntoFifoChains(bucket.timetableTrips);
      for (let c = 0; c < fifoChains.length; c += 1) {
        const chain = fifoChains[c];
        if (!chain || chain.length === 0) {
          continue;
        }
        registerPattern({
          route: bucket.route,
          stopIndices: bucket.stopIndices,
          timetableTrips: chain,
          frequencyTrips: c === 0 ? bucket.frequencyTrips : [],
        });
      }
    } else {
      registerPattern({
        route: bucket.route,
        stopIndices: bucket.stopIndices,
        timetableTrips: [],
        frequencyTrips: bucket.frequencyTrips,
      });
    }
  }

  const transfersFromStop: PreparedTransfer[][] = Array.from(
    { length: numStops },
    () => [],
  );
  const minSameStopTransferSec = new Int32Array(numStops);

  for (let i = 0; i < snapshot.transfers.length; i += 1) {
    const tr = snapshot.transfers[i];
    if (!tr) {
      continue;
    }
    const fromIdx = stopIdToIdx.get(tr.fromStopId);
    const toIdx = stopIdToIdx.get(tr.toStopId);
    if (fromIdx === undefined || toIdx === undefined) {
      continue;
    }
    // Catat waktu minimum ganti peron intra-stasiun (misal 300 detik pada stasiun transit KRL).
    if (fromIdx === toIdx) {
      if (tr.walkSec > (minSameStopTransferSec[fromIdx] ?? 0)) {
        minSameStopTransferSec[fromIdx] = tr.walkSec;
      }
      continue;
    }
    const fromStop = stops[fromIdx];
    const toStop = stops[toIdx];
    if (!fromStop || !toStop) {
      continue;
    }
    if (fromStop.isPassThroughOnly || toStop.isPassThroughOnly) {
      continue;
    }

    const directMeters = haversineDistanceMeters(
      fromStop.lat,
      fromStop.lon,
      toStop.lat,
      toStop.lon,
    );
    // Transfer spasial wajib <= 500 m Haversine; transfer eksplisit GTFS (misal jembatan skybridge resmi) tetap diizinkan.
    if (tr.source !== 'gtfs' && directMeters > MAX_TRANSFER_WALK_METERS) {
      continue;
    }

    const walkDistM =
      tr.walkDistM > 0 ? tr.walkDistM : estimateWalkDistanceMeters(directMeters);
    const walkSec =
      tr.walkSec > 0
        ? tr.walkSec
        : estimateWalkDurationSec(directMeters, {
            transferBufferSec: DEFAULT_TRANSFER_BUFFER_SEC,
            minSec: MIN_TRANSFER_WALK_SEC,
          });

    transfersFromStop[fromIdx]?.push({
      toStopIdx: toIdx,
      walkDistM,
      walkSec,
      source: tr.source,
    });
  }

  const built: RaptorIndex = {
    stops,
    stopIdToIdx,
    patterns,
    patternsAtStop,
    transfersFromStop,
    minSameStopTransferSec,
    shapeById,
  };
  indexCache.set(snapshot, built);
  return built;
}

function isFifoPair(
  earlier: PreparedTimetableTrip,
  later: PreparedTimetableTrip,
): boolean {
  const len = earlier.arrivalSecs.length;
  for (let i = 0; i < len; i += 1) {
    if (
      (earlier.departureSecs[i] ?? 0) > (later.departureSecs[i] ?? 0) ||
      (earlier.arrivalSecs[i] ?? 0) > (later.arrivalSecs[i] ?? 0)
    ) {
      return false;
    }
  }
  return true;
}

// Memecah trip dalam satu pola ke sub-rantai FIFO agar RAPTOR tetap optimal saat ada trip menyalip (overtaking).
function splitIntoFifoChains(
  trips: PreparedTimetableTrip[],
): PreparedTimetableTrip[][] {
  if (trips.length <= 1) {
    return [trips];
  }
  const lastIdx = (trips[0]?.arrivalSecs.length ?? 1) - 1;
  trips.sort(
    (a, b) =>
      (a.departureSecs[0] ?? 0) - (b.departureSecs[0] ?? 0) ||
      (a.arrivalSecs[lastIdx] ?? 0) - (b.arrivalSecs[lastIdx] ?? 0),
  );

  const chains: PreparedTimetableTrip[][] = [];
  for (let i = 0; i < trips.length; i += 1) {
    const trip = trips[i];
    if (!trip) {
      continue;
    }
    let placed = false;
    for (let c = 0; c < chains.length; c += 1) {
      const chain = chains[c];
      const tail = chain?.[chain.length - 1];
      if (chain && tail && isFifoPair(tail, trip)) {
        chain.push(trip);
        placed = true;
        break;
      }
    }
    if (!placed) {
      chains.push([trip]);
    }
  }

  return chains;
}

function findEarliestTimetableTrip(
  trips: readonly PreparedTimetableTrip[],
  pos: number,
  readySec: number,
  currentBestDepSec: number,
): PreparedTimetableTrip | null {
  let bestTrip: PreparedTimetableTrip | null = null;
  let bestDepSec = currentBestDepSec;

  for (let i = 0; i < trips.length; i += 1) {
    const trip = trips[i];
    if (!trip) {
      continue;
    }
    // Wajib menolak naik saat pickup_type === 1.
    if (trip.pickupTypes[pos] === 1) {
      continue;
    }
    const depSec = trip.departureSecs[pos];
    if (depSec === undefined || depSec < readySec) {
      continue;
    }
    if (depSec < bestDepSec) {
      bestDepSec = depSec;
      bestTrip = trip;
    }
  }

  return bestTrip;
}

function findEarliestFrequencyDispatch(
  frequencies: readonly FrequencyRecord[],
  readySec: number,
  depOffset: number,
): { readonly dispatchSec: number; readonly headwaySec: number } | null {
  let bestDispatch = INF_TIME;
  let bestHeadway = 0;

  for (let i = 0; i < frequencies.length; i += 1) {
    const freq = frequencies[i];
    if (!freq || freq.headwaySec <= 0) {
      continue;
    }
    const minDispatch = readySec - depOffset;
    const dispatchSec =
      minDispatch <= freq.startSec
        ? freq.startSec
        : freq.startSec +
          Math.ceil((minDispatch - freq.startSec) / freq.headwaySec) * freq.headwaySec;

    if (dispatchSec <= freq.endSec && dispatchSec < bestDispatch) {
      bestDispatch = dispatchSec;
      bestHeadway = freq.headwaySec;
    }
  }

  if (bestDispatch >= INF_TIME) {
    return null;
  }
  return { dispatchSec: bestDispatch, headwaySec: bestHeadway };
}

function reconstructItinerary(
  index: RaptorIndex,
  roundParents: readonly (readonly (StepParent | null)[])[],
  round: number,
  egressStopIdx: number,
  egressWalk: { readonly walkDistM: number; readonly walkSec: number },
  origin: TripEndpoint,
  destination: TripEndpoint,
  requestedDepartureSec: number,
  finalArrivalSec: number,
): Itinerary | null {
  const reversedSteps: StepParent[] = [];
  const visitedStates = new Set<string>();
  let cursorRound = round;
  let cursorStopIdx = egressStopIdx;
  let guard = 0;

  while (guard < 32) {
    guard += 1;
    const stateKey = `${cursorRound}:${cursorStopIdx}`;
    if (visitedStates.has(stateKey)) {
      return null;
    }
    visitedStates.add(stateKey);
    const parent = roundParents[cursorRound]?.[cursorStopIdx];
    if (!parent) {
      return null;
    }
    reversedSteps.push(parent);
    if (parent.kind === 'access') {
      break;
    }
    if (parent.kind === 'transfer') {
      cursorStopIdx = parent.fromStopIdx;
      cursorRound = parent.round;
    } else {
      cursorStopIdx = parent.boardStopIdx;
      cursorRound = parent.prevRound;
    }
  }

  reversedSteps.reverse();
  const legs: ItineraryLeg[] = [];
  let totalWalkMeters = 0;
  let totalFareIdr = 0;
  let transitCount = 0;

  for (let i = 0; i < reversedSteps.length; i += 1) {
    const step = reversedSteps[i];
    if (!step) {
      continue;
    }

    if (step.kind === 'access') {
      if (step.walkDistM > 0) {
        const nextStep = reversedSteps[i + 1];
        const firstStopIdx =
          nextStep && nextStep.kind === 'transit'
            ? nextStep.boardStopIdx
            : egressStopIdx;
        const firstStop = index.stops[firstStopIdx];
        if (firstStop) {
          const walkLeg: WalkItineraryLeg = {
            kind: 'walk',
            fromName: origin.label,
            toName: firstStop.name,
            fromLat: origin.latitude,
            fromLon: origin.longitude,
            toLat: firstStop.lat,
            toLon: firstStop.lon,
            distanceMeters: step.walkDistM,
            durationSec: step.walkSec,
          };
          legs.push(walkLeg);
          totalWalkMeters += step.walkDistM;
        }
      }
      continue;
    }

    if (step.kind === 'transfer') {
      const fromStop = index.stops[step.fromStopIdx];
      // Cari tujuan transfer dari step berikutnya atau egressStopIdx.
      const nextStep = reversedSteps[i + 1];
      const toStopIdx =
        nextStep && nextStep.kind === 'transit'
          ? nextStep.boardStopIdx
          : egressStopIdx;
      const toStop = index.stops[toStopIdx];
      if (fromStop && toStop) {
        const walkLeg: WalkItineraryLeg = {
          kind: 'walk',
          fromName: fromStop.name,
          toName: toStop.name,
          fromLat: fromStop.lat,
          fromLon: fromStop.lon,
          toLat: toStop.lat,
          toLon: toStop.lon,
          distanceMeters: step.walkDistM,
          durationSec: step.walkSec,
        };
        legs.push(walkLeg);
        totalWalkMeters += step.walkDistM;
      }
      continue;
    }

    const pattern = index.patterns[step.patternIdx];
    const fromStop = index.stops[step.boardStopIdx];
    const toStop = index.stops[step.alightStopIdx];
    if (!pattern || !fromStop || !toStop) {
      return null;
    }

    const transitLeg: TransitItineraryLeg = {
      kind: 'transit',
      mode: pattern.route.mode,
      routeId: pattern.route.id,
      routeGtfsId: pattern.route.gtfsId,
      routeShortName: pattern.route.shortName,
      routeLongName: pattern.route.longName,
      routeColor: pattern.route.color,
      headsign: step.headsign,
      tripId: Math.abs(step.tripId),
      fromStopId: fromStop.id,
      fromStopName: fromStop.name,
      fromLat: fromStop.lat,
      fromLon: fromStop.lon,
      toStopId: toStop.id,
      toStopName: toStop.name,
      toLat: toStop.lat,
      toLon: toStop.lon,
      departureSec: step.boardSec,
      arrivalSec: step.alightSec,
      durationSec: Math.max(0, step.alightSec - step.boardSec),
      stopCount: Math.max(1, step.alightPos - step.boardPos),
      baseFareIdr: pattern.route.baseFareIdr,
      encodedPolyline:
        step.shapeId !== null ? (index.shapeById.get(step.shapeId) ?? null) : null,
      isFrequencyBased: step.isFrequencyBased,
      headwaySec: step.headwaySec,
    };

    legs.push(transitLeg);
    totalFareIdr += pattern.route.baseFareIdr;
    transitCount += 1;
  }

  if (transitCount === 0) {
    return null;
  }

  if (egressWalk.walkDistM > 0) {
    const egressStop = index.stops[egressStopIdx];
    if (egressStop) {
      const lastLeg = legs[legs.length - 1];
      // Gabungkan jalan kaki berturut-turut di ujung akhir agar tidak ada dua segmen jalan kaki berurutan.
      if (lastLeg && lastLeg.kind === 'walk') {
        const merged: WalkItineraryLeg = {
          kind: 'walk',
          fromName: lastLeg.fromName,
          toName: destination.label,
          fromLat: lastLeg.fromLat,
          fromLon: lastLeg.fromLon,
          toLat: destination.latitude,
          toLon: destination.longitude,
          distanceMeters: lastLeg.distanceMeters + egressWalk.walkDistM,
          durationSec: lastLeg.durationSec + egressWalk.walkSec,
        };
        legs[legs.length - 1] = merged;
      } else {
        legs.push({
          kind: 'walk',
          fromName: egressStop.name,
          toName: destination.label,
          fromLat: egressStop.lat,
          fromLon: egressStop.lon,
          toLat: destination.latitude,
          toLon: destination.longitude,
          distanceMeters: egressWalk.walkDistM,
          durationSec: egressWalk.walkSec,
        });
      }
      totalWalkMeters += egressWalk.walkDistM;
    }
  }

  const signature = legs
    .filter((leg): leg is TransitItineraryLeg => leg.kind === 'transit')
    .map((leg) => `${leg.routeId}:${leg.fromStopId}->${leg.toStopId}`)
    .join('|');

  return {
    id: `it-${round}-${signature}`,
    departureSec: requestedDepartureSec,
    arrivalSec: finalArrivalSec,
    totalDurationSec: Math.max(0, finalArrivalSec - requestedDepartureSec),
    totalWalkMeters,
    totalFareIdr,
    transferCount: Math.max(0, transitCount - 1),
    legs,
    freshness: 'schedule_estimate',
  };
}

// Menjalankan algoritma RAPTOR multimodal offline murni di atas RoutingNetworkSnapshot.
export function runRaptor(
  snapshot: RoutingNetworkSnapshot,
  params: RunRaptorParams,
): readonly Itinerary[] {
  const index = buildRaptorIndex(snapshot);
  const numStops = index.stops.length;
  if (numStops === 0 || index.patterns.length === 0) {
    return [];
  }

  const maxTransfers = Math.max(0, Math.min(3, params.maxTransfers ?? DEFAULT_MAX_TRANSFERS));
  const maxRounds = maxTransfers + 1;
  const maxTransferWalkM = Math.min(
    MAX_TRANSFER_WALK_METERS,
    Math.max(0, params.maxTransferWalkMeters ?? MAX_TRANSFER_WALK_METERS),
  );
  const maxAccessWalkM = Math.max(0, params.maxAccessWalkMeters ?? DEFAULT_MAX_ACCESS_WALK_M);
  const maxEgressWalkM = Math.max(0, params.maxEgressWalkMeters ?? DEFAULT_MAX_EGRESS_WALK_M);
  const maxItineraries = Math.max(1, params.maxItineraries ?? DEFAULT_MAX_ITINERARIES);

  const roundArrival: Int32Array[] = Array.from({ length: maxRounds + 1 }, () =>
    new Int32Array(numStops).fill(INF_TIME),
  );
  const roundParents: Array<Array<StepParent | null>> = Array.from(
    { length: maxRounds + 1 },
    () => new Array<StepParent | null>(numStops).fill(null),
  );
  const bestArrival = new Int32Array(numStops).fill(INF_TIME);

  const markedStops = new Set<number>();
  const egressWalkByStop = new Map<
    number,
    { readonly walkDistM: number; readonly walkSec: number }
  >();

  // Inisialisasi stop akses awal dari titik asal (origin).
  const registerAccess = (stopIdx: number, haversineMeters: number): void => {
    const stop = index.stops[stopIdx];
    if (!stop || stop.isPassThroughOnly) {
      return;
    }
    const walkDistM = estimateWalkDistanceMeters(haversineMeters);
    const walkSec = estimateWalkDurationSec(haversineMeters);
    const arriveSec = params.departureSec + walkSec;
    const round0 = roundArrival[0];
    const parents0 = roundParents[0];
    if (!round0 || !parents0) {
      return;
    }
    if (arriveSec < (round0[stopIdx] ?? INF_TIME)) {
      round0[stopIdx] = arriveSec;
      if (arriveSec < (bestArrival[stopIdx] ?? INF_TIME)) {
        bestArrival[stopIdx] = arriveSec;
      }
      parents0[stopIdx] = {
        kind: 'access',
        walkDistM,
        walkSec,
        departSec: params.departureSec,
        arriveSec,
      };
      markedStops.add(stopIdx);
    }
  };

  const registerEgress = (stopIdx: number, haversineMeters: number): void => {
    const stop = index.stops[stopIdx];
    if (!stop || stop.isPassThroughOnly) {
      return;
    }
    const walkDistM = estimateWalkDistanceMeters(haversineMeters);
    const walkSec = estimateWalkDurationSec(haversineMeters);
    const existing = egressWalkByStop.get(stopIdx);
    if (!existing || walkSec < existing.walkSec) {
      egressWalkByStop.set(stopIdx, { walkDistM, walkSec });
    }
  };

  if (params.origin.stopId !== undefined) {
    const exactOriginIdx = index.stopIdToIdx.get(params.origin.stopId);
    if (exactOriginIdx !== undefined) {
      registerAccess(exactOriginIdx, 0);
    }
  }

  if (params.destination.stopId !== undefined) {
    const exactDestIdx = index.stopIdToIdx.get(params.destination.stopId);
    if (exactDestIdx !== undefined) {
      registerEgress(exactDestIdx, 0);
    }
  }

  for (let i = 0; i < numStops; i += 1) {
    const stop = index.stops[i];
    if (!stop || stop.isPassThroughOnly) {
      continue;
    }
    const originDist = haversineDistanceMeters(
      params.origin.latitude,
      params.origin.longitude,
      stop.lat,
      stop.lon,
    );
    if (originDist <= maxAccessWalkM) {
      registerAccess(i, originDist);
    }

    const destDist = haversineDistanceMeters(
      params.destination.latitude,
      params.destination.longitude,
      stop.lat,
      stop.lon,
    );
    if (destDist <= maxEgressWalkM) {
      registerEgress(i, destDist);
    }
  }

  if (markedStops.size === 0 || egressWalkByStop.size === 0) {
    return [];
  }

  let bestTargetArrival = INF_TIME;
  const roundBestCandidates: Array<{
    readonly round: number;
    readonly stopIdx: number;
    readonly finalArrivalSec: number;
  }> = [];

  let currentMarked = markedStops;

  for (let k = 1; k <= maxRounds; k += 1) {
    const prevArrival = roundArrival[k - 1];
    const prevParents = roundParents[k - 1];
    const currArrival = roundArrival[k];
    const currParents = roundParents[k];
    if (!prevArrival || !prevParents || !currArrival || !currParents) {
      break;
    }

    const effectiveReadySecAt = (stopIdx: number): number => {
      const baseReady = prevArrival[stopIdx] ?? INF_TIME;
      if (baseReady >= INF_TIME) {
        return INF_TIME;
      }
      // Tambahkan min_transfer_time intra-stasiun hanya saat ganti moda/kereta langsung dari transit di stasiun sama.
      if (k >= 2 && prevParents[stopIdx]?.kind === 'transit') {
        return baseReady + (index.minSameStopTransferSec[stopIdx] ?? 0);
      }
      return baseReady;
    };

    // 1. Kumpulkan semua route pattern yang melewati stop bertanda pada round sebelumnya.
    const queue = new Map<number, number>();
    for (const stopIdx of currentMarked) {
      const refs = index.patternsAtStop[stopIdx];
      if (!refs) {
        continue;
      }
      for (let i = 0; i < refs.length; i += 1) {
        const ref = refs[i];
        if (!ref) {
          continue;
        }
        const existingPos = queue.get(ref.patternIdx);
        if (existingPos === undefined || ref.stopPos < existingPos) {
          queue.set(ref.patternIdx, ref.stopPos);
        }
      }
    }

    const nextMarked = new Set<number>();

    // 2. Pindai setiap pattern dari posisi stop paling awal yang bertanda.
    for (const [patternIdx, startPos] of queue.entries()) {
      const pattern = index.patterns[patternIdx];
      if (!pattern) {
        continue;
      }
      const stopIndices = pattern.stopIndices;
      const stopCount = stopIndices.length;

      // 2a. Jalur timetable (KRL, MRT, LRT).
      if (pattern.timetableTrips.length > 0) {
        let activeTrip: PreparedTimetableTrip | null = null;
        let boardStopIdx = -1;
        let boardPos = -1;
        let boardSec = INF_TIME;

        for (let pos = startPos; pos < stopCount; pos += 1) {
          const stopIdx = stopIndices[pos];
          if (stopIdx === undefined) {
            continue;
          }

          // Cek turun (alighting) terlebih dahulu; WAJIB patuh drop_off_type !== 1.
          if (activeTrip !== null && activeTrip.dropOffTypes[pos] !== 1) {
            const arrSec = activeTrip.arrivalSecs[pos] ?? INF_TIME;
            const prevBest = bestArrival[stopIdx] ?? INF_TIME;
            if (arrSec < prevBest && arrSec < bestTargetArrival) {
              currArrival[stopIdx] = arrSec;
              bestArrival[stopIdx] = arrSec;
              currParents[stopIdx] = {
                kind: 'transit',
                patternIdx,
                tripId: activeTrip.tripId,
                headsign: activeTrip.headsign,
                shapeId: activeTrip.shapeId,
                boardStopIdx,
                boardPos,
                boardSec,
                alightStopIdx: stopIdx,
                alightPos: pos,
                alightSec: arrSec,
                prevRound: k - 1,
                isFrequencyBased: false,
                headwaySec: null,
              };
              nextMarked.add(stopIdx);

              const egress = egressWalkByStop.get(stopIdx);
              if (egress && arrSec + egress.walkSec < bestTargetArrival) {
                bestTargetArrival = arrSec + egress.walkSec;
              }
            }
          }

          // Cek naik (boarding) ke trip terawal yang memenuhi pickup_type !== 1.
          const readySec = effectiveReadySecAt(stopIdx);
          if (readySec < INF_TIME) {
            const currentAtPos =
              activeTrip !== null ? (activeTrip.departureSecs[pos] ?? INF_TIME) : INF_TIME;
            if (readySec <= currentAtPos) {
              const cand = findEarliestTimetableTrip(
                pattern.timetableTrips,
                pos,
                readySec,
                currentAtPos,
              );
              if (cand !== null) {
                activeTrip = cand;
                boardStopIdx = stopIdx;
                boardPos = pos;
                boardSec = cand.departureSecs[pos] ?? readySec;
              }
            }
          }
        }
      }

      // 2b. Jalur berbasis frekuensi headway (TransJakarta & Mikrotrans).
      for (let ftIdx = 0; ftIdx < pattern.frequencyTrips.length; ftIdx += 1) {
        const ftrip = pattern.frequencyTrips[ftIdx];
        if (!ftrip) {
          continue;
        }

        let activeDispatchSec = INF_TIME;
        let activeHeadwaySec: number | null = null;
        let boardStopIdx = -1;
        let boardPos = -1;
        let boardSec = INF_TIME;

        for (let pos = startPos; pos < stopCount; pos += 1) {
          const stopIdx = stopIndices[pos];
          if (stopIdx === undefined) {
            continue;
          }

          // Cek turun (alighting); WAJIB patuh drop_off_type !== 1.
          if (activeDispatchSec < INF_TIME && ftrip.dropOffTypes[pos] !== 1) {
            const arrOffset = ftrip.arrivalOffsets[pos] ?? 0;
            const arrSec = activeDispatchSec + arrOffset;
            const prevBest = bestArrival[stopIdx] ?? INF_TIME;
            if (arrSec < prevBest && arrSec < bestTargetArrival) {
              currArrival[stopIdx] = arrSec;
              bestArrival[stopIdx] = arrSec;
              currParents[stopIdx] = {
                kind: 'transit',
                patternIdx,
                tripId: ftrip.tripId,
                headsign: ftrip.headsign,
                shapeId: ftrip.shapeId,
                boardStopIdx,
                boardPos,
                boardSec,
                alightStopIdx: stopIdx,
                alightPos: pos,
                alightSec: arrSec,
                prevRound: k - 1,
                isFrequencyBased: true,
                headwaySec: activeHeadwaySec,
              };
              nextMarked.add(stopIdx);

              const egress = egressWalkByStop.get(stopIdx);
              if (egress && arrSec + egress.walkSec < bestTargetArrival) {
                bestTargetArrival = arrSec + egress.walkSec;
              }
            }
          }

          // Cek naik (boarding); WAJIB patuh pickup_type !== 1.
          const readySec = effectiveReadySecAt(stopIdx);
          if (readySec < INF_TIME && ftrip.pickupTypes[pos] !== 1) {
            const depOffset = ftrip.departureOffsets[pos] ?? 0;
            const cand = findEarliestFrequencyDispatch(
              ftrip.frequencies,
              readySec,
              depOffset,
            );
            if (cand !== null && cand.dispatchSec < activeDispatchSec) {
              activeDispatchSec = cand.dispatchSec;
              activeHeadwaySec = cand.headwaySec;
              boardStopIdx = stopIdx;
              boardPos = pos;
              boardSec = cand.dispatchSec + depOffset;
            }
          }
        }
      }
    }

    // 3. Relaksasi transfer jalan kaki <= 500 m hanya dari stop yang baru dicapai oleh transit di round k.
    const transitReached = Array.from(nextMarked);
    for (let i = 0; i < transitReached.length; i += 1) {
      const fromStopIdx = transitReached[i];
      if (fromStopIdx === undefined) {
        continue;
      }
      const arrAtFrom = currArrival[fromStopIdx] ?? INF_TIME;
      if (arrAtFrom >= INF_TIME) {
        continue;
      }
      const fromStop = index.stops[fromStopIdx];
      const transfers = index.transfersFromStop[fromStopIdx];
      if (!fromStop || !transfers || transfers.length === 0) {
        continue;
      }

      for (let t = 0; t < transfers.length; t += 1) {
        const tr = transfers[t];
        if (!tr) {
          continue;
        }
        const toStop = index.stops[tr.toStopIdx];
        if (!toStop) {
          continue;
        }
        // Guard ekstra jika pemanggil membatasi maxTransferWalkMeters lebih kecil dari 500 m (khusus transfer spasial).
        if (tr.source !== 'gtfs' && maxTransferWalkM < MAX_TRANSFER_WALK_METERS) {
          const directM = haversineDistanceMeters(
            fromStop.lat,
            fromStop.lon,
            toStop.lat,
            toStop.lon,
          );
          if (directM > maxTransferWalkM) {
            continue;
          }
        }

        const arrAtTo = arrAtFrom + tr.walkSec;
        const prevBest = bestArrival[tr.toStopIdx] ?? INF_TIME;
        if (arrAtTo < prevBest && arrAtTo < bestTargetArrival) {
          currArrival[tr.toStopIdx] = arrAtTo;
          bestArrival[tr.toStopIdx] = arrAtTo;
          currParents[tr.toStopIdx] = {
            kind: 'transfer',
            fromStopIdx,
            walkDistM: tr.walkDistM,
            walkSec: tr.walkSec,
            departSec: arrAtFrom,
            arriveSec: arrAtTo,
            round: k,
          };
          nextMarked.add(tr.toStopIdx);

          const egress = egressWalkByStop.get(tr.toStopIdx);
          if (egress && arrAtTo + egress.walkSec < bestTargetArrival) {
            bestTargetArrival = arrAtTo + egress.walkSec;
          }
        }
      }
    }

    // Catat kandidat egress terbaik yang benar-benar dicapai pada round k ini.
    let bestStopThisRound = -1;
    let bestFinalThisRound = INF_TIME;
    for (const [stopIdx, egress] of egressWalkByStop.entries()) {
      const arr = currArrival[stopIdx] ?? INF_TIME;
      if (arr >= INF_TIME) {
        continue;
      }
      const finalSec = arr + egress.walkSec;
      if (finalSec < bestFinalThisRound) {
        bestFinalThisRound = finalSec;
        bestStopThisRound = stopIdx;
      }
    }

    if (bestStopThisRound !== -1) {
      roundBestCandidates.push({
        round: k,
        stopIdx: bestStopThisRound,
        finalArrivalSec: bestFinalThisRound,
      });
    }

    if (nextMarked.size === 0) {
      break;
    }
    currentMarked = nextMarked;
  }

  if (roundBestCandidates.length === 0) {
    return [];
  }

  const builtItineraries: Itinerary[] = [];
  const seenIds = new Set<string>();

  for (let i = 0; i < roundBestCandidates.length; i += 1) {
    const cand = roundBestCandidates[i];
    if (!cand) {
      continue;
    }
    const egressWalk = egressWalkByStop.get(cand.stopIdx);
    if (!egressWalk) {
      continue;
    }
    const itinerary = reconstructItinerary(
      index,
      roundParents,
      cand.round,
      cand.stopIdx,
      egressWalk,
      params.origin,
      params.destination,
      params.departureSec,
      cand.finalArrivalSec,
    );
    if (!itinerary || itinerary.transferCount > maxTransfers) {
      continue;
    }
    if (seenIds.has(itinerary.id)) {
      continue;
    }
    seenIds.add(itinerary.id);
    builtItineraries.push(itinerary);
  }

  // Urutkan berdasarkan waktu tiba tercepat, lalu jumlah transfer lebih sedikit, lalu jarak jalan kaki.
  builtItineraries.sort(
    (a, b) =>
      a.arrivalSec - b.arrivalSec ||
      a.transferCount - b.transferCount ||
      a.totalWalkMeters - b.totalWalkMeters,
  );

  // Saring agar hanya itinerary non-dominated (Pareto optimal waktu vs transfer) yang dikembalikan.
  const pareto: Itinerary[] = [];
  let minTransfersSoFar = Infinity;
  for (let i = 0; i < builtItineraries.length && pareto.length < maxItineraries; i += 1) {
    const it = builtItineraries[i];
    if (!it) {
      continue;
    }
    if (it.transferCount < minTransfersSoFar) {
      minTransfersSoFar = it.transferCount;
      pareto.push(it);
    }
  }

  return pareto;
}

// Entry point utama untuk UI Trip Planner: mengambil snapshot tanggal lokal WIB lalu menjalankan RAPTOR.
export async function planTrip(
  repo: TransitRepository,
  params: PlanTripParams,
): Promise<readonly Itinerary[]> {
  const departureMs = params.departureMs ?? Date.now();
  const jst = getJakartaServiceTime(departureMs);
  const snapshot = await repo.getRoutingSnapshotForDate({
    dateYyyymmdd: jst.dateYyyymmdd,
    weekdayBit: jst.weekdayBit,
    prevDateYyyymmdd: jst.prevDateYyyymmdd,
    prevWeekdayBit: jst.prevWeekdayBit,
    modes: params.modes,
  });

  return runRaptor(snapshot, {
    origin: params.origin,
    destination: params.destination,
    departureSec: jst.secondsSinceMidnight,
    maxTransfers: params.maxTransfers,
    maxTransferWalkMeters: params.maxTransferWalkMeters,
    maxAccessWalkMeters: params.maxAccessWalkMeters,
    maxEgressWalkMeters: params.maxEgressWalkMeters,
    maxItineraries: params.maxItineraries,
  });
}
