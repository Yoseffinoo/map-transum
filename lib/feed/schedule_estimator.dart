// Estimator posisi kendaraan berbasis jadwal GTFS (timetable dan headway frekuensi).
// Dilengkapi spatial thinning deterministik agar stabil di Samsung Galaxy A14 (Exynos 850).

import 'dart:math' as math;

import '../models/transit_models.dart';
import '../routing/haversine.dart';
import 'polyline.dart';

const int _jakartaUtcOffsetMs = 7 * 3600 * 1000;
const int secondsPerDay = 86400;
const int _msPerDay = secondsPerDay * 1000;
// Urutan indeks mengikuti DateTime.weekday (1=Senin..7=Minggu) -> bitmask SPEC (Senin=1..Minggu=64).
const List<int> _weekdayBitByDartWeekday = <int>[0, 1, 2, 4, 8, 16, 32, 64];
const int _maxVehiclesPerFrequencyWindow = 80;

const int defaultLowZoomVehicleCap = 450;
const int defaultHighZoomVehicleCap = 600;
const double detailZoomThreshold = 13.0;
const double _heuristicLowZoomSpanDeg = 0.08;

class JakartaServiceTime {
  const JakartaServiceTime({
    required this.dateYyyymmdd,
    required this.weekdayBit,
    required this.secondsSinceMidnight,
    required this.prevDateYyyymmdd,
    required this.prevWeekdayBit,
    required this.prevServiceSeconds,
  });

  final int dateYyyymmdd;
  final int weekdayBit;
  final int secondsSinceMidnight;
  final int prevDateYyyymmdd;
  final int prevWeekdayBit;
  final int prevServiceSeconds;
}

class StopTimeProgress {
  const StopTimeProgress({
    required this.ratio,
    required this.nextStopIndex,
    required this.nextStopId,
    required this.nextStopSequence,
    required this.etaNextStopSec,
  });

  final double ratio;
  final int nextStopIndex;
  final int nextStopId;
  final int nextStopSequence;
  final int etaNextStopSec;
}

int _formatYyyymmddUtc(DateTime date) {
  return date.year * 10000 + date.month * 100 + date.day;
}

// Mengonversi epoch ms ke tanggal layanan dan detik lokal WIB (Asia/Jakarta, UTC+7 tetap).
JakartaServiceTime getJakartaServiceTime(int nowMs) {
  final wibNow = DateTime.fromMillisecondsSinceEpoch(
    nowMs + _jakartaUtcOffsetMs,
    isUtc: true,
  );
  final wibPrev = DateTime.fromMillisecondsSinceEpoch(
    nowMs + _jakartaUtcOffsetMs - _msPerDay,
    isUtc: true,
  );

  final secondsSinceMidnight =
      wibNow.hour * 3600 + wibNow.minute * 60 + wibNow.second;

  return JakartaServiceTime(
    dateYyyymmdd: _formatYyyymmddUtc(wibNow),
    weekdayBit: _weekdayBitByDartWeekday[wibNow.weekday],
    secondsSinceMidnight: secondsSinceMidnight,
    prevDateYyyymmdd: _formatYyyymmddUtc(wibPrev),
    prevWeekdayBit: _weekdayBitByDartWeekday[wibPrev.weekday],
    prevServiceSeconds: secondsSinceMidnight + secondsPerDay,
  );
}

