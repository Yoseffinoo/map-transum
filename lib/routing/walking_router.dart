// Pengambil geometri rute jalan kaki berbasis FOSSGIS OSRM v5 foot dengan fallback offline.
// Mengembalikan null tanpa exception bila offline, timeout, atau hasil tidak masuk akal.

import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../models/transit_models.dart';
import 'haversine.dart';

const String osrmFootBaseUrl = 'https://routing.openstreetmap.de/routed-foot/route/v1/walking';
const String osrmUserAgent =
    'TransumMap/1.0.0 (Android personal offline transit app)';
const Duration osrmWalkingTimeout = Duration(milliseconds: 2800);
const Duration osrmRequestSpacing = Duration(milliseconds: 1100);
const double _minOsrmDistanceMeters = 35.0;
const int _maxCacheEntries = 128;
const int _maxWalkingLegsPerItinerary = 4;

class WalkingRouteGeometry {
  const WalkingRouteGeometry({
    required this.coordinates,
    required this.distanceMeters,
    required this.durationSec,
  });

  // Format koordinat GeoJSON: [[lon, lat], ...].
  final List<List<double>> coordinates;
  final double distanceMeters;
  final int durationSec;
}

abstract interface class WalkingRouteProvider {
  Future<WalkingRouteGeometry?> fetchWalkingRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  });
}

class OsrmWalkingRouter implements WalkingRouteProvider {
  OsrmWalkingRouter({
    this._httpClient,
    this.endpointBaseUrl = osrmFootBaseUrl,
    this.timeout = osrmWalkingTimeout,
    this.userAgent = osrmUserAgent,
    this.maxCacheEntries = _maxCacheEntries,
  });

  final http.Client? _httpClient;
  http.Client? _ownedClient;
  final String endpointBaseUrl;
  final Duration timeout;
  final String userAgent;
  final int maxCacheEntries;

  // Map Dart standar mempertahankan urutan penyisipan sehingga keys.first adalah entri tertua.
  final Map<String, WalkingRouteGeometry> _cache =
      <String, WalkingRouteGeometry>{};
  bool _lastCallUsedNetwork = false;

  bool get lastCallUsedNetwork => _lastCallUsedNetwork;

  String _cacheKey(
    double fromLat,
    double fromLon,
    double toLat,
    double toLon,
  ) {
    return '${fromLat.toStringAsFixed(4)},${fromLon.toStringAsFixed(4)}>'
        '${toLat.toStringAsFixed(4)},${toLon.toStringAsFixed(4)}';
  }

