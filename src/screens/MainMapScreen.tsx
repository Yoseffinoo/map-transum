import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import * as Location from 'expo-location';
import {
  ALL_TRANSIT_MODES,
  type DatasetStatus,
  type DepartureEstimate,
  type GeocodingResult,
  type Itinerary,
  type LatLon,
  type NearbyStopRecord,
  type RouteRecord,
  type ShapeRecord,
  type StopRecord,
  type TransitFeedProvider,
  type TransitMode,
  type TransitRepository,
  type TripEndpoint,
  type UpdateCheckResult,
  type VehicleEstimate,
  type ViewportBounds,
} from '../types/transit';
import {
  JABODETABEK_DEFAULT_CENTER,
  MAP_ZOOM,
  type ThemeTokens,
} from '../theme/tokens';
import {
  createSelectedVehicleChannel,
  TransitMapView,
  type MapViewportState,
  type TransitMapViewRef,
} from '../map/TransitMapView';
import { ModeFilterBar } from '../components/ModeFilterBar';
import { NearbyStopsSheet } from '../components/NearbyStopsSheet';
import { VehicleDetailCard } from '../components/VehicleDetailCard';
import {
  TripPlannerSheet,
  type MapPickTarget,
} from '../components/TripPlannerSheet';
import { DataStatusModal } from '../components/DataStatusModal';
import {
  readBootstrapMarker,
  type BootstrapMarker,
  type BootstrapResult,
} from '../data/asset-bootstrap';
import { buildDatasetStatus } from '../data/transit-db';
import {
  applyPmtilesUpdate,
  applySqliteUpdate,
  checkForDatasetUpdate,
  type ReleaseSourceConfig,
} from '../data/dataset-updater';
import { haversineDistanceMeters } from '../routing/haversine';
import { planTrip } from '../routing/raptor';
import { searchPlacesWithOfflineFallback } from '../routing/geocoder';
import { decodePolylineToLngLat } from '../feed/polyline';

export interface MainMapScreenProps {
  readonly repo: TransitRepository;
  readonly feedProvider: TransitFeedProvider;
  readonly bootstrapResult: BootstrapResult;
  readonly initialStatus: DatasetStatus;
  readonly initialMarker: BootstrapMarker | null;
  readonly theme: ThemeTokens;
  readonly onBeforeSqliteSwap: () => Promise<void>;
  readonly onAfterSqliteSwap: () => Promise<TransitRepository>;
}

const INITIAL_VIEWPORT: MapViewportState = {
  bounds: {
    west: JABODETABEK_DEFAULT_CENTER.longitude - 0.12,
    south: JABODETABEK_DEFAULT_CENTER.latitude - 0.1,
    east: JABODETABEK_DEFAULT_CENTER.longitude + 0.12,
    north: JABODETABEK_DEFAULT_CENTER.latitude + 0.1,
  },
  zoom: MAP_ZOOM.initial,
  center: JABODETABEK_DEFAULT_CENTER,
};

const VIEWPORT_DEBOUNCE_MS = 180;
const DEFAULT_RELEASE_TAG = 'data-latest';

function getReleaseConfig(): ReleaseSourceConfig | null {
  const repo = process.env.EXPO_PUBLIC_RELEASE_REPO?.trim() ?? '';
  if (!repo || !repo.includes('/')) {
    return null;
  }
  const tag = process.env.EXPO_PUBLIC_RELEASE_TAG?.trim() || DEFAULT_RELEASE_TAG;
  return { repo, tag };
}

