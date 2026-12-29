// Geocoder hybrid: pencarian halte/stasiun SQLite offline dengan fallback online Photon lalu Nominatim.
// Seluruh permintaan online dibatasi bounding box Jabodetabek, User-Agent kustom, dan timeout.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/transit_models.dart';
import 'haversine.dart';

const String photonApiUrl = 'https://photon.komoot.io/api';
const String photonReverseApiUrl = 'https://photon.komoot.io/reverse';
const String nominatimApiUrl = 'https://nominatim.openstreetmap.org/search';
const String nominatimReverseApiUrl = 'https://nominatim.openstreetmap.org/reverse';
const Duration geocoderTimeout = Duration(milliseconds: 3000);
const Duration reverseGeocoderTimeout = Duration(milliseconds: 2500);
const double _dedupeDistanceMeters = 40.0;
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

final RegExp _nonAlnumPattern = RegExp(r'[^a-z0-9]+');
final RegExp _stopPrefixPattern = RegExp(r'^(stasiun|halte|terminal)\s+');

String _normalizeName(String raw) {
  final lower = raw.trim().toLowerCase();
  final stripped = lower.replaceFirst(_stopPrefixPattern, '');
  return stripped.replaceAll(_nonAlnumPattern, ' ').trim();
}

bool _isSamePlaceName(String a, String b) {
  final na = _normalizeName(a);
  final nb = _normalizeName(b);
  if (na.isEmpty || nb.isEmpty) {
    return false;
  }
  return na == nb || na.contains(nb) || nb.contains(na);
}

List<GeocodingResult> _dedupeOnlineAgainstOffline(
  List<GeocodingResult> offlineResults,
  List<GeocodingResult> onlineResults,
) {
  if (offlineResults.isEmpty || onlineResults.isEmpty) {
    return onlineResults;
  }
  final filtered = <GeocodingResult>[];
  for (final online in onlineResults) {
    var duplicate = false;
    for (final offline in offlineResults) {
      final distM = haversineDistanceMeters(
        offline.latitude,
        offline.longitude,
        online.latitude,
        online.longitude,
      );
      if (distM < _dedupeDistanceMeters &&
          _isSamePlaceName(offline.name, online.name)) {
        duplicate = true;
        break;
      }
    }
    if (!duplicate) {
      filtered.add(online);
    }
  }
  return filtered;
}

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
  int limit, {
  GeocodingSource source = GeocodingSource.photon,
  bool enforceBounds = true,
}) {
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
    if (!lon.isFinite || !lat.isFinite) {
      continue;
    }
    if (enforceBounds && !isPointInBounds(lat, lon, bounds)) {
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
              : '');
    if (name.isEmpty) {
      continue;
    }

    final osmType = props['osm_type'];
    final osmId = props['osm_id'];
    final osmKey = (osmType is String && osmId != null)
        ? '$osmType-$osmId'
        : '${lat.toStringAsFixed(5)}-${lon.toStringAsFixed(5)}-$i';

    results.add(
      GeocodingResult(
        id: '${source.name}:$osmKey',
        name: name,
        subtitle: _buildPhotonSubtitle(props),
        latitude: lat,
        longitude: lon,
        source: source,
      ),
    );
  }

  return results;
}

GeocodingResult? _parseSingleNominatimObject(
  Object? payload,
  double fallbackLat,
  double fallbackLon, {
  required GeocodingSource source,
}) {
  if (payload is! Map<String, Object?>) {
    return null;
  }
  final latStr = payload['lat'];
  final lonStr = payload['lon'];
  final lat = latStr is num
      ? latStr.toDouble()
      : (latStr is String ? double.tryParse(latStr) : fallbackLat);
  final lon = lonStr is num
      ? lonStr.toDouble()
      : (lonStr is String ? double.tryParse(lonStr) : fallbackLon);
  if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
    return null;
  }

  final displayNameRaw = payload['display_name'];
  final nameRaw = payload['name'];
  final displayName = displayNameRaw is String ? displayNameRaw.trim() : '';
  final segments = displayName
      .split(',')
      .map((String s) => s.trim())
      .where((String s) => s.isNotEmpty)
      .toList();
  final name = (nameRaw is String && nameRaw.trim().isNotEmpty)
      ? nameRaw.trim()
      : (segments.isNotEmpty ? segments.first : '');
  if (name.isEmpty) {
    return null;
  }

  var subtitle = segments.length > 1
      ? segments.skip(1).take(3).join(', ')
      : '';
  if (subtitle.isEmpty) {
    final addressRaw = payload['address'];
    if (addressRaw is Map<String, Object?>) {
      final parts = <String>[];
      for (final key in const <String>[
        'road',
        'suburb',
        'city_district',
        'city',
        'town',
        'county',
        'state',
      ]) {
        final value = addressRaw[key];
        if (value is String && value.trim().isNotEmpty) {
          parts.add(value.trim());
        }
      }
      subtitle = parts.take(3).join(', ');
    }
  }
  if (subtitle.isEmpty) {
    subtitle = 'Jabodetabek';
  }

  final osmType = payload['osm_type'];
  final osmId = payload['osm_id'];
  final osmKey = (osmType is String && osmId != null)
      ? '$osmType-$osmId'
      : '${lat.toStringAsFixed(5)}-${lon.toStringAsFixed(5)}';

  return GeocodingResult(
    id: 'osm:$osmKey',
    name: name,
    subtitle: subtitle,
    latitude: lat,
    longitude: lon,
    source: source,
  );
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
    final parsed = _parseSingleNominatimObject(
      item,
      lat,
      lon,
      source: GeocodingSource.nominatim,
    );
    if (parsed != null) {
      results.add(parsed);
    }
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
            'Accept-Language': 'id,en',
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

