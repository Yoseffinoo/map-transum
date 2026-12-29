// Dekoder/enkoder Google Encoded Polyline presisi 1e5 serta interpolasi posisi dan bearing.
// Bearing dipakai untuk memutar kapsul kereta sejajar sumbu rel, bukan untuk ikon panah arah.

import 'dart:typed_data';

import '../routing/haversine.dart';

class PolylinePoint {
  const PolylinePoint({
    required this.lat,
    required this.lon,
  });

  final double lat;
  final double lon;
}

class DecodedPolyline {
  const DecodedPolyline({
    required this.points,
    required this.cumulativeDistM,
    required this.totalDistM,
  });

  final List<PolylinePoint> points;
  final Float64List cumulativeDistM;
  final double totalDistM;
}

class InterpolatedPosition {
  const InterpolatedPosition({
    required this.latitude,
    required this.longitude,
    required this.bearing,
    required this.ratio,
  });

  final double latitude;
  final double longitude;
  final double bearing;
  final double ratio;
}

const double _polylineScale = 1e5;

// Mendekode string Google Encoded Polyline presisi 5 menjadi daftar titik lat/lon.
List<PolylinePoint> decodePolyline(String encoded) {
  if (encoded.isEmpty) {
    return const <PolylinePoint>[];
  }

  final points = <PolylinePoint>[];
  var index = 0;
  final length = encoded.length;
  var lat = 0;
  var lon = 0;

  while (index < length) {
    var shift = 0;
    var result = 0;
    var completed = false;

    while (index < length) {
      final byte = encoded.codeUnitAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) {
      break;
    }
    final deltaLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lat += deltaLat;

    shift = 0;
    result = 0;
    completed = false;

    while (index < length) {
      final byte = encoded.codeUnitAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) {
      break;
    }
    final deltaLon = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lon += deltaLon;

    points.add(
      PolylinePoint(
        lat: lat / _polylineScale,
        lon: lon / _polylineScale,
      ),
    );
  }

  return points;
}

String _encodeSignedNumber(int value) {
  var shifted = value < 0 ? ~(value << 1) : (value << 1);
  final buffer = StringBuffer();
  while (shifted >= 0x20) {
    buffer.writeCharCode((0x20 | (shifted & 0x1f)) + 63);
    shifted = shifted >> 5;
  }
  buffer.writeCharCode(shifted + 63);
  return buffer.toString();
}

// Mengodekan daftar titik ke format Google Encoded Polyline presisi 5.
String encodePolyline(List<PolylinePoint> points) {
  if (points.isEmpty) {
    return '';
  }

  var prevLat = 0;
  var prevLon = 0;
  final buffer = StringBuffer();

  for (var i = 0; i < points.length; i += 1) {
    final point = points[i];
    final latInt = (point.lat * _polylineScale).round();
    final lonInt = (point.lon * _polylineScale).round();
    buffer.write(_encodeSignedNumber(latInt - prevLat));
    buffer.write(_encodeSignedNumber(lonInt - prevLon));
    prevLat = latInt;
    prevLon = lonInt;
  }

  return buffer.toString();
}

// Mengonversi Google Encoded Polyline menjadi daftar pasangan GeoJSON [lon, lat].
List<List<double>> decodePolylineToLngLat(String encoded) {
  final points = decodePolyline(encoded);
  return List<List<double>>.generate(
    points.length,
    (int i) => <double>[points[i].lon, points[i].lat],
    growable: false,
  );
}

// Praperhitungan jarak kumulatif agar interpolasi berulang berjalan O(log N) tanpa alokasi baru.
DecodedPolyline preparePolyline(String encoded) {
  final points = decodePolyline(encoded);
  final count = points.length;
  final cumulativeDistM = Float64List(count);

  var total = 0.0;
  for (var i = 1; i < count; i += 1) {
    final prev = points[i - 1];
    final curr = points[i];
    total += haversineDistanceMeters(prev.lat, prev.lon, curr.lat, curr.lon);
    cumulativeDistM[i] = total;
  }

  return DecodedPolyline(
    points: points,
    cumulativeDistM: cumulativeDistM,
    totalDistM: total,
  );
}

// Menginterpolasi posisi dan bearing sepanjang polyline terpraproses pada rasio 0.0..1.0.
InterpolatedPosition? interpolateAlongPolyline(
  DecodedPolyline decoded,
  double ratio,
) {
  final points = decoded.points;
  final cumulativeDistM = decoded.cumulativeDistM;
  final totalDistM = decoded.totalDistM;
  final count = points.length;
  if (count == 0) {
    return null;
  }

  final first = points[0];
  final clampedRatio = ratio.isFinite
      ? (ratio < 0.0 ? 0.0 : (ratio > 1.0 ? 1.0 : ratio))
      : 0.0;

  if (count == 1 || totalDistM <= 0.0) {
    return InterpolatedPosition(
      latitude: first.lat,
      longitude: first.lon,
      bearing: 0.0,
      ratio: clampedRatio,
    );
  }

  if (clampedRatio == 0.0) {
    final second = points[1];
    return InterpolatedPosition(
      latitude: first.lat,
      longitude: first.lon,
      bearing: computeBearingDegrees(first.lat, first.lon, second.lat, second.lon),
      ratio: 0.0,
    );
  }

  if (clampedRatio == 1.0) {
    final last = points[count - 1];
    final prev = points[count - 2];
    return InterpolatedPosition(
      latitude: last.lat,
      longitude: last.lon,
      bearing: computeBearingDegrees(prev.lat, prev.lon, last.lat, last.lon),
      ratio: 1.0,
    );
  }

  final targetDist = clampedRatio * totalDistM;

  // Binary search segmen i dengan cumulativeDistM[i] <= targetDist <= cumulativeDistM[i + 1].
  var lo = 0;
  var hi = count - 2;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (cumulativeDistM[mid] <= targetDist) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }

  final p0 = points[lo];
  final p1 = points[lo + 1];
  final d0 = cumulativeDistM[lo];
  final d1 = cumulativeDistM[lo + 1];
  final segLen = d1 - d0;
  final segFraction = segLen > 0.0 ? (targetDist - d0) / segLen : 0.0;

  return InterpolatedPosition(
    latitude: p0.lat + (p1.lat - p0.lat) * segFraction,
    longitude: p0.lon + (p1.lon - p0.lon) * segFraction,
    bearing: computeBearingDegrees(p0.lat, p0.lon, p1.lat, p1.lon),
    ratio: clampedRatio,
  );
}

// Helper praktis untuk menginterpolasi string encoded polyline secara langsung.
InterpolatedPosition? interpolateEncodedPolyline(String encoded, double ratio) {
  return interpolateAlongPolyline(preparePolyline(encoded), ratio);
}
