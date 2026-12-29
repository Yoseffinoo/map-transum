import 'dart:convert';
import 'dart:ui' show Brightness;

import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/map/map_geojson_builder.dart';
import 'package:transum_map/map/map_style_builder.dart';

void main() {
  const testPmtilesUri = 'pmtiles://file:///data/user/0/app/jabodetabek.pmtiles';

  test('tema terang memakai palet putih bersih dan sumber offline', () {
    final jsonText = buildOfflineMapStyleJson(testPmtilesUri, Brightness.light);
    final decoded = jsonDecode(jsonText) as Map<String, Object?>;

    expect(decoded['version'], 8);
    expect(decoded['glyphs'], 'asset://fonts/{fontstack}/{range}.pbf');
    expect(jsonText.contains('http://'), isFalse);
    expect(jsonText.contains('https://'), isFalse);

    final sources = decoded['sources']! as Map<String, Object?>;
    final protomaps = sources[protomapsSourceId]! as Map<String, Object?>;
    expect(protomaps['type'], 'vector');
    expect(protomaps['url'], testPmtilesUri);
    expect(protomaps['maxzoom'], 14);

    final layers = (decoded['layers']! as List<Object?>)
        .cast<Map<String, Object?>>();
    Map<String, Object?> layerById(String id) =>
        layers.firstWhere((layer) => layer['id'] == id);

    expect(
      (layerById('background')['paint']! as Map<String, Object?>)['background-color'],
      '#F1F5F9',
    );
    expect(
      (layerById('earth-fill')['paint']! as Map<String, Object?>)['fill-color'],
      '#F8FAFC',
    );
    expect(
      (layerById('landuse-park')['paint']! as Map<String, Object?>)['fill-color'],
      '#E2F3E3',
    );
    expect(
      (layerById('water-fill')['paint']! as Map<String, Object?>)['fill-color'],
      '#CBE2F7',
    );
    expect(
      (layerById('roads-major')['paint']! as Map<String, Object?>)['line-color'],
      '#FFFFFF',
    );
    expect(
      (layerById('roads-highway')['paint']! as Map<String, Object?>)['line-color'],
      '#FDE68A',
    );
  });

  test('tema gelap memakai latar gelap kontras tinggi', () {
    final styleMap = buildOfflineMapStyleMap(testPmtilesUri, Brightness.dark);
    final layers = (styleMap['layers']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final background = layers.firstWhere((layer) => layer['id'] == 'background');
    final paint = background['paint']! as Map<String, Object?>;

    expect(paint['background-color'], '#0B1120');
  });

  test('tidak ada layer panah arah pada style peta', () {
    for (final brightness in Brightness.values) {
      final styleMap = buildOfflineMapStyleMap(testPmtilesUri, brightness);
      final layers = (styleMap['layers']! as List<Object?>)
          .cast<Map<String, Object?>>();
      for (final layer in layers) {
        final id = (layer['id']! as String).toLowerCase();
        expect(id.contains('heading'), isFalse);
        expect(id.contains('arrow'), isFalse);
        expect(id.contains('chevron'), isFalse);
      }
    }
  });

  test('tidak ada ekspresi zoom bersarang di dalam case atau match', () {
    for (final brightness in Brightness.values) {
      final styleMap = buildOfflineMapStyleMap(testPmtilesUri, brightness);
      expect(findNestedZoomViolations(styleMap), isEmpty);
    }
  });
}
