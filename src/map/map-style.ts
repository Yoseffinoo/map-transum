import type { StyleSpecification } from '@maplibre/maplibre-react-native';
import { MAP_ZOOM, type ColorSchemeMode } from '../theme/tokens';

export const PROTOMAPS_SOURCE_ID = 'protomaps';

// Font glyph PBF Noto Sans dibundel di Android APK assets/fonts/ agar label peta tampil 100% offline.
const DEFAULT_GLYPHS_URL = 'asset://fonts/{fontstack}/{range}.pbf';

interface MapPalette {
  readonly background: string;
  readonly earth: string;
  readonly park: string;
  readonly urbanArea: string;
  readonly naturalWood: string;
  readonly water: string;
  readonly buildingFill: string;
  readonly buildingOutline: string;
  readonly boundary: string;
  readonly roadMinor: string;
  readonly roadMedium: string;
  readonly roadMajorCasing: string;
  readonly roadMajor: string;
  readonly roadHighwayCasing: string;
  readonly roadHighway: string;
  readonly railBase: string;
  readonly labelRoad: string;
  readonly labelPlaceMajor: string;
  readonly labelPlaceMinor: string;
  readonly labelHalo: string;
}

// Palet kartografi netral agar warna koridor 6 moda tetap menonjol di kedua tema.
const LIGHT_MAP_PALETTE: MapPalette = {
  background: '#E8EEF5',
  earth: '#F4F6F9',
  park: '#DCEFD9',
  urbanArea: '#EAEFF5',
  naturalWood: '#D2E8CF',
  water: '#BBD7F0',
  buildingFill: '#E2E8F0',
  buildingOutline: '#CBD5E1',
  boundary: '#94A3B8',
  roadMinor: '#FFFFFF',
  roadMedium: '#FFFFFF',
  roadMajorCasing: '#CBD5E1',
  roadMajor: '#F8FAFC',
  roadHighwayCasing: '#CBD5E1',
  roadHighway: '#FDE68A',
  railBase: '#94A3B8',
  labelRoad: '#334155',
  labelPlaceMajor: '#0F172A',
  labelPlaceMinor: '#475569',
  labelHalo: '#F8FAFC',
};

const DARK_MAP_PALETTE: MapPalette = {
  background: '#090F1D',
  earth: '#0F172A',
  park: '#122923',
  urbanArea: '#131D33',
  naturalWood: '#102620',
  water: '#0C243D',
  buildingFill: '#1B273D',
  buildingOutline: '#273652',
  boundary: '#475569',
  roadMinor: '#1E293B',
  roadMedium: '#263449',
  roadMajorCasing: '#0B1120',
  roadMajor: '#334155',
  roadHighwayCasing: '#0B1120',
  roadHighway: '#475569',
  railBase: '#475569',
  labelRoad: '#CBD5E1',
  labelPlaceMajor: '#F8FAFC',
  labelPlaceMinor: '#94A3B8',
  labelHalo: '#0B1120',
};

export interface MapStyleOptions {
  readonly glyphsUrl?: string;
}

