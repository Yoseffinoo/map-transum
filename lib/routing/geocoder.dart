// Geocoder hybrid: pencarian halte/stasiun SQLite offline dengan fallback online Photon atau Nominatim.
// Selalu dibatasi bounding box Jabodetabek, User-Agent kustom, dan timeout agar tidak menggantung UI.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/transit_models.dart';
import 'haversine.dart';

const String photonApiUrl = 'https://photon.komoot.io/api';
const String nominatimApiUrl = 'https://nominatim.openstreetmap.org/search';
const Duration geocoderTimeout = Duration(milliseconds: 3500);
const String geocoderUserAgent =
    'TransumMap/1.0.0 (Android personal offline transit app)';

const ViewportBounds jabodetabekBounds = ViewportBounds(
  west: 106.2,
  south: -6.66,
  east: 107.23,
  north: -5.98,
);

const double _jabodetabekBiasLat = -6.1754;
const double _jabodetabekBiasLon = 106.8272;

const Map<TransitMode, String> _modeLabels = <TransitMode, String>{
  TransitMode.tjBrt: 'Halte TJ BRT',
  TransitMode.tjNonBrt: 'Halte TJ Non-BRT',
  TransitMode.mikrotrans: 'Halte Mikrotrans',
  TransitMode.krl: 'Stasiun KRL',
  TransitMode.mrt: 'Stasiun MRT',
  TransitMode.lrtJkt: 'Stasiun LRT Jakarta',
  TransitMode.lrtJbk: 'Stasiun LRT Jabodebek',
};

String _buildPhotonSubtitle(Map<String, Object?> props) {
  final parts = <String>[];
  final street = props['street'];
  final housenumber = props['housenumber'];
  if (street is String && street.isNotEmpty) {
    if (housenumber is String && housenumber.isNotEmpty) {
      parts.add('$street $housenumber');
    } else {
      parts.add(street);
    }
  }
  final district = props['district'];
  final locality = props['locality'];
  if (district is String && district.isNotEmpty) {
    parts.add(district);
  } else if (locality is String && locality.isNotEmpty) {
    parts.add(locality);
  }
  final city = props['city'];
  final county = props['county'];
  final state = props['state'];
  if (city is String && city.isNotEmpty) {
    parts.add(city);
  } else if (county is String && county.isNotEmpty) {
    parts.add(county);
  } else if (state is String && state.isNotEmpty) {
    parts.add(state);
  }
  return parts.isEmpty ? 'Jabodetabek' : parts.join(', ');
}

List<GeocodingResult> _parsePhotonPayload(
  Object? payload,
  ViewportBounds bounds,
  int limit,
) {
  if (payload is! Map<String, Object?>) {
    return const <GeocodingResult>[];
  }
  final features = payload['features'];
  if (features is! List<Object?>) {
    return const <GeocodingResult>[];
  }

  final results = <GeocodingResult>[];
  for (var i = 0; i < features.length && results.length < limit; i += 1) {
    final feature = features[i];
    if (feature is! Map<String, Object?>) {
      continue;
    }
    final geometry = feature['geometry'];
    if (geometry is! Map<String, Object?>) {
      continue;
    }
    final coords = geometry['coordinates'];
    if (coords is! List<Object?> || coords.length < 2) {
      continue;
    }
    final lonRaw = coords[0];
    final latRaw = coords[1];
    if (lonRaw is! num || latRaw is! num) {
      continue;
    }
    final lon = lonRaw.toDouble();
    final lat = latRaw.toDouble();
    if (!lon.isFinite || !lat.isFinite || !isPointInBounds(lat, lon, bounds)) {
      continue;
    }

    final propsRaw = feature['properties'];
    final props = propsRaw is Map<String, Object?>
        ? propsRaw
        : const <String, Object?>{};
    final nameRaw = props['name'];
    final streetRaw = props['street'];
    final name = (nameRaw is String && nameRaw.trim().isNotEmpty)
        ? nameRaw.trim()
        : ((streetRaw is String && streetRaw.trim().isNotEmpty)
              ? streetRaw.trim()
              : 'Lokasi Jabodetabek');

    final osmType = props['osm_type'];
    final osmId = props['osm_id'];
    final osmKey = (osmType is String && osmId != null)
        ? '$osmType-$osmId'
        : '${lat.toStringAsFixed(5)}-${lon.toStringAsFixed(5)}-$i';

    results.add(
      GeocodingResult(
        id: 'photon:$osmKey',
        name: name,
        subtitle: _buildPhotonSubtitle(props),
        latitude: lat,
        longitude: lon,
        source: GeocodingSource.photon,
      ),
    );
  }

  return results;
}