// Mencari rasio jarak polyline (0.0..1.0) sekaligus info halte berikutnya pada waktu target.
StopTimeProgress? computeStopTimeProgress(
  List<ActiveTripStopTime> stopTimes,
  int targetSec,
) {
  final count = stopTimes.length;
  if (count < 2) {
    return null;
  }

  final first = stopTimes[0];
  final last = stopTimes[count - 1];
  if (targetSec < first.departureSec || targetSec > last.arrivalSec) {
    return null;
  }

  // Binary search indeks terbesar i dengan stopTimes[i].arrivalSec <= targetSec.
  var lo = 0;
  var hi = count - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (stopTimes[mid].arrivalSec <= targetSec) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }

  final curr = stopTimes[lo];

  // Jika sedang berhenti di halte/stasiun, posisi tepat di shapeDistRatio halte tersebut.
  if (targetSec <= curr.departureSec || lo >= count - 1) {
    final nextIdx = lo < count - 1 ? lo + 1 : lo;
    final nextStop = stopTimes[nextIdx];
    final eta = nextStop.arrivalSec - targetSec;
    return StopTimeProgress(
      ratio: curr.shapeDistRatio,
      nextStopIndex: nextIdx,
      nextStopId: nextStop.stopId,
      nextStopSequence: nextStop.stopSequence,
      etaNextStopSec: eta < 0 ? 0 : eta,
    );
  }

  final next = stopTimes[lo + 1];
  final segDuration = next.arrivalSec - curr.departureSec;
  double ratio;
  if (segDuration <= 0) {
    ratio = next.shapeDistRatio;
  } else {
    final fraction = (targetSec - curr.departureSec) / segDuration;
    final clamped = fraction < 0.0 ? 0.0 : (fraction > 1.0 ? 1.0 : fraction);
    ratio = curr.shapeDistRatio + clamped * (next.shapeDistRatio - curr.shapeDistRatio);
  }
  final eta = next.arrivalSec - targetSec;

  return StopTimeProgress(
    ratio: ratio,
    nextStopIndex: lo + 1,
    nextStopId: next.stopId,
    nextStopSequence: next.stopSequence,
    etaNextStopSec: eta < 0 ? 0 : eta,
  );
}

