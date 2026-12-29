// Implementasi TransitRepository di atas sqflite read-only untuk skema 10 tabel Jabodetabek.
// Seluruh query memanfaatkan indeks SQLite tanpa N+1 query.

import 'dart:convert';
import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../feed/polyline.dart';
import '../feed/schedule_estimator.dart';
import '../models/transit_models.dart';
import '../routing/haversine.dart';
import 'asset_bootstrap.dart';

const int _defaultNearbyLimit = 10;
const int _defaultDepartureLimit = 15;
const int _defaultDepartureWindowSec = 7200;
const int _defaultSearchLimit = 25;
const int _defaultStopsInBoundsLimit = 600;
// Beberapa koridor TransJakarta/Transjabodetabek punya durasi trip hingga ~6.9 jam (24.763 detik).
const int _frequencyTailBufferSec = 25200;
const int _sqliteInChunkSize = 450;

const List<String> _defaultAttributions = <String>[
  'Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.',
  'Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan kontributor OpenStreetMap, ODbL 1.0.',
  'Font label peta offline: Noto Sans, lisensi SIL OFL 1.1.',
];

// Abstraksi eksekutor SQLite agar repository bisa diuji dengan fake executor tanpa Android asli.
abstract interface class SqliteExecutor {
  Future<List<Map<String, Object?>>> queryAll(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]);

  Future<void> close();
}

class _SqfliteExecutor implements SqliteExecutor {
  _SqfliteExecutor(this._db);

  final Database _db;

  @override
  Future<List<Map<String, Object?>>> queryAll(
    String sql, [
    List<Object?> arguments = const <Object?>[],
  ]) {
    return _db.rawQuery(sql, arguments);
  }

  @override
  Future<void> close() {
    return _db.close();
  }
}

class _ShapeRouteMeta {
  const _ShapeRouteMeta({
    required this.routeId,
    required this.shortName,
    required this.color,
  });

  final int routeId;
  final String shortName;
  final String color;
}

class _DepartureCandidate {
  const _DepartureCandidate({
    required this.waitSec,
    required this.departure,
  });

  final int waitSec;
  final StopDeparture departure;
}

class _ActiveTripHeader {
  const _ActiveTripHeader({
    required this.tripId,
    required this.routeId,
    required this.routeGtfsId,
    required this.routeShortName,
    required this.routeLongName,
    required this.routeColor,
    required this.mode,
    required this.baseFareIdr,
    required this.headsign,
    required this.shapeId,
    required this.encodedPolyline,
    required this.totalDistM,
    required this.startSec,
    required this.endSec,
    required this.isFrequencyBased,
    required this.serviceDayOffset,
  });

  final int tripId;
  final int routeId;
  final String routeGtfsId;
  final String routeShortName;
  final String routeLongName;
  final String routeColor;
  final TransitMode mode;
  final int baseFareIdr;
  final String headsign;
  final int shapeId;
  final String encodedPolyline;
  final double totalDistM;
  final int startSec;
  final int endSec;
  final bool isFrequencyBased;
  final int serviceDayOffset;
}

class _StopCandidate {
  const _StopCandidate({
    required this.stop,
    required this.distanceMeters,
  });

  final StopRecord stop;
  final double distanceMeters;
}

class _FilteredNearbyStop {
  const _FilteredNearbyStop({
    required this.stop,
    required this.distanceMeters,
    required this.routes,
  });

  final StopRecord stop;
  final double distanceMeters;
  final List<RouteRecord> routes;
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? fallback;
  }
  return fallback;
}

int? _asIntOrNull(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

double _asDouble(Object? value, [double fallback = 0.0]) {
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value) ?? fallback;
  }
  return fallback;
}

String _asString(Object? value, [String fallback = '']) {
  if (value is String) {
    return value;
  }
  return fallback;
}

String? _asStringOrNull(Object? value) {
  if (value is String) {
    return value;
  }
  return null;
}

TransitMode _asTransitMode(Object? raw) {
  if (raw is String) {
    return TransitMode.tryParseDbValue(raw) ?? TransitMode.tjNonBrt;
  }
  return TransitMode.tjNonBrt;
}

String _placeholders(int count) {
  return List<String>.filled(count, '?').join(',');
}

String _escapeLikePattern(String raw) {
  return raw
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}

List<List<int>> _chunkIds(List<int> values, int chunkSize) {
  final chunks = <List<int>>[];
  for (var i = 0; i < values.length; i += chunkSize) {
    final end = math.min(i + chunkSize, values.length);
    chunks.add(values.sublist(i, end));
  }
  return chunks;
}

RouteRecord _mapRouteRow(Map<String, Object?> row) {
  return RouteRecord(
    id: _asInt(row['id']),
    gtfsId: _asString(row['gtfs_id']),
    agencyId: _asInt(row['agency_id']),
    mode: _asTransitMode(row['mode']),
    shortName: _asString(row['short_name']),
    longName: _asString(row['long_name']),
    color: _asString(row['color'], '#00529B'),
    textColor: _asString(row['text_color'], '#FFFFFF'),
    baseFareIdr: _asInt(row['base_fare_idr']),
    minZoom: _asInt(row['min_zoom'], 12),
  );
}

StopRecord _mapStopRow(Map<String, Object?> row) {
  return StopRecord(
    id: _asInt(row['id']),
    gtfsId: _asString(row['gtfs_id']),
    name: _asString(row['name']),
    lat: _asDouble(row['lat']),
    lon: _asDouble(row['lon']),
    locationType: _asInt(row['location_type']),
    parentStationId: _asIntOrNull(row['parent_station_id']),
    primaryMode: _asTransitMode(row['primary_mode']),
    isBoarding: _asInt(row['is_boarding']) == 1,
    isPassThroughOnly: _asInt(row['is_pass_through_only']) == 1,
    minZoom: _asInt(row['min_zoom'], 12),
  );
}

ShapeRecord _mapShapeRow(Map<String, Object?> row, [_ShapeRouteMeta? meta]) {
  return ShapeRecord(
    id: _asInt(row['id']),
    gtfsId: _asString(row['gtfs_id']),
    mode: _asTransitMode(row['mode']),
    encodedPolyline: _asString(row['encoded_polyline']),
    totalDistM: _asDouble(row['total_dist_m']),
    minLat: _asDouble(row['min_lat']),
    maxLat: _asDouble(row['max_lat']),
    minLon: _asDouble(row['min_lon']),
    maxLon: _asDouble(row['max_lon']),
    minZoom: _asInt(row['min_zoom'], 12),
    routeId: meta?.routeId,
    routeShortName: meta?.shortName,
    routeColor: meta?.color,
  );
}

TripRecord _mapTripRow(Map<String, Object?> row) {
  return TripRecord(
    id: _asInt(row['id']),
    gtfsId: _asString(row['gtfs_id']),
    routeId: _asInt(row['route_id']),
    serviceId: _asInt(row['service_id']),
    shapeId: _asIntOrNull(row['shape_id']),
    headsign: _asString(row['headsign']),
    directionId: _asInt(row['direction_id']),
    startSec: _asInt(row['start_sec']),
    endSec: _asInt(row['end_sec']),
    isFrequencyBased: _asInt(row['is_frequency_based']) == 1,
  );
}

StopTimeRecord _mapStopTimeRow(Map<String, Object?> row) {
  return StopTimeRecord(
    tripId: _asInt(row['trip_id']),
    stopSequence: _asInt(row['stop_sequence']),
    stopId: _asInt(row['stop_id']),
    arrivalSec: _asInt(row['arrival_sec']),
    departureSec: _asInt(row['departure_sec']),
    pickupType: _asInt(row['pickup_type']),
    dropOffType: _asInt(row['drop_off_type']),
    shapeDistRatio: _asDouble(row['shape_dist_ratio']),
    timepoint: _asInt(row['timepoint'], 1),
  );
}