List<GeocodingResult> _parseNominatimPayload(
  Object? payload,
  ViewportBounds bounds,
  int limit,
) {
  if (payload is! List<Object?>) {
    return const <GeocodingResult>[];
  }

  final results = <GeocodingResult>[];
  for (var i = 0; i < payload.length && results.length < limit; i += 1) {
    final item = payload[i];
    if (item is! Map<String, Object?>) {
      continue;
    }
    final latStr = item['lat'];
    final lonStr = item['lon'];
    final lat = latStr is num
        ? latStr.toDouble()
        : (latStr is String ? double.tryParse(latStr) : null);
    final lon = lonStr is num
        ? lonStr.toDouble()
        : (lonStr is String ? double.tryParse(lonStr) : null);
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
      continue;
    }
    if (!isPointInBounds(lat, lon, bounds)) {
      continue;
    }

    final displayNameRaw = item['display_name'];
    final nameRaw = item['name'];
    final displayName = displayNameRaw is String ? displayNameRaw.trim() : '';
    final segments = displayName
        .split(',')
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty)
        .toList();
    final name = (nameRaw is String && nameRaw.trim().isNotEmpty)
        ? nameRaw.trim()
        : (segments.isNotEmpty ? segments.first : 'Lokasi Jabodetabek');
    final subtitle = segments.length > 1
        ? segments.skip(1).take(3).join(', ')
        : 'Jabodetabek';

    final osmType = item['osm_type'];
    final osmId = item['osm_id'];
    final osmKey = (osmType is String && osmId != null)
        ? '$osmType-$osmId'
        : '${lat.toStringAsFixed(5)}-${lon.toStringAsFixed(5)}-$i';

    results.add(
      GeocodingResult(
        id: 'osm:$osmKey',
        name: name,
        subtitle: subtitle,
        latitude: lat,
        longitude: lon,
        source: GeocodingSource.photon,
      ),
    );
  }

  return results;
}

// Pencarian alamat online menggunakan Nominatim OSM dibatasi ketat ke bbox Jabodetabek.
// Selalu mengembalikan list kosong tanpa melempar exception saat offline atau timeout.
Future<List<GeocodingResult>> geocodeNominatim(
  String query, {
  int limit = 6,
  Duration timeout = geocoderTimeout,
  ViewportBounds bounds = jabodetabekBounds,
  String endpointUrl = nominatimApiUrl,
  String userAgent = geocoderUserAgent,
  http.Client? client,
}) async {
  final trimmed = query.trim();
  if (trimmed.length < 2) {
    return const <GeocodingResult>[];
  }

  final safeLimit = limit.clamp(1, 20);
  final uri = Uri.parse(endpointUrl).replace(
    queryParameters: <String, String>{
      'q': trimmed,
      'format': 'jsonv2',
      'limit': safeLimit.toString(),
      'viewbox':
          '${bounds.west},${bounds.north},${bounds.east},${bounds.south}',
      'bounded': '1',
      'countrycodes': 'id',
    },
  );

  final ownsClient = client == null;
  final activeClient = client ?? http.Client();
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
      return const <GeocodingResult>[];
    }
    final decoded = jsonDecode(response.body) as Object?;
    return _parseNominatimPayload(decoded, bounds, safeLimit);
  } on Object {
    // Offline, timeout, atau format rusak harus jatuh balik mulus tanpa crash.
    return const <GeocodingResult>[];
  } finally {
    if (ownsClient) {
      activeClient.close();
    }
  }
}

