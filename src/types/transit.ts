// Kontrak tipe TypeScript strict bersama untuk seluruh modul TransumMap.
// Diselaraskan langsung dengan PRD.md dan skema 10 tabel pada SPEC-data-pipeline.md.

export type TransitMode =
  | 'tj_brt'
  | 'tj_non_brt'
  | 'mikrotrans'
  | 'krl'
  | 'mrt'
  | 'lrt_jkt'
  | 'lrt_jbk';

export const ALL_TRANSIT_MODES: readonly TransitMode[] = [
  'tj_brt',
  'tj_non_brt',
  'mikrotrans',
  'krl',
  'mrt',
  'lrt_jkt',
  'lrt_jbk',
] as const;

export const MAJOR_TRANSIT_MODES: readonly TransitMode[] = [
  'krl',
  'mrt',
  'lrt_jkt',
  'lrt_jbk',
  'tj_brt',
] as const;

export type DataFreshness = 'schedule_estimate' | 'live';

export interface LatLon {
  readonly latitude: number;
  readonly longitude: number;
}

export interface ViewportBounds {
  readonly west: number;
  readonly south: number;
  readonly east: number;
  readonly north: number;
}

export interface VehicleEstimate {
  readonly id: string;
  readonly routeId: string;
  readonly mode: TransitMode;
  readonly headsign: string;
  readonly latitude: number;
  readonly longitude: number;
  readonly bearing: number;
  readonly baseFareIdr: number;
  readonly freshness: DataFreshness;
  readonly updatedAtMs: number;
  readonly routeShortName?: string;
  readonly routeLongName?: string;
  readonly routeColor?: string;
  readonly tripId?: number;
}

export interface TransitFeedQuery {
  readonly nowMs: number;
  readonly bounds: ViewportBounds;
  readonly modes: readonly TransitMode[];
}

export interface TransitFeedProvider {
  readonly freshness: DataFreshness;
  getVehicles(params: TransitFeedQuery): Promise<readonly VehicleEstimate[]>;
}

// 10 tabel inti dari SPEC-data-pipeline.md.

export interface MetaRecord {
  readonly key: string;
  readonly value: string;
}

export interface AgencyRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly name: string;
  readonly url: string | null;
  readonly timezone: string;
  readonly license: string;
  readonly attributionText: string;
}

export interface RouteRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly agencyId: number;
  readonly mode: TransitMode;
  readonly shortName: string;
  readonly longName: string;
  readonly color: string;
  readonly textColor: string;
  readonly baseFareIdr: number;
  readonly minZoom: number;
}

export interface StopRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly name: string;
  readonly lat: number;
  readonly lon: number;
  readonly locationType: number;
  readonly parentStationId: number | null;
  readonly primaryMode: TransitMode;
  readonly isBoarding: boolean;
  readonly isPassThroughOnly: boolean;
  readonly minZoom: number;
}

export interface ShapeRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly mode: TransitMode;
  readonly encodedPolyline: string;
  readonly totalDistM: number;
  readonly minLat: number;
  readonly maxLat: number;
  readonly minLon: number;
  readonly maxLon: number;
  readonly minZoom: number;
  readonly routeId?: number;
  readonly routeShortName?: string;
  readonly routeColor?: string;
}

export interface CalendarRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly weekdayMask: number;
  readonly startDate: number;
  readonly endDate: number;
}

export interface TripRecord {
  readonly id: number;
  readonly gtfsId: string;
  readonly routeId: number;
  readonly serviceId: number;
  readonly shapeId: number | null;
  readonly headsign: string;
  readonly directionId: number;
  readonly startSec: number;
  readonly endSec: number;
  readonly isFrequencyBased: boolean;
}

export interface StopTimeRecord {
  readonly tripId: number;
  readonly stopSequence: number;
  readonly stopId: number;
  readonly arrivalSec: number;
  readonly departureSec: number;
  readonly pickupType: number;
  readonly dropOffType: number;
  readonly shapeDistRatio: number;
  readonly timepoint: number;
}

export interface FrequencyRecord {
  readonly id: number;
  readonly tripId: number;
  readonly startSec: number;
  readonly endSec: number;
  readonly headwaySec: number;
  readonly exactTimes: number;
}

export type TransferSource = 'gtfs' | 'spatial';

export interface TransferRecord {
  readonly fromStopId: number;
  readonly toStopId: number;
  readonly walkDistM: number;
  readonly walkSec: number;
  readonly source: TransferSource;
}

// Model tampilan keberangkatan, halte terdekat, dan trip planner.