// Fungsi murni penginterpolasi armada untuk trip timetable dan frekuensi headway.
List<VehicleEstimate> estimateVehiclesFromActiveTrips(
  List<ActiveTripForEstimation> activeTrips,
  TransitFeedQuery params, {
  Map<int, DecodedPolyline>? polylineCache,
  Map<int, String>? stopNamesById,
  FreshnessLevel freshness = FreshnessLevel.fresh,
}) {
  if (activeTrips.isEmpty || params.modes.isEmpty) {
    return const <VehicleEstimate>[];
  }

  final modeSet = params.modes.toSet();
  final serviceTime = getJakartaServiceTime(params.nowMs);
  final cache = polylineCache ?? <int, DecodedPolyline>{};
  final seenIds = <String>{};
  final results = <VehicleEstimate>[];

  for (var i = 0; i < activeTrips.length; i += 1) {
    final trip = activeTrips[i];
    if (!modeSet.contains(trip.mode)) {
      continue;
    }
    if (trip.stopTimes.length < 2 || trip.encodedPolyline.isEmpty) {
      continue;
    }

    var decoded = cache[trip.shapeId];
    if (decoded == null) {
      decoded = preparePolyline(trip.encodedPolyline);
      cache[trip.shapeId] = decoded;
    }
    if (decoded.points.isEmpty) {
      continue;
    }

    final nowServiceSec = trip.serviceDayOffset == -1
        ? serviceTime.prevServiceSeconds
        : serviceTime.secondsSinceMidnight;
    final daySuffix = trip.serviceDayOffset == -1 ? '-prev' : '';

    if (!trip.isFrequencyBased) {
      final progress = computeStopTimeProgress(trip.stopTimes, nowServiceSec);
      if (progress == null) {
        continue;
      }

      final pos = interpolateAlongPolyline(decoded, progress.ratio);
      if (pos == null || !isPointInBounds(pos.latitude, pos.longitude, params.bounds)) {
        continue;
      }

      final id = 'tt-${trip.tripId}$daySuffix';
      if (!seenIds.add(id)) {
        continue;
      }

      results.add(
        VehicleEstimate(
          id: id,
          tripId: trip.tripId,
          routeId: trip.routeId,
          mode: trip.mode,
          routeShortName: trip.routeShortName,
          routeColor: trip.routeColor,
          headsign: trip.headsign,
          latitude: pos.latitude,
          longitude: pos.longitude,
          bearing: pos.bearing,
          progressRatio: pos.ratio,
          nextStopId: progress.nextStopId,
          nextStopName: stopNamesById?[progress.nextStopId],
          nextStopSequence: progress.nextStopSequence,
          etaNextStopSec: progress.etaNextStopSec,
          isFrequencyBased: false,
          isRail: trip.mode.isRail,
          freshness: freshness,
          routeLongName: trip.routeLongName,
          baseFareIdr: trip.baseFareIdr,
          dataFreshness: DataFreshness.scheduleEstimate,
          updatedAtMs: params.nowMs,
        ),
      );
      continue;
    }

    final firstStop = trip.stopTimes.first;
    final lastStop = trip.stopTimes.last;
    final templateOriginDep = firstStop.departureSec;
    final tripDuration = lastStop.arrivalSec - templateOriginDep;
    if (tripDuration <= 0 || trip.frequencies.isEmpty) {
      continue;
    }

    for (var fIdx = 0; fIdx < trip.frequencies.length; fIdx += 1) {
      final freq = trip.frequencies[fIdx];
      if (freq.headwaySec <= 0) {
        continue;
      }

      final earliestDispatch = math.max(freq.startSec, nowServiceSec - tripDuration);
      final latestDispatch = math.min(freq.endSec, nowServiceSec);
      if (earliestDispatch > latestDispatch) {
        continue;
      }

      final kMin = math.max(
        0,
        ((earliestDispatch - freq.startSec) / freq.headwaySec).ceil(),
      );
      final kMax = ((latestDispatch - freq.startSec) / freq.headwaySec).floor();
      if (kMin > kMax) {
        continue;
      }

      final boundedMax = math.min(kMax, kMin + _maxVehiclesPerFrequencyWindow - 1);
      for (var k = kMin; k <= boundedMax; k += 1) {
        final dispatchSec = freq.startSec + k * freq.headwaySec;
        final elapsed = nowServiceSec - dispatchSec;
        if (elapsed < 0 || elapsed > tripDuration) {
          continue;
        }

        final progress = computeStopTimeProgress(
          trip.stopTimes,
          templateOriginDep + elapsed,
        );
        if (progress == null) {
          continue;
        }

        final pos = interpolateAlongPolyline(decoded, progress.ratio);
        if (pos == null || !isPointInBounds(pos.latitude, pos.longitude, params.bounds)) {
          continue;
        }

        final id = 'fq-${trip.tripId}-$dispatchSec$daySuffix';
        if (!seenIds.add(id)) {
          continue;
        }

        results.add(
          VehicleEstimate(
            id: id,
            tripId: trip.tripId,
            routeId: trip.routeId,
            mode: trip.mode,
            routeShortName: trip.routeShortName,
            routeColor: trip.routeColor,
            headsign: trip.headsign,
            latitude: pos.latitude,
            longitude: pos.longitude,
            bearing: pos.bearing,
            progressRatio: pos.ratio,
            nextStopId: progress.nextStopId,
            nextStopName: stopNamesById?[progress.nextStopId],
            nextStopSequence: progress.nextStopSequence,
            etaNextStopSec: progress.etaNextStopSec,
            isFrequencyBased: true,
            isRail: trip.mode.isRail,
            freshness: freshness,
            routeLongName: trip.routeLongName,
            baseFareIdr: trip.baseFareIdr,
            dataFreshness: DataFreshness.scheduleEstimate,
            updatedAtMs: params.nowMs,
            headwaySec: freq.headwaySec,
          ),
        );
      }
    }
  }

  return results;
}

