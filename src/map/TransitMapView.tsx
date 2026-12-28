import {
  forwardRef,
  memo,
  useCallback,
  useEffect,
  useImperativeHandle,
  useMemo,
  useRef,
  useState,
} from 'react';
import {
  AppState,
  StyleSheet,
  View,
  type AppStateStatus,
  type NativeSyntheticEvent,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import {
  Camera,
  GeoJSONSource,
  Layer,
  Map as MapLibreMap,
  type CameraRef,
  type GeoJSONSourceRef,
  type MapRef,
  type PressEvent,
  type PressEventWithFeatures,
  type ViewStateChangeEvent,
} from '@maplibre/maplibre-react-native';
import {
  MAJOR_TRANSIT_MODES,
  type Itinerary,
  type LatLon,
  type ShapeRecord,
  type StopRecord,
  type TransitFeedProvider,
  type TransitMode,
  type TripEndpoint,
  type VehicleEstimate,
  type ViewportBounds,
} from '../types/transit';
import {
  JABODETABEK_BBOX,
  JABODETABEK_DEFAULT_CENTER,
  MAP_ZOOM,
  MOTION,
  type ThemeTokens,
} from '../theme/tokens';
import { decodePolylineToLngLat } from '../feed/polyline';
import { resolveValidColor } from '../components/format';
import { buildOfflineMapStyle } from './map-style';

const MAJOR_MODE_SET: ReadonlySet<TransitMode> = new Set(MAJOR_TRANSIT_MODES);
const TOUCH_HITBOX = { top: 24, bottom: 24, left: 24, right: 24 } as const;
const MAX_DECODED_SHAPE_CACHE = 450;

const EMPTY_FEATURE_COLLECTION: GeoJSON.FeatureCollection = {
  type: 'FeatureCollection',
  features: [],
};

export interface MapViewportState {
  readonly bounds: ViewportBounds;
  readonly zoom: number;
  readonly center: LatLon;
}

export interface TransitMapViewRef {
  centerOn(coords: LatLon, zoom?: number): void;
  fitBounds(bounds: ViewportBounds): void;
}

export interface SelectedVehicleChannel {
  notify(vehicle: VehicleEstimate): void;
  subscribe(
    vehicleId: string,
    listener: (vehicle: VehicleEstimate) => void,
  ): () => void;
}

// Kanal ringan agar pembaruan 1,5 detik kendaraan terpilih hanya me-render VehicleDetailCard tanpa MainMapScreen.
export function createSelectedVehicleChannel(): SelectedVehicleChannel {
  let targetId: string | null = null;
  let activeListener: ((vehicle: VehicleEstimate) => void) | null = null;

  return {
    notify(vehicle: VehicleEstimate): void {
      if (activeListener && targetId === vehicle.id) {
        activeListener(vehicle);
      }
    },
    subscribe(
      vehicleId: string,
      listener: (vehicle: VehicleEstimate) => void,
    ): () => void {
      targetId = vehicleId;
      activeListener = listener;
      return () => {
        if (activeListener === listener) {
          activeListener = null;
          targetId = null;
        }
      };
    },
  };
}

export interface TransitMapViewProps {
  readonly pmtilesUri: string;
  readonly theme: ThemeTokens;
  readonly activeModes: readonly TransitMode[];
  readonly shapes: readonly ShapeRecord[];
  readonly stops: readonly StopRecord[];
  readonly selectedStopId: number | null;
  readonly selectedVehicleId: string | null;
  readonly selectedVehicleChannel?: SelectedVehicleChannel;
  readonly selectedItinerary: Itinerary | null;
  readonly tripOrigin: TripEndpoint | null;
  readonly tripDestination: TripEndpoint | null;
  readonly userLocation: LatLon | null;
  readonly feedProvider: TransitFeedProvider;
  readonly pauseVehiclePolling: boolean;
  readonly onViewportChange: (viewport: MapViewportState) => void;
  readonly onPressStop: (stopId: number) => void;
  readonly onPressVehicle: (vehicle: VehicleEstimate) => void;
  readonly onPressMap: (coords: LatLon) => void;
}

function offsetCoordinateMeters(
  lat: number,
  lon: number,
  distanceMeters: number,
  bearingDeg: number,
): [number, number] {
  const rad = (bearingDeg * Math.PI) / 180;
  const cosLat = Math.max(0.1, Math.cos((lat * Math.PI) / 180));
  const dLat = (distanceMeters * Math.cos(rad)) / 111_320;
  const dLon = (distanceMeters * Math.sin(rad)) / (111_320 * cosLat);
  return [lon + dLon, lat + dLat];
}

function buildVehicleGeoJsonCollections(
  vehicles: readonly VehicleEstimate[],
  zoom: number,
  selectedVehicleId: string | null,
  theme: ThemeTokens,
): {
  readonly bodies: GeoJSON.FeatureCollection;
  readonly headings: GeoJSON.FeatureCollection;
} {
  if (vehicles.length === 0) {
    return {
      bodies: EMPTY_FEATURE_COLLECTION,
      headings: EMPTY_FEATURE_COLLECTION,
    };
  }

  const clampedZoom = Math.max(MAP_ZOOM.min, Math.min(MAP_ZOOM.max, zoom));
  const zoomScale = Math.pow(2, clampedZoom);
  const bodyFeatures: GeoJSON.Feature[] = [];
  const headingFeatures: GeoJSON.Feature[] = [];

  for (let i = 0; i < vehicles.length; i += 1) {
    const vehicle = vehicles[i];
    if (!vehicle) {
      continue;
    }
    const modeStyle = theme.modes[vehicle.mode];
    const color = resolveValidColor(vehicle.routeColor, modeStyle.color);
    const label = vehicle.routeShortName?.trim() || modeStyle.shortLabel;
    const isSelected = vehicle.id === selectedVehicleId;

    bodyFeatures.push({
      type: 'Feature',
      id: vehicle.id,
      geometry: {
        type: 'Point',
        coordinates: [vehicle.longitude, vehicle.latitude],
      },
      properties: {
        vehicleId: vehicle.id,
        mode: vehicle.mode,
        color,
        label,
        selected: isSelected ? 1 : 0,
      },
    });

    const cosLat = Math.max(0.1, Math.cos((vehicle.latitude * Math.PI) / 180));
    const metersPerPixel = (156_543.03392 * cosLat) / zoomScale;
    const tipDistM = (isSelected ? 16 : 13) * metersPerPixel;
    const wingDistM = (isSelected ? 10 : 8.5) * metersPerPixel;

    const leftWing = offsetCoordinateMeters(
      vehicle.latitude,
      vehicle.longitude,
      wingDistM,
      vehicle.bearing - 36,
    );
    const tip = offsetCoordinateMeters(
      vehicle.latitude,
      vehicle.longitude,
      tipDistM,
      vehicle.bearing,
    );
    const rightWing = offsetCoordinateMeters(
      vehicle.latitude,
      vehicle.longitude,
      wingDistM,
      vehicle.bearing + 36,
    );

    headingFeatures.push({
      type: 'Feature',
      id: `${vehicle.id}-dir`,
      geometry: {
        type: 'LineString',
        coordinates: [leftWing, tip, rightWing],
      },
      properties: {
        color,
      },
    });
  }

  return {
    bodies: {
      type: 'FeatureCollection',
      features: bodyFeatures,
    },
    headings: {
      type: 'FeatureCollection',
      features: headingFeatures,
    },
  };
}

interface VehicleOverlayLayerProps {
  readonly feedProvider: TransitFeedProvider;
  readonly activeModes: readonly TransitMode[];
  readonly viewportRef: React.RefObject<MapViewportState>;
  readonly viewportRevision: number;
  readonly selectedVehicleId: string | null;
  readonly selectedVehicleChannel?: SelectedVehicleChannel;
  readonly paused: boolean;
  readonly theme: ThemeTokens;
  readonly onPressVehicle: (vehicle: VehicleEstimate) => void;
}

// Lapisan kendaraan dipisahkan agar tick 1,5 detik tidak memicu re-render peta, halte, atau bottom sheet.
const VehicleOverlayLayer = memo(function VehicleOverlayLayer({
  feedProvider,
  activeModes,
  viewportRef,
  viewportRevision,
  selectedVehicleId,
  selectedVehicleChannel,
  paused,
  theme,
  onPressVehicle,
}: VehicleOverlayLayerProps) {
  const [vehicles, setVehicles] = useState<readonly VehicleEstimate[]>([]);
  const [renderZoom, setRenderZoom] = useState<number>(MAP_ZOOM.initial);
  const vehiclesMapRef = useRef<Map<string, VehicleEstimate>>(new Map());
  const selectedIdRef = useRef<string | null>(selectedVehicleId);
  const channelRef = useRef<SelectedVehicleChannel | undefined>(selectedVehicleChannel);
  const appStateRef = useRef<AppStateStatus>(
    AppState.currentState === 'background' || AppState.currentState === 'inactive'
      ? AppState.currentState
      : 'active',
  );
  const inFlightRef = useRef(false);

  selectedIdRef.current = selectedVehicleId;
  channelRef.current = selectedVehicleChannel;

  useEffect(() => {
    const subscription = AppState.addEventListener('change', (nextState) => {
      appStateRef.current = nextState;
    });
    return () => {
      subscription.remove();
    };
  }, []);

  useEffect(() => {
    if (paused || activeModes.length === 0) {
      if (activeModes.length === 0) {
        vehiclesMapRef.current = new Map();
        setVehicles([]);
      }
      return;
    }

    let cancelled = false;

    const pollVehicles = async () => {
      if (cancelled || inFlightRef.current || appStateRef.current !== 'active') {
        return;
      }
      const viewport = viewportRef.current;
      if (!viewport) {
        return;
      }

      // Patuhi filter zoom: di bawah zoom 14, hanya polling kendaraan untuk moda utama.
      const effectiveModes =
        viewport.zoom < MAP_ZOOM.minorRoutesAndStopsMin
          ? activeModes.filter((mode) => MAJOR_MODE_SET.has(mode))
          : activeModes;

      if (effectiveModes.length === 0) {
        vehiclesMapRef.current = new Map();
        setVehicles([]);
        return;
      }

      inFlightRef.current = true;
      try {
        const nextVehicles = await feedProvider.getVehicles({
          nowMs: Date.now(),
          bounds: viewport.bounds,
          modes: effectiveModes,
        });
        if (cancelled) {
          return;
        }

        const lookup = new Map<string, VehicleEstimate>();
        for (let i = 0; i < nextVehicles.length; i += 1) {
          const v = nextVehicles[i];
          if (v) {
            lookup.set(v.id, v);
          }
        }
        vehiclesMapRef.current = lookup;
        setRenderZoom(viewport.zoom);
        setVehicles(nextVehicles);

        const activeSelectedId = selectedIdRef.current;
        if (activeSelectedId && channelRef.current) {
          const refreshed = lookup.get(activeSelectedId);
          if (refreshed) {
            channelRef.current.notify(refreshed);
          }
        }
      } catch {
        // Jangan jatuhkan peta bila satu tick gagal; coba lagi di siklus berikutnya.
      } finally {
        inFlightRef.current = false;
      }
    };

    void pollVehicles();
    const timer = setInterval(() => {
      void pollVehicles();
    }, MOTION.vehicleTickMs);

    return () => {
      cancelled = true;
      clearInterval(timer);
    };
  }, [activeModes, feedProvider, paused, viewportRef, viewportRevision]);

  const { bodies, headings } = useMemo(
    () => buildVehicleGeoJsonCollections(vehicles, renderZoom, selectedVehicleId, theme),
    [renderZoom, selectedVehicleId, theme, vehicles],
  );

  const handleVehiclePress = useCallback(
    (event: NativeSyntheticEvent<PressEventWithFeatures>) => {
      const firstFeature = event.nativeEvent.features[0];
      const rawId = firstFeature?.properties?.vehicleId;
      if (typeof rawId !== 'string') {
        return;
      }
      const matched = vehiclesMapRef.current.get(rawId);
      if (!matched) {
        return;
      }
      event.stopPropagation();
      onPressVehicle(matched);
    },
    [onPressVehicle],
  );

  const strokeColor = theme.colors.surface;
  const labelTextColor = theme.colors.textPrimary;
  const labelHaloColor = theme.colors.surface;

  return (
    <>
      <GeoJSONSource id="vehicles-heading-source" data={headings}>
        <Layer
          id="vehicles-heading-casing"
          type="line"
          layout={{ 'line-cap': 'round', 'line-join': 'round' }}
          paint={{
            'line-color': strokeColor,
            'line-width': 4.5,
            'line-opacity': 0.95,
          }}
        />
        <Layer
          id="vehicles-heading-arrow"
          type="line"
          layout={{ 'line-cap': 'round', 'line-join': 'round' }}
          paint={{
            'line-color': ['get', 'color'],
            'line-width': 2.4,
          }}
        />
      </GeoJSONSource>

      <GeoJSONSource
        id="vehicles-body-source"
        data={bodies}
        onPress={handleVehiclePress}
        hitbox={TOUCH_HITBOX}
      >
        <Layer
          id="vehicles-selected-halo"
          type="circle"
          filter={['==', ['get', 'selected'], 1]}
          paint={{
            'circle-radius': ['interpolate', ['linear'], ['zoom'], 10, 12, 14, 15, 17, 18],
            'circle-color': theme.colors.primary,
            'circle-opacity': 0.28,
          }}
        />
        <Layer
          id="vehicles-body-circle"
          type="circle"
          paint={{
            'circle-radius': [
              'case',
              ['==', ['get', 'selected'], 1],
              9,
              ['interpolate', ['linear'], ['zoom'], 10, 5, 13, 6.5, 16, 8],
            ],
            'circle-color': ['get', 'color'],
            'circle-stroke-width': 2,
            'circle-stroke-color': strokeColor,
          }}
        />
        <Layer
          id="vehicles-route-label"
          type="symbol"
          minzoom={13}
          layout={{
            'text-field': ['get', 'label'],
            'text-font': ['NotoSansMedium'],
            'text-size': 10,
            'text-offset': [0, 1.35],
            'text-anchor': 'top',
            'text-allow-overlap': false,
          }}
          paint={{
            'text-color': labelTextColor,
            'text-halo-color': labelHaloColor,
            'text-halo-width': 1.5,
          }}
        />
      </GeoJSONSource>
    </>
  );
});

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

const TransitMapViewInner = forwardRef<TransitMapViewRef, TransitMapViewProps>(
  function TransitMapViewInner(
    {
      pmtilesUri,
      theme,
      activeModes,
      shapes,
      stops,
      selectedStopId,
      selectedVehicleId,
      selectedVehicleChannel,
      selectedItinerary,
      tripOrigin,
      tripDestination,
      userLocation,
      feedProvider,
      pauseVehiclePolling,
      onViewportChange,
      onPressStop,
      onPressVehicle,
      onPressMap,
    },
    ref,
  ) {
    const insets = useSafeAreaInsets();
    const mapRef = useRef<MapRef>(null);
    const cameraRef = useRef<CameraRef>(null);
    const minorStopsSourceRef = useRef<GeoJSONSourceRef>(null);
    const viewportRef = useRef<MapViewportState>(INITIAL_VIEWPORT);
    const decodedShapeCacheRef = useRef<Map<number, readonly [number, number][]>>(new Map());
    const [viewportRevision, setViewportRevision] = useState(0);

    useImperativeHandle(ref, () => ({
      centerOn: (coords: LatLon, zoom = 15) => {
        cameraRef.current?.easeTo({
          center: [coords.longitude, coords.latitude],
          zoom,
          duration: 420,
        });
      },
      fitBounds: (bounds: ViewportBounds) => {
        cameraRef.current?.fitBounds(
          [bounds.west, bounds.south, bounds.east, bounds.north],
          {
            padding: { top: 150, right: 48, bottom: 300, left: 48 },
            duration: 520,
          },
        );
      },
    }));

    const mapStyle = useMemo(
      () => buildOfflineMapStyle(pmtilesUri, theme.scheme),
      [pmtilesUri, theme.scheme],
    );

    const getDecodedShape = useCallback((shape: ShapeRecord): readonly [number, number][] => {
      const cache = decodedShapeCacheRef.current;
      const cached = cache.get(shape.id);
      if (cached) {
        return cached;
      }
      const decoded = decodePolylineToLngLat(shape.encodedPolyline);
      if (cache.size >= MAX_DECODED_SHAPE_CACHE) {
        const oldestKey = cache.keys().next().value;
        if (oldestKey !== undefined) {
          cache.delete(oldestKey);
        }
      }
      cache.set(shape.id, decoded);
      return decoded;
    }, []);

    // Pisahkan jalur utama (rel + TJ BRT) dan jalur lokal (Mikrotrans + Non-BRT) agar filter zoom ketat.
    const { majorRoutesGeoJson, minorRoutesGeoJson } = useMemo(() => {
      const majorFeatures: GeoJSON.Feature[] = [];
      const minorFeatures: GeoJSON.Feature[] = [];

      for (let i = 0; i < shapes.length; i += 1) {
        const shape = shapes[i];
        if (!shape) {
          continue;
        }
        const coords = getDecodedShape(shape);
        if (coords.length < 2) {
          continue;
        }
        const modeStyle = theme.modes[shape.mode];
        const color = resolveValidColor(shape.routeColor, modeStyle.color);
        const feature: GeoJSON.Feature = {
          type: 'Feature',
          id: shape.id,
          geometry: {
            type: 'LineString',
            coordinates: coords as [number, number][],
          },
          properties: {
            mode: shape.mode,
            color,
            routeShortName: shape.routeShortName ?? modeStyle.shortLabel,
          },
        };

        if (MAJOR_MODE_SET.has(shape.mode)) {
          majorFeatures.push(feature);
        } else {
          minorFeatures.push(feature);
        }
      }

      return {
        majorRoutesGeoJson: {
          type: 'FeatureCollection',
          features: majorFeatures,
        } satisfies GeoJSON.FeatureCollection,
        minorRoutesGeoJson: {
          type: 'FeatureCollection',
          features: minorFeatures,
        } satisfies GeoJSON.FeatureCollection,
      };
    }, [getDecodedShape, shapes, theme.modes]);

    // Pisahkan stasiun rel & halte BRT (zoom 12+) dari halte Mikrotrans/Non-BRT (zoom 14+ cluster).
    const { majorStopsGeoJson, minorStopsGeoJson } = useMemo(() => {
      const majorFeatures: GeoJSON.Feature[] = [];
      const minorFeatures: GeoJSON.Feature[] = [];

      for (let i = 0; i < stops.length; i += 1) {
        const stop = stops[i];
        if (!stop) {
          continue;
        }
        const modeStyle = theme.modes[stop.primaryMode];
        const isSelected = stop.id === selectedStopId;
        const feature: GeoJSON.Feature = {
          type: 'Feature',
          id: stop.id,
          geometry: {
            type: 'Point',
            coordinates: [stop.lon, stop.lat],
          },
          properties: {
            stopId: stop.id,
            name: stop.name,
            mode: stop.primaryMode,
            color: stop.isPassThroughOnly ? theme.colors.warning : modeStyle.color,
            passThrough: stop.isPassThroughOnly ? 1 : 0,
            selected: isSelected ? 1 : 0,
          },
        };

        if (MAJOR_MODE_SET.has(stop.primaryMode)) {
          majorFeatures.push(feature);
        } else {
          minorFeatures.push(feature);
        }
      }

      return {
        majorStopsGeoJson: {
          type: 'FeatureCollection',
          features: majorFeatures,
        } satisfies GeoJSON.FeatureCollection,
        minorStopsGeoJson: {
          type: 'FeatureCollection',
          features: minorFeatures,
        } satisfies GeoJSON.FeatureCollection,
      };
    }, [selectedStopId, stops, theme.colors.warning, theme.modes]);

    const itineraryGeoJson = useMemo(() => {
      if (!selectedItinerary) {
        return {
          transitLines: EMPTY_FEATURE_COLLECTION,
          walkLines: EMPTY_FEATURE_COLLECTION,
        };
      }

      const transitFeatures: GeoJSON.Feature[] = [];
      const walkFeatures: GeoJSON.Feature[] = [];

      for (let i = 0; i < selectedItinerary.legs.length; i += 1) {
        const leg = selectedItinerary.legs[i];
        if (!leg) {
          continue;
        }
        if (leg.kind === 'walk') {
          walkFeatures.push({
            type: 'Feature',
            id: `walk-${i}`,
            geometry: {
              type: 'LineString',
              coordinates: [
                [leg.fromLon, leg.fromLat],
                [leg.toLon, leg.toLat],
              ],
            },
            properties: {},
          });
        } else {
          const decoded = leg.encodedPolyline
            ? decodePolylineToLngLat(leg.encodedPolyline)
            : [];
          const coordinates: [number, number][] =
            decoded.length >= 2
              ? (decoded as [number, number][])
              : [
                  [leg.fromLon, leg.fromLat],
                  [leg.toLon, leg.toLat],
                ];
          const modeStyle = theme.modes[leg.mode];
          transitFeatures.push({
            type: 'Feature',
            id: `transit-${i}`,
            geometry: {
              type: 'LineString',
              coordinates,
            },
            properties: {
              color: resolveValidColor(leg.routeColor, modeStyle.color),
            },
          });
        }
      }

      return {
        transitLines: {
          type: 'FeatureCollection',
          features: transitFeatures,
        } satisfies GeoJSON.FeatureCollection,
        walkLines: {
          type: 'FeatureCollection',
          features: walkFeatures,
        } satisfies GeoJSON.FeatureCollection,
      };
    }, [selectedItinerary, theme.modes]);

    const tripPinsGeoJson = useMemo<GeoJSON.FeatureCollection>(() => {
      const features: GeoJSON.Feature[] = [];
      if (tripOrigin) {
        features.push({
          type: 'Feature',
          id: 'trip-origin',
          geometry: {
            type: 'Point',
            coordinates: [tripOrigin.longitude, tripOrigin.latitude],
          },
          properties: {
            kind: 'origin',
            color: theme.colors.primary,
            label: 'Asal',
          },
        });
      }
      if (tripDestination) {
        features.push({
          type: 'Feature',
          id: 'trip-destination',
          geometry: {
            type: 'Point',
            coordinates: [tripDestination.longitude, tripDestination.latitude],
          },
          properties: {
            kind: 'destination',
            color: theme.colors.accent,
            label: 'Tujuan',
          },
        });
      }
      return {
        type: 'FeatureCollection',
        features,
      };
    }, [theme.colors.accent, theme.colors.primary, tripDestination, tripOrigin]);

    const userLocationGeoJson = useMemo<GeoJSON.FeatureCollection>(() => {
      if (!userLocation) {
        return EMPTY_FEATURE_COLLECTION;
      }
      return {
        type: 'FeatureCollection',
        features: [
          {
            type: 'Feature',
            id: 'user-gps',
            geometry: {
              type: 'Point',
              coordinates: [userLocation.longitude, userLocation.latitude],
            },
            properties: {},
          },
        ],
      };
    }, [userLocation]);

    const handleRegionDidChange = useCallback(
      (event: NativeSyntheticEvent<ViewStateChangeEvent>) => {
        const { bounds, zoom, center } = event.nativeEvent;
        const nextViewport: MapViewportState = {
          bounds: {
            west: bounds[0],
            south: bounds[1],
            east: bounds[2],
            north: bounds[3],
          },
          zoom,
          center: {
            longitude: center[0],
            latitude: center[1],
          },
        };
        viewportRef.current = nextViewport;
        setViewportRevision((prev) => prev + 1);
        onViewportChange(nextViewport);
      },
      [onViewportChange],
    );

    const handleMajorStopPress = useCallback(
      (event: NativeSyntheticEvent<PressEventWithFeatures>) => {
        const firstFeature = event.nativeEvent.features[0];
        const stopId = firstFeature?.properties?.stopId;
        if (typeof stopId !== 'number') {
          return;
        }
        event.stopPropagation();
        onPressStop(stopId);
      },
      [onPressStop],
    );

    const handleMinorStopPress = useCallback(
      (event: NativeSyntheticEvent<PressEventWithFeatures>) => {
        const firstFeature = event.nativeEvent.features[0];
        if (!firstFeature) {
          return;
        }
        const props = firstFeature.properties;
        if (props && props.cluster === true && typeof props.cluster_id === 'number') {
          event.stopPropagation();
          const coords =
            firstFeature.geometry.type === 'Point' ? firstFeature.geometry.coordinates : null;
          if (!coords) {
            return;
          }
          const lng = coords[0];
          const lat = coords[1];
          if (typeof lng !== 'number' || typeof lat !== 'number') {
            return;
          }
          minorStopsSourceRef.current
            ?.getClusterExpansionZoom(props.cluster_id)
            .then((expansionZoom) => {
              cameraRef.current?.easeTo({
                center: [lng, lat],
                zoom: Math.min(MAP_ZOOM.max, Math.max(expansionZoom, 15.5)),
                duration: 320,
              });
            })
            .catch(() => {
              cameraRef.current?.easeTo({
                center: [lng, lat],
                zoom: Math.min(MAP_ZOOM.max, viewportRef.current.zoom + 1.5),
                duration: 320,
              });
            });
          return;
        }

        const stopId = props?.stopId;
        if (typeof stopId === 'number') {
          event.stopPropagation();
          onPressStop(stopId);
        }
      },
      [onPressStop],
    );

    const handleMapPress = useCallback(
      (event: NativeSyntheticEvent<PressEvent | PressEventWithFeatures>) => {
        const [longitude, latitude] = event.nativeEvent.lngLat;
        onPressMap({ latitude, longitude });
      },
      [onPressMap],
    );

    const routeOpacity = selectedItinerary ? 0.3 : 0.88;
    const stopStrokeColor = theme.colors.surface;
    const compassPosition = useMemo(
      () => ({
        top: insets.top + 132,
        left: theme.spacing.lg,
      }),
      [insets.top, theme.spacing.lg],
    );

    return (
      <View style={styles.container}>
        <MapLibreMap
          ref={mapRef}
          style={styles.map}
          mapStyle={mapStyle}
          logo={false}
          attribution={false}
          compass
          compassHiddenFacingNorth
          compassPosition={compassPosition}
          onRegionDidChange={handleRegionDidChange}
          onPress={handleMapPress}
        >
          <Camera
            ref={cameraRef}
            initialViewState={{
              center: [JABODETABEK_DEFAULT_CENTER.longitude, JABODETABEK_DEFAULT_CENTER.latitude],
              zoom: MAP_ZOOM.initial,
            }}
            minZoom={MAP_ZOOM.min}
            maxZoom={MAP_ZOOM.max}
            maxBounds={[
              JABODETABEK_BBOX.west,
              JABODETABEK_BBOX.south,
              JABODETABEK_BBOX.east,
              JABODETABEK_BBOX.north,
            ]}
          />

          {/* Jalur utama (KRL, MRT, LRT Jakarta, LRT Jabodebek, TJ BRT) tampil sejak zoom < 12 */}
          <GeoJSONSource id="major-routes-source" data={majorRoutesGeoJson}>
            <Layer
              id="major-routes-casing"
              type="line"
              minzoom={MAP_ZOOM.min}
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': theme.colors.background,
                'line-width': ['interpolate', ['linear'], ['zoom'], 9, 3, 12, 5, 16, 8],
                'line-opacity': routeOpacity * 0.75,
              }}
            />
            <Layer
              id="major-routes-line"
              type="line"
              minzoom={MAP_ZOOM.min}
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': ['get', 'color'],
                'line-width': ['interpolate', ['linear'], ['zoom'], 9, 1.8, 12, 3.2, 16, 5.2],
                'line-opacity': routeOpacity,
              }}
            />
          </GeoJSONSource>

          {/* Jalur Mikrotrans & TJ Non-BRT hanya muncul di zoom >= 14 */}
          <GeoJSONSource id="minor-routes-source" data={minorRoutesGeoJson}>
            <Layer
              id="minor-routes-line"
              type="line"
              minzoom={MAP_ZOOM.minorRoutesAndStopsMin}
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': ['get', 'color'],
                'line-width': ['interpolate', ['linear'], ['zoom'], 14, 2, 17, 4],
                'line-opacity': selectedItinerary ? 0.25 : 0.72,
              }}
            />
          </GeoJSONSource>

          {/* Stasiun rel & halte TJ BRT muncul mulai zoom 12 */}
          <GeoJSONSource
            id="major-stops-source"
            data={majorStopsGeoJson}
            onPress={handleMajorStopPress}
            hitbox={TOUCH_HITBOX}
          >
            <Layer
              id="major-stops-circle"
              type="circle"
              minzoom={MAP_ZOOM.majorStopsMin}
              paint={{
                'circle-radius': [
                  'case',
                  ['==', ['get', 'selected'], 1],
                  8.5,
                  ['interpolate', ['linear'], ['zoom'], 12, 4, 14, 5.5, 16, 7],
                ],
                'circle-color': [
                  'case',
                  ['==', ['get', 'passThrough'], 1],
                  theme.colors.surface,
                  ['get', 'color'],
                ],
                'circle-stroke-width': ['case', ['==', ['get', 'selected'], 1], 3, 2],
                'circle-stroke-color': [
                  'case',
                  ['==', ['get', 'passThrough'], 1],
                  theme.colors.warning,
                  stopStrokeColor,
                ],
              }}
            />
            <Layer
              id="major-stops-label"
              type="symbol"
              minzoom={13.2}
              layout={{
                'text-field': ['get', 'name'],
                'text-font': ['NotoSansRegular'],
                'text-size': 11,
                'text-offset': [0, 1.15],
                'text-anchor': 'top',
                'text-max-width': 10,
              }}
              paint={{
                'text-color': theme.colors.textPrimary,
                'text-halo-color': theme.colors.surface,
                'text-halo-width': 1.5,
              }}
            />
          </GeoJSONSource>

          {/* Halte Mikrotrans & Non-BRT muncul mulai zoom 14 dengan clustering */}
          <GeoJSONSource
            ref={minorStopsSourceRef}
            id="minor-stops-source"
            data={minorStopsGeoJson}
            cluster
            clusterRadius={44}
            clusterMaxZoom={16}
            onPress={handleMinorStopPress}
            hitbox={TOUCH_HITBOX}
          >
            <Layer
              id="minor-stops-cluster-circle"
              type="circle"
              minzoom={MAP_ZOOM.minorRoutesAndStopsMin}
              filter={['has', 'point_count']}
              paint={{
                'circle-radius': ['step', ['get', 'point_count'], 15, 10, 19, 30, 23],
                'circle-color': theme.modes.mikrotrans.color,
                'circle-stroke-width': 2,
                'circle-stroke-color': stopStrokeColor,
              }}
            />
            <Layer
              id="minor-stops-cluster-count"
              type="symbol"
              minzoom={MAP_ZOOM.minorRoutesAndStopsMin}
              filter={['has', 'point_count']}
              layout={{
                'text-field': ['get', 'point_count_abbreviated'],
                'text-font': ['NotoSansMedium'],
                'text-size': 12,
                'text-allow-overlap': true,
              }}
              paint={{
                'text-color': theme.modes.mikrotrans.onColor,
              }}
            />
            <Layer
              id="minor-stops-unclustered"
              type="circle"
              minzoom={MAP_ZOOM.minorRoutesAndStopsMin}
              filter={['!', ['has', 'point_count']]}
              paint={{
                'circle-radius': ['case', ['==', ['get', 'selected'], 1], 7.5, 4.8],
                'circle-color': [
                  'case',
                  ['==', ['get', 'passThrough'], 1],
                  theme.colors.surface,
                  ['get', 'color'],
                ],
                'circle-stroke-width': 1.8,
                'circle-stroke-color': [
                  'case',
                  ['==', ['get', 'passThrough'], 1],
                  theme.colors.warning,
                  stopStrokeColor,
                ],
              }}
            />
          </GeoJSONSource>

          {/* Highlight rute hasil Trip Planner A ke B */}
          <GeoJSONSource id="itinerary-walk-source" data={itineraryGeoJson.walkLines}>
            <Layer
              id="itinerary-walk-line"
              type="line"
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': theme.colors.mapWalkRoute,
                'line-width': 4,
                'line-dasharray': [2, 2],
              }}
            />
          </GeoJSONSource>

          <GeoJSONSource id="itinerary-transit-source" data={itineraryGeoJson.transitLines}>
            <Layer
              id="itinerary-transit-casing"
              type="line"
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': theme.colors.surface,
                'line-width': 9,
              }}
            />
            <Layer
              id="itinerary-transit-line"
              type="line"
              layout={{ 'line-cap': 'round', 'line-join': 'round' }}
              paint={{
                'line-color': ['get', 'color'],
                'line-width': 5.5,
              }}
            />
          </GeoJSONSource>

          <GeoJSONSource id="itinerary-pins-source" data={tripPinsGeoJson}>
            <Layer
              id="itinerary-pins-circle"
              type="circle"
              paint={{
                'circle-radius': 8.5,
                'circle-color': ['get', 'color'],
                'circle-stroke-width': 3,
                'circle-stroke-color': theme.colors.surface,
              }}
            />
          </GeoJSONSource>

          {/* Penanda lokasi GPS pengguna */}
          <GeoJSONSource id="user-location-source" data={userLocationGeoJson}>
            <Layer
              id="user-location-halo"
              type="circle"
              paint={{
                'circle-radius': 16,
                'circle-color': theme.colors.mapUserHalo,
              }}
            />
            <Layer
              id="user-location-dot"
              type="circle"
              paint={{
                'circle-radius': 7,
                'circle-color': theme.colors.mapUserDot,
                'circle-stroke-width': 2.5,
                'circle-stroke-color': theme.colors.surface,
              }}
            />
          </GeoJSONSource>

          {/* Layer armada bergerak terisolasi agar tick 1,5 detik tidak me-render ulang layar utama */}
          <VehicleOverlayLayer
            feedProvider={feedProvider}
            activeModes={activeModes}
            viewportRef={viewportRef}
            viewportRevision={viewportRevision}
            selectedVehicleId={selectedVehicleId}
            selectedVehicleChannel={selectedVehicleChannel}
            paused={pauseVehiclePolling}
            theme={theme}
            onPressVehicle={onPressVehicle}
          />
        </MapLibreMap>
      </View>
    );
  },
);

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  map: {
    flex: 1,
  },
});

export const TransitMapView = memo(TransitMapViewInner);