export function buildOfflineMapStyle(
  pmtilesUri: string,
  scheme: ColorSchemeMode,
  options?: MapStyleOptions,
): StyleSpecification {
  const palette = scheme === 'dark' ? DARK_MAP_PALETTE : LIGHT_MAP_PALETTE;
  const glyphsUrl = options?.glyphsUrl ?? DEFAULT_GLYPHS_URL;

  return {
    version: 8,
    name: scheme === 'dark' ? 'TransumMap Gelap' : 'TransumMap Terang',
    glyphs: glyphsUrl,
    sources: {
      [PROTOMAPS_SOURCE_ID]: {
        type: 'vector',
        url: pmtilesUri,
        maxzoom: MAP_ZOOM.offlineTileMax,
      },
    },
    layers: [
      {
        id: 'background',
        type: 'background',
        paint: {
          'background-color': palette.background,
        },
      },
      {
        id: 'earth-fill',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'earth',
        paint: {
          'fill-color': palette.earth,
        },
      },
      {
        id: 'landuse-urban',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'landuse',
        minzoom: 10,
        filter: [
          'in',
          ['get', 'kind'],
          ['literal', ['residential', 'commercial', 'industrial', 'hospital', 'school', 'aerodrome']],
        ],
        paint: {
          'fill-color': palette.urbanArea,
          'fill-opacity': 0.55,
        },
      },
      {
        id: 'landuse-park',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'landuse',
        minzoom: 10,
        filter: [
          'in',
          ['get', 'kind'],
          ['literal', ['park', 'forest', 'grass', 'garden', 'pitch', 'golf_course', 'meadow', 'cemetery']],
        ],
        paint: {
          'fill-color': palette.park,
          'fill-opacity': 0.85,
        },
      },
      {
        id: 'landcover-green',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'landcover',
        minzoom: 10,
        filter: [
          'in',
          ['get', 'kind'],
          ['literal', ['forest', 'grass', 'scrub', 'wood', 'grassland']],
        ],
        paint: {
          'fill-color': palette.naturalWood,
          'fill-opacity': 0.75,
        },
      },
      {
        id: 'water-fill',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'water',
        filter: ['==', ['geometry-type'], 'Polygon'],
        paint: {
          'fill-color': palette.water,
        },
      },
      {
        id: 'water-line',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'water',
        minzoom: 10,
        filter: ['==', ['geometry-type'], 'LineString'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.water,
          'line-width': ['interpolate', ['linear'], ['zoom'], 10, 1, 14, 2.5, 17, 5],
        },
      },
      {
        id: 'buildings-fill',
        type: 'fill',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'buildings',
        minzoom: 13,
        paint: {
          'fill-color': palette.buildingFill,
          'fill-outline-color': palette.buildingOutline,
          'fill-opacity': ['interpolate', ['linear'], ['zoom'], 13, 0.35, 15, 0.75],
        },
      },
      {
        id: 'boundaries-admin',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'boundaries',
        minzoom: 9,
        paint: {
          'line-color': palette.boundary,
          'line-width': 1,
          'line-dasharray': [4, 3],
          'line-opacity': 0.6,
        },
      },
      {
        id: 'roads-rail-base',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 11,
        filter: ['in', ['get', 'kind'], ['literal', ['rail', 'railway']]],
        paint: {
          'line-color': palette.railBase,
          'line-width': 1,
          'line-dasharray': [3, 3],
          'line-opacity': 0.35,
        },
      },
      {
        id: 'roads-minor',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 13,
        filter: ['in', ['get', 'kind'], ['literal', ['minor_road', 'other']]],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadMinor,
          'line-width': ['interpolate', ['linear'], ['zoom'], 13, 0.8, 15, 2.2, 17, 5],
          'line-opacity': ['interpolate', ['linear'], ['zoom'], 13, 0.55, 15, 0.9],
        },
      },
      {
        id: 'roads-medium',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 11,
        filter: ['==', ['get', 'kind'], 'medium_road'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadMedium,
          'line-width': ['interpolate', ['linear'], ['zoom'], 11, 1, 14, 3, 17, 7],
        },
      },
      {
        id: 'roads-major-casing',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 9,
        filter: ['==', ['get', 'kind'], 'major_road'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadMajorCasing,
          'line-width': ['interpolate', ['linear'], ['zoom'], 9, 1.8, 13, 4.5, 17, 10],
        },
      },
      {
        id: 'roads-major',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 9,
        filter: ['==', ['get', 'kind'], 'major_road'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadMajor,
          'line-width': ['interpolate', ['linear'], ['zoom'], 9, 1, 13, 3, 17, 8],
        },
      },
      {
        id: 'roads-highway-casing',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 8,
        filter: ['==', ['get', 'kind'], 'highway'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadHighwayCasing,
          'line-width': ['interpolate', ['linear'], ['zoom'], 8, 2, 12, 5, 16, 11],
        },
      },
      {
        id: 'roads-highway',
        type: 'line',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 8,
        filter: ['==', ['get', 'kind'], 'highway'],
        layout: {
          'line-cap': 'round',
          'line-join': 'round',
        },
        paint: {
          'line-color': palette.roadHighway,
          'line-width': ['interpolate', ['linear'], ['zoom'], 8, 1.2, 12, 3.4, 16, 8.5],
        },
      },
      {
        id: 'roads-label',
        type: 'symbol',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'roads',
        minzoom: 13,
        filter: [
          'all',
          ['has', 'name'],
          ['in', ['get', 'kind'], ['literal', ['highway', 'major_road', 'medium_road', 'minor_road']]],
        ],
        layout: {
          'symbol-placement': 'line',
          'text-field': ['coalesce', ['get', 'name:id'], ['get', 'name']],
          'text-font': ['NotoSansRegular'],
          'text-size': ['interpolate', ['linear'], ['zoom'], 13, 10, 16, 12],
          'text-max-angle': 30,
        },
        paint: {
          'text-color': palette.labelRoad,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.5,
        },
      },
      {
        id: 'places-neighbourhood',
        type: 'symbol',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'places',
        minzoom: 12,
        filter: [
          'in',
          ['get', 'kind'],
          ['literal', ['neighbourhood', 'macrohood', 'microhood', 'borough', 'suburb']],
        ],
        layout: {
          'text-field': ['coalesce', ['get', 'name:id'], ['get', 'name']],
          'text-font': ['NotoSansRegular'],
          'text-size': ['interpolate', ['linear'], ['zoom'], 12, 11, 15, 13],
          'text-max-width': 9,
        },
        paint: {
          'text-color': palette.labelPlaceMinor,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.6,
        },
      },
      {
        id: 'places-locality',
        type: 'symbol',
        source: PROTOMAPS_SOURCE_ID,
        'source-layer': 'places',
        minzoom: 8,
        filter: [
          'in',
          ['get', 'kind'],
          ['literal', ['locality', 'county', 'region']],
        ],
        layout: {
          'text-field': ['coalesce', ['get', 'name:id'], ['get', 'name']],
          'text-font': ['NotoSansMedium'],
          'text-size': ['interpolate', ['linear'], ['zoom'], 9, 12, 12, 15, 15, 17],
          'text-max-width': 10,
        },
        paint: {
          'text-color': palette.labelPlaceMajor,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.8,
        },
      },
    ],
  };
}