int _gridCellKey(
  double lat,
  double lon,
  ViewportBounds bounds,
  int gridCols,
  int gridRows,
) {
  final spanLon = math.max(1e-6, bounds.east - bounds.west);
  final spanLat = math.max(1e-6, bounds.north - bounds.south);
  final col = (((lon - bounds.west) / spanLon) * gridCols)
      .floor()
      .clamp(0, gridCols - 1);
  final row = (((lat - bounds.south) / spanLat) * gridRows)
      .floor()
      .clamp(0, gridRows - 1);
  return row * gridCols + col;
}

List<VehicleEstimate> _pickGridBalanced(
  List<VehicleEstimate> candidates,
  ViewportBounds bounds,
  int limit, {
  required int gridCols,
  required int gridRows,
}) {
  if (limit <= 0 || candidates.isEmpty) {
    return const <VehicleEstimate>[];
  }
  if (candidates.length <= limit) {
    return candidates;
  }

  // Kelompokkan deterministik per sel grid, urutkan per id agar titik tidak loncat saat tick berikutnya.
  final buckets = <int, List<VehicleEstimate>>{};
  for (var i = 0; i < candidates.length; i += 1) {
    final vehicle = candidates[i];
    final key = _gridCellKey(
      vehicle.latitude,
      vehicle.longitude,
      bounds,
      gridCols,
      gridRows,
    );
    (buckets[key] ??= <VehicleEstimate>[]).add(vehicle);
  }

  final sortedKeys = buckets.keys.toList()..sort();
  for (final key in sortedKeys) {
    buckets[key]!.sort((VehicleEstimate a, VehicleEstimate b) => a.id.compareTo(b.id));
  }

  // Ambil round-robin antar sel agar sebaran spasial tetap merata.
  final selected = <VehicleEstimate>[];
  var depth = 0;
  while (selected.length < limit) {
    var addedAny = false;
    for (final key in sortedKeys) {
      final list = buckets[key]!;
      if (depth < list.length) {
        selected.add(list[depth]);
        addedAny = true;
        if (selected.length >= limit) {
          break;
        }
      }
    }
    if (!addedAny) {
      break;
    }
    depth += 1;
  }

  return selected;
}