FrequencyRecord _mapFrequencyRow(Map<String, Object?> row) {
  return FrequencyRecord(
    id: _asInt(row['id']),
    tripId: _asInt(row['trip_id']),
    startSec: _asInt(row['start_sec']),
    endSec: _asInt(row['end_sec']),
    headwaySec: _asInt(row['headway_sec']),
    exactTimes: _asInt(row['exact_times']),
  );
}

TransferRecord _mapTransferRow(Map<String, Object?> row) {
  final src = _asString(row['source']);
  return TransferRecord(
    fromStopId: _asInt(row['from_stop_id']),
    toStopId: _asInt(row['to_stop_id']),
    walkDistM: _asInt(row['walk_dist_m']),
    walkSec: _asInt(row['walk_sec']),
    source: src == 'gtfs' ? TransferSource.gtfs : TransferSource.spatial,
  );
}

List<String> _parseJsonStringList(String? raw) {
  if (raw == null || raw.isEmpty) {
    return const <String>[];
  }
  try {
    final decoded = jsonDecode(raw) as Object?;
    if (decoded is! List<Object?>) {
      return const <String>[];
    }
    return decoded.whereType<String>().toList();
  } on Object {
    return const <String>[];
  }
}

class SqliteTransitRepository implements TransitRepository {
  SqliteTransitRepository(this._db);

  final SqliteExecutor _db;
  final Map<int, DecodedPolyline> _polylineCache = <int, DecodedPolyline>{};
  Map<String, String>? _cachedMeta;
  Map<int, _ShapeRouteMeta>? _cachedShapeRouteMeta;
  Map<int, String>? _cachedStopNames;
  String? _cachedSnapshotKey;
  RoutingNetworkSnapshot? _cachedSnapshot;

  @override
  Future<Map<String, String>> getMeta() async {
    if (_cachedMeta != null) {
      return _cachedMeta!;
    }
    final rows = await _db.queryAll('SELECT key, value FROM meta');
    final result = <String, String>{};
    for (final row in rows) {
      final key = _asString(row['key']);
      if (key.isNotEmpty) {
        result[key] = _asString(row['value']);
      }
    }
    _cachedMeta = Map<String, String>.unmodifiable(result);
    return _cachedMeta!;
  }

  @override
  Future<List<AgencyRecord>> getAgencies() async {
    final rows = await _db.queryAll(
      'SELECT id, gtfs_id, name, url, timezone, license, attribution_text FROM agencies ORDER BY id ASC',
    );
    return rows
        .map(
          (Map<String, Object?> row) => AgencyRecord(
            id: _asInt(row['id']),
            gtfsId: _asString(row['gtfs_id']),
            name: _asString(row['name']),
            url: _asStringOrNull(row['url']),
            timezone: _asString(row['timezone'], 'Asia/Jakarta'),
            license: _asString(row['license']),
            attributionText: _asString(row['attribution_text']),
          ),
        )
        .toList();
  }

  @override
  Future<List<RouteRecord>> getRoutes({List<TransitMode>? modes}) async {
    if (modes != null && modes.isEmpty) {
      return const <RouteRecord>[];
    }
    final rows = modes != null
        ? await _db.queryAll(
            '''SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes
               WHERE mode IN (${_placeholders(modes.length)})
               ORDER BY mode ASC, short_name ASC''',
            modes.map((TransitMode m) => m.dbValue).toList(),
          )
        : await _db.queryAll(
            '''SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes
               ORDER BY mode ASC, short_name ASC''',
          );
    return rows.map(_mapRouteRow).toList();
  }