function toLocalFileUriFromPmtilesUri(pmtilesUri: string): string {
  return pmtilesUri.replace(/^pmtiles:\/\//, '');
}

function computeItineraryBounds(
  itinerary: Itinerary,
  origin: TripEndpoint | null,
  destination: TripEndpoint | null,
): ViewportBounds | null {
  let west = Infinity;
  let south = Infinity;
  let east = -Infinity;
  let north = -Infinity;

  const include = (lat: number, lon: number) => {
    if (!Number.isFinite(lat) || !Number.isFinite(lon)) {
      return;
    }
    if (lon < west) west = lon;
    if (lon > east) east = lon;
    if (lat < south) south = lat;
    if (lat > north) north = lat;
  };

  if (origin) {
    include(origin.latitude, origin.longitude);
  }
  if (destination) {
    include(destination.latitude, destination.longitude);
  }

  for (let i = 0; i < itinerary.legs.length; i += 1) {
    const leg = itinerary.legs[i];
    if (!leg) {
      continue;
    }
    include(leg.fromLat, leg.fromLon);
    include(leg.toLat, leg.toLon);
    if (leg.kind === 'transit' && leg.encodedPolyline) {
      const points = decodePolylineToLngLat(leg.encodedPolyline);
      for (let j = 0; j < points.length; j += 1) {
        const pt = points[j];
        if (pt) {
          include(pt[1], pt[0]);
        }
      }
    }
  }

  if (!Number.isFinite(west) || !Number.isFinite(south)) {
    return null;
  }
  // Tambahkan margin minimum bila asal dan tujuan sangat dekat.
  const minSpan = 0.004;
  if (east - west < minSpan) {
    west -= minSpan / 2;
    east += minSpan / 2;
  }
  if (north - south < minSpan) {
    south -= minSpan / 2;
    north += minSpan / 2;
  }
  return { west, south, east, north };
}

export function MainMapScreen({
  repo,
  feedProvider,
  bootstrapResult,
  initialStatus,
  initialMarker,
  theme,
  onBeforeSqliteSwap,
  onAfterSqliteSwap,
}: MainMapScreenProps) {
  const insets = useSafeAreaInsets();
  const mapRef = useRef<TransitMapViewRef>(null);

  const [activeModes, setActiveModes] = useState<readonly TransitMode[]>(ALL_TRANSIT_MODES);
  const [viewport, setViewport] = useState<MapViewportState>(INITIAL_VIEWPORT);
  const [shapes, setShapes] = useState<readonly ShapeRecord[]>([]);
  const [stops, setStops] = useState<readonly StopRecord[]>([]);

  const [userLocation, setUserLocation] = useState<LatLon | null>(null);
  const [gpsStatusLabel, setGpsStatusLabel] = useState<string>('Berdasarkan pusat peta aktif');

  const [nearbyStops, setNearbyStops] = useState<readonly NearbyStopRecord[]>([]);
  const [isLoadingNearby, setIsLoadingNearby] = useState<boolean>(true);

  const [selectedStop, setSelectedStop] = useState<StopRecord | null>(null);
  const [selectedStopRoutes, setSelectedStopRoutes] = useState<readonly RouteRecord[]>([]);
  const [selectedStopDepartures, setSelectedStopDepartures] = useState<
    readonly DepartureEstimate[]
  >([]);
  const [isLoadingStopDetail, setIsLoadingStopDetail] = useState<boolean>(false);

  const [selectedVehicle, setSelectedVehicle] = useState<VehicleEstimate | null>(null);

  const [isTripPlannerOpen, setIsTripPlannerOpen] = useState<boolean>(false);
  const [tripOrigin, setTripOrigin] = useState<TripEndpoint | null>(null);
  const [tripDestination, setTripDestination] = useState<TripEndpoint | null>(null);
  const [pickingTarget, setPickingTarget] = useState<MapPickTarget | null>(null);
  const [itineraries, setItineraries] = useState<readonly Itinerary[]>([]);
  const [selectedItineraryId, setSelectedItineraryId] = useState<string | null>(null);
  const [isSearchingRoutes, setIsSearchingRoutes] = useState<boolean>(false);
  const [routeError, setRouteError] = useState<string | null>(null);

  const [datasetStatus, setDatasetStatus] = useState<DatasetStatus>(initialStatus);
  const [marker, setMarker] = useState<BootstrapMarker | null>(initialMarker);
  const [isStatusModalOpen, setIsStatusModalOpen] = useState<boolean>(false);
  const [updateCheck, setUpdateCheck] = useState<UpdateCheckResult | null>(null);
  const [isCheckingUpdate, setIsCheckingUpdate] = useState<boolean>(false);
  const [isDownloadingSqlite, setIsDownloadingSqlite] = useState<boolean>(false);
  const [isDownloadingPmtiles, setIsDownloadingPmtiles] = useState<boolean>(false);
  const [downloadProgress, setDownloadProgress] = useState<number | null>(null);
  const [updateMessage, setUpdateMessage] = useState<string | null>(null);
  const [updateError, setUpdateError] = useState<string | null>(null);
  const [mapReloadKey, setMapReloadKey] = useState<number>(0);

  const releaseConfig = useMemo(() => getReleaseConfig(), []);
  const vehicleChannel = useMemo(() => createSelectedVehicleChannel(), []);
  const allRoutesMapRef = useRef<Map<number, RouteRecord>>(new Map());
  const viewportTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const latestViewportRef = useRef<MapViewportState>(INITIAL_VIEWPORT);

  const selectedItinerary = useMemo(
    () => itineraries.find((item) => item.id === selectedItineraryId) ?? null,
    [itineraries, selectedItineraryId],
  );

  // Muat daftar 251 rute sekali di memori agar detail halte tidak memicu query tambahan.
  useEffect(() => {
    let cancelled = false;
    repo
      .getRoutes()
      .then((routes) => {
        if (cancelled) {
          return;
        }
        const map = new Map<number, RouteRecord>();
        for (let i = 0; i < routes.length; i += 1) {
          const route = routes[i];
          if (route) {
            map.set(route.id, route);
          }
        }
        allRoutesMapRef.current = map;
      })
      .catch(() => undefined);

    return () => {
      cancelled = true;
    };
  }, [repo]);

  const requestUserLocation = useCallback(async (recenter: boolean) => {
    try {
      const permission = await Location.requestForegroundPermissionsAsync();
      if (permission.status !== 'granted') {
        setGpsStatusLabel('Izin GPS tidak aktif, menampilkan sekitar pusat peta');
        return;
      }

      const lastKnown = await Location.getLastKnownPositionAsync();
      if (lastKnown) {
        const coords: LatLon = {
          latitude: lastKnown.coords.latitude,
          longitude: lastKnown.coords.longitude,
        };
        setUserLocation(coords);
        setGpsStatusLabel('Berdasarkan lokasi GPS Anda');
        if (recenter) {
          mapRef.current?.centerOn(coords, 15);
        }
      }

      const current = await Location.getCurrentPositionAsync({
        accuracy: Location.Accuracy.Balanced,
      });
      const freshCoords: LatLon = {
        latitude: current.coords.latitude,
        longitude: current.coords.longitude,
      };
      setUserLocation(freshCoords);
      setGpsStatusLabel('Berdasarkan lokasi GPS Anda');
      if (recenter) {
        mapRef.current?.centerOn(freshCoords, 15);
      }
    } catch {
      setGpsStatusLabel('GPS tidak tersedia, menampilkan sekitar pusat peta');
    }
  }, []);

  useEffect(() => {
    void requestUserLocation(false);
  }, [requestUserLocation]);

  // Query shapes & stops untuk viewport aktif dengan filter zoom ketat.
  const loadViewportLayers = useCallback(
    async (targetViewport: MapViewportState, modes: readonly TransitMode[]) => {
      if (modes.length === 0) {
        setShapes([]);
        setStops([]);
        return;
      }
      try {
        const [nextShapes, nextStops] = await Promise.all([
          repo.getShapesInBounds({
            bounds: targetViewport.bounds,
            zoom: targetViewport.zoom,
            modes,
          }),
          targetViewport.zoom >= MAP_ZOOM.majorStopsMin
            ? repo.getStopsInBounds({
                bounds: targetViewport.bounds,
                zoom: targetViewport.zoom,
                modes,
                limit: targetViewport.zoom >= MAP_ZOOM.minorRoutesAndStopsMin ? 650 : 250,
              })
            : Promise.resolve<readonly StopRecord[]>([]),
        ]);
        setShapes(nextShapes);
        setStops(nextStops);
      } catch {
        // Biarkan layer sebelumnya tetap tampil jika query batal saat swap DB.
      }
    },
    [repo],
  );

  useEffect(() => {
    void loadViewportLayers(latestViewportRef.current, activeModes);
  }, [activeModes, loadViewportLayers]);

  const handleViewportChange = useCallback(
    (nextViewport: MapViewportState) => {
      latestViewportRef.current = nextViewport;
      if (viewportTimerRef.current) {
        clearTimeout(viewportTimerRef.current);
      }
      viewportTimerRef.current = setTimeout(() => {
        setViewport(nextViewport);
        void loadViewportLayers(nextViewport, activeModes);
      }, VIEWPORT_DEBOUNCE_MS);
    },
    [activeModes, loadViewportLayers],
  );

  useEffect(() => {
    return () => {
      if (viewportTimerRef.current) {
        clearTimeout(viewportTimerRef.current);
      }
    };
  }, []);

  const loadNearbyStops = useCallback(async () => {
    const anchor = userLocation ?? latestViewportRef.current.center;
    if (activeModes.length === 0) {
      setNearbyStops([]);
      setIsLoadingNearby(false);
      return;
    }
    setIsLoadingNearby(true);
    try {
      const results = await repo.getNearbyStops({
        latitude: anchor.latitude,
        longitude: anchor.longitude,
        radiusMeters: 2000,
        limit: 8,
        modes: activeModes,
        includePassThrough: true,
        nowMs: Date.now(),
      });
      setNearbyStops(results);
    } catch {
      setNearbyStops([]);
    } finally {
      setIsLoadingNearby(false);
    }
  }, [activeModes, repo, userLocation]);

  useEffect(() => {
    void loadNearbyStops();
  }, [loadNearbyStops]);

  const handleToggleMode = useCallback((mode: TransitMode) => {
    setActiveModes((prev) => {
      if (prev.includes(mode)) {
        return prev.length === 1 ? ALL_TRANSIT_MODES : prev.filter((item) => item !== mode);
      }
      return [...prev, mode];
    });
  }, []);

  const handleResetAllModes = useCallback(() => {
    setActiveModes(ALL_TRANSIT_MODES);
  }, []);

  const openStopDetails = useCallback(
    async (stop: StopRecord) => {
      setSelectedVehicle(null);
      setIsTripPlannerOpen(false);
      setSelectedStop(stop);
      setIsLoadingStopDetail(true);

      mapRef.current?.centerOn(
        { latitude: stop.lat, longitude: stop.lon },
        Math.max(latestViewportRef.current.zoom, 15),
      );

      const cachedNearby = nearbyStops.find((item) => item.id === stop.id);
      if (cachedNearby) {
        setSelectedStopRoutes(cachedNearby.routes);
      } else {
        setSelectedStopRoutes([]);
      }

      if (stop.isPassThroughOnly) {
        setSelectedStopDepartures([]);
        if (!cachedNearby) {
          try {
            const matched = await repo.getNearbyStops({
              latitude: stop.lat,
              longitude: stop.lon,
              radiusMeters: 80,
              limit: 5,
              includePassThrough: true,
              nowMs: Date.now(),
            });
            const exact = matched.find((item) => item.id === stop.id);
            if (exact) {
              setSelectedStopRoutes(exact.routes);
            }
          } catch {
            // Biarkan daftar rute kosong jika query tambahan gagal.
          }
        }
        setIsLoadingStopDetail(false);
        return;
      }

      try {
        const departures = await repo.getNextDeparturesForStop({
          stopId: stop.id,
          nowMs: Date.now(),
          limit: 12,
          windowSec: 5400,
        });
        setSelectedStopDepartures(departures);

        if (!cachedNearby) {
          const derivedRoutes: RouteRecord[] = [];
          const seenRouteIds = new Set<number>();
          for (let i = 0; i < departures.length; i += 1) {
            const dep = departures[i];
            if (!dep || seenRouteIds.has(dep.routeId)) {
              continue;
            }
            seenRouteIds.add(dep.routeId);
            const route = allRoutesMapRef.current.get(dep.routeId);
            if (route) {
              derivedRoutes.push(route);
            }
          }
          setSelectedStopRoutes(derivedRoutes);
        }
      } catch {
        setSelectedStopDepartures([]);
      } finally {
        setIsLoadingStopDetail(false);
      }
    },
    [nearbyStops, repo],
  );

  const handlePressStopOnMap = useCallback(
    (stopId: number) => {
      const fromNearby = nearbyStops.find((item) => item.id === stopId);
      const fromVisible = stops.find((item) => item.id === stopId);
      const resolved = fromNearby ?? fromVisible;

      const applyStop = (stop: StopRecord) => {
        if (pickingTarget !== null) {
          if (stop.isPassThroughOnly) {
            setRouteError(
              `${stop.name} berstatus Hanya melintas dan tidak melayani naik atau turun penumpang.`,
            );
            setPickingTarget(null);
            return;
          }
          const endpoint: TripEndpoint = {
            label: stop.name,
            latitude: stop.lat,
            longitude: stop.lon,
            stopId: stop.id,
          };
          if (pickingTarget === 'origin') {
            setTripOrigin(endpoint);
          } else {
            setTripDestination(endpoint);
          }
          setPickingTarget(null);
          setRouteError(null);
          return;
        }
        void openStopDetails(stop);
      };

      if (resolved) {
        applyStop(resolved);
        return;
      }

      repo
        .getStopById(stopId)
        .then((fetched) => {
          if (fetched) {
            applyStop(fetched);
          }
        })
        .catch(() => undefined);
    },
    [nearbyStops, openStopDetails, pickingTarget, repo, stops],
  );

  const handlePressVehicle = useCallback((vehicle: VehicleEstimate) => {
    setIsTripPlannerOpen(false);
    setPickingTarget(null);
    setSelectedStop(null);
    setSelectedVehicle(vehicle);
  }, []);

  const handleFocusVehicle = useCallback((vehicle: VehicleEstimate) => {
    mapRef.current?.centerOn({ latitude: vehicle.latitude, longitude: vehicle.longitude }, 15.5);
  }, []);

  const handlePressMap = useCallback(
    (coords: LatLon) => {
      if (pickingTarget !== null) {
        const label = `Pin Peta (${coords.latitude.toFixed(4)}, ${coords.longitude.toFixed(4)})`;
        const endpoint: TripEndpoint = {
          label,
          latitude: coords.latitude,
          longitude: coords.longitude,
        };
        if (pickingTarget === 'origin') {
          setTripOrigin(endpoint);
        } else {
          setTripDestination(endpoint);
        }
        setPickingTarget(null);
        setRouteError(null);
        return;
      }
      if (selectedVehicle) {
        setSelectedVehicle(null);
      }
    },
    [pickingTarget, selectedVehicle],
  );

  const handleOpenTripPlanner = useCallback(() => {
    setSelectedVehicle(null);
    setSelectedStop(null);
    setIsTripPlannerOpen(true);
    if (!tripOrigin && userLocation) {
      setTripOrigin({
        label: 'Lokasi Saya',
        latitude: userLocation.latitude,
        longitude: userLocation.longitude,
      });
    }
  }, [tripOrigin, userLocation]);

  const handleUseStopAsOrigin = useCallback((stop: StopRecord) => {
    if (stop.isPassThroughOnly) {
      return;
    }
    setTripOrigin({
      label: stop.name,
      latitude: stop.lat,
      longitude: stop.lon,
      stopId: stop.id,
    });
    setSelectedStop(null);
    setRouteError(null);
    setIsTripPlannerOpen(true);
  }, []);

  const handleUseStopAsDestination = useCallback((stop: StopRecord) => {
    if (stop.isPassThroughOnly) {
      return;
    }
    setTripDestination({
      label: stop.name,
      latitude: stop.lat,
      longitude: stop.lon,
      stopId: stop.id,
    });
    setSelectedStop(null);
    setRouteError(null);
    setIsTripPlannerOpen(true);
  }, []);

  const handleSwapEndpoints = useCallback(() => {
    setTripOrigin(tripDestination);
    setTripDestination(tripOrigin);
    setItineraries([]);
    setSelectedItineraryId(null);
    setRouteError(null);
  }, [tripDestination, tripOrigin]);

  const handleSearchLocations = useCallback(
    (query: string): Promise<readonly GeocodingResult[]> => {
      return searchPlacesWithOfflineFallback(query, repo, { limit: 10 });
    },
    [repo],
  );

  const handleCalculateRoutes = useCallback(async () => {
    if (!tripOrigin || !tripDestination) {
      setRouteError('Pilih titik asal dan titik tujuan terlebih dahulu.');
      return;
    }

    setIsSearchingRoutes(true);
    setRouteError(null);
    try {
      const results = await planTrip(repo, {
        origin: tripOrigin,
        destination: tripDestination,
        departureMs: Date.now(),
        modes: activeModes,
        maxTransfers: 3,
        maxItineraries: 5,
      });

      if (results.length === 0) {
        setItineraries([]);
        setSelectedItineraryId(null);
        setRouteError(
          'Tidak ditemukan rute multimodal yang sesuai pada jam layanan saat ini. Coba aktifkan lebih banyak moda atau geser titik pin lebih dekat ke halte/stasiun.',
        );
        return;
      }

      setItineraries(results);
      const first = results[0];
      if (first) {
        setSelectedItineraryId(first.id);
        const bounds = computeItineraryBounds(first, tripOrigin, tripDestination);
        if (bounds) {
          mapRef.current?.fitBounds(bounds);
        }
      }
    } catch {
      setRouteError('Terjadi kendala saat menghitung rute lokal. Silakan coba lagi.');
    } finally {
      setIsSearchingRoutes(false);
    }
  }, [activeModes, repo, tripDestination, tripOrigin]);

  const handleSelectItinerary = useCallback(
    (itineraryId: string) => {
      setSelectedItineraryId(itineraryId);
      const found = itineraries.find((item) => item.id === itineraryId);
      if (found) {
        const bounds = computeItineraryBounds(found, tripOrigin, tripDestination);
        if (bounds) {
          mapRef.current?.fitBounds(bounds);
        }
      }
    },
    [itineraries, tripDestination, tripOrigin],
  );

  const handleCloseTripPlanner = useCallback(() => {
    setIsTripPlannerOpen(false);
    setPickingTarget(null);
  }, []);

  const handleCancelMapPick = useCallback(() => {
    setPickingTarget(null);
  }, []);

  const handleCloseVehicleCard = useCallback(() => {
    setSelectedVehicle(null);
  }, []);

  const handleClearSelectedStop = useCallback(() => {
    setSelectedStop(null);
  }, []);

  const handleOpenStatusModal = useCallback(() => {
    setIsStatusModalOpen(true);
  }, []);

  const handleCloseStatusModal = useCallback(() => {
    setIsStatusModalOpen(false);
  }, []);

  const handleRecenterGps = useCallback(() => {
    if (userLocation) {
      mapRef.current?.centerOn(userLocation, 15);
      return;
    }
    void requestUserLocation(true);
  }, [requestUserLocation, userLocation]);

  const handleCheckUpdate = useCallback(async () => {
    if (!releaseConfig) {
      return;
    }
    setIsCheckingUpdate(true);
    setUpdateError(null);
    setUpdateMessage(null);
    try {
      const result = await checkForDatasetUpdate({
        source: releaseConfig,
        currentVersion: datasetStatus.datasetVersion,
        currentSqliteSha256: marker?.sqliteSha256,
        currentPmtilesSha256: marker?.pmtilesSha256,
        currentPmtilesVersion: datasetStatus.pmtilesVersion,
      });
      setUpdateCheck(result);
      setDatasetStatus((prev) => ({ ...prev, lastCheckedAtMs: Date.now() }));
      if (!result.hasUpdate) {
        setUpdateMessage(`Dataset Anda sudah versi terbaru (${result.latestVersion}).`);
      }
    } catch (error) {
      const message =
        error instanceof Error
          ? error.message
          : 'Gagal memeriksa pembaruan data. Pastikan koneksi internet aktif.';
      setUpdateError(message);
    } finally {
      setIsCheckingUpdate(false);
    }
  }, [datasetStatus.datasetVersion, datasetStatus.pmtilesVersion, marker, releaseConfig]);

  const handleDownloadSqlite = useCallback(async () => {
    if (!releaseConfig || !updateCheck) {
      return;
    }
    setIsDownloadingSqlite(true);
    setDownloadProgress(0);
    setUpdateError(null);
    setUpdateMessage(null);
    let swappedDbClosed = false;

    try {
      await applySqliteUpdate({
        source: releaseConfig,
        manifest: updateCheck.manifest,
        activeSqliteUri: bootstrapResult.sqliteUri,
        onProgress: (info) => {
          setDownloadProgress(info.ratio);
        },
        onBeforeSwap: async () => {
          swappedDbClosed = true;
          await onBeforeSqliteSwap();
        },
        onAfterSwap: async () => {
          const reopened = await onAfterSqliteSwap();
          swappedDbClosed = false;
          const nextMarker = await readBootstrapMarker();
          setMarker(nextMarker);
          const nextStatus = await buildDatasetStatus(reopened, {
            sqlitePath: bootstrapResult.sqlitePath,
            pmtilesUri: bootstrapResult.pmtilesUri,
            pmtilesVersion: nextMarker?.pmtilesVersion ?? datasetStatus.pmtilesVersion,
            lastCheckedAtMs: Date.now(),
          });
          setDatasetStatus(nextStatus);
        },
      });
      setUpdateCheck((prev) =>
        prev
          ? {
              ...prev,
              currentVersion: prev.latestVersion,
              sqliteNeedsUpdate: false,
              hasUpdate: prev.pmtilesNeedsUpdate,
            }
          : null,
      );
      setUpdateMessage(
        `Jadwal berhasil diperbarui ke versi ${updateCheck.latestVersion} (SHA-256 dan integritas SQLite terverifikasi).`,
      );
    } catch (error) {
      if (swappedDbClosed) {
        await onAfterSqliteSwap().catch(() => undefined);
      }
      const message =
        error instanceof Error
          ? error.message
          : 'Gagal mengunduh pembaruan transit.sqlite.';
      setUpdateError(message);
    } finally {
      setIsDownloadingSqlite(false);
      setDownloadProgress(null);
    }
  }, [
    bootstrapResult.pmtilesUri,
    bootstrapResult.sqlitePath,
    bootstrapResult.sqliteUri,
    datasetStatus.pmtilesVersion,
    onAfterSqliteSwap,
    onBeforeSqliteSwap,
    releaseConfig,
    updateCheck,
  ]);

  const handleDownloadPmtiles = useCallback(async () => {
    if (!releaseConfig || !updateCheck) {
      return;
    }
    setIsDownloadingPmtiles(true);
    setDownloadProgress(0);
    setUpdateError(null);
    setUpdateMessage(null);

    try {
      await applyPmtilesUpdate({
        source: releaseConfig,
        manifest: updateCheck.manifest,
        activePmtilesUri: toLocalFileUriFromPmtilesUri(bootstrapResult.pmtilesUri),
        onProgress: (info) => {
          setDownloadProgress(info.ratio);
        },
      });
      const nextMarker = await readBootstrapMarker();
      setMarker(nextMarker);
      setDatasetStatus((prev) => ({
        ...prev,
        pmtilesVersion:
          updateCheck.manifest.pmtiles.protomaps_build || prev.pmtilesVersion,
        lastCheckedAtMs: Date.now(),
      }));
      setUpdateCheck((prev) =>
        prev
          ? {
              ...prev,
              pmtilesNeedsUpdate: false,
              hasUpdate: prev.sqliteNeedsUpdate,
            }
          : null,
      );
      setMapReloadKey((prev) => prev + 1);
      setUpdateMessage('Peta dasar offline jabodetabek.pmtiles berhasil diperbarui.');
    } catch (error) {
      const message =
        error instanceof Error
          ? error.message
          : 'Gagal mengunduh pembaruan peta dasar PMTiles.';
      setUpdateError(message);
    } finally {
      setIsDownloadingPmtiles(false);
      setDownloadProgress(null);
    }
  }, [bootstrapResult.pmtilesUri, releaseConfig, updateCheck]);

  const selectedStopDistanceMeters = useMemo(() => {
    if (!selectedStop) {
      return null;
    }
    const anchor = userLocation ?? viewport.center;
    return haversineDistanceMeters(
      anchor.latitude,
      anchor.longitude,
      selectedStop.lat,
      selectedStop.lon,
    );
  }, [selectedStop, userLocation, viewport.center]);

  const searchPillLabel = useMemo(() => {
    if (tripOrigin && tripDestination) {
      return `${tripOrigin.label} ke ${tripDestination.label}`;
    }
    if (tripDestination) {
      return `Ke ${tripDestination.label}`;
    }
    return 'Cari rute A ke B atau halte Jabodetabek...';
  }, [tripDestination, tripOrigin]);

  const pauseVehiclePolling = isStatusModalOpen || isDownloadingSqlite || isDownloadingPmtiles;

  return (
    <View style={[styles.root, { backgroundColor: theme.colors.background }]}>
      <View style={StyleSheet.absoluteFill}>
        <TransitMapView
          key={mapReloadKey}
          ref={mapRef}
          pmtilesUri={bootstrapResult.pmtilesUri}
          theme={theme}
          activeModes={activeModes}
          shapes={shapes}
          stops={stops}
          selectedStopId={selectedStop?.id ?? null}
          selectedVehicleId={selectedVehicle?.id ?? null}
          selectedVehicleChannel={vehicleChannel}
          selectedItinerary={selectedItinerary}
          tripOrigin={tripOrigin}
          tripDestination={tripDestination}
          userLocation={userLocation}
          feedProvider={feedProvider}
          pauseVehiclePolling={pauseVehiclePolling}
          onViewportChange={handleViewportChange}
          onPressStop={handlePressStopOnMap}
          onPressVehicle={handlePressVehicle}
          onPressMap={handlePressMap}
        />
      </View>

      {/* Kontrol atas melayang: pil pencarian rute + filter 6 moda horizontal */}
      <View
        pointerEvents="box-none"
        style={[
          styles.topOverlay,
          {
            paddingTop: insets.top + theme.spacing.sm,
            gap: theme.spacing.sm,
          },
        ]}
      >
        <View style={{ paddingHorizontal: theme.spacing.lg }}>
          <Pressable
            onPress={handleOpenTripPlanner}
            accessibilityRole="button"
            accessibilityLabel="Buka perencana rute A ke B atau cari halte"
            android_ripple={{ color: theme.colors.surfacePressed }}
            style={({ pressed }) => [
              styles.searchPill,
              {
                minHeight: 52,
                borderRadius: theme.radius.lg,
                borderColor: theme.colors.border,
                backgroundColor: pressed
                  ? theme.colors.surfacePressed
                  : theme.colors.surfaceElevated,
                paddingHorizontal: theme.spacing.md,
                gap: theme.spacing.sm,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="magnify"
              size={theme.iconSize.lg}
              color={theme.colors.primary}
              importantForAccessibility="no"
            />
            <Text
              numberOfLines={1}
              style={[
                theme.typography.bodyMedium,
                styles.flexText,
                {
                  color:
                    tripOrigin && tripDestination
                      ? theme.colors.textPrimary
                      : theme.colors.textSecondary,
                },
              ]}
            >
              {searchPillLabel}
            </Text>
            <View
              style={[
                styles.routePillBadge,
                {
                  backgroundColor: theme.colors.primarySoft,
                  borderRadius: theme.radius.pill,
                  paddingHorizontal: theme.spacing.sm,
                  paddingVertical: theme.spacing.xs,
                  gap: theme.spacing.xs,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="routes"
                size={theme.iconSize.sm}
                color={theme.colors.onPrimarySoft}
                importantForAccessibility="no"
              />
              <Text style={[theme.typography.caption, { color: theme.colors.onPrimarySoft }]}>
                Rute
              </Text>
            </View>
          </Pressable>
        </View>

        <ModeFilterBar
          activeModes={activeModes}
          onToggleMode={handleToggleMode}
          onResetAllModes={handleResetAllModes}
          theme={theme}
        />
      </View>

      {/* Area bawah: tombol melayang kanan + bottom sheet kontekstual */}
      <View pointerEvents="box-none" style={styles.bottomStack}>
        <View
          pointerEvents="box-none"
          style={[
            styles.rightControls,
            {
              paddingRight: theme.spacing.lg,
              marginBottom: theme.spacing.md,
              gap: theme.touchTarget.minGap,
            },
          ]}
        >
          {selectedItinerary && !isTripPlannerOpen ? (
            <Pressable
              onPress={handleOpenTripPlanner}
              accessibilityRole="button"
              accessibilityLabel="Buka kembali detail rute perjalanan aktif"
              android_ripple={{ color: theme.colors.scrim, borderless: true }}
              style={({ pressed }) => [
                styles.fabButton,
                {
                  width: theme.touchTarget.minSize,
                  height: theme.touchTarget.minSize,
                  borderRadius: theme.radius.pill,
                  backgroundColor: theme.colors.primary,
                  borderColor: theme.colors.primary,
                  opacity: pressed ? 0.85 : 1,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="routes"
                size={theme.iconSize.lg}
                color={theme.colors.onPrimary}
                importantForAccessibility="no"
              />
            </Pressable>
          ) : null}

          <Pressable
            onPress={handleOpenStatusModal}
            accessibilityRole="button"
            accessibilityLabel="Buka status data, pembaruan dataset, dan atribusi lisensi"
            android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
            style={({ pressed }) => [
              styles.fabButton,
              {
                width: theme.touchTarget.minSize,
                height: theme.touchTarget.minSize,
                borderRadius: theme.radius.pill,
                backgroundColor: pressed
                  ? theme.colors.surfacePressed
                  : theme.colors.surfaceElevated,
                borderColor: theme.colors.border,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="information-outline"
              size={theme.iconSize.lg}
              color={theme.colors.textPrimary}
              importantForAccessibility="no"
            />
          </Pressable>

          <Pressable
            onPress={handleRecenterGps}
            accessibilityRole="button"
            accessibilityLabel="Pusatkan peta ke lokasi GPS saya"
            android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
            style={({ pressed }) => [
              styles.fabButton,
              {
                width: theme.touchTarget.minSize,
                height: theme.touchTarget.minSize,
                borderRadius: theme.radius.pill,
                backgroundColor: pressed
                  ? theme.colors.surfacePressed
                  : theme.colors.surfaceElevated,
                borderColor: theme.colors.border,
              },
            ]}
          >
            <MaterialCommunityIcons
              name={userLocation ? 'crosshairs-gps' : 'crosshairs'}
              size={theme.iconSize.lg}
              color={userLocation ? theme.colors.primary : theme.colors.textPrimary}
              importantForAccessibility="no"
            />
          </Pressable>
        </View>

        {isTripPlannerOpen ? (
          <TripPlannerSheet
            origin={tripOrigin}
            destination={tripDestination}
            userLocation={userLocation}
            itineraries={itineraries}
            selectedItineraryId={selectedItineraryId}
            isSearchingRoutes={isSearchingRoutes}
            routeError={routeError}
            pickingTarget={pickingTarget}
            theme={theme}
            onSetOrigin={setTripOrigin}
            onSetDestination={setTripDestination}
            onSwapEndpoints={handleSwapEndpoints}
            onStartMapPick={setPickingTarget}
            onCancelMapPick={handleCancelMapPick}
            onSearchLocations={handleSearchLocations}
            onCalculateRoutes={handleCalculateRoutes}
            onSelectItinerary={handleSelectItinerary}
            onClose={handleCloseTripPlanner}
          />
        ) : selectedVehicle ? (
          <VehicleDetailCard
            vehicle={selectedVehicle}
            vehicleChannel={vehicleChannel}
            theme={theme}
            onClose={handleCloseVehicleCard}
            onFocusVehicle={handleFocusVehicle}
          />
        ) : (
          <NearbyStopsSheet
            nearbyStops={nearbyStops}
            selectedStop={selectedStop}
            selectedStopRoutes={selectedStopRoutes}
            selectedStopDepartures={selectedStopDepartures}
            selectedStopDistanceMeters={selectedStopDistanceMeters}
            isLoadingNearby={isLoadingNearby}
            isLoadingStopDetail={isLoadingStopDetail}
            locationSourceLabel={gpsStatusLabel}
            activeZoom={Math.floor(viewport.zoom)}
            theme={theme}
            onSelectStop={openStopDetails}
            onClearSelectedStop={handleClearSelectedStop}
            onUseAsOrigin={handleUseStopAsOrigin}
            onUseAsDestination={handleUseStopAsDestination}
            onRefreshNearby={loadNearbyStops}
          />
        )}
      </View>

      <DataStatusModal
        visible={isStatusModalOpen}
        status={datasetStatus}
        updateCheck={updateCheck}
        isCheckingUpdate={isCheckingUpdate}
        isDownloadingSqlite={isDownloadingSqlite}
        isDownloadingPmtiles={isDownloadingPmtiles}
        downloadProgress={downloadProgress}
        updateMessage={updateMessage}
        updateError={updateError}
        canCheckRemoteUpdate={releaseConfig !== null}
        theme={theme}
        onClose={handleCloseStatusModal}
        onCheckUpdate={handleCheckUpdate}
        onDownloadSqlite={handleDownloadSqlite}
        onDownloadPmtiles={handleDownloadPmtiles}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  root: {
    flex: 1,
  },
  topOverlay: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
  },
  searchPill: {
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
    elevation: 4,
  },
  routePillBadge: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  bottomStack: {
    position: 'absolute',
    bottom: 0,
    left: 0,
    right: 0,
    justifyContent: 'flex-end',
  },
  rightControls: {
    alignSelf: 'flex-end',
    alignItems: 'center',
  },
  fabButton: {
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
    elevation: 4,
  },
  flexText: {
    flex: 1,
  },
});