// Spatial thinning deterministik agar semua moda tetap terlihat tanpa membebani GPU Exynos 850.
// Saat zoom < 13: batas aman ~450 titik (utamakan kereta + TJ BRT, lalu sampel seimbang TJ Non-BRT & Mikrotrans).
// Saat zoom >= 13: batas aman ~600 titik dengan sebaran merata bila melebihi batas.
List<VehicleEstimate> thinVehiclesForViewport(
  List<VehicleEstimate> vehicles,
  ViewportBounds bounds, {
  required double zoom,
  int lowZoomCap = defaultLowZoomVehicleCap,
  int highZoomCap = defaultHighZoomVehicleCap,
}) {
  if (vehicles.isEmpty) {
    return const <VehicleEstimate>[];
  }

  final isDetailZoom = zoom >= detailZoomThreshold;
  final cap = isDetailZoom ? highZoomCap : lowZoomCap;
  if (vehicles.length <= cap) {
    return vehicles;
  }

  final railVehicles = <VehicleEstimate>[];
  final brtVehicles = <VehicleEstimate>[];
  final nonBrtVehicles = <VehicleEstimate>[];
  final mikroVehicles = <VehicleEstimate>[];

  for (var i = 0; i < vehicles.length; i += 1) {
    final v = vehicles[i];
    if (v.isRail) {
      railVehicles.add(v);
    } else if (v.mode == TransitMode.tjBrt) {
      brtVehicles.add(v);
    } else if (v.mode == TransitMode.tjNonBrt) {
      nonBrtVehicles.add(v);
    } else {
      mikroVehicles.add(v);
    }
  }

  railVehicles.sort((VehicleEstimate a, VehicleEstimate b) => a.id.compareTo(b.id));
  brtVehicles.sort((VehicleEstimate a, VehicleEstimate b) => a.id.compareTo(b.id));
  nonBrtVehicles.sort((VehicleEstimate a, VehicleEstimate b) => a.id.compareTo(b.id));
  mikroVehicles.sort((VehicleEstimate a, VehicleEstimate b) => a.id.compareTo(b.id));

  final gridCols = isDetailZoom ? 28 : 22;
  final gridRows = isDetailZoom ? 28 : 22;

  // Sisihkan ruang minimal bagi bus pengumpan bila hadir agar semua 6 moda tetap tampil saat zoom out.
  final hasNonBrt = nonBrtVehicles.isNotEmpty;
  final hasMikro = mikroVehicles.isNotEmpty;
  final feederTypesPresent = (hasNonBrt ? 1 : 0) + (hasMikro ? 1 : 0);
  final minReservePerFeeder = isDetailZoom ? 0 : math.min(55, cap ~/ 6);
  final maxPrimaryQuota =
      math.max(0, cap - feederTypesPresent * minReservePerFeeder);

  final result = <VehicleEstimate>[];

  // Utamakan armada rel agar koridor KRL, MRT, dan LRT utuh.
  final railQuota = math.min(
    railVehicles.length,
    math.max(math.min(120, maxPrimaryQuota), maxPrimaryQuota ~/ 2),
  );
  final chosenRail = _pickGridBalanced(
    railVehicles,
    bounds,
    railVehicles.length <= maxPrimaryQuota ? railVehicles.length : railQuota,
    gridCols: gridCols,
    gridRows: gridRows,
  );
  result.addAll(chosenRail);

  final remainingAfterRail = math.max(0, maxPrimaryQuota - result.length);
  final chosenBrt = _pickGridBalanced(
    brtVehicles,
    bounds,
    remainingAfterRail,
    gridCols: gridCols,
    gridRows: gridRows,
  );
  result.addAll(chosenBrt);

  var remaining = math.max(0, cap - result.length);
  if (remaining > 0 && (hasNonBrt || hasMikro)) {
    if (hasNonBrt && hasMikro) {
      final nonBrtShare = math.min(nonBrtVehicles.length, remaining ~/ 2);
      final mikroShare = math.min(mikroVehicles.length, remaining - nonBrtShare);
      final adjustedNonBrt = math.min(
        nonBrtVehicles.length,
        remaining - mikroShare,
      );
      result.addAll(
        _pickGridBalanced(
          nonBrtVehicles,
          bounds,
          adjustedNonBrt,
          gridCols: gridCols,
          gridRows: gridRows,
        ),
      );
      result.addAll(
        _pickGridBalanced(
          mikroVehicles,
          bounds,
          mikroShare,
          gridCols: gridCols,
          gridRows: gridRows,
        ),
      );
    } else if (hasNonBrt) {
      result.addAll(
        _pickGridBalanced(
          nonBrtVehicles,
          bounds,
          remaining,
          gridCols: gridCols,
          gridRows: gridRows,
        ),
      );
    } else {
      result.addAll(
        _pickGridBalanced(
          mikroVehicles,
          bounds,
          remaining,
          gridCols: gridCols,
          gridRows: gridRows,
        ),
      );
    }
  }

  // Bila masih ada sisa kuota dari feeder yang sedikit, isi ulang dari primary yang terpotong.
  remaining = math.max(0, cap - result.length);
  if (remaining > 0) {
    final chosenIds = result.map((VehicleEstimate v) => v.id).toSet();
    final overflow = <VehicleEstimate>[
      for (final v in railVehicles)
        if (!chosenIds.contains(v.id)) v,
      for (final v in brtVehicles)
        if (!chosenIds.contains(v.id)) v,
      for (final v in nonBrtVehicles)
        if (!chosenIds.contains(v.id)) v,
      for (final v in mikroVehicles)
        if (!chosenIds.contains(v.id)) v,
    ];
    result.addAll(
      _pickGridBalanced(
        overflow,
        bounds,
        remaining,
        gridCols: gridCols,
        gridRows: gridRows,
      ),
    );
  }

  return result;
}