// Mencari halte/stasiun offline SQLite lebih dulu, lalu melengkapi hasil Photon atau fallback Nominatim.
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
  final offlineResults = mapStopsToGeocodingResults(offlineStops);
  final combined = <GeocodingResult>[...offlineResults];

  if (trimmed.length >= 3) {
    final onlineLimit = safeLimit < 5 ? safeLimit : 5;
    List<GeocodingResult> onlinePlaces;
    if (useNominatim) {
      onlinePlaces = await geocodeNominatim(
        trimmed,
        limit: onlineLimit,
        timeout: timeout,
        bounds: bounds,
        endpointUrl: endpointUrl ?? nominatimApiUrl,
        userAgent: userAgent,
        client: client,
      );
    } else {
      onlinePlaces = await geocodePhoton(
        trimmed,
        limit: onlineLimit,
        timeout: timeout,
        bounds: bounds,
        endpointUrl: endpointUrl ?? photonApiUrl,
        userAgent: userAgent,
        client: client,
      );
      if (onlinePlaces.isEmpty) {
        onlinePlaces = await geocodeNominatim(
          trimmed,
          limit: onlineLimit,
          timeout: timeout,
          bounds: bounds,
          userAgent: userAgent,
          client: client,
        );
      }
    }
    combined.addAll(_dedupeOnlineAgainstOffline(offlineResults, onlinePlaces));
  }

  return combined;
}

// Reverse geocoding hybrid: Photon -> Nominatim -> halte terdekat offline -> koordinat mentah.
// Tidak pernah melempar exception.
Future<GeocodingResult> reverseGeocodeWithOfflineFallback(
  double lat,
  double lon,
  TransitRepository repo, {
  Duration timeout = reverseGeocoderTimeout,
  String userAgent = geocoderUserAgent,
  http.Client? client,
}) async {
  final ownsClient = client == null;
  final activeClient = client ?? http.Client();
  try {
    // 1. Coba Photon reverse geocoder.
    try {
      final photonUri = Uri.parse(photonReverseApiUrl).replace(
        queryParameters: <String, String>{
          'lat': lat.toString(),
          'lon': lon.toString(),
          'limit': '1',
        },
      );
      final photonResponse = await activeClient
          .get(
            photonUri,
            headers: <String, String>{
              'Accept': 'application/json',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (photonResponse.statusCode == 200) {
        final decoded = jsonDecode(photonResponse.body) as Object?;
        final parsed = _parsePhotonPayload(
          decoded,
          jabodetabekBounds,
          1,
          source: GeocodingSource.reverseGeocode,
          enforceBounds: false,
        );
        if (parsed.isNotEmpty) {
          final hit = parsed.first;
          return GeocodingResult(
            id: hit.id,
            name: hit.name,
            subtitle: hit.subtitle,
            latitude: lat,
            longitude: lon,
            source: GeocodingSource.reverseGeocode,
          );
        }
      }
    } on Object {
      // Lanjutkan ke fallback Nominatim.
    }

    // 2. Fallback Nominatim reverse geocoder.
    try {
      final nominatimUri = Uri.parse(nominatimReverseApiUrl).replace(
        queryParameters: <String, String>{
          'lat': lat.toString(),
          'lon': lon.toString(),
          'format': 'jsonv2',
          'addressdetails': '1',
          'zoom': '18',
        },
      );
      final nominatimResponse = await activeClient
          .get(
            nominatimUri,
            headers: <String, String>{
              'Accept': 'application/json',
              'Accept-Language': 'id,en',
              'User-Agent': userAgent,
            },
          )
          .timeout(timeout);
      if (nominatimResponse.statusCode == 200) {
        final decoded = jsonDecode(nominatimResponse.body) as Object?;
        final parsed = _parseSingleNominatimObject(
          decoded,
          lat,
          lon,
          source: GeocodingSource.reverseGeocode,
        );
        if (parsed != null) {
          return GeocodingResult(
            id: parsed.id,
            name: parsed.name,
            subtitle: parsed.subtitle,
            latitude: lat,
            longitude: lon,
            source: GeocodingSource.reverseGeocode,
          );
        }
      }
    } on Object {
      // Lanjutkan ke fallback halte terdekat offline.
    }
  } finally {
    if (ownsClient) {
      activeClient.close();
    }
  }

  // 3. Fallback offline memakai halte/stasiun terdekat dari SQLite.
  try {
    final nearby = await repo.getNearbyStops(
      NearbyStopsQuery(
        latitude: lat,
        longitude: lon,
        radiusMeters: 1500.0,
        limit: 1,
      ),
    );
    if (nearby.isNotEmpty) {
      final nearest = nearby.first;
      final distM = nearest.distanceMeters.round();
      final modeLabel = _modeLabels[nearest.stop.primaryMode] ?? 'Halte';
      return GeocodingResult(
        id: 'rev-stop:${nearest.stop.id}',
        name: 'Dekat ${nearest.stop.name} (~$distM m)',
        subtitle: '$modeLabel terdekat',
        latitude: lat,
        longitude: lon,
        source: GeocodingSource.reverseGeocode,
        stopId: nearest.stop.id,
      );
    }
  } on Object {
    // Abaikan dan jatuh ke label koordinat mentah.
  }

  // 4. Fallback terakhir berupa koordinat mentah.
  final latLabel = lat.toStringAsFixed(4);
  final lonLabel = lon.toStringAsFixed(4);
  return GeocodingResult(
    id: 'rev-pin:$latLabel,$lonLabel',
    name: 'Pin Peta ($latLabel, $lonLabel)',
    subtitle: 'Koordinat pilihan',
    latitude: lat,
    longitude: lon,
    source: GeocodingSource.reverseGeocode,
  );
}
