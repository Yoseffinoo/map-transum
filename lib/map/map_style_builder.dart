import 'dart:convert';
import 'dart:ui' show Brightness;

const String protomapsSourceId = 'protomaps';

// Font glyph PBF Noto Sans dibundel di assets/fonts/ agar label peta tampil 100 persen offline.
const String defaultGlyphsUrl = 'asset://fonts/{fontstack}/{range}.pbf';

const int _offlineTileMaxZoom = 14;

class _MapPalette {
  const _MapPalette({
    required this.background,
    required this.earth,
    required this.urbanArea,
    required this.park,
    required this.naturalWood,
    required this.water,
    required this.buildingFill,
    required this.buildingOutline,
    required this.boundary,
    required this.roadMinor,
    required this.roadMedium,
    required this.roadMajorCasing,
    required this.roadMajor,
    required this.roadHighwayCasing,
    required this.roadHighway,
    required this.railBase,
    required this.labelRoad,
    required this.labelPlaceMajor,
    required this.labelPlaceMinor,
    required this.labelHalo,
  });

  final String background;
  final String earth;
  final String urbanArea;
  final String park;
  final String naturalWood;
  final String water;
  final String buildingFill;
  final String buildingOutline;
  final String boundary;
  final String roadMinor;
  final String roadMedium;
  final String roadMajorCasing;
  final String roadMajor;
  final String roadHighwayCasing;
  final String roadHighway;
  final String railBase;
  final String labelRoad;
  final String labelPlaceMajor;
  final String labelPlaceMinor;
  final String labelHalo;
}

// Tema terang putih bersih agar warna koridor 7 moda menonjol.
const _MapPalette _lightMapPalette = _MapPalette(
  background: '#F1F5F9',
  earth: '#F8FAFC',
  urbanArea: '#F1F5F9',
  park: '#E2F3E3',
  naturalWood: '#D4ECD7',
  water: '#CBE2F7',
  buildingFill: '#E6ECF2',
  buildingOutline: '#D5DEE8',
  boundary: '#94A3B8',
  roadMinor: '#FFFFFF',
  roadMedium: '#FFFFFF',
  roadMajorCasing: '#CBD5E1',
  roadMajor: '#FFFFFF',
  roadHighwayCasing: '#CBD5E1',
  roadHighway: '#FDE68A',
  railBase: '#94A3B8',
  labelRoad: '#334155',
  labelPlaceMajor: '#0F172A',
  labelPlaceMinor: '#475569',
  labelHalo: '#FFFFFF',
);

// Tema gelap mengikuti palet warna TransumThemeExt.dark di app_theme.dart.
const _MapPalette _darkMapPalette = _MapPalette(
  background: '#0B1120',
  earth: '#111827',
  urbanArea: '#162032',
  park: '#122B24',
  naturalWood: '#0F261F',
  water: '#0C2540',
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
  labelPlaceMinor: '#A3B3C6',
  labelHalo: '#0B1120',
);