double _estimateZoomFromBounds(ViewportBounds bounds) {
  final spanLon = (bounds.east - bounds.west).abs();
  final spanLat = (bounds.north - bounds.south).abs();
  final maxSpan = math.max(spanLon, spanLat);
  return maxSpan <= _heuristicLowZoomSpanDeg ? detailZoomThreshold : 11.5;
}

bool _boundsContains(ViewportBounds outer, ViewportBounds inner) {
  return outer.west <= inner.west &&
      outer.south <= inner.south &&
      outer.east >= inner.east &&
      outer.north >= inner.north;
}

String _modesCacheKey(List<TransitMode> modes) {
  final names = modes.map((TransitMode m) => m.dbValue).toSet().toList()
    ..sort();
  return names.join(',');
}

class ScheduleFeedProvider implements TransitFeedProvider {
  ScheduleFeedProvider(
    this._repository, {
    Map<int, String>? stopNamesById,
    this.enableSpatialThinning = true,
    this.enableTripCache = true,
  }) : _externalStopNames = stopNamesById;

  final TransitRepository _repository;
  final Map<int, String>? _externalStopNames;
  final bool enableSpatialThinning;
  final bool enableTripCache;
  final Map<int, DecodedPolyline> _polylineCache = <int, DecodedPolyline>{};
  final Map<int, String> _shapePolylineCache = <int, String>{};
  final Map<int, int> _tripShapeIdCache = <int, int>{};
  final Map<int, List<FrequencyRecord>> _tripFrequenciesCache =
      <int, List<FrequencyRecord>>{};
  List<ActiveTripForEstimation>? _cachedActiveTrips;
  ViewportBounds? _cachedTripsBounds;
  int? _cachedTimeBucket;
  String? _cachedModesKey;

  @override
  DataFreshness get freshness => DataFreshness.scheduleEstimate;

  @override
  Future<List<VehicleEstimate>> getVehicles(TransitFeedQuery params) {
    return getVehiclesWithZoom(
      params,
      zoom: _estimateZoomFromBounds(params.bounds),
    );
  }

  // Mengambil armada terestimasi dengan nilai zoom kamera eksplisit agar thinning Exynos 850 presisi.
  Future<List<VehicleEstimate>> getVehiclesWithZoom(
    TransitFeedQuery params, {
    required double zoom,
  }) async {
    if (params.modes.isEmpty) {
      return const <VehicleEstimate>[];
    }

    final timeBucket = params.nowMs ~/ 120000;
    final modesKey = _modesCacheKey(params.modes);
    List<ActiveTripForEstimation> activeTrips;

    if (enableTripCache &&
        _cachedActiveTrips != null &&
        _cachedTripsBounds != null &&
        _cachedTimeBucket == timeBucket &&
        _cachedModesKey == modesKey &&
        _boundsContains(_cachedTripsBounds!, params.bounds)) {
      activeTrips = _cachedActiveTrips!;
    } else {
      final expandedBounds = params.bounds.expandedBy(0.02);
      activeTrips = await _repository.getActiveTripsInBounds(
        TransitFeedQuery(
          nowMs: params.nowMs,
          bounds: expandedBounds,
          modes: params.modes,
        ),
      );
      if (enableTripCache) {
        _cachedActiveTrips = activeTrips;
        _cachedTripsBounds = expandedBounds;
        _cachedTimeBucket = timeBucket;
        _cachedModesKey = modesKey;
      }
      for (var i = 0; i < activeTrips.length; i += 1) {
        final trip = activeTrips[i];
        _shapePolylineCache[trip.shapeId] = trip.encodedPolyline;
        _tripShapeIdCache[trip.tripId] = trip.shapeId;
        if (trip.isFrequencyBased && trip.frequencies.isNotEmpty) {
          _tripFrequenciesCache[trip.tripId] = trip.frequencies;
        }
      }
    }

    final raw = estimateVehiclesFromActiveTrips(
      activeTrips,
      params,
      polylineCache: _polylineCache,
      stopNamesById: _externalStopNames,
    );

    if (!enableSpatialThinning) {
      return raw;
    }
    return thinVehiclesForViewport(raw, params.bounds, zoom: zoom);
  }

