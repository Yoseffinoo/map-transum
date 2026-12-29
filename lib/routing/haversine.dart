// Utilitas geometri bumi (Haversine), estimasi jalan kaki, bounding box, dan bearing.

import 'dart:math' as math;

import '../models/transit_models.dart';

const double earthRadiusMeters = 6371000.0;
const double walkRouteFactor = 1.3;
const double defaultWalkSpeedMps = 1.2;
const double maxTransferWalkMeters = 500.0;
const int defaultTransferBufferSec = 30;
const int minTransferWalkSec = 60;

const double _degToRad = math.pi / 180.0;
const double _radToDeg = 180.0 / math.pi;

// Menghitung jarak lingkaran besar (Haversine) dalam meter antara dua koordinat.
double haversineDistanceMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  if (lat1 == lat2 && lon1 == lon2) {
    return 0.0;
  }

  final dLat = (lat2 - lat1) * _degToRad;
  final dLon = (lon2 - lon1) * _degToRad;
  final lat1Rad = lat1 * _degToRad;
  final lat2Rad = lat2 * _degToRad;

  final sinHalfLat = math.sin(dLat * 0.5);
  final sinHalfLon = math.sin(dLon * 0.5);
  final a =
      sinHalfLat * sinHalfLat +
      math.cos(lat1Rad) * math.cos(lat2Rad) * sinHalfLon * sinHalfLon;
  final clamped = a > 1.0 ? 1.0 : (a < 0.0 ? 0.0 : a);
  return 2.0 * earthRadiusMeters * math.asin(math.sqrt(clamped));
}

// Mengestimasi jarak jalan kaki nyata dengan faktor rute 1.3x terhadap garis lurus.
int estimateWalkDistanceMeters(
  double haversineMeters, {
  double routeFactor = walkRouteFactor,
}) {
  if (!haversineMeters.isFinite || haversineMeters <= 0.0) {
    return 0;
  }
  return (haversineMeters * routeFactor).round();
}

// Mengestimasi durasi jalan kaki dalam detik dari jarak Haversine.
int estimateWalkDurationSec(
  double haversineMeters, {
  double routeFactor = walkRouteFactor,
  double speedMps = defaultWalkSpeedMps,
  int transferBufferSec = 0,
  int minSec = 0,
}) {
  if (!haversineMeters.isFinite || haversineMeters <= 0.0 || speedMps <= 0.0) {
    return 0;
  }
  final walkDistM = estimateWalkDistanceMeters(
    haversineMeters,
    routeFactor: routeFactor,
  );
  final rawSec = (walkDistM / speedMps).ceil() + transferBufferSec;
  return rawSec < minSec ? minSec : rawSec;
}

// Menghitung bounding box kasar di sekitar titik pusat untuk memfilter query SQLite terindeks.
ViewportBounds computeBoundingBox(
  double latitude,
  double longitude,
  double radiusMeters,
) {
  final safeRadius = radiusMeters < 0.0 ? 0.0 : radiusMeters;
  final deltaLat = (safeRadius / earthRadiusMeters) * _radToDeg;
  final cosValue = math.cos(latitude * _degToRad);
  final cosLat = cosValue < 1e-6 ? 1e-6 : cosValue;
  final deltaLon = (safeRadius / (earthRadiusMeters * cosLat)) * _radToDeg;

  return ViewportBounds(
    west: math.max(-180.0, longitude - deltaLon),
    south: math.max(-90.0, latitude - deltaLat),
    east: math.min(180.0, longitude + deltaLon),
    north: math.min(90.0, latitude + deltaLat),
  );
}

// Menghitung sudut arah (0 sampai < 360 derajat searah jarum jam dari utara).
// Dipakai untuk rotasi kapsul kereta sejajar rel pada zoom out, bukan ikon panah arah.
double computeBearingDegrees(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  if (lat1 == lat2 && lon1 == lon2) {
    return 0.0;
  }

  final lat1Rad = lat1 * _degToRad;
  final lat2Rad = lat2 * _degToRad;
  final dLonRad = (lon2 - lon1) * _degToRad;

  final y = math.sin(dLonRad) * math.cos(lat2Rad);
  final x =
      math.cos(lat1Rad) * math.sin(lat2Rad) -
      math.sin(lat1Rad) * math.cos(lat2Rad) * math.cos(dLonRad);

  final bearing = math.atan2(y, x) * _radToDeg;
  return (bearing + 360.0) % 360.0;
}

// Memeriksa apakah titik koordinat berada di dalam batas viewport.
bool isPointInBounds(
  double latitude,
  double longitude,
  ViewportBounds bounds,
) {
  return bounds.contains(latitude, longitude);
}