// Pencarian alamat online menggunakan Photon OSM dibatasi ke bbox Jabodetabek.
// Selalu mengembalikan list kosong tanpa melempar exception saat offline atau timeout.
Future<List<GeocodingResult>> geocodePhoton(
  String query, {
  int limit = 6,
  Duration timeout = geocoderTimeout,
  ViewportBounds bounds = jabodetabekBounds,
  String endpointUrl = photonApiUrl,
  String userAgent = geocoderUserAgent,
  http.Client? client,
}) async {
  final trimmed = query.trim();
  if (trimmed.length < 2) {
    return const <GeocodingResult>[];
  }

  final safeLimit = limit.clamp(1, 20);
  final uri = Uri.parse(endpointUrl).replace(
    queryParameters: <String, String>{
      'q': trimmed,
      'limit': safeLimit.toString(),
      'lat': _jabodetabekBiasLat.toString(),
      'lon': _jabodetabekBiasLon.toString(),
      'bbox': '${bounds.west},${bounds.south},${bounds.east},${bounds.north}',
    },
  );

  final ownsClient = client == null;
  final activeClient = client ?? http.Client();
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
      return const <GeocodingResult>[];
    }
    final decoded = jsonDecode(response.body) as Object?;
    return _parsePhotonPayload(decoded, bounds, safeLimit);
  } on Object {
    // Offline, timeout, atau kegagalan jaringan harus jatuh balik mulus tanpa error.
    return const <GeocodingResult>[];
  } finally {
    if (ownsClient) {
      activeClient.close();
    }
  }
}

// Mengonversi hasil halte SQLite menjadi daftar GeocodingResult siap pakai di UI pencarian.
List<GeocodingResult> mapStopsToGeocodingResults(List<StopRecord> stops) {
  final results = <GeocodingResult>[];
  for (var i = 0; i < stops.length; i += 1) {
    final stop = stops[i];
    final modeLabel = _modeLabels[stop.primaryMode] ?? 'Halte';
    final subtitle = stop.isPassThroughOnly
        ? '$modeLabel (Hanya melintas)'
        : modeLabel;
    results.add(
      GeocodingResult(
        id: 'stop:${stop.id}',
        name: stop.name,
        subtitle: subtitle,
        latitude: stop.lat,
        longitude: stop.lon,
        source: GeocodingSource.offlineStop,
        stopId: stop.id,
      ),
    );
  }
  return results;
}

// Mencari halte/stasiun offline SQLite lalu melengkapi hasil online saat tersedia.
// Bila useNominatim=true, fallback memakai Nominatim; default memakai Photon OSM.
Future<List<GeocodingResult>> searchPlacesWithOfflineFallback(
  String query,
  TransitRepository repo, {
  int limit = 10,
  Duration timeout = geocoderTimeout,
  ViewportBounds bounds = jabodetabekBounds,
  bool useNominatim = false,
  String? endpointUrl,
  String userAgent = geocoderUserAgent,
  http.Client? client,
}) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) {
    return const <GeocodingResult>[];
  }

  final safeLimit = limit.clamp(1, 25);
  final offlineStops = await repo.searchStops(trimmed, limit: safeLimit);
  final combined = <GeocodingResult>[...mapStopsToGeocodingResults(offlineStops)];

  if (trimmed.length >= 3) {
    final onlineLimit = safeLimit < 5 ? safeLimit : 5;
    final onlinePlaces = useNominatim
        ? await geocodeNominatim(
            trimmed,
            limit: onlineLimit,
            timeout: timeout,
            bounds: bounds,
            endpointUrl: endpointUrl ?? nominatimApiUrl,
            userAgent: userAgent,
            client: client,
          )
        : await geocodePhoton(
            trimmed,
            limit: onlineLimit,
            timeout: timeout,
            bounds: bounds,
            endpointUrl: endpointUrl ?? photonApiUrl,
            userAgent: userAgent,
            client: client,
          );
    combined.addAll(onlinePlaces);
  }

  return combined;
}