  void _putCache(String key, WalkingRouteGeometry value) {
    if (maxCacheEntries <= 0) {
      return;
    }
    if (_cache.containsKey(key)) {
      _cache.remove(key);
    } else if (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  WalkingRouteGeometry? _parseOsrmResponse(
    Object? payload,
    double haversineMeters,
  ) {
    if (payload is! Map<String, Object?>) {
      return null;
    }
    if (payload['code'] != 'Ok') {
      return null;
    }
    final routes = payload['routes'];
    if (routes is! List<Object?> || routes.isEmpty) {
      return null;
    }
    final firstRoute = routes.first;
    if (firstRoute is! Map<String, Object?>) {
      return null;
    }

    final distanceRaw = firstRoute['distance'];
    final durationRaw = firstRoute['duration'];
    if (distanceRaw is! num || durationRaw is! num) {
      return null;
    }
    final distanceMeters = distanceRaw.toDouble();
    final durationDouble = durationRaw.toDouble();
    if (!distanceMeters.isFinite ||
        !durationDouble.isFinite ||
        distanceMeters < 0.0 ||
        durationDouble < 0.0) {
      return null;
    }

    final maxPlausibleDistance = math.max(400.0, haversineMeters * 4.0);
    if (distanceMeters > maxPlausibleDistance) {
      return null;
    }

    final geometry = firstRoute['geometry'];
    if (geometry is! Map<String, Object?>) {
      return null;
    }
    final rawCoords = geometry['coordinates'];
    if (rawCoords is! List<Object?> || rawCoords.length < 2) {
      return null;
    }

    final coords = <List<double>>[];
    for (final entry in rawCoords) {
      if (entry is! List<Object?> || entry.length < 2) {
        return null;
      }
      final lonRaw = entry[0];
      final latRaw = entry[1];
      if (lonRaw is! num || latRaw is! num) {
        return null;
      }
      final lon = lonRaw.toDouble();
      final lat = latRaw.toDouble();
      if (!lon.isFinite || !lat.isFinite) {
        return null;
      }
      coords.add(<double>[lon, lat]);
    }
    if (coords.length < 2) {
      return null;
    }

    return WalkingRouteGeometry(
      coordinates: coords,
      distanceMeters: distanceMeters,
      durationSec: durationDouble.round(),
    );
  }

  @override
  Future<WalkingRouteGeometry?> fetchWalkingRoute({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
  }) async {
    _lastCallUsedNetwork = false;
    final straightMeters = haversineDistanceMeters(
      fromLat,
      fromLon,
      toLat,
      toLon,
    );
    if (!straightMeters.isFinite || straightMeters < _minOsrmDistanceMeters) {
      return null;
    }

    final key = _cacheKey(fromLat, fromLon, toLat, toLon);
    final cached = _cache[key];
    if (cached != null) {
      return cached;
    }

    _lastCallUsedNetwork = true;
    final cleanBase = endpointBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse(
      '$cleanBase/$fromLon,$fromLat;$toLon,$toLat?overview=full&geometries=geojson',
    );

    final activeClient = _httpClient ?? (_ownedClient ??= http.Client());
    try {
      final response = await activeClient
          .get(
            uri,
            headers: <String, String>{
              'Accept': 'application/json',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        return null;
      }
      final decoded = jsonDecode(response.body) as Object?;
      final parsed = _parseOsrmResponse(decoded, straightMeters);
      if (parsed != null) {
        _putCache(key, parsed);
      }
      return parsed;
    } on Object {
      return null;
    }
  }

  void clearCache() {
    _cache.clear();
  }

  void dispose() {
    _ownedClient?.close();
    _ownedClient = null;
    _cache.clear();
  }
}

// Memperkaya maksimal 4 WalkLeg pada itinerary dengan geometri jalan kaki OSRM secara berurutan.
// Memberi jeda antar request network aktual (bukan cache hit) agar ramah batas FOSSGIS 1 req/s.
Future<Itinerary> enrichItineraryWalkingLegs(
  Itinerary itinerary, {
  WalkingRouteProvider? provider,
  Duration requestSpacing = osrmRequestSpacing,
  Future<void> Function(Duration duration)? delayFn,
}) async {
  final ownedRouter = provider == null ? OsrmWalkingRouter() : null;
  final activeProvider = provider ?? ownedRouter!;
  final wait = delayFn ?? Future<void>.delayed;
  final updatedLegs = List<ItineraryLeg>.from(itinerary.legs);

  var enrichedCount = 0;
  var networkCallsMade = 0;
  var deltaWalkDurationSec = 0;
  var anyChanged = false;

  try {
    for (var i = 0; i < updatedLegs.length; i += 1) {
      final leg = updatedLegs[i];
      if (leg is! WalkLeg) {
        continue;
      }
      if (enrichedCount >= _maxWalkingLegsPerItinerary) {
        break;
      }
      if (networkCallsMade > 0 &&
          activeProvider is OsrmWalkingRouter &&
          requestSpacing > Duration.zero) {
        await wait(requestSpacing);
      }

      final geometry = await activeProvider.fetchWalkingRoute(
        fromLat: leg.fromLat,
        fromLon: leg.fromLon,
        toLat: leg.toLat,
        toLon: leg.toLon,
      );
      enrichedCount += 1;
      if (activeProvider is OsrmWalkingRouter &&
          activeProvider.lastCallUsedNetwork) {
        networkCallsMade += 1;
      }

      if (geometry != null) {
        final newWalkLeg = leg.copyWith(
          walkingCoordinates: geometry.coordinates,
          distanceMeters: geometry.distanceMeters,
          durationSec: geometry.durationSec,
        );
        deltaWalkDurationSec += geometry.durationSec - leg.durationSec;
        updatedLegs[i] = newWalkLeg;
        anyChanged = true;
      }
    }
  } finally {
    ownedRouter?.dispose();
  }

  if (!anyChanged) {
    return itinerary;
  }

  var totalWalkMeters = 0.0;
  for (final leg in updatedLegs) {
    if (leg is WalkLeg) {
      totalWalkMeters += leg.distanceMeters;
    }
  }

  return itinerary.copyWith(
    legs: updatedLegs,
    totalWalkMeters: totalWalkMeters,
    totalDurationSec: math.max(
      0,
      itinerary.totalDurationSec + deltaWalkDurationSec,
    ),
    arrivalSec: itinerary.arrivalSec + deltaWalkDurationSec,
  );
}