  @override
  Future<RouteRecord?> getRouteById(int routeId) async {
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
         FROM routes
         WHERE id = ?
         LIMIT 1''',
      <Object?>[routeId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRouteRow(rows.first);
  }

  @override
  Future<StopRecord?> getStopById(int stopId) async {
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE id = ?
         LIMIT 1''',
      <Object?>[stopId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapStopRow(rows.first);
  }

  // Cache nama halte ringan in-memory agar estimasi kendaraan langsung mengisi nextStopName.
  Future<Map<int, String>> getStopNamesMap() async {
    if (_cachedStopNames != null) {
      return _cachedStopNames!;
    }
    final rows = await _db.queryAll('SELECT id, name FROM stops');
    final map = <int, String>{};
    for (final row in rows) {
      map[_asInt(row['id'])] = _asString(row['name']);
    }
    _cachedStopNames = map;
    return map;
  }

  @override
  Future<List<NearbyStopRecord>> getNearbyStops(NearbyStopsQuery params) async {
    if (params.modes != null && params.modes!.isEmpty) {
      return const <NearbyStopRecord>[];
    }

    final radiusMeters =
        params.radiusMeters < 50.0 ? 50.0 : params.radiusMeters;
    final limit = params.limit < 1 ? _defaultNearbyLimit : params.limit;
    final nowMs = params.nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final bbox = computeBoundingBox(
      params.latitude,
      params.longitude,
      radiusMeters,
    );

    final filterSql =
        params.includePassThrough ? '' : ' AND is_pass_through_only = 0';
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE is_boarding = 1
           AND lat BETWEEN ? AND ?
           AND lon BETWEEN ? AND ?$filterSql''',
      <Object?>[bbox.south, bbox.north, bbox.west, bbox.east],
    );

    final candidates = <_StopCandidate>[];
    for (final row in rows) {
      final stop = _mapStopRow(row);
      final dist = haversineDistanceMeters(
        params.latitude,
        params.longitude,
        stop.lat,
        stop.lon,
      );
      if (dist <= radiusMeters) {
        candidates.add(_StopCandidate(stop: stop, distanceMeters: dist));
      }
    }
    if (candidates.isEmpty) {
      return const <NearbyStopRecord>[];
    }

    candidates.sort(
      (_StopCandidate a, _StopCandidate b) =>
          a.distanceMeters.compareTo(b.distanceMeters),
    );

    final modeSet = params.modes?.toSet();
    final filtered = <_FilteredNearbyStop>[];

    if (modeSet == null) {
      final topSlice = candidates.take(limit).toList();
      final routesByStop = await _fetchRoutesForStops(
        topSlice.map((_StopCandidate c) => c.stop.id).toList(),
      );
      for (final item in topSlice) {
        filtered.add(
          _FilteredNearbyStop(
            stop: item.stop,
            distanceMeters: item.distanceMeters,
            routes: routesByStop[item.stop.id] ?? const <RouteRecord>[],
          ),
        );
      }
    } else {
      // Ambil per batch agar halte rel tidak terpotong di area padat Mikrotrans.
      final batchSize = math.max(40, limit * 4);
      for (var offset = 0;
          offset < candidates.length && filtered.length < limit;
          offset += batchSize) {
        final end = math.min(offset + batchSize, candidates.length);
        final batch = candidates.sublist(offset, end);
        final routesByStop = await _fetchRoutesForStops(
          batch.map((_StopCandidate c) => c.stop.id).toList(),
        );
        for (final item in batch) {
          if (filtered.length >= limit) {
            break;
          }
          final stopRoutes = routesByStop[item.stop.id] ?? const <RouteRecord>[];
          final matchingRoutes = stopRoutes
              .where((RouteRecord route) => modeSet.contains(route.mode))
              .toList();
          if (matchingRoutes.isEmpty &&
              !modeSet.contains(item.stop.primaryMode)) {
            continue;
          }
          filtered.add(
            _FilteredNearbyStop(
              stop: item.stop,
              distanceMeters: item.distanceMeters,
              routes: matchingRoutes,
            ),
          );
        }
      }
    }

    if (filtered.isEmpty) {
      return const <NearbyStopRecord>[];
    }

    final departuresByStop = await _fetchNextDeparturesForStops(
      filtered.map((_FilteredNearbyStop item) => item.stop.id).toList(),
      nowMs,
      8,
      _defaultDepartureWindowSec,
    );

    return filtered.map((_FilteredNearbyStop item) {
      final allDeps = departuresByStop[item.stop.id] ?? const <StopDeparture>[];
      final filteredDeps = modeSet != null
          ? allDeps.where((StopDeparture dep) => modeSet.contains(dep.mode)).toList()
          : allDeps;
      return NearbyStopRecord(
        stop: item.stop,
        distanceMeters: item.distanceMeters.roundToDouble(),
        routes: item.routes,
        nextDepartures:
            item.stop.isPassThroughOnly ? const <StopDeparture>[] : filteredDeps,
      );
    }).toList();
  }

  @override
  Future<List<StopRecord>> searchStops(
    String query, {
    int limit = _defaultSearchLimit,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const <StopRecord>[];
    }

    final safeLimit = limit < 1 ? _defaultSearchLimit : limit;
    final escaped = _escapeLikePattern(trimmed);
    final prefixRows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE is_boarding = 1
           AND name LIKE ? ESCAPE '\\' COLLATE NOCASE
         ORDER BY is_pass_through_only ASC, min_zoom ASC, name COLLATE NOCASE ASC
         LIMIT ?''',
      <Object?>['$escaped%', safeLimit],
    );
    if (prefixRows.length >= safeLimit) {
      return prefixRows.map(_mapStopRow).toList();
    }

    final seenIds = <int>{};
    final results = <StopRecord>[];
    for (final row in prefixRows) {
      final stop = _mapStopRow(row);
      if (seenIds.add(stop.id)) {
        results.add(stop);
      }
    }

    final containsRows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE is_boarding = 1
           AND name LIKE ? ESCAPE '\\' COLLATE NOCASE
         ORDER BY is_pass_through_only ASC, min_zoom ASC, name COLLATE NOCASE ASC
         LIMIT ?''',
      <Object?>['%$escaped%', safeLimit * 2],
    );
    for (final row in containsRows) {
      if (results.length >= safeLimit) {
        break;
      }
      final stop = _mapStopRow(row);
      if (seenIds.add(stop.id)) {
        results.add(stop);
      }
    }

    return results;
  }

  @override
  Future<List<StopRecord>> getStopsInBounds(StopsInBoundsQuery params) async {
    if (params.modes.isEmpty || params.zoom < 12.0) {
      return const <StopRecord>[];
    }

    final maxMinZoom = params.zoom.floor();
    final safeLimit =
        params.limit < 1 ? _defaultStopsInBoundsLimit : params.limit;
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE is_boarding = 1
           AND lat BETWEEN ? AND ?
           AND lon BETWEEN ? AND ?
           AND min_zoom <= ?
           AND primary_mode IN (${_placeholders(params.modes.length)})
         ORDER BY min_zoom ASC, id ASC
         LIMIT ?''',
      <Object?>[
        params.bounds.south,
        params.bounds.north,
        params.bounds.west,
        params.bounds.east,
        maxMinZoom,
        ...params.modes.map((TransitMode m) => m.dbValue),
        safeLimit,
      ],
    );
    return rows.map(_mapStopRow).toList();
  }

  @override
  Future<List<ShapeRecord>> getShapesInBounds(ShapesInBoundsQuery params) async {
    if (params.modes.isEmpty) {
      return const <ShapeRecord>[];
    }
    final maxMinZoom = params.zoom >= 14.0 ? 14 : 12;
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, mode, encoded_polyline, total_dist_m,
                min_lat, max_lat, min_lon, max_lon, min_zoom
         FROM shapes
         WHERE mode IN (${_placeholders(params.modes.length)})
           AND min_lat <= ?
           AND max_lat >= ?
           AND min_lon <= ?
           AND max_lon >= ?
           AND min_zoom <= ?
         ORDER BY min_zoom ASC, id ASC''',
      <Object?>[
        ...params.modes.map((TransitMode m) => m.dbValue),
        params.bounds.north,
        params.bounds.south,
        params.bounds.east,
        params.bounds.west,
        maxMinZoom,
      ],
    );
    if (rows.isEmpty) {
      return const <ShapeRecord>[];
    }

    final metaByShapeId = await _getShapeRouteMetaMap();
    return rows
        .map(
          (Map<String, Object?> row) =>
              _mapShapeRow(row, metaByShapeId[_asInt(row['id'])]),
        )
        .toList();
  }

  Future<Map<int, _ShapeRouteMeta>> _getShapeRouteMetaMap() async {
    if (_cachedShapeRouteMeta != null) {
      return _cachedShapeRouteMeta!;
    }
    final rows = await _db.queryAll(
      '''SELECT t.shape_id, r.id AS route_id, r.short_name, r.color
         FROM trips t
         JOIN routes r ON r.id = t.route_id
         WHERE t.shape_id IS NOT NULL
         GROUP BY t.shape_id''',
    );
    final map = <int, _ShapeRouteMeta>{};
    for (final row in rows) {
      final shapeId = _asInt(row['shape_id']);
      map.putIfAbsent(
        shapeId,
        () => _ShapeRouteMeta(
          routeId: _asInt(row['route_id']),
          shortName: _asString(row['short_name']),
          color: _asString(row['color'], '#00529B'),
        ),
      );
    }
    _cachedShapeRouteMeta = map;
    return map;
  }

  @override
  Future<ShapeRecord?> getShapeById(int shapeId) async {
    final rows = await _db.queryAll(
      '''SELECT id, gtfs_id, mode, encoded_polyline, total_dist_m,
                min_lat, max_lat, min_lon, max_lon, min_zoom
         FROM shapes
         WHERE id = ?
         LIMIT 1''',
      <Object?>[shapeId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final metaByShapeId = await _getShapeRouteMetaMap();
    return _mapShapeRow(rows.first, metaByShapeId[shapeId]);
  }

  @override
  Future<List<StopDeparture>> getNextDeparturesForStop(
    NextDeparturesQuery params,
  ) async {
    final safeLimit = params.limit < 1 ? _defaultDepartureLimit : params.limit;
    final safeWindow =
        params.windowSec < 60 ? _defaultDepartureWindowSec : params.windowSec;
    final map = await _fetchNextDeparturesForStops(
      <int>[params.stopId],
      params.nowMs,
      safeLimit,
      safeWindow,
    );
    return map[params.stopId] ?? const <StopDeparture>[];
  }

  // Mengambil hingga `limit` jadwal keberangkatan berikutnya untuk kombinasi rute dan halte tertentu.
  Future<List<UpcomingDeparture>> getNextDeparturesForRouteStop(
    int routeId,
    int stopId,
    int nowSec, {
    int limit = 3,
    int? nowMs,
    int windowSec = _defaultDepartureWindowSec,
  }) async {
    if (limit <= 0) {
      return const <UpcomingDeparture>[];
    }
    final jst = getJakartaServiceTime(
      nowMs ?? DateTime.now().millisecondsSinceEpoch,
    );
    final serviceIds = await getActiveServiceIds(
      jst.dateYyyymmdd,
      jst.weekdayBit,
    );
    if (serviceIds.isEmpty) {
      return const <UpcomingDeparture>[];
    }

    final maxDepSec = nowSec + windowSec;
    final candidates = <UpcomingDeparture>[];

    final ttRows = await _db.queryAll(
      '''SELECT st.departure_sec
         FROM stop_times st
         JOIN trips t ON t.id = st.trip_id
         WHERE t.route_id = ?
           AND st.stop_id = ?
           AND st.departure_sec BETWEEN ? AND ?
           AND st.pickup_type != 1
           AND t.is_frequency_based = 0
           AND t.service_id IN (${_placeholders(serviceIds.length)})
         ORDER BY st.departure_sec ASC
         LIMIT ?''',
      <Object?>[routeId, stopId, nowSec, maxDepSec, ...serviceIds, limit * 2],
    );
    for (final row in ttRows) {
      final dep = _asInt(row['departure_sec']);
      candidates.add(
        UpcomingDeparture(
          departureSec: dep,
          countdownSec: math.max(0, dep - nowSec),
          isFrequencyBased: false,
        ),
      );
    }

    final fqRows = await _db.queryAll(
      '''SELECT st.departure_sec,
                (SELECT st0.departure_sec FROM stop_times st0 WHERE st0.trip_id = t.id ORDER BY st0.stop_sequence ASC LIMIT 1) AS trip_origin_dep_sec,
                f.start_sec AS freq_start_sec,
                f.end_sec AS freq_end_sec,
                f.headway_sec
         FROM stop_times st
         JOIN trips t ON t.id = st.trip_id
         JOIN frequencies f ON f.trip_id = t.id
         WHERE t.route_id = ?
           AND st.stop_id = ?
           AND st.pickup_type != 1
           AND t.is_frequency_based = 1
           AND t.service_id IN (${_placeholders(serviceIds.length)})''',
      <Object?>[routeId, stopId, ...serviceIds],
    );
    for (final row in fqRows) {
      final headway = _asInt(row['headway_sec']);
      if (headway <= 0) {
        continue;
      }
      final offset = math.max(
        0,
        _asInt(row['departure_sec']) - _asInt(row['trip_origin_dep_sec']),
      );
      final freqStart = _asInt(row['freq_start_sec']);
      final freqEnd = _asInt(row['freq_end_sec']);
      final minDispatch = nowSec - offset;
      var dispatch = minDispatch <= freqStart
          ? freqStart
          : freqStart + ((minDispatch - freqStart) / headway).ceil() * headway;
      for (var i = 0; i < limit && dispatch <= freqEnd; i += 1) {
        final dep = dispatch + offset;
        if (dep >= nowSec && dep <= maxDepSec) {
          candidates.add(
            UpcomingDeparture(
              departureSec: dep,
              countdownSec: math.max(0, dep - nowSec),
              isFrequencyBased: true,
              headwaySec: headway,
            ),
          );
        }
        dispatch += headway;
      }
    }

    candidates.sort(
      (UpcomingDeparture a, UpcomingDeparture b) =>
          a.departureSec.compareTo(b.departureSec),
    );
    final seenDep = <int>{};
    final result = <UpcomingDeparture>[];
    for (final item in candidates) {
      if (seenDep.add(item.departureSec)) {
        result.add(item);
        if (result.length >= limit) {
          break;
        }
      }
    }
    return result;
  }

  // Mengambil daftar halte perantara antara sequence naik dan turun (eksklusif).
  Future<List<LegIntermediateStop>> getLegIntermediateStops(
    int tripId,
    int fromSeq,
    int toSeq, {
    int? boardDepartureSec,
  }) async {
    final rows = await _db.queryAll(
      '''SELECT st.stop_sequence, st.stop_id, s.name AS stop_name, s.lat, s.lon,
                st.arrival_sec, st.departure_sec
         FROM stop_times st
         JOIN stops s ON s.id = st.stop_id
         WHERE st.trip_id = ?
           AND st.stop_sequence >= ?
           AND st.stop_sequence <= ?
         ORDER BY st.stop_sequence ASC''',
      <Object?>[tripId, fromSeq, toSeq],
    );
    if (rows.length <= 2) {
      return const <LegIntermediateStop>[];
    }

    final firstDep = _asInt(rows.first['departure_sec']);
    final timeShift =
        boardDepartureSec != null ? boardDepartureSec - firstDep : 0;

    final result = <LegIntermediateStop>[];
    for (var i = 1; i < rows.length - 1; i += 1) {
      final row = rows[i];
      result.add(
        LegIntermediateStop(
          stopId: _asInt(row['stop_id']),
          stopName: _asString(row['stop_name']),
          stopSequence: _asInt(row['stop_sequence']),
          lat: _asDouble(row['lat']),
          lon: _asDouble(row['lon']),
          arrivalSec: _asInt(row['arrival_sec']) + timeShift,
          departureSec: _asInt(row['departure_sec']) + timeShift,
        ),
      );
    }
    return result;
  }

  @override
  Future<List<UpcomingStop>> getUpcomingStopsForTrip({
    required int tripId,
    required int fromStopSequence,
    required int nowMs,
  }) async {
    final rows = await _db.queryAll(
      '''SELECT st.stop_sequence, st.stop_id, s.name AS stop_name, s.lat, s.lon,
                st.arrival_sec, st.departure_sec, s.is_pass_through_only,
                t.is_frequency_based
         FROM stop_times st
         JOIN stops s ON s.id = st.stop_id
         JOIN trips t ON t.id = st.trip_id
         WHERE st.trip_id = ?
         ORDER BY st.stop_sequence ASC''',
      <Object?>[tripId],
    );
    if (rows.isEmpty) {
      return const <UpcomingStop>[];
    }

    final isFreq = _asInt(rows.first['is_frequency_based']) == 1;
    var timeShift = 0;

    if (isFreq) {
      final jst = getJakartaServiceTime(nowMs);
      final originDep = _asInt(rows.first['departure_sec']);
      var targetArrivalOffset = 0;
      for (final row in rows) {
        if (_asInt(row['stop_sequence']) >= fromStopSequence) {
          targetArrivalOffset = math.max(
            0,
            _asInt(row['arrival_sec']) - originDep,
          );
          break;
        }
      }
      final freqRows = await _db.queryAll(
        'SELECT start_sec, end_sec, headway_sec FROM frequencies WHERE trip_id = ? ORDER BY start_sec ASC',
        <Object?>[tripId],
      );
      int? bestDispatch;
      for (final targetSec in <int>[
        jst.secondsSinceMidnight,
        jst.prevServiceSeconds,
      ]) {
        for (final fq in freqRows) {
          final headway = _asInt(fq['headway_sec']);
          if (headway <= 0) {
            continue;
          }
          final start = _asInt(fq['start_sec']);
          final end = _asInt(fq['end_sec']);
          final minDispatch = targetSec - targetArrivalOffset;
          final dispatch = minDispatch <= start
              ? start
              : start + ((minDispatch - start) / headway).ceil() * headway;
          if (dispatch <= end &&
              (bestDispatch == null || dispatch < bestDispatch)) {
            bestDispatch = dispatch;
          }
        }
        if (bestDispatch != null) {
          break;
        }
      }
      if (bestDispatch != null) {
        timeShift = bestDispatch - originDep;
      }
    }

    final upcoming = <UpcomingStop>[];
    for (final row in rows) {
      final seq = _asInt(row['stop_sequence']);
      if (seq < fromStopSequence) {
        continue;
      }
      upcoming.add(
        UpcomingStop(
          stopId: _asInt(row['stop_id']),
          stopName: _asString(row['stop_name']),
          stopSequence: seq,
          lat: _asDouble(row['lat']),
          lon: _asDouble(row['lon']),
          arrivalSec: _asInt(row['arrival_sec']) + timeShift,
          departureSec: _asInt(row['departure_sec']) + timeShift,
          isPassThroughOnly: _asInt(row['is_pass_through_only']) == 1,
        ),
      );
    }
    return upcoming;
  }

  // Mengambil interval headway aktif (detik) untuk trip berbasis frekuensi pada waktu nowMs.
  Future<int?> getActiveHeadwayForTrip(int tripId, int nowMs) async {
    final freqRows = await _db.queryAll(
      'SELECT start_sec, end_sec, headway_sec FROM frequencies WHERE trip_id = ? ORDER BY start_sec ASC',
      <Object?>[tripId],
    );
    if (freqRows.isEmpty) {
      return null;
    }
    final jst = getJakartaServiceTime(nowMs);
    int? fallbackHeadway;
    for (final targetSec in <int>[
      jst.secondsSinceMidnight,
      jst.prevServiceSeconds,
    ]) {
      for (final row in freqRows) {
        final headway = _asInt(row['headway_sec']);
        if (headway <= 0) {
          continue;
        }
        fallbackHeadway ??= headway;
        final start = _asInt(row['start_sec']);
        final end = _asInt(row['end_sec']);
        if (targetSec >= start && targetSec <= end) {
          return headway;
        }
      }
    }
    return fallbackHeadway;
  }

  @override
  Future<List<int>> getActiveServiceIds(
    int dateYyyymmdd,
    int weekdayBit,
  ) async {
    final rows = await _db.queryAll(
      '''SELECT id
         FROM calendar
         WHERE start_date <= ?
           AND end_date >= ?
           AND (weekday_mask & ?) != 0''',
      <Object?>[dateYyyymmdd, dateYyyymmdd, weekdayBit],
    );
    return rows
        .map((Map<String, Object?> row) => _asInt(row['id']))
        .toList();
  }

  @override
  Future<List<TransferRecord>> getTransfersFromStops(List<int> stopIds) async {
    if (stopIds.isEmpty) {
      return const <TransferRecord>[];
    }
    final results = <TransferRecord>[];
    for (final chunk in _chunkIds(stopIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT from_stop_id, to_stop_id, walk_dist_m, walk_sec, source
           FROM transfers
           WHERE from_stop_id IN (${_placeholders(chunk.length)})''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        results.add(_mapTransferRow(row));
      }
    }
    return results;
  }

  @override
  Future<List<ActiveTripForEstimation>> getActiveTripsInBounds(
    TransitFeedQuery params,
  ) async {
    if (params.modes.isEmpty) {
      return const <ActiveTripForEstimation>[];
    }

    final jst = getJakartaServiceTime(params.nowMs);
    final results = await Future.wait<List<int>>(<Future<List<int>>>[
      getActiveServiceIds(jst.dateYyyymmdd, jst.weekdayBit),
      getActiveServiceIds(jst.prevDateYyyymmdd, jst.prevWeekdayBit),
    ]);
    final todayServiceIds = results[0];
    final prevServiceIds = results[1];

    final headers = <_ActiveTripHeader>[];
    if (todayServiceIds.isNotEmpty) {
      headers.addAll(
        await _queryActiveTripHeaders(
          todayServiceIds,
          jst.secondsSinceMidnight,
          params,
          overnightOnly: false,
          serviceDayOffset: 0,
        ),
      );
    }
    if (prevServiceIds.isNotEmpty) {
      headers.addAll(
        await _queryActiveTripHeaders(
          prevServiceIds,
          jst.prevServiceSeconds,
          params,
          overnightOnly: true,
          serviceDayOffset: -1,
        ),
      );
    }
    if (headers.isEmpty) {
      return const <ActiveTripForEstimation>[];
    }

    final uniqueTripIds = <int>{};
    final freqTripIds = <int>{};
    for (final h in headers) {
      uniqueTripIds.add(h.tripId);
      if (h.isFrequencyBased) {
        freqTripIds.add(h.tripId);
      }
    }

    final stopTimesByTrip =
        await _fetchActiveStopTimesByTripIds(uniqueTripIds.toList());
    final frequenciesByTrip =
        await _fetchFrequenciesByTripIds(freqTripIds.toList());

    final trips = <ActiveTripForEstimation>[];
    for (final h in headers) {
      final stopTimes = stopTimesByTrip[h.tripId];
      if (stopTimes == null || stopTimes.length < 2) {
        continue;
      }
      trips.add(
        ActiveTripForEstimation(
          tripId: h.tripId,
          routeId: h.routeId,
          routeGtfsId: h.routeGtfsId,
          routeShortName: h.routeShortName,
          routeLongName: h.routeLongName,
          routeColor: h.routeColor,
          mode: h.mode,
          baseFareIdr: h.baseFareIdr,
          headsign: h.headsign,
          shapeId: h.shapeId,
          encodedPolyline: h.encodedPolyline,
          totalDistM: h.totalDistM,
          startSec: h.startSec,
          endSec: h.endSec,
          isFrequencyBased: h.isFrequencyBased,
          serviceDayOffset: h.serviceDayOffset,
          frequencies: h.isFrequencyBased
              ? (frequenciesByTrip[h.tripId] ?? const <FrequencyRecord>[])
              : const <FrequencyRecord>[],
          stopTimes: stopTimes,
        ),
      );
    }
    return trips;
  }

  @override
  Future<List<VehicleEstimate>> estimateVehiclesInBounds(
    TransitFeedQuery params,
  ) async {
    final activeTrips = await getActiveTripsInBounds(params);
    final stopNames = await getStopNamesMap();
    return estimateVehiclesFromActiveTrips(
      activeTrips,
      params,
      polylineCache: _polylineCache,
      stopNamesById: stopNames,
    );
  }

  @override
  Future<RoutingNetworkSnapshot> getRoutingSnapshotForDate(
    RoutingSnapshotQuery params,
  ) async {
    if (params.modes != null && params.modes!.isEmpty) {
      return const RoutingNetworkSnapshot(
        stops: <StopRecord>[],
        routes: <RouteRecord>[],
        trips: <TripRecord>[],
        stopTimes: <StopTimeRecord>[],
        frequencies: <FrequencyRecord>[],
        transfers: <TransferRecord>[],
        shapes: <ShapePolylineEntry>[],
      );
    }

    final modesKey = params.modes != null
        ? (params.modes!.map((TransitMode m) => m.dbValue).toList()..sort())
            .join(',')
        : 'all';
    final cacheKey =
        '${params.dateYyyymmdd}:${params.weekdayBit}:${params.prevDateYyyymmdd}:${params.prevWeekdayBit}:$modesKey';
    if (_cachedSnapshotKey == cacheKey && _cachedSnapshot != null) {
      return _cachedSnapshot!;
    }

    final todayServiceIds =
        await getActiveServiceIds(params.dateYyyymmdd, params.weekdayBit);
    final prevServiceIds = await getActiveServiceIds(
      params.prevDateYyyymmdd,
      params.prevWeekdayBit,
    );
    final stopRows = await _db.queryAll(
      '''SELECT id, gtfs_id, name, lat, lon, location_type, parent_station_id,
                primary_mode, is_boarding, is_pass_through_only, min_zoom
         FROM stops
         WHERE is_boarding = 1''',
    );
    final routeRows = params.modes != null
        ? await _db.queryAll(
            '''SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes
               WHERE mode IN (${_placeholders(params.modes!.length)})''',
            params.modes!.map((TransitMode m) => m.dbValue).toList(),
          )
        : await _db.queryAll(
            '''SELECT id, gtfs_id, agency_id, mode, short_name, long_name, color, text_color, base_fare_idr, min_zoom
               FROM routes''',
          );
    final transferRows = await _db.queryAll(
      'SELECT from_stop_id, to_stop_id, walk_dist_m, walk_sec, source FROM transfers',
    );

    final routes = routeRows.map(_mapRouteRow).toList();
    final allowedRouteIds =
        routes.map((RouteRecord r) => r.id).toSet();

    final todayTripsRaw = todayServiceIds.isNotEmpty
        ? await _queryTripsByServices(todayServiceIds, overnightOnly: false)
        : const <Map<String, Object?>>[];
    final prevOvernightRaw = prevServiceIds.isNotEmpty
        ? await _queryTripsByServices(prevServiceIds, overnightOnly: true)
        : const <Map<String, Object?>>[];

    final todayTrips = todayTripsRaw
        .where(
          (Map<String, Object?> row) =>
              allowedRouteIds.contains(_asInt(row['route_id'])),
        )
        .toList();
    final prevOvernightTrips = prevOvernightRaw
        .where(
          (Map<String, Object?> row) =>
              allowedRouteIds.contains(_asInt(row['route_id'])),
        )
        .toList();

    final allSourceTripIds = <int>{
      for (final row in todayTrips) _asInt(row['id']),
      for (final row in prevOvernightTrips) _asInt(row['id']),
    }.toList();

    final freqSourceTripIds = <int>{
      for (final row in todayTrips)
        if (_asInt(row['is_frequency_based']) == 1) _asInt(row['id']),
      for (final row in prevOvernightTrips)
        if (_asInt(row['is_frequency_based']) == 1) _asInt(row['id']),
    }.toList();

    final shapeIdSet = <int>{};
    for (final row in todayTrips) {
      final shapeId = _asIntOrNull(row['shape_id']);
      if (shapeId != null) {
        shapeIdSet.add(shapeId);
      }
    }
    for (final row in prevOvernightTrips) {
      final shapeId = _asIntOrNull(row['shape_id']);
      if (shapeId != null) {
        shapeIdSet.add(shapeId);
      }
    }

    final stopTimeMap = await _fetchFullStopTimesByTripIds(allSourceTripIds);
    final freqMap = await _fetchFrequenciesByTripIds(freqSourceTripIds);
    final shapes = await _fetchShapePolylinesByIds(shapeIdSet.toList());

    final trips = <TripRecord>[];
    final stopTimes = <StopTimeRecord>[];
    final frequencies = <FrequencyRecord>[];

    for (final row in todayTrips) {
      final trip = _mapTripRow(row);
      trips.add(trip);
      final sts = stopTimeMap[trip.id];
      if (sts != null) {
        stopTimes.addAll(sts);
      }
      if (trip.isFrequencyBased) {
        final freqs = freqMap[trip.id];
        if (freqs != null) {
          frequencies.addAll(freqs);
        }
      }
    }

    // Geser trip lintas tengah malam hari sebelumnya sebesar -86400 detik agar cocok jam 00:xx-02:xx.
    for (final row in prevOvernightTrips) {
      final baseTrip = _mapTripRow(row);
      final shiftedTripId = -baseTrip.id;
      trips.add(
        TripRecord(
          id: shiftedTripId,
          gtfsId: baseTrip.gtfsId,
          routeId: baseTrip.routeId,
          serviceId: baseTrip.serviceId,
          shapeId: baseTrip.shapeId,
          headsign: baseTrip.headsign,
          directionId: baseTrip.directionId,
          startSec: baseTrip.startSec - secondsPerDay,
          endSec: baseTrip.endSec - secondsPerDay,
          isFrequencyBased: baseTrip.isFrequencyBased,
        ),
      );
      final sts = stopTimeMap[baseTrip.id];
      if (sts != null) {
        for (final st in sts) {
          stopTimes.add(
            StopTimeRecord(
              tripId: shiftedTripId,
              stopSequence: st.stopSequence,
              stopId: st.stopId,
              arrivalSec: st.arrivalSec - secondsPerDay,
              departureSec: st.departureSec - secondsPerDay,
              pickupType: st.pickupType,
              dropOffType: st.dropOffType,
              shapeDistRatio: st.shapeDistRatio,
              timepoint: st.timepoint,
            ),
          );
        }
      }
      if (baseTrip.isFrequencyBased) {
        final freqs = freqMap[baseTrip.id];
        if (freqs != null) {
          for (final fq in freqs) {
            frequencies.add(
              FrequencyRecord(
                id: -fq.id,
                tripId: shiftedTripId,
                startSec: fq.startSec - secondsPerDay,
                endSec: fq.endSec - secondsPerDay,
                headwaySec: fq.headwaySec,
                exactTimes: fq.exactTimes,
              ),
            );
          }
        }
      }
    }

    final snapshot = RoutingNetworkSnapshot(
      stops: stopRows.map(_mapStopRow).toList(),
      routes: routes,
      trips: trips,
      stopTimes: stopTimes,
      frequencies: frequencies,
      transfers: transferRows.map(_mapTransferRow).toList(),
      shapes: shapes,
    );

    _cachedSnapshotKey = cacheKey;
    _cachedSnapshot = snapshot;
    return snapshot;
  }

  Future<Map<TransitMode, ModeCountSummary>> getCountsByMode() async {
    final routeRows = await _db.queryAll(
      'SELECT mode, COUNT(*) AS count FROM routes GROUP BY mode',
    );
    final stopRows = await _db.queryAll(
      'SELECT primary_mode AS mode, COUNT(*) AS count FROM stops WHERE is_boarding = 1 GROUP BY primary_mode',
    );

    final routeMap = <TransitMode, int>{};
    final stopMap = <TransitMode, int>{};
    for (final row in routeRows) {
      final mode = TransitMode.tryParseDbValue(_asStringOrNull(row['mode']));
      if (mode != null) {
        routeMap[mode] = _asInt(row['count']);
      }
    }
    for (final row in stopRows) {
      final mode = TransitMode.tryParseDbValue(_asStringOrNull(row['mode']));
      if (mode != null) {
        stopMap[mode] = _asInt(row['count']);
      }
    }

    final result = <TransitMode, ModeCountSummary>{};
    for (final mode in TransitMode.allModes) {
      final routes = routeMap[mode] ?? 0;
      final stops = stopMap[mode] ?? 0;
      if (routes > 0 || stops > 0) {
        result[mode] = ModeCountSummary(routes: routes, boardingStops: stops);
      }
    }
    return result;
  }

  @override
  Future<void> close() async {
    _cachedMeta = null;
    _cachedShapeRouteMeta = null;
    _cachedStopNames = null;
    _cachedSnapshotKey = null;
    _cachedSnapshot = null;
    _polylineCache.clear();
    await _db.close();
  }

  Future<Map<int, List<RouteRecord>>> _fetchRoutesForStops(
    List<int> stopIds,
  ) async {
    final map = <int, List<RouteRecord>>{};
    if (stopIds.isEmpty) {
      return map;
    }
    final seenPerStop = <int, Set<int>>{};
    for (final chunk in _chunkIds(stopIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT DISTINCT st.stop_id, r.id, r.gtfs_id, r.agency_id, r.mode,
                  r.short_name, r.long_name, r.color, r.text_color, r.base_fare_idr, r.min_zoom
           FROM stop_times st
           JOIN trips t ON t.id = st.trip_id
           JOIN routes r ON r.id = t.route_id
           WHERE st.stop_id IN (${_placeholders(chunk.length)})
           ORDER BY r.mode ASC, r.short_name ASC''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        final stopId = _asInt(row['stop_id']);
        final route = _mapRouteRow(row);
        final seen = seenPerStop.putIfAbsent(stopId, () => <int>{});
        if (!seen.add(route.id)) {
          continue;
        }
        map.putIfAbsent(stopId, () => <RouteRecord>[]).add(route);
      }
    }
    return map;
  }

  Future<Map<int, List<StopDeparture>>> _fetchNextDeparturesForStops(
    List<int> stopIds,
    int nowMs,
    int limitPerStop,
    int windowSec,
  ) async {
    final resultMap = <int, List<StopDeparture>>{};
    if (stopIds.isEmpty) {
      return resultMap;
    }

    final jst = getJakartaServiceTime(nowMs);
    final serviceLists = await Future.wait<List<int>>(<Future<List<int>>>[
      getActiveServiceIds(jst.dateYyyymmdd, jst.weekdayBit),
      getActiveServiceIds(jst.prevDateYyyymmdd, jst.prevWeekdayBit),
    ]);
    final todayServiceIds = serviceLists[0];
    final prevServiceIds = serviceLists[1];

    final candidatesByStop = <int, List<_DepartureCandidate>>{};

    void pushCandidate(int stopId, int waitSec, StopDeparture departure) {
      candidatesByStop
          .putIfAbsent(stopId, () => <_DepartureCandidate>[])
          .add(_DepartureCandidate(waitSec: waitSec, departure: departure));
    }

    Future<void> collectWindow(
      List<int> serviceIds,
      int nowServiceSec, {
      required bool overnightOnly,
    }) async {
      if (serviceIds.isEmpty) {
        return;
      }
      final maxDepSec = nowServiceSec + windowSec;
      for (final chunk in _chunkIds(stopIds, _sqliteInChunkSize)) {
        final ttRows = await _db.queryAll(
          '''SELECT st.stop_id, st.trip_id, r.id AS route_id, r.gtfs_id AS route_gtfs_id,
                    r.short_name AS route_short_name, r.long_name AS route_long_name,
                    r.color AS route_color, r.mode, t.headsign, st.departure_sec,
                    r.base_fare_idr, st.pickup_type, st.drop_off_type
             FROM stop_times st
             JOIN trips t ON t.id = st.trip_id
             JOIN routes r ON r.id = t.route_id
             WHERE st.stop_id IN (${_placeholders(chunk.length)})
               AND st.departure_sec BETWEEN ? AND ?
               AND st.pickup_type != 1
               AND t.is_frequency_based = 0
               AND t.service_id IN (${_placeholders(serviceIds.length)})
             ORDER BY st.departure_sec ASC''',
          <Object?>[
            ...chunk,
            nowServiceSec,
            maxDepSec,
            ...serviceIds,
          ],
        );
        for (final row in ttRows) {
          final depSec = _asInt(row['departure_sec']);
          final waitSec = depSec - nowServiceSec;
          if (waitSec < 0 || waitSec > windowSec) {
            continue;
          }
          pushCandidate(
            _asInt(row['stop_id']),
            waitSec,
            StopDeparture(
              routeId: _asInt(row['route_id']),
              routeShortName: _asString(row['route_short_name']),
              routeLongName: _asString(row['route_long_name']),
              mode: _asTransitMode(row['mode']),
              routeColor: _asString(row['route_color'], '#00529B'),
              headsign: _asString(row['headsign']),
              departureSec: depSec,
              countdownSec: waitSec,
              baseFareIdr: _asInt(row['base_fare_idr']),
              isFrequencyBased: false,
              tripId: _asInt(row['trip_id']),
              routeGtfsId: _asString(row['route_gtfs_id']),
              pickupType: _asInt(row['pickup_type']),
              dropOffType: _asInt(row['drop_off_type']),
            ),
          );
        }

        final overnightClause = overnightOnly
            ? ' AND (f.end_sec + $_frequencyTailBufferSec) >= $secondsPerDay'
            : '';
        final fqRows = await _db.queryAll(
          '''SELECT st.stop_id, st.trip_id, r.id AS route_id, r.gtfs_id AS route_gtfs_id,
                    r.short_name AS route_short_name, r.long_name AS route_long_name,
                    r.color AS route_color, r.mode, t.headsign, st.departure_sec,
                    r.base_fare_idr, st.pickup_type, st.drop_off_type,
                    (SELECT st0.departure_sec FROM stop_times st0 WHERE st0.trip_id = t.id ORDER BY st0.stop_sequence ASC LIMIT 1) AS trip_origin_dep_sec,
                    f.start_sec AS freq_start_sec,
                    f.end_sec AS freq_end_sec,
                    f.headway_sec
             FROM stop_times st
             JOIN trips t ON t.id = st.trip_id
             JOIN routes r ON r.id = t.route_id
             JOIN frequencies f ON f.trip_id = t.id
             WHERE st.stop_id IN (${_placeholders(chunk.length)})
               AND st.pickup_type != 1
               AND t.is_frequency_based = 1
               AND t.service_id IN (${_placeholders(serviceIds.length)})$overnightClause''',
          <Object?>[...chunk, ...serviceIds],
        );
        for (final row in fqRows) {
          final headway = _asInt(row['headway_sec']);
          if (headway <= 0) {
            continue;
          }
          final offset = math.max(
            0,
            _asInt(row['departure_sec']) - _asInt(row['trip_origin_dep_sec']),
          );
          final freqStart = _asInt(row['freq_start_sec']);
          final freqEnd = _asInt(row['freq_end_sec']);
          final minDispatch = nowServiceSec - offset;
          final dispatch = minDispatch <= freqStart
              ? freqStart
              : freqStart +
                  ((minDispatch - freqStart) / headway).ceil() * headway;
          if (dispatch > freqEnd) {
            continue;
          }
          final stopDepSec = dispatch + offset;
          final waitSec = stopDepSec - nowServiceSec;
          if (waitSec < 0 || waitSec > windowSec) {
            continue;
          }
          pushCandidate(
            _asInt(row['stop_id']),
            waitSec,
            StopDeparture(
              routeId: _asInt(row['route_id']),
              routeShortName: _asString(row['route_short_name']),
              routeLongName: _asString(row['route_long_name']),
              mode: _asTransitMode(row['mode']),
              routeColor: _asString(row['route_color'], '#00529B'),
              headsign: _asString(row['headsign']),
              departureSec: stopDepSec,
              countdownSec: waitSec,
              baseFareIdr: _asInt(row['base_fare_idr']),
              isFrequencyBased: true,
              headwaySec: headway,
              tripId: _asInt(row['trip_id']),
              routeGtfsId: _asString(row['route_gtfs_id']),
              pickupType: _asInt(row['pickup_type']),
              dropOffType: _asInt(row['drop_off_type']),
            ),
          );
        }
      }
    }

    await collectWindow(
      todayServiceIds,
      jst.secondsSinceMidnight,
      overnightOnly: false,
    );
    await collectWindow(
      prevServiceIds,
      jst.prevServiceSeconds,
      overnightOnly: true,
    );

    for (final entry in candidatesByStop.entries) {
      final list = entry.value
        ..sort(
          (_DepartureCandidate a, _DepartureCandidate b) =>
              a.waitSec.compareTo(b.waitSec),
        );
      final deduped = <StopDeparture>[];
      final seenKeys = <String>{};
      for (final item in list) {
        if (deduped.length >= limitPerStop) {
          break;
        }
        final key =
            '${item.departure.routeId}|${item.departure.headsign}|${item.departure.departureSec}';
        if (!seenKeys.add(key)) {
          continue;
        }
        deduped.add(item.departure);
      }
      resultMap[entry.key] = deduped;
    }

    return resultMap;
  }

  Future<List<_ActiveTripHeader>> _queryActiveTripHeaders(
    List<int> serviceIds,
    int serviceSec,
    TransitFeedQuery params, {
    required bool overnightOnly,
    required int serviceDayOffset,
  }) async {
    final overnightClause = overnightOnly
        ? ' AND (t.end_sec >= $secondsPerDay OR (t.is_frequency_based = 1 AND t.end_sec + $_frequencyTailBufferSec >= $secondsPerDay))'
        : '';
    final rows = await _db.queryAll(
      '''SELECT t.id AS trip_id,
                r.id AS route_id,
                r.gtfs_id AS route_gtfs_id,
                r.short_name AS route_short_name,
                r.long_name AS route_long_name,
                r.color AS route_color,
                r.mode,
                r.base_fare_idr,
                t.headsign,
                s.id AS shape_id,
                s.encoded_polyline,
                s.total_dist_m,
                t.start_sec,
                t.end_sec,
                t.is_frequency_based
         FROM trips t
         JOIN routes r ON r.id = t.route_id
         JOIN shapes s ON s.id = t.shape_id
         WHERE t.service_id IN (${_placeholders(serviceIds.length)})
           AND t.start_sec <= ?
           AND t.end_sec >= ?
           AND (t.is_frequency_based = 1 OR t.end_sec >= ?)
           AND r.mode IN (${_placeholders(params.modes.length)})
           AND s.min_lat <= ?
           AND s.max_lat >= ?
           AND s.min_lon <= ?
           AND s.max_lon >= ?$overnightClause''',
      <Object?>[
        ...serviceIds,
        serviceSec,
        serviceSec - _frequencyTailBufferSec,
        serviceSec,
        ...params.modes.map((TransitMode m) => m.dbValue),
        params.bounds.north,
        params.bounds.south,
        params.bounds.east,
        params.bounds.west,
      ],
    );

    return rows
        .map(
          (Map<String, Object?> row) => _ActiveTripHeader(
            tripId: _asInt(row['trip_id']),
            routeId: _asInt(row['route_id']),
            routeGtfsId: _asString(row['route_gtfs_id']),
            routeShortName: _asString(row['route_short_name']),
            routeLongName: _asString(row['route_long_name']),
            routeColor: _asString(row['route_color'], '#00529B'),
            mode: _asTransitMode(row['mode']),
            baseFareIdr: _asInt(row['base_fare_idr']),
            headsign: _asString(row['headsign']),
            shapeId: _asInt(row['shape_id']),
            encodedPolyline: _asString(row['encoded_polyline']),
            totalDistM: _asDouble(row['total_dist_m']),
            startSec: _asInt(row['start_sec']),
            endSec: _asInt(row['end_sec']),
            isFrequencyBased: _asInt(row['is_frequency_based']) == 1,
            serviceDayOffset: serviceDayOffset,
          ),
        )
        .toList();
  }

  Future<Map<int, List<ActiveTripStopTime>>> _fetchActiveStopTimesByTripIds(
    List<int> tripIds,
  ) async {
    final map = <int, List<ActiveTripStopTime>>{};
    for (final chunk in _chunkIds(tripIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT trip_id, stop_sequence, stop_id, arrival_sec, departure_sec, shape_dist_ratio
           FROM stop_times
           WHERE trip_id IN (${_placeholders(chunk.length)})
           ORDER BY trip_id ASC, stop_sequence ASC''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        final tripId = _asInt(row['trip_id']);
        map
            .putIfAbsent(tripId, () => <ActiveTripStopTime>[])
            .add(
              ActiveTripStopTime(
                stopSequence: _asInt(row['stop_sequence']),
                stopId: _asInt(row['stop_id']),
                arrivalSec: _asInt(row['arrival_sec']),
                departureSec: _asInt(row['departure_sec']),
                shapeDistRatio: _asDouble(row['shape_dist_ratio']),
              ),
            );
      }
    }
    return map;
  }

  Future<Map<int, List<StopTimeRecord>>> _fetchFullStopTimesByTripIds(
    List<int> tripIds,
  ) async {
    final map = <int, List<StopTimeRecord>>{};
    for (final chunk in _chunkIds(tripIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT trip_id, stop_sequence, stop_id, arrival_sec, departure_sec,
                  pickup_type, drop_off_type, shape_dist_ratio, timepoint
           FROM stop_times
           WHERE trip_id IN (${_placeholders(chunk.length)})
           ORDER BY trip_id ASC, stop_sequence ASC''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        final tripId = _asInt(row['trip_id']);
        map
            .putIfAbsent(tripId, () => <StopTimeRecord>[])
            .add(_mapStopTimeRow(row));
      }
    }
    return map;
  }

  Future<Map<int, List<FrequencyRecord>>> _fetchFrequenciesByTripIds(
    List<int> tripIds,
  ) async {
    final map = <int, List<FrequencyRecord>>{};
    for (final chunk in _chunkIds(tripIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT id, trip_id, start_sec, end_sec, headway_sec, exact_times
           FROM frequencies
           WHERE trip_id IN (${_placeholders(chunk.length)})
           ORDER BY trip_id ASC, start_sec ASC''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        final tripId = _asInt(row['trip_id']);
        map
            .putIfAbsent(tripId, () => <FrequencyRecord>[])
            .add(_mapFrequencyRow(row));
      }
    }
    return map;
  }

  Future<List<ShapePolylineEntry>> _fetchShapePolylinesByIds(
    List<int> shapeIds,
  ) async {
    final results = <ShapePolylineEntry>[];
    for (final chunk in _chunkIds(shapeIds, _sqliteInChunkSize)) {
      final rows = await _db.queryAll(
        '''SELECT id, encoded_polyline
           FROM shapes
           WHERE id IN (${_placeholders(chunk.length)})''',
        chunk.cast<Object?>(),
      );
      for (final row in rows) {
        results.add(
          ShapePolylineEntry(
            id: _asInt(row['id']),
            encodedPolyline: _asString(row['encoded_polyline']),
          ),
        );
      }
    }
    return results;
  }

  Future<List<Map<String, Object?>>> _queryTripsByServices(
    List<int> serviceIds, {
    required bool overnightOnly,
  }) {
    final overnightClause = overnightOnly
        ? ' AND (end_sec >= $secondsPerDay OR (is_frequency_based = 1 AND end_sec + $_frequencyTailBufferSec >= $secondsPerDay))'
        : '';
    return _db.queryAll(
      '''SELECT id, gtfs_id, route_id, service_id, shape_id, headsign, direction_id,
                start_sec, end_sec, is_frequency_based
         FROM trips
         WHERE service_id IN (${_placeholders(serviceIds.length)})$overnightClause''',
      serviceIds.cast<Object?>(),
    );
  }
}

// Membuka transit.sqlite lokal dalam mode read-only memakai sqflite.
Future<SqliteTransitRepository> openSqfliteTransitRepository(
  String sqlitePath,
) async {
  final cleanPath = stripFileScheme(sqlitePath);
  final db = await openDatabase(
    cleanPath,
    readOnly: true,
    singleInstance: false,
  );
  return SqliteTransitRepository(_SqfliteExecutor(db));
}

// Membangun ringkasan DatasetUpdateStatus untuk layar Info/Atribusi dan Status Data.
Future<DatasetUpdateStatus> buildDatasetUpdateStatus(
  TransitRepository repo, {
  required String sqlitePath,
  required String pmtilesUri,
  String? protomapsBuild,
  int? sqliteSizeBytes,
  int? pmtilesSizeBytes,
  int? lastCheckedAtMs,
}) async {
  final meta = await repo.getMeta();
  final agencies = await repo.getAgencies();

  final metaAttributions = _parseJsonStringList(meta['attributions_json']);
  final agencyAttributions = agencies
      .map((AgencyRecord a) => a.attributionText)
      .where((String text) => text.isNotEmpty)
      .toSet()
      .toList();
  final attributions = metaAttributions.isNotEmpty
      ? metaAttributions
      : (agencyAttributions.isNotEmpty
            ? agencyAttributions
            : _defaultAttributions);

  final overridesApplied =
      _parseJsonStringList(meta['overrides_applied_json']);

  var countsByMode = const <TransitMode, ModeCountSummary>{};
  if (repo is SqliteTransitRepository) {
    countsByMode = await repo.getCountsByMode();
  }

  return DatasetUpdateStatus(
    readiness: DatasetReadiness.ready,
    datasetVersion: meta['dataset_version'] ?? 'unknown',
    sqlitePath: sqlitePath,
    pmtilesUri: pmtilesUri,
    builtAtUtc: meta['built_at_utc'],
    protomapsBuild: protomapsBuild ?? meta['pmtiles_version'],
    sqliteSizeBytes: sqliteSizeBytes,
    pmtilesSizeBytes: pmtilesSizeBytes,
    attributions: attributions,
    overridesApplied: overridesApplied,
    countsByMode: countsByMode,
    lastCheckedAtMs: lastCheckedAtMs,
  );
}
