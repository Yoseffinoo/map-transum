import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/feed/polyline.dart';
import 'package:transum_map/routing/haversine.dart';

void main() {
  group('polyline presisi 1e5 dan interpolasi koordinat', () {
    test('round-trip encode dan decode memiliki galat di bawah 2 meter', () {
      const original = <PolylinePoint>[
        PolylinePoint(lat: -6.17539, lon: 106.82715),
        PolylinePoint(lat: -6.19505, lon: 106.82301),
        PolylinePoint(lat: -6.22462, lon: 106.80876),
        PolylinePoint(lat: -6.28941, lon: 106.77492),
      ];

      final encoded = encodePolyline(original);
      expect(encoded.isNotEmpty, isTrue);

      final decoded = decodePolyline(encoded);
      expect(decoded.length, original.length);

      for (var i = 0; i < original.length; i += 1) {
        final errM = haversineDistanceMeters(
          original[i].lat,
          original[i].lon,
          decoded[i].lat,
          decoded[i].lon,
        );
        expect(errM, lessThan(2.0));
      }

      final lngLat = decodePolylineToLngLat(encoded);
      expect(lngLat.length, original.length);
      expect(lngLat.first[0], closeTo(106.82715, 0.0001));
      expect(lngLat.first[1], closeTo(-6.17539, 0.0001));
    });

    test('menangani string kosong, terpotong, dan satu titik tanpa crash', () {
      expect(decodePolyline(''), isEmpty);
      expect(interpolateEncodedPolyline('', 0.5), isNull);
      expect(() => decodePolyline('_p~iF~'), returnsNormally);

      final singleEncoded = encodePolyline(
        const <PolylinePoint>[PolylinePoint(lat: -6.2, lon: 106.8)],
      );
      final pos = interpolateEncodedPolyline(singleEncoded, 0.5);
      expect(pos, isNotNull);
      expect(pos!.latitude, closeTo(-6.2, 0.0001));
      expect(pos.longitude, closeTo(106.8, 0.0001));
      expect(pos.bearing, 0.0);
    });

    test('menginterpolasi posisi dan bearing secara presisi serta clamp rasio', () {
      final decoded = preparePolyline(
        encodePolyline(
          const <PolylinePoint>[
            PolylinePoint(lat: -6.2, lon: 106.8),
            PolylinePoint(lat: -6.2, lon: 106.82),
            PolylinePoint(lat: -6.2, lon: 106.84),
          ],
        ),
      );
      expect(decoded.totalDistM, greaterThan(4000.0));

      final start = interpolateAlongPolyline(decoded, -0.5);
      final mid = interpolateAlongPolyline(decoded, 0.5);
      final end = interpolateAlongPolyline(decoded, 1.8);

      expect(start?.ratio, 0.0);
      expect(start?.longitude, closeTo(106.8, 0.0001));
      expect(start?.bearing, inInclusiveRange(88.0, 92.0));

      expect(mid?.ratio, 0.5);
      expect(mid?.latitude, closeTo(-6.2, 0.0001));
      expect(mid?.longitude, closeTo(106.82, 0.0001));
      expect(mid?.bearing, inInclusiveRange(88.0, 92.0));

      expect(end?.ratio, 1.0);
      expect(end?.longitude, closeTo(106.84, 0.0001));

      expect(computeBearingDegrees(-6.2, 106.8, -6.19, 106.8), closeTo(0.0, 1.0));
      expect(computeBearingDegrees(-6.2, 106.8, -6.21, 106.8), closeTo(180.0, 1.0));
      expect(computeBearingDegrees(-6.2, 106.8, -6.2, 106.79), closeTo(270.0, 1.0));
    });
  });
}