export interface DepartureEstimate {
  readonly tripId: number;
  readonly routeId: number;
  readonly routeGtfsId: string;
  readonly routeShortName: string;
  readonly routeLongName: string;
  readonly routeColor: string;
  readonly mode: TransitMode;
  readonly headsign: string;
  readonly departureSec: number;
  readonly etaMinutes: number;
  readonly baseFareIdr: number;
  readonly pickupType: number;
  readonly dropOffType: number;
  readonly isFrequencyBased: boolean;
  readonly headwaySec: number | null;
  readonly freshness: DataFreshness;
}

export interface NearbyStopRecord extends StopRecord {
  readonly distanceMeters: number;
  readonly routes: readonly RouteRecord[];
  readonly nextDepartures: readonly DepartureEstimate[];
}

export type ItineraryLegKind = 'walk' | 'transit';

export interface WalkItineraryLeg {
  readonly kind: 'walk';
  readonly fromName: string;
  readonly toName: string;
  readonly fromLat: number;
  readonly fromLon: number;
  readonly toLat: number;
  readonly toLon: number;
  readonly distanceMeters: number;
  readonly durationSec: number;
}

export interface TransitItineraryLeg {
  readonly kind: 'transit';
  readonly mode: TransitMode;
  readonly routeId: number;
  readonly routeGtfsId: string;
  readonly routeShortName: string;
  readonly routeLongName: string;
  readonly routeColor: string;
  readonly headsign: string;
  readonly tripId: number;
  readonly fromStopId: number;
  readonly fromStopName: string;
  readonly fromLat: number;
  readonly fromLon: number;
  readonly toStopId: number;
  readonly toStopName: string;
  readonly toLat: number;
  readonly toLon: number;
  readonly departureSec: number;
  readonly arrivalSec: number;
  readonly durationSec: number;
  readonly stopCount: number;
  readonly baseFareIdr: number;
  readonly encodedPolyline: string | null;
  readonly isFrequencyBased: boolean;
  readonly headwaySec: number | null;
}

export type ItineraryLeg = WalkItineraryLeg | TransitItineraryLeg;

export interface Itinerary {
  readonly id: string;
  readonly departureSec: number;
  readonly arrivalSec: number;
  readonly totalDurationSec: number;
  readonly totalWalkMeters: number;
  readonly totalFareIdr: number;
  readonly transferCount: number;
  readonly legs: readonly ItineraryLeg[];
  readonly freshness: DataFreshness;
}

export interface TripEndpoint {
  readonly label: string;
  readonly latitude: number;
  readonly longitude: number;
  readonly stopId?: number;
}

export interface GeocodingResult {
  readonly id: string;
  readonly name: string;
  readonly subtitle: string;
  readonly latitude: number;
  readonly longitude: number;
  readonly source: 'photon' | 'offline_stop';
  readonly stopId?: number;
}

// Skema manifest.json dan status dataset offline.

export interface ModeCountSummary {
  readonly routes: number;
  readonly boarding_stops: number;
}

export interface ManifestSqliteInfo {
  readonly filename: string;
  readonly size_bytes: number;
  readonly sha256: string;
  readonly counts_by_mode: Readonly<Record<TransitMode, ModeCountSummary>>;
}

export interface ManifestPmtilesInfo {
  readonly filename: string;
  readonly size_bytes: number;
  readonly sha256: string;
  readonly bbox: readonly [number, number, number, number];
  readonly maxzoom: number;
  readonly protomaps_build: string;
}

export interface ManifestSourceInfo {
  readonly feed: string;
  readonly version: string;
  readonly url: string;
  readonly used_fallback: boolean;
}

export interface DatasetManifest {
  readonly schema_version: number;
  readonly dataset_version: string;
  readonly built_at_utc: string;
  readonly sqlite: ManifestSqliteInfo;
  readonly pmtiles: ManifestPmtilesInfo;
  readonly sources: readonly ManifestSourceInfo[];
  readonly attributions: readonly string[];
}

export type DatasetReadiness = 'initializing' | 'ready' | 'updating' | 'error';

export interface DatasetStatus {
  readonly readiness: DatasetReadiness;
  readonly datasetVersion: string;
  readonly builtAtUtc: string | null;
  readonly pmtilesVersion: string | null;
  readonly sqlitePath: string;
  readonly pmtilesUri: string;
  readonly freshness: DataFreshness;
  readonly attributions: readonly string[];
  readonly overridesApplied: readonly string[];
  readonly countsByMode: Partial<Readonly<Record<TransitMode, ModeCountSummary>>>;
  readonly lastCheckedAtMs: number | null;
  readonly errorMessage: string | null;
}