/// Membangun dokumen MapLibre Style Specification v8 sebagai Map untuk diinspeksi atau di-encode.
Map<String, Object?> buildOfflineMapStyleMap(
  String pmtilesUri,
  Brightness brightness, {
  String glyphsUrl = defaultGlyphsUrl,
}) {
  final palette =
      brightness == Brightness.dark ? _darkMapPalette : _lightMapPalette;

  return <String, Object?>{
    'version': 8,
    'name': brightness == Brightness.dark
        ? 'TransumMap Gelap'
        : 'TransumMap Terang',
    'glyphs': glyphsUrl,
    'sources': <String, Object?>{
      protomapsSourceId: <String, Object?>{
        'type': 'vector',
        'url': pmtilesUri,
        'maxzoom': _offlineTileMaxZoom,
      },
    },
    'layers': <Map<String, Object?>>[
      <String, Object?>{
        'id': 'background',
        'type': 'background',
        'paint': <String, Object?>{
          'background-color': palette.background,
        },
      },
      <String, Object?>{
        'id': 'earth-fill',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'earth',
        'paint': <String, Object?>{
          'fill-color': palette.earth,
        },
      },
      <String, Object?>{
        'id': 'landuse-urban',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'landuse',
        'minzoom': 10,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>[
              'residential',
              'commercial',
              'industrial',
              'hospital',
              'school',
              'aerodrome',
            ],
          ],
        ],
        'paint': <String, Object?>{
          'fill-color': palette.urbanArea,
          'fill-opacity': 0.55,
        },
      },
      <String, Object?>{
        'id': 'landuse-park',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'landuse',
        'minzoom': 10,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>[
              'park',
              'forest',
              'grass',
              'garden',
              'pitch',
              'golf_course',
              'meadow',
              'cemetery',
            ],
          ],
        ],
        'paint': <String, Object?>{
          'fill-color': palette.park,
          'fill-opacity': 0.85,
        },
      },
      <String, Object?>{
        'id': 'landcover-green',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'landcover',
        'minzoom': 10,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>['forest', 'grass', 'scrub', 'wood', 'grassland'],
          ],
        ],
        'paint': <String, Object?>{
          'fill-color': palette.naturalWood,
          'fill-opacity': 0.75,
        },
      },
      <String, Object?>{
        'id': 'water-fill',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'water',
        'filter': <Object>[
          '==',
          <Object>['geometry-type'],
          'Polygon',
        ],
        'paint': <String, Object?>{
          'fill-color': palette.water,
        },
      },
      <String, Object?>{
        'id': 'water-line',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'water',
        'minzoom': 10,
        'filter': <Object>[
          '==',
          <Object>['geometry-type'],
          'LineString',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.water,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            10,
            1,
            14,
            2.5,
            17,
            5,
          ],
        },
      },
      <String, Object?>{
        'id': 'buildings-fill',
        'type': 'fill',
        'source': protomapsSourceId,
        'source-layer': 'buildings',
        'minzoom': 13,
        'paint': <String, Object?>{
          'fill-color': palette.buildingFill,
          'fill-outline-color': palette.buildingOutline,
          'fill-opacity': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            0.35,
            15,
            0.75,
          ],
        },
      },
      <String, Object?>{
        'id': 'boundaries-admin',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'boundaries',
        'minzoom': 9,
        'paint': <String, Object?>{
          'line-color': palette.boundary,
          'line-width': 1,
          'line-dasharray': <double>[4, 3],
          'line-opacity': 0.6,
        },
      },
      <String, Object?>{
        'id': 'roads-rail-base',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 11,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>['rail', 'railway'],
          ],
        ],
        'paint': <String, Object?>{
          'line-color': palette.railBase,
          'line-width': 1,
          'line-dasharray': <double>[3, 3],
          'line-opacity': 0.35,
        },
      },
      <String, Object?>{
        'id': 'roads-minor',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 13,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>['minor_road', 'other'],
          ],
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadMinor,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            0.8,
            15,
            2.2,
            17,
            5,
          ],
          'line-opacity': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            0.55,
            15,
            0.9,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-medium',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 11,
        'filter': <Object>[
          '==',
          <Object>['get', 'kind'],
          'medium_road',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadMedium,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            11,
            1,
            14,
            3,
            17,
            7,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-major-casing',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 9,
        'filter': <Object>[
          '==',
          <Object>['get', 'kind'],
          'major_road',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadMajorCasing,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            1.8,
            13,
            4.5,
            17,
            10,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-major',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 9,
        'filter': <Object>[
          '==',
          <Object>['get', 'kind'],
          'major_road',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadMajor,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            1,
            13,
            3,
            17,
            8,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-highway-casing',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 8,
        'filter': <Object>[
          '==',
          <Object>['get', 'kind'],
          'highway',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadHighwayCasing,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            8,
            2,
            12,
            5,
            16,
            11,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-highway',
        'type': 'line',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 8,
        'filter': <Object>[
          '==',
          <Object>['get', 'kind'],
          'highway',
        ],
        'layout': <String, Object?>{
          'line-cap': 'round',
          'line-join': 'round',
        },
        'paint': <String, Object?>{
          'line-color': palette.roadHighway,
          'line-width': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            8,
            1.2,
            12,
            3.4,
            16,
            8.5,
          ],
        },
      },
      <String, Object?>{
        'id': 'roads-label',
        'type': 'symbol',
        'source': protomapsSourceId,
        'source-layer': 'roads',
        'minzoom': 13,
        'filter': <Object>[
          'all',
          <Object>['has', 'name'],
          <Object>[
            'in',
            <Object>['get', 'kind'],
            <Object>[
              'literal',
              <String>['highway', 'major_road', 'medium_road', 'minor_road'],
            ],
          ],
        ],
        'layout': <String, Object?>{
          'symbol-placement': 'line',
          'text-field': <Object>[
            'coalesce',
            <Object>['get', 'name:id'],
            <Object>['get', 'name'],
          ],
          'text-font': <String>['NotoSansRegular'],
          'text-size': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            10,
            16,
            12,
          ],
          'text-max-angle': 30,
        },
        'paint': <String, Object?>{
          'text-color': palette.labelRoad,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.5,
        },
      },
      <String, Object?>{
        'id': 'places-neighbourhood',
        'type': 'symbol',
        'source': protomapsSourceId,
        'source-layer': 'places',
        'minzoom': 12,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>[
              'neighbourhood',
              'macrohood',
              'microhood',
              'borough',
              'suburb',
            ],
          ],
        ],
        'layout': <String, Object?>{
          'text-field': <Object>[
            'coalesce',
            <Object>['get', 'name:id'],
            <Object>['get', 'name'],
          ],
          'text-font': <String>['NotoSansRegular'],
          'text-size': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            12,
            11,
            15,
            13,
          ],
          'text-max-width': 9,
        },
        'paint': <String, Object?>{
          'text-color': palette.labelPlaceMinor,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.6,
        },
      },
      <String, Object?>{
        'id': 'places-locality',
        'type': 'symbol',
        'source': protomapsSourceId,
        'source-layer': 'places',
        'minzoom': 8,
        'filter': <Object>[
          'in',
          <Object>['get', 'kind'],
          <Object>[
            'literal',
            <String>['locality', 'county', 'region'],
          ],
        ],
        'layout': <String, Object?>{
          'text-field': <Object>[
            'coalesce',
            <Object>['get', 'name:id'],
            <Object>['get', 'name'],
          ],
          'text-font': <String>['NotoSansMedium'],
          'text-size': <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            12,
            12,
            15,
            15,
            17,
          ],
          'text-max-width': 10,
        },
        'paint': <String, Object?>{
          'text-color': palette.labelPlaceMajor,
          'text-halo-color': palette.labelHalo,
          'text-halo-width': 1.8,
        },
      },
    ],
  };
}

/// Menghasilkan string JSON MapLibre Style Specification v8 untuk peta offline PMTiles.
String buildOfflineMapStyleJson(
  String pmtilesUri,
  Brightness brightness, {
  String glyphsUrl = defaultGlyphsUrl,
}) =>
    jsonEncode(
      buildOfflineMapStyleMap(
        pmtilesUri,
        brightness,
        glyphsUrl: glyphsUrl,
      ),
    );