  @override
  Future<VehicleRouteDetail?> getVehicleRouteDetail(
    VehicleEstimate vehicle, {
    required int nowMs,
  }) async {
    final fromSeq = vehicle.nextStopSequence ?? 1;
    final upcomingStops = await _repository.getUpcomingStopsForTrip(
      tripId: vehicle.tripId,
      fromStopSequence: fromSeq,
      nowMs: nowMs,
    );

    var encodedPolyline = _lookupCachedPolyline(vehicle.tripId);
    final needFrequencyFetch =
        vehicle.isFrequencyBased &&
        vehicle.headwaySec == null &&
        !_tripFrequenciesCache.containsKey(vehicle.tripId);
    if (encodedPolyline == null || needFrequencyFetch) {
      final routeBounds = _boundsAroundVehicle(vehicle);
      final trips = await _repository.getActiveTripsInBounds(
        TransitFeedQuery(
          nowMs: nowMs,
          bounds: routeBounds,
          modes: <TransitMode>[vehicle.mode],
        ),
      );
      for (final trip in trips) {
        _shapePolylineCache[trip.shapeId] = trip.encodedPolyline;
        _tripShapeIdCache[trip.tripId] = trip.shapeId;
        if (trip.isFrequencyBased && trip.frequencies.isNotEmpty) {
          _tripFrequenciesCache[trip.tripId] = trip.frequencies;
        }
        if (trip.tripId == vehicle.tripId) {
          encodedPolyline = trip.encodedPolyline;
        }
      }
    }

    final headwaySec =
        vehicle.headwaySec ??
        (vehicle.isFrequencyBased
            ? _resolveActiveHeadway(vehicle.tripId, nowMs)
            : null);

    return VehicleRouteDetail(
      vehicle: vehicle,
      encodedPolyline: encodedPolyline,
      upcomingStops: upcomingStops,
      headwaySec: headwaySec,
    );
  }

  int? _resolveActiveHeadway(int tripId, int nowMs) {
    final freqs = _tripFrequenciesCache[tripId];
    if (freqs == null || freqs.isEmpty) {
      return null;
    }
    final jst = getJakartaServiceTime(nowMs);
    int? fallback;
    for (final targetSec in <int>[
      jst.secondsSinceMidnight,
      jst.prevServiceSeconds,
    ]) {
      for (final fq in freqs) {
        if (fq.headwaySec <= 0) {
          continue;
        }
        fallback ??= fq.headwaySec;
        if (targetSec >= fq.startSec && targetSec <= fq.endSec) {
          return fq.headwaySec;
        }
      }
    }
    return fallback;
  }

  String? _lookupCachedPolyline(int tripId) {
    final shapeId = _tripShapeIdCache[tripId];
    if (shapeId == null) {
      return null;
    }
    return _shapePolylineCache[shapeId];
  }

  ViewportBounds _boundsAroundVehicle(VehicleEstimate vehicle) {
    return ViewportBounds(
      west: vehicle.longitude - 0.15,
      south: vehicle.latitude - 0.15,
      east: vehicle.longitude + 0.15,
      north: vehicle.latitude + 0.15,
    );
  }

  void clearCache() {
    _polylineCache.clear();
    _shapePolylineCache.clear();
    _tripShapeIdCache.clear();
    _tripFrequenciesCache.clear();
    _cachedActiveTrips = null;
    _cachedTripsBounds = null;
    _cachedTimeBucket = null;
    _cachedModesKey = null;
  }
}