export interface BootstrapProgress {
  readonly stage: 'checking' | 'copying_sqlite' | 'copying_pmtiles' | 'verifying' | 'ready';
  readonly progress: number;
  readonly message: string;
}

export interface UpdateCheckResult {
  readonly hasUpdate: boolean;
  readonly currentVersion: string;
  readonly latestVersion: string;
  readonly manifest: DatasetManifest;
  readonly sqliteNeedsUpdate: boolean;
  readonly pmtilesNeedsUpdate: boolean;
}

// Kontrak batch untuk estimasi kendaraan dan RAPTOR tanpa N+1 query SQLite.

export type ActiveTripStopTime = Pick<
  StopTimeRecord,
  'stopSequence' | 'stopId' | 'arrivalSec' | 'departureSec' | 'shapeDistRatio'
>;

export interface ActiveTripForEstimation {
  readonly tripId: number;
  readonly routeId: number;
  readonly routeGtfsId: string;
  readonly routeShortName: string;
  readonly routeLongName: string;
  readonly routeColor: string;
  readonly mode: TransitMode;
  readonly baseFareIdr: number;
  readonly headsign: string;
  readonly shapeId: number;
  readonly encodedPolyline: string;
  readonly totalDistM: number;
  readonly startSec: number;
  readonly endSec: number;
  readonly isFrequencyBased: boolean;
  readonly serviceDayOffset: 0 | -1;
  readonly frequencies: readonly FrequencyRecord[];
  readonly stopTimes: readonly ActiveTripStopTime[];
}

export interface RoutingNetworkSnapshot {
  readonly stops: readonly StopRecord[];
  readonly routes: readonly RouteRecord[];
  readonly trips: readonly TripRecord[];
  readonly stopTimes: readonly StopTimeRecord[];
  readonly frequencies: readonly FrequencyRecord[];
  readonly transfers: readonly TransferRecord[];
  readonly shapes: readonly Pick<ShapeRecord, 'id' | 'encodedPolyline'>[];
}

export interface NearbyStopsQuery {
  readonly latitude: number;
  readonly longitude: number;
  readonly radiusMeters?: number;
  readonly limit?: number;
  readonly modes?: readonly TransitMode[];
  readonly includePassThrough?: boolean;
  readonly nowMs?: number;
}

export interface StopsInBoundsQuery {
  readonly bounds: ViewportBounds;
  readonly zoom: number;
  readonly modes: readonly TransitMode[];
  readonly limit?: number;
}

export interface ShapesInBoundsQuery {
  readonly bounds: ViewportBounds;
  readonly zoom: number;
  readonly modes: readonly TransitMode[];
}

export interface NextDeparturesQuery {
  readonly stopId: number;
  readonly nowMs: number;
  readonly limit?: number;
  readonly windowSec?: number;
}

export interface RoutingSnapshotQuery {
  readonly dateYyyymmdd: number;
  readonly weekdayBit: number;
  readonly prevDateYyyymmdd: number;
  readonly prevWeekdayBit: number;
  readonly modes?: readonly TransitMode[];
}

export interface TransitRepository {
  getMeta(): Promise<Readonly<Record<string, string>>>;
  getAgencies(): Promise<readonly AgencyRecord[]>;
  getRoutes(modes?: readonly TransitMode[]): Promise<readonly RouteRecord[]>;
  getRouteById(routeId: number): Promise<RouteRecord | null>;
  getStopById(stopId: number): Promise<StopRecord | null>;
  getNearbyStops(params: NearbyStopsQuery): Promise<readonly NearbyStopRecord[]>;
  searchStops(query: string, limit?: number): Promise<readonly StopRecord[]>;
  getStopsInBounds(params: StopsInBoundsQuery): Promise<readonly StopRecord[]>;
  getShapesInBounds(params: ShapesInBoundsQuery): Promise<readonly ShapeRecord[]>;
  getShapeById(shapeId: number): Promise<ShapeRecord | null>;
  getNextDeparturesForStop(params: NextDeparturesQuery): Promise<readonly DepartureEstimate[]>;
  getActiveTripsInBounds(params: TransitFeedQuery): Promise<readonly ActiveTripForEstimation[]>;
  estimateVehiclesInBounds(params: TransitFeedQuery): Promise<readonly VehicleEstimate[]>;
  getActiveServiceIds(dateYyyymmdd: number, weekdayBit: number): Promise<readonly number[]>;
  getTransfersFromStops(stopIds: readonly number[]): Promise<readonly TransferRecord[]>;
  getRoutingSnapshotForDate(params: RoutingSnapshotQuery): Promise<RoutingNetworkSnapshot>;
  close(): Promise<void>;
}
