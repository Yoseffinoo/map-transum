// Mesin perencana rute multimodal RAPTOR murni Dart (bisa dijalankan di Isolate.run).
// Melengkapi setiap TransitLeg dengan intermediateStops dan 3 jadwal armada berikutnya,
// serta menyediakan computeActiveTripProgress untuk Mode Pantau GPS foreground.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../feed/schedule_estimator.dart';
import '../models/transit_models.dart';
import 'haversine.dart';

const int _infTime = 0x3fffffff;
const int defaultMaxTransfers = 3;
const double defaultMaxTransferWalkMeters = maxTransferWalkMeters;
const double defaultMaxAccessWalkMeters = 800.0;
const double defaultMaxEgressWalkMeters = 800.0;
const int defaultMaxItineraries = 5;
const int _maxNextDeparturesPerLeg = 3;
const double _arrivalThresholdMeters = 100.0;
const double _walkArrivalThresholdMeters = 50.0;

class _PreparedTimetableTrip {
  const _PreparedTimetableTrip({
    required this.tripId,
    required this.headsign,
    required this.shapeId,
    required this.arrivalSecs,
    required this.departureSecs,
    required this.pickupTypes,
    required this.dropOffTypes,
    required this.shapeDistRatios,
  });

  final int tripId;
  final String headsign;
  final int? shapeId;
  final Int32List arrivalSecs;
  final Int32List departureSecs;
  final Uint8List pickupTypes;
  final Uint8List dropOffTypes;
  final Float64List shapeDistRatios;
}

class _PreparedFrequencyTrip {
  const _PreparedFrequencyTrip({
    required this.tripId,
    required this.headsign,
    required this.shapeId,
    required this.originDepSec,
    required this.arrivalOffsets,
    required this.departureOffsets,
    required this.pickupTypes,
    required this.dropOffTypes,
    required this.shapeDistRatios,
    required this.frequencies,
  });

  final int tripId;
  final String headsign;
  final int? shapeId;
  final int originDepSec;
  final Int32List arrivalOffsets;
  final Int32List departureOffsets;
  final Uint8List pickupTypes;
  final Uint8List dropOffTypes;
  final Float64List shapeDistRatios;
  final List<FrequencyRecord> frequencies;
}

class _RaptorPattern {
  const _RaptorPattern({
    required this.route,
    required this.stopIndices,
    required this.stopSequences,
    required this.timetableTrips,
    required this.frequencyTrips,
  });

  final RouteRecord route;
  final Int32List stopIndices;
  final Int32List stopSequences;
  final List<_PreparedTimetableTrip> timetableTrips;
  final List<_PreparedFrequencyTrip> frequencyTrips;
}

class _StopPatternRef {
  const _StopPatternRef({
    required this.patternIdx,
    required this.stopPos,
  });

  final int patternIdx;
  final int stopPos;
}

class _PreparedTransfer {
  const _PreparedTransfer({
    required this.toStopIdx,
    required this.walkDistM,
    required this.walkSec,
    required this.source,
  });

  final int toStopIdx;
  final int walkDistM;
  final int walkSec;
  final TransferSource source;
}

class _RaptorIndex {
  const _RaptorIndex({
    required this.stops,
    required this.stopIdToIdx,
    required this.patterns,
    required this.patternsAtStop,
    required this.transfersFromStop,
    required this.minSameStopTransferSec,
    required this.shapeById,
  });

  final List<StopRecord> stops;
  final Map<int, int> stopIdToIdx;
  final List<_RaptorPattern> patterns;
  final List<List<_StopPatternRef>> patternsAtStop;
  final List<List<_PreparedTransfer>> transfersFromStop;
  final Int32List minSameStopTransferSec;
  final Map<int, String> shapeById;
}

class _PatternBucket {
  _PatternBucket({
    required this.route,
    required this.stopIndices,
    required this.stopSequences,
  });

  final RouteRecord route;
  final Int32List stopIndices;
  final Int32List stopSequences;
  final List<_PreparedTimetableTrip> timetableTrips = <_PreparedTimetableTrip>[];
  final List<_PreparedFrequencyTrip> frequencyTrips = <_PreparedFrequencyTrip>[];
}

sealed class _StepParent {
  const _StepParent();
}

final class _AccessParent extends _StepParent {
  const _AccessParent({
    required this.walkDistM,
    required this.walkSec,
    required this.departSec,
    required this.arriveSec,
  });

  final int walkDistM;
  final int walkSec;
  final int departSec;
  final int arriveSec;
}

final class _TransitParent extends _StepParent {
  const _TransitParent({
    required this.patternIdx,
    required this.tripId,
    required this.headsign,
    required this.shapeId,
    required this.boardStopIdx,
    required this.boardPos,
    required this.boardSec,
    required this.alightStopIdx,
    required this.alightPos,
    required this.alightSec,
    required this.prevRound,
    required this.isFrequencyBased,
    required this.headwaySec,
    required this.dispatchSec,
    required this.boardShapeDistRatio,
    required this.alightShapeDistRatio,
  });

  final int patternIdx;
  final int tripId;
  final String headsign;
  final int? shapeId;
  final int boardStopIdx;
  final int boardPos;
  final int boardSec;
  final int alightStopIdx;
  final int alightPos;
  final int alightSec;
  final int prevRound;
  final bool isFrequencyBased;
  final int? headwaySec;
  final int dispatchSec;
  final double? boardShapeDistRatio;
  final double? alightShapeDistRatio;
}

final class _TransferParent extends _StepParent {
  const _TransferParent({
    required this.fromStopIdx,
    required this.walkDistM,
    required this.walkSec,
    required this.departSec,
    required this.arriveSec,
    required this.round,
  });

  final int fromStopIdx;
  final int walkDistM;
  final int walkSec;
  final int departSec;
  final int arriveSec;
  final int round;
}

class _EgressWalk {
  const _EgressWalk({
    required this.walkDistM,
    required this.walkSec,
  });

  final int walkDistM;
  final int walkSec;
}

class _RoundCandidate {
  const _RoundCandidate({
    required this.round,
    required this.stopIdx,
    required this.finalArrivalSec,
  });

  final int round;
  final int stopIdx;
  final int finalArrivalSec;
}

class _FrequencyDispatch {
  const _FrequencyDispatch({
    required this.dispatchSec,
    required this.headwaySec,
  });

  final int dispatchSec;
  final int headwaySec;
}

// Payload immutable untuk dijalankan di dalam Isolate.run(...) maupun unit test Dart murni.
class RaptorComputeRequest {
  const RaptorComputeRequest({
    required this.snapshot,
    required this.origin,
    required this.destination,
    required this.departureSec,
    this.maxTransfers = defaultMaxTransfers,
    this.maxTransferWalkMeters = defaultMaxTransferWalkMeters,
    this.maxAccessWalkMeters = defaultMaxAccessWalkMeters,
    this.maxEgressWalkMeters = defaultMaxEgressWalkMeters,
    this.maxItineraries = defaultMaxItineraries,
  });

  final RoutingNetworkSnapshot snapshot;
  final TripEndpoint origin;
  final TripEndpoint destination;
  final int departureSec;
  final int maxTransfers;
  final double maxTransferWalkMeters;
  final double maxAccessWalkMeters;
  final double maxEgressWalkMeters;
  final int maxItineraries;
}

class PlanTripParams {
  const PlanTripParams({
    required this.origin,
    required this.destination,
    this.departureMs,
    this.modes,
    this.maxTransfers = defaultMaxTransfers,
    this.maxTransferWalkMeters = defaultMaxTransferWalkMeters,
    this.maxAccessWalkMeters = defaultMaxAccessWalkMeters,
    this.maxEgressWalkMeters = defaultMaxEgressWalkMeters,
    this.maxItineraries = defaultMaxItineraries,
    this.allowRadiusExpansion = true,
  });

  final TripEndpoint origin;
  final TripEndpoint destination;
  final int? departureMs;
  final List<TransitMode>? modes;
  final int maxTransfers;
  final double maxTransferWalkMeters;
  final double maxAccessWalkMeters;
  final double maxEgressWalkMeters;
  final int maxItineraries;
  final bool allowRadiusExpansion;
}

final Expando<_RaptorIndex> _indexCache = Expando<_RaptorIndex>('raptorIndex');

bool _isFifoPair(
  _PreparedTimetableTrip earlier,
  _PreparedTimetableTrip later,
) {
  final len = earlier.arrivalSecs.length;
  for (var i = 0; i < len; i += 1) {
    if (earlier.departureSecs[i] > later.departureSecs[i] ||
        earlier.arrivalSecs[i] > later.arrivalSecs[i]) {
      return false;
    }
  }
  return true;
}

// Memecah trip dalam satu pola menjadi rantai FIFO agar trip cepat yang menyalip tidak tertutup.
List<List<_PreparedTimetableTrip>> _splitIntoFifoChains(
  List<_PreparedTimetableTrip> trips,
) {
  if (trips.length <= 1) {
    return <List<_PreparedTimetableTrip>>[trips];
  }
  final lastIdx = trips.first.arrivalSecs.length - 1;
  trips.sort((_PreparedTimetableTrip a, _PreparedTimetableTrip b) {
    final depCmp = a.departureSecs[0].compareTo(b.departureSecs[0]);
    if (depCmp != 0) {
      return depCmp;
    }
    return a.arrivalSecs[lastIdx].compareTo(b.arrivalSecs[lastIdx]);
  });

  final chains = <List<_PreparedTimetableTrip>>[];
  for (final trip in trips) {
    var placed = false;
    for (final chain in chains) {
      if (_isFifoPair(chain.last, trip)) {
        chain.add(trip);
        placed = true;
        break;
      }
    }
    if (!placed) {
      chains.add(<_PreparedTimetableTrip>[trip]);
    }
  }
  return chains;
}

_RaptorIndex _buildRaptorIndex(RoutingNetworkSnapshot snapshot) {
  final cached = _indexCache[snapshot];
  if (cached != null) {
    return cached;
  }

  final stops = snapshot.stops;
  final numStops = stops.length;
  final stopIdToIdx = <int, int>{};
  for (var i = 0; i < numStops; i += 1) {
    stopIdToIdx[stops[i].id] = i;
  }

  final routeById = <int, RouteRecord>{};
  for (final route in snapshot.routes) {
    routeById[route.id] = route;
  }

  final shapeById = <int, String>{};
  for (final shape in snapshot.shapes) {
    shapeById[shape.id] = shape.encodedPolyline;
  }

  final stopTimesByTrip = <int, List<StopTimeRecord>>{};
  for (final st in snapshot.stopTimes) {
    stopTimesByTrip.putIfAbsent(st.tripId, () => <StopTimeRecord>[]).add(st);
  }

  final freqsByTrip = <int, List<FrequencyRecord>>{};
  for (final fq in snapshot.frequencies) {
    if (fq.headwaySec <= 0) {
      continue;
    }
    freqsByTrip.putIfAbsent(fq.tripId, () => <FrequencyRecord>[]).add(fq);
  }

  final patternBuckets = <String, _PatternBucket>{};

  for (final trip in snapshot.trips) {
    final route = routeById[trip.routeId];
    if (route == null) {
      continue;
    }
    final rawStopTimes = stopTimesByTrip[trip.id];
    if (rawStopTimes == null || rawStopTimes.length < 2) {
      continue;
    }

    var needsSort = false;
    for (var j = 1; j < rawStopTimes.length; j += 1) {
      if (rawStopTimes[j].stopSequence < rawStopTimes[j - 1].stopSequence) {
        needsSort = true;
        break;
      }
    }
    final orderedStopTimes = needsSort
        ? (List<StopTimeRecord>.from(rawStopTimes)
            ..sort(
              (StopTimeRecord a, StopTimeRecord b) =>
                  a.stopSequence.compareTo(b.stopSequence),
            ))
        : rawStopTimes;

    final len = orderedStopTimes.length;
    final stopIndices = Int32List(len);
    final stopSequences = Int32List(len);
    final arrivalSecs = Int32List(len);
    final departureSecs = Int32List(len);
    final pickupTypes = Uint8List(len);
    final dropOffTypes = Uint8List(len);
    final shapeDistRatios = Float64List(len);

    var allValid = true;
    final keyParts = <int>[];
    final permParts = StringBuffer();
    for (var j = 0; j < len; j += 1) {
      final st = orderedStopTimes[j];
      final stopIdx = stopIdToIdx[st.stopId];
      if (stopIdx == null) {
        allValid = false;
        break;
      }
      stopIndices[j] = stopIdx;
      stopSequences[j] = st.stopSequence;
      arrivalSecs[j] = st.arrivalSec;
      departureSecs[j] = st.departureSec;
      pickupTypes[j] = st.pickupType;
      dropOffTypes[j] = st.dropOffType;
      shapeDistRatios[j] = st.shapeDistRatio;
      keyParts.add(stopIdx);
      permParts.write(
        (st.pickupType == 1 ? 1 : 0) | (st.dropOffType == 1 ? 2 : 0),
      );
    }
    if (!allValid) {
      continue;
    }

    final signature = '${route.id}|${keyParts.join(',')}|$permParts';
    final bucket = patternBuckets.putIfAbsent(
      signature,
      () => _PatternBucket(
        route: route,
        stopIndices: stopIndices,
        stopSequences: stopSequences,
      ),
    );

    if (trip.isFrequencyBased) {
      final freqsRaw = freqsByTrip[trip.id];
      if (freqsRaw == null || freqsRaw.isEmpty) {
        continue;
      }
      final freqs = List<FrequencyRecord>.from(freqsRaw)
        ..sort(
          (FrequencyRecord a, FrequencyRecord b) =>
              a.startSec.compareTo(b.startSec),
        );
      final originDep = departureSecs[0];
      final arrivalOffsets = Int32List(len);
      final departureOffsets = Int32List(len);
      for (var j = 0; j < len; j += 1) {
        arrivalOffsets[j] = arrivalSecs[j] - originDep;
        departureOffsets[j] = departureSecs[j] - originDep;
      }
      bucket.frequencyTrips.add(
        _PreparedFrequencyTrip(
          tripId: trip.id,
          headsign: trip.headsign,
          shapeId: trip.shapeId,
          originDepSec: originDep,
          arrivalOffsets: arrivalOffsets,
          departureOffsets: departureOffsets,
          pickupTypes: pickupTypes,
          dropOffTypes: dropOffTypes,
          shapeDistRatios: shapeDistRatios,
          frequencies: freqs,
        ),
      );
    } else {
      bucket.timetableTrips.add(
        _PreparedTimetableTrip(
          tripId: trip.id,
          headsign: trip.headsign,
          shapeId: trip.shapeId,
          arrivalSecs: arrivalSecs,
          departureSecs: departureSecs,
          pickupTypes: pickupTypes,
          dropOffTypes: dropOffTypes,
          shapeDistRatios: shapeDistRatios,
        ),
      );
    }
  }

  final patterns = <_RaptorPattern>[];
  final patternsAtStop = List<List<_StopPatternRef>>.generate(
    numStops,
    (_) => <_StopPatternRef>[],
  );

  void registerPattern(_RaptorPattern pattern) {
    final patternIdx = patterns.length;
    patterns.add(pattern);
    final seenInPattern = <int>{};
    for (var pos = 0; pos < pattern.stopIndices.length; pos += 1) {
      final stopIdx = pattern.stopIndices[pos];
      if (seenInPattern.add(stopIdx)) {
        patternsAtStop[stopIdx].add(
          _StopPatternRef(patternIdx: patternIdx, stopPos: pos),
        );
      }
    }
  }

  for (final bucket in patternBuckets.values) {
    if (bucket.timetableTrips.isEmpty && bucket.frequencyTrips.isEmpty) {
      continue;
    }
    if (bucket.timetableTrips.isNotEmpty) {
      final chains = _splitIntoFifoChains(bucket.timetableTrips);
      for (var c = 0; c < chains.length; c += 1) {
        registerPattern(
          _RaptorPattern(
            route: bucket.route,
            stopIndices: bucket.stopIndices,
            stopSequences: bucket.stopSequences,
            timetableTrips: chains[c],
            frequencyTrips: c == 0
                ? bucket.frequencyTrips
                : const <_PreparedFrequencyTrip>[],
          ),
        );
      }
    } else {
      registerPattern(
        _RaptorPattern(
          route: bucket.route,
          stopIndices: bucket.stopIndices,
          stopSequences: bucket.stopSequences,
          timetableTrips: const <_PreparedTimetableTrip>[],
          frequencyTrips: bucket.frequencyTrips,
        ),
      );
    }
  }

  final transfersFromStop = List<List<_PreparedTransfer>>.generate(
    numStops,
    (_) => <_PreparedTransfer>[],
  );
  final minSameStopTransferSec = Int32List(numStops);

  for (final tr in snapshot.transfers) {
    final fromIdx = stopIdToIdx[tr.fromStopId];
    final toIdx = stopIdToIdx[tr.toStopId];
    if (fromIdx == null || toIdx == null) {
      continue;
    }
    if (fromIdx == toIdx) {
      if (tr.walkSec > minSameStopTransferSec[fromIdx]) {
        minSameStopTransferSec[fromIdx] = tr.walkSec;
      }
      continue;
    }
    final fromStop = stops[fromIdx];
    final toStop = stops[toIdx];
    if (fromStop.isPassThroughOnly || toStop.isPassThroughOnly) {
      continue;
    }

    final directMeters = haversineDistanceMeters(
      fromStop.lat,
      fromStop.lon,
      toStop.lat,
      toStop.lon,
    );
    if (tr.source != TransferSource.gtfs &&
        directMeters > maxTransferWalkMeters) {
      continue;
    }

    final walkDistM = tr.walkDistM > 0
        ? tr.walkDistM
        : estimateWalkDistanceMeters(directMeters);
    final walkSec = tr.walkSec > 0
        ? tr.walkSec
        : estimateWalkDurationSec(
            directMeters,
            transferBufferSec: defaultTransferBufferSec,
            minSec: minTransferWalkSec,
          );

    transfersFromStop[fromIdx].add(
      _PreparedTransfer(
        toStopIdx: toIdx,
        walkDistM: walkDistM,
        walkSec: walkSec,
        source: tr.source,
      ),
    );
  }

  final built = _RaptorIndex(
    stops: stops,
    stopIdToIdx: stopIdToIdx,
    patterns: patterns,
    patternsAtStop: patternsAtStop,
    transfersFromStop: transfersFromStop,
    minSameStopTransferSec: minSameStopTransferSec,
    shapeById: shapeById,
  );
  _indexCache[snapshot] = built;
  return built;
}

_PreparedTimetableTrip? _findEarliestTimetableTrip(
  List<_PreparedTimetableTrip> trips,
  int pos,
  int readySec,
  int currentBestDepSec,
) {
  _PreparedTimetableTrip? bestTrip;
  var bestDepSec = currentBestDepSec;
  for (final trip in trips) {
    if (trip.pickupTypes[pos] == 1) {
      continue;
    }
    final depSec = trip.departureSecs[pos];
    if (depSec < readySec) {
      continue;
    }
    if (depSec < bestDepSec) {
      bestDepSec = depSec;
      bestTrip = trip;
    }
  }
  return bestTrip;
}

_FrequencyDispatch? _findEarliestFrequencyDispatch(
  List<FrequencyRecord> frequencies,
  int readySec,
  int depOffset,
) {
  var bestDispatch = _infTime;
  var bestHeadway = 0;

  for (final freq in frequencies) {
    if (freq.headwaySec <= 0) {
      continue;
    }
    final minDispatch = readySec - depOffset;
    final dispatchSec = minDispatch <= freq.startSec
        ? freq.startSec
        : freq.startSec +
            ((minDispatch - freq.startSec) / freq.headwaySec).ceil() *
                freq.headwaySec;
    if (dispatchSec <= freq.endSec && dispatchSec < bestDispatch) {
      bestDispatch = dispatchSec;
      bestHeadway = freq.headwaySec;
    }
  }
  if (bestDispatch >= _infTime) {
    return null;
  }
  return _FrequencyDispatch(dispatchSec: bestDispatch, headwaySec: bestHeadway);
}

List<LegIntermediateStop> _extractIntermediateStops(
  _RaptorIndex index,
  _RaptorPattern pattern,
  _TransitParent step,
) {
  if (step.alightPos - step.boardPos <= 1) {
    return const <LegIntermediateStop>[];
  }

  Int32List? ttArr;
  Int32List? ttDep;
  _PreparedFrequencyTrip? fqTrip;

  if (step.isFrequencyBased) {
    for (final candidate in pattern.frequencyTrips) {
      if (candidate.tripId == step.tripId) {
        fqTrip = candidate;
        break;
      }
    }
  } else {
    for (final candidate in pattern.timetableTrips) {
      if (candidate.tripId == step.tripId) {
        ttArr = candidate.arrivalSecs;
        ttDep = candidate.departureSecs;
        break;
      }
    }
  }

  final stopsList = <LegIntermediateStop>[];
  for (var pos = step.boardPos + 1; pos < step.alightPos; pos += 1) {
    final stopIdx = pattern.stopIndices[pos];
    final stop = index.stops[stopIdx];
    int arrSec;
    int depSec;
    if (fqTrip != null) {
      arrSec = step.dispatchSec + fqTrip.arrivalOffsets[pos];
      depSec = step.dispatchSec + fqTrip.departureOffsets[pos];
    } else if (ttArr != null && ttDep != null) {
      arrSec = ttArr[pos];
      depSec = ttDep[pos];
    } else {
      final totalSpan = math.max(0, step.alightSec - step.boardSec);
      final ratio = (pos - step.boardPos) / (step.alightPos - step.boardPos);
      final est = step.boardSec + (totalSpan * ratio).round();
      arrSec = est;
      depSec = est;
    }
    stopsList.add(
      LegIntermediateStop(
        stopId: stop.id,
        stopName: stop.name,
        stopSequence: pattern.stopSequences[pos],
        lat: stop.lat,
        lon: stop.lon,
        arrivalSec: arrSec,
        departureSec: depSec,
      ),
    );
  }
  return stopsList;
}

// Menghitung hingga 3 jadwal armada berikutnya untuk rute & halte naik >= boardSec dari indeks in-memory.
List<UpcomingDeparture> _computeNextDeparturesForLeg(
  _RaptorIndex index,
  int routeId,
  int boardStopIdx,
  int boardSec,
  int referenceSec,
) {
  final refs = index.patternsAtStop[boardStopIdx];
  final candidates = <UpcomingDeparture>[];

  for (final ref in refs) {
    final pattern = index.patterns[ref.patternIdx];
    if (pattern.route.id != routeId) {
      continue;
    }
    final pos = ref.stopPos;

    for (final trip in pattern.timetableTrips) {
      if (trip.pickupTypes[pos] == 1) {
        continue;
      }
      final depSec = trip.departureSecs[pos];
      if (depSec >= boardSec) {
        candidates.add(
          UpcomingDeparture(
            departureSec: depSec,
            countdownSec: math.max(0, depSec - referenceSec),
            isFrequencyBased: false,
          ),
        );
      }
    }

    for (final ftrip in pattern.frequencyTrips) {
      if (ftrip.pickupTypes[pos] == 1) {
        continue;
      }
      final depOffset = ftrip.departureOffsets[pos];
      for (final freq in ftrip.frequencies) {
        if (freq.headwaySec <= 0) {
          continue;
        }
        final minDispatch = boardSec - depOffset;
        var dispatch = minDispatch <= freq.startSec
            ? freq.startSec
            : freq.startSec +
                ((minDispatch - freq.startSec) / freq.headwaySec).ceil() *
                    freq.headwaySec;
        for (var i = 0; i < _maxNextDeparturesPerLeg && dispatch <= freq.endSec; i += 1) {
          final depSec = dispatch + depOffset;
          if (depSec >= boardSec) {
            candidates.add(
              UpcomingDeparture(
                departureSec: depSec,
                countdownSec: math.max(0, depSec - referenceSec),
                isFrequencyBased: true,
                headwaySec: freq.headwaySec,
              ),
            );
          }
          dispatch += freq.headwaySec;
        }
      }
    }
  }

  candidates.sort(
    (UpcomingDeparture a, UpcomingDeparture b) =>
        a.departureSec.compareTo(b.departureSec),
  );

  final seen = <int>{};
  final result = <UpcomingDeparture>[];
  for (final dep in candidates) {
    if (seen.add(dep.departureSec)) {
      result.add(dep);
      if (result.length >= _maxNextDeparturesPerLeg) {
        break;
      }
    }
  }
  return result;
}

Itinerary? _reconstructItinerary(
  _RaptorIndex index,
  List<List<_StepParent?>> roundParents,
  int round,
  int egressStopIdx,
  _EgressWalk egressWalk,
  TripEndpoint origin,
  TripEndpoint destination,
  int requestedDepartureSec,
  int finalArrivalSec,
) {
  final reversedSteps = <_StepParent>[];
  final visitedStates = <String>{};
  var cursorRound = round;
  var cursorStopIdx = egressStopIdx;
  var guard = 0;

  while (guard < 32) {
    guard += 1;
    final stateKey = '$cursorRound:$cursorStopIdx';
    if (!visitedStates.add(stateKey)) {
      return null;
    }
    final parent = roundParents[cursorRound][cursorStopIdx];
    if (parent == null) {
      return null;
    }
    reversedSteps.add(parent);
    if (parent is _AccessParent) {
      break;
    }
    if (parent is _TransferParent) {
      cursorStopIdx = parent.fromStopIdx;
      cursorRound = parent.round;
    } else if (parent is _TransitParent) {
      cursorStopIdx = parent.boardStopIdx;
      cursorRound = parent.prevRound;
    }
  }

  final steps = reversedSteps.reversed.toList();
  final legs = <ItineraryLeg>[];
  var totalWalkMeters = 0.0;
  var totalFareIdr = 0;
  var transitCount = 0;

  for (var i = 0; i < steps.length; i += 1) {
    final step = steps[i];

    if (step is _AccessParent) {
      if (step.walkDistM > 0) {
        final nextStep = i + 1 < steps.length ? steps[i + 1] : null;
        final firstStopIdx = nextStep is _TransitParent
            ? nextStep.boardStopIdx
            : egressStopIdx;
        final firstStop = index.stops[firstStopIdx];
        legs.add(
          WalkLeg(
            fromName: origin.label,
            toName: firstStop.name,
            fromLat: origin.latitude,
            fromLon: origin.longitude,
            toLat: firstStop.lat,
            toLon: firstStop.lon,
            distanceMeters: step.walkDistM.toDouble(),
            durationSec: step.walkSec,
          ),
        );
        totalWalkMeters += step.walkDistM;
      }
      continue;
    }

    if (step is _TransferParent) {
      final fromStop = index.stops[step.fromStopIdx];
      final nextStep = i + 1 < steps.length ? steps[i + 1] : null;
      final toStopIdx = nextStep is _TransitParent
          ? nextStep.boardStopIdx
          : egressStopIdx;
      final toStop = index.stops[toStopIdx];
      legs.add(
        WalkLeg(
          fromName: fromStop.name,
          toName: toStop.name,
          fromLat: fromStop.lat,
          fromLon: fromStop.lon,
          toLat: toStop.lat,
          toLon: toStop.lon,
          distanceMeters: step.walkDistM.toDouble(),
          durationSec: step.walkSec,
        ),
      );
      totalWalkMeters += step.walkDistM;
      continue;
    }

    if (step is _TransitParent) {
      final pattern = index.patterns[step.patternIdx];
      final fromStop = index.stops[step.boardStopIdx];
      final toStop = index.stops[step.alightStopIdx];
      final intermediateStops = _extractIntermediateStops(index, pattern, step);
      final nextDepartures = _computeNextDeparturesForLeg(
        index,
        pattern.route.id,
        step.boardStopIdx,
        step.boardSec,
        requestedDepartureSec,
      );

      legs.add(
        TransitLeg(
          mode: pattern.route.mode,
          routeId: pattern.route.id,
          routeGtfsId: pattern.route.gtfsId,
          routeShortName: pattern.route.shortName,
          routeLongName: pattern.route.longName,
          routeColor: pattern.route.color,
          headsign: step.headsign,
          tripId: step.tripId.abs(),
          fromStopId: fromStop.id,
          fromStopName: fromStop.name,
          fromStopSequence: pattern.stopSequences[step.boardPos],
          fromLat: fromStop.lat,
          fromLon: fromStop.lon,
          toStopId: toStop.id,
          toStopName: toStop.name,
          toStopSequence: pattern.stopSequences[step.alightPos],
          toLat: toStop.lat,
          toLon: toStop.lon,
          departureSec: step.boardSec,
          arrivalSec: step.alightSec,
          durationSec: math.max(0, step.alightSec - step.boardSec),
          stopCount: math.max(1, step.alightPos - step.boardPos),
          baseFareIdr: pattern.route.baseFareIdr,
          encodedPolyline: step.shapeId != null ? index.shapeById[step.shapeId] : null,
          isFrequencyBased: step.isFrequencyBased,
          headwaySec: step.headwaySec,
          boardShapeDistRatio: step.boardShapeDistRatio,
          alightShapeDistRatio: step.alightShapeDistRatio,
          intermediateStops: intermediateStops,
          nextDepartures: nextDepartures,
        ),
      );
      totalFareIdr += pattern.route.baseFareIdr;
      transitCount += 1;
    }
  }

  if (transitCount == 0) {
    return null;
  }

  if (egressWalk.walkDistM > 0) {
    final egressStop = index.stops[egressStopIdx];
    final lastLeg = legs.last;
    if (lastLeg is WalkLeg) {
      legs[legs.length - 1] = WalkLeg(
        fromName: lastLeg.fromName,
        toName: destination.label,
        fromLat: lastLeg.fromLat,
        fromLon: lastLeg.fromLon,
        toLat: destination.latitude,
        toLon: destination.longitude,
        distanceMeters: lastLeg.distanceMeters + egressWalk.walkDistM,
        durationSec: lastLeg.durationSec + egressWalk.walkSec,
      );
    } else {
      legs.add(
        WalkLeg(
          fromName: egressStop.name,
          toName: destination.label,
          fromLat: egressStop.lat,
          fromLon: egressStop.lon,
          toLat: destination.latitude,
          toLon: destination.longitude,
          distanceMeters: egressWalk.walkDistM.toDouble(),
          durationSec: egressWalk.walkSec,
        ),
      );
    }
    totalWalkMeters += egressWalk.walkDistM;
  }

  final signature = legs
      .whereType<TransitLeg>()
      .map((TransitLeg leg) => '${leg.routeId}:${leg.fromStopId}->${leg.toStopId}')
      .join('|');

  return Itinerary(
    id: 'it-$round-$signature',
    departureSec: requestedDepartureSec,
    arrivalSec: finalArrivalSec,
    totalDurationSec: math.max(0, finalArrivalSec - requestedDepartureSec),
    totalWalkMeters: totalWalkMeters,
    totalFareIdr: totalFareIdr,
    transferCount: math.max(0, transitCount - 1),
    legs: legs,
  );
}

// Fungsi top-level pure Dart untuk dijalankan di Isolate.run(...) maupun unit test langsung.
List<Itinerary> computeRaptorItineraries(RaptorComputeRequest request) {
  final index = _buildRaptorIndex(request.snapshot);
  final numStops = index.stops.length;
  if (numStops == 0 || index.patterns.isEmpty) {
    return const <Itinerary>[];
  }

  final maxTransfers = request.maxTransfers.clamp(0, 3);
  final maxRounds = maxTransfers + 1;
  final maxTransferWalkM = request.maxTransferWalkMeters
      .clamp(0.0, maxTransferWalkMeters);
  final maxAccessWalkM = math.max(0.0, request.maxAccessWalkMeters);
  final maxEgressWalkM = math.max(0.0, request.maxEgressWalkMeters);
  final maxItineraries = math.max(1, request.maxItineraries);

  final roundArrival = List<Int32List>.generate(
    maxRounds + 1,
    (_) => Int32List(numStops)..fillRange(0, numStops, _infTime),
  );
  final roundParents = List<List<_StepParent?>>.generate(
    maxRounds + 1,
    (_) => List<_StepParent?>.filled(numStops, null),
  );
  final bestArrival = Int32List(numStops)..fillRange(0, numStops, _infTime);

  final markedStops = <int>{};
  final egressWalkByStop = <int, _EgressWalk>{};

  void registerAccess(int stopIdx, double haversineMeters) {
    final stop = index.stops[stopIdx];
    if (stop.isPassThroughOnly) {
      return;
    }
    final walkDistM = estimateWalkDistanceMeters(haversineMeters);
    final walkSec = estimateWalkDurationSec(haversineMeters);
    final arriveSec = request.departureSec + walkSec;
    if (arriveSec < roundArrival[0][stopIdx]) {
      roundArrival[0][stopIdx] = arriveSec;
      if (arriveSec < bestArrival[stopIdx]) {
        bestArrival[stopIdx] = arriveSec;
      }
      roundParents[0][stopIdx] = _AccessParent(
        walkDistM: walkDistM,
        walkSec: walkSec,
        departSec: request.departureSec,
        arriveSec: arriveSec,
      );
      markedStops.add(stopIdx);
    }
  }

  void registerEgress(int stopIdx, double haversineMeters) {
    final stop = index.stops[stopIdx];
    if (stop.isPassThroughOnly) {
      return;
    }
    final walkDistM = estimateWalkDistanceMeters(haversineMeters);
    final walkSec = estimateWalkDurationSec(haversineMeters);
    final existing = egressWalkByStop[stopIdx];
    if (existing == null || walkSec < existing.walkSec) {
      egressWalkByStop[stopIdx] = _EgressWalk(
        walkDistM: walkDistM,
        walkSec: walkSec,
      );
    }
  }

  final originStopId = request.origin.stopId;
  if (originStopId != null) {
    final exactIdx = index.stopIdToIdx[originStopId];
    if (exactIdx != null) {
      registerAccess(exactIdx, 0.0);
    }
  }
  final destStopId = request.destination.stopId;
  if (destStopId != null) {
    final exactIdx = index.stopIdToIdx[destStopId];
    if (exactIdx != null) {
      registerEgress(exactIdx, 0.0);
    }
  }

  for (var i = 0; i < numStops; i += 1) {
    final stop = index.stops[i];
    if (stop.isPassThroughOnly) {
      continue;
    }
    final originDist = haversineDistanceMeters(
      request.origin.latitude,
      request.origin.longitude,
      stop.lat,
      stop.lon,
    );
    if (originDist <= maxAccessWalkM) {
      registerAccess(i, originDist);
    }
    final destDist = haversineDistanceMeters(
      request.destination.latitude,
      request.destination.longitude,
      stop.lat,
      stop.lon,
    );
    if (destDist <= maxEgressWalkM) {
      registerEgress(i, destDist);
    }
  }

  if (markedStops.isEmpty || egressWalkByStop.isEmpty) {
    return const <Itinerary>[];
  }

  var bestTargetArrival = _infTime;
  final roundBestCandidates = <_RoundCandidate>[];
  var currentMarked = markedStops;

  for (var k = 1; k <= maxRounds; k += 1) {
    final prevArrival = roundArrival[k - 1];
    final prevParents = roundParents[k - 1];
    final currArrival = roundArrival[k];
    final currParents = roundParents[k];

    int effectiveReadySecAt(int stopIdx) {
      final baseReady = prevArrival[stopIdx];
      if (baseReady >= _infTime) {
        return _infTime;
      }
      if (k >= 2 && prevParents[stopIdx] is _TransitParent) {
        return baseReady + index.minSameStopTransferSec[stopIdx];
      }
      return baseReady;
    }

    final queue = <int, int>{};
    for (final stopIdx in currentMarked) {
      for (final ref in index.patternsAtStop[stopIdx]) {
        final existing = queue[ref.patternIdx];
        if (existing == null || ref.stopPos < existing) {
          queue[ref.patternIdx] = ref.stopPos;
        }
      }
    }

    final nextMarked = <int>{};

    for (final entry in queue.entries) {
      final patternIdx = entry.key;
      final startPos = entry.value;
      final pattern = index.patterns[patternIdx];
      final stopIndices = pattern.stopIndices;
      final stopCount = stopIndices.length;

      // 1. Trip timetable (KRL, MRT, LRT).
      if (pattern.timetableTrips.isNotEmpty) {
        _PreparedTimetableTrip? activeTrip;
        var boardStopIdx = -1;
        var boardPos = -1;
        var boardSec = _infTime;

        for (var pos = startPos; pos < stopCount; pos += 1) {
          final stopIdx = stopIndices[pos];

          if (activeTrip != null && activeTrip.dropOffTypes[pos] != 1) {
            final arrSec = activeTrip.arrivalSecs[pos];
            if (arrSec < bestArrival[stopIdx] && arrSec < bestTargetArrival) {
              currArrival[stopIdx] = arrSec;
              bestArrival[stopIdx] = arrSec;
              currParents[stopIdx] = _TransitParent(
                patternIdx: patternIdx,
                tripId: activeTrip.tripId,
                headsign: activeTrip.headsign,
                shapeId: activeTrip.shapeId,
                boardStopIdx: boardStopIdx,
                boardPos: boardPos,
                boardSec: boardSec,
                alightStopIdx: stopIdx,
                alightPos: pos,
                alightSec: arrSec,
                prevRound: k - 1,
                isFrequencyBased: false,
                headwaySec: null,
                dispatchSec: 0,
                boardShapeDistRatio: activeTrip.shapeDistRatios[boardPos],
                alightShapeDistRatio: activeTrip.shapeDistRatios[pos],
              );
              nextMarked.add(stopIdx);

              final egress = egressWalkByStop[stopIdx];
              if (egress != null && arrSec + egress.walkSec < bestTargetArrival) {
                bestTargetArrival = arrSec + egress.walkSec;
              }
            }
          }

          final readySec = effectiveReadySecAt(stopIdx);
          if (readySec < _infTime) {
            final currentAtPos = activeTrip != null
                ? activeTrip.departureSecs[pos]
                : _infTime;
            if (readySec <= currentAtPos) {
              final cand = _findEarliestTimetableTrip(
                pattern.timetableTrips,
                pos,
                readySec,
                currentAtPos,
              );
              if (cand != null) {
                activeTrip = cand;
                boardStopIdx = stopIdx;
                boardPos = pos;
                boardSec = cand.departureSecs[pos];
              }
            }
          }
        }
      }

      // 2. Trip berbasis frekuensi (TransJakarta & Mikrotrans).
      for (final ftrip in pattern.frequencyTrips) {
        var activeDispatchSec = _infTime;
        int? activeHeadwaySec;
        var boardStopIdx = -1;
        var boardPos = -1;
        var boardSec = _infTime;

        for (var pos = startPos; pos < stopCount; pos += 1) {
          final stopIdx = stopIndices[pos];

          if (activeDispatchSec < _infTime && ftrip.dropOffTypes[pos] != 1) {
            final arrSec = activeDispatchSec + ftrip.arrivalOffsets[pos];
            if (arrSec < bestArrival[stopIdx] && arrSec < bestTargetArrival) {
              currArrival[stopIdx] = arrSec;
              bestArrival[stopIdx] = arrSec;
              currParents[stopIdx] = _TransitParent(
                patternIdx: patternIdx,
                tripId: ftrip.tripId,
                headsign: ftrip.headsign,
                shapeId: ftrip.shapeId,
                boardStopIdx: boardStopIdx,
                boardPos: boardPos,
                boardSec: boardSec,
                alightStopIdx: stopIdx,
                alightPos: pos,
                alightSec: arrSec,
                prevRound: k - 1,
                isFrequencyBased: true,
                headwaySec: activeHeadwaySec,
                dispatchSec: activeDispatchSec,
                boardShapeDistRatio: ftrip.shapeDistRatios[boardPos],
                alightShapeDistRatio: ftrip.shapeDistRatios[pos],
              );
              nextMarked.add(stopIdx);

              final egress = egressWalkByStop[stopIdx];
              if (egress != null && arrSec + egress.walkSec < bestTargetArrival) {
                bestTargetArrival = arrSec + egress.walkSec;
              }
            }
          }

          final readySec = effectiveReadySecAt(stopIdx);
          if (readySec < _infTime && ftrip.pickupTypes[pos] != 1) {
            final depOffset = ftrip.departureOffsets[pos];
            final cand = _findEarliestFrequencyDispatch(
              ftrip.frequencies,
              readySec,
              depOffset,
            );
            if (cand != null && cand.dispatchSec < activeDispatchSec) {
              activeDispatchSec = cand.dispatchSec;
              activeHeadwaySec = cand.headwaySec;
              boardStopIdx = stopIdx;
              boardPos = pos;
              boardSec = cand.dispatchSec + depOffset;
            }
          }
        }
      }
    }

    // 3. Relaksasi transfer jalan kaki <= 500 m (kecuali skybridge GTFS eksplisit).
    final transitReached = nextMarked.toList();
    for (final fromStopIdx in transitReached) {
      final arrAtFrom = currArrival[fromStopIdx];
      if (arrAtFrom >= _infTime) {
        continue;
      }
      final fromStop = index.stops[fromStopIdx];
      for (final tr in index.transfersFromStop[fromStopIdx]) {
        final toStop = index.stops[tr.toStopIdx];
        if (tr.source != TransferSource.gtfs &&
            maxTransferWalkM < maxTransferWalkMeters) {
          final directM = haversineDistanceMeters(
            fromStop.lat,
            fromStop.lon,
            toStop.lat,
            toStop.lon,
          );
          if (directM > maxTransferWalkM) {
            continue;
          }
        }
        final arrAtTo = arrAtFrom + tr.walkSec;
        if (arrAtTo < bestArrival[tr.toStopIdx] && arrAtTo < bestTargetArrival) {
          currArrival[tr.toStopIdx] = arrAtTo;
          bestArrival[tr.toStopIdx] = arrAtTo;
          currParents[tr.toStopIdx] = _TransferParent(
            fromStopIdx: fromStopIdx,
            walkDistM: tr.walkDistM,
            walkSec: tr.walkSec,
            departSec: arrAtFrom,
            arriveSec: arrAtTo,
            round: k,
          );
          nextMarked.add(tr.toStopIdx);

          final egress = egressWalkByStop[tr.toStopIdx];
          if (egress != null && arrAtTo + egress.walkSec < bestTargetArrival) {
            bestTargetArrival = arrAtTo + egress.walkSec;
          }
        }
      }
    }

    var bestStopThisRound = -1;
    var bestFinalThisRound = _infTime;
    for (final entry in egressWalkByStop.entries) {
      final arr = currArrival[entry.key];
      if (arr >= _infTime) {
        continue;
      }
      final finalSec = arr + entry.value.walkSec;
      if (finalSec < bestFinalThisRound) {
        bestFinalThisRound = finalSec;
        bestStopThisRound = entry.key;
      }
    }
    if (bestStopThisRound != -1) {
      roundBestCandidates.add(
        _RoundCandidate(
          round: k,
          stopIdx: bestStopThisRound,
          finalArrivalSec: bestFinalThisRound,
        ),
      );
    }

    if (nextMarked.isEmpty) {
      break;
    }
    currentMarked = nextMarked;
  }

  if (roundBestCandidates.isEmpty) {
    return const <Itinerary>[];
  }

  final builtItineraries = <Itinerary>[];
  final seenIds = <String>{};
  for (final cand in roundBestCandidates) {
    final egressWalk = egressWalkByStop[cand.stopIdx];
    if (egressWalk == null) {
      continue;
    }
    final itinerary = _reconstructItinerary(
      index,
      roundParents,
      cand.round,
      cand.stopIdx,
      egressWalk,
      request.origin,
      request.destination,
      request.departureSec,
      cand.finalArrivalSec,
    );
    if (itinerary == null || itinerary.transferCount > maxTransfers) {
      continue;
    }
    if (seenIds.add(itinerary.id)) {
      builtItineraries.add(itinerary);
    }
  }

  builtItineraries.sort((Itinerary a, Itinerary b) {
    final arrCmp = a.arrivalSec.compareTo(b.arrivalSec);
    if (arrCmp != 0) {
      return arrCmp;
    }
    final trCmp = a.transferCount.compareTo(b.transferCount);
    if (trCmp != 0) {
      return trCmp;
    }
    return a.totalWalkMeters.compareTo(b.totalWalkMeters);
  });

  // Saring agar hanya itinerary non-dominated (Pareto optimal waktu vs transfer) yang kembali.
  final pareto = <Itinerary>[];
  var minTransfersSoFar = 999999;
  for (final it in builtItineraries) {
    if (pareto.length >= maxItineraries) {
      break;
    }
    if (it.transferCount < minTransfersSoFar) {
      minTransfersSoFar = it.transferCount;
      pareto.add(it);
    }
  }
  return pareto;
}

class _RaptorPlanRequest {
  const _RaptorPlanRequest({
    required this.snapshot,
    required this.origin,
    required this.destination,
    required this.departureSec,
    required this.maxTransfers,
    required this.maxTransferWalkMeters,
    required this.maxAccessWalkMeters,
    required this.maxEgressWalkMeters,
    required this.maxItineraries,
    required this.allowRadiusExpansion,
  });

  final RoutingNetworkSnapshot snapshot;
  final TripEndpoint origin;
  final TripEndpoint destination;
  final int departureSec;
  final int maxTransfers;
  final double maxTransferWalkMeters;
  final double maxAccessWalkMeters;
  final double maxEgressWalkMeters;
  final int maxItineraries;
  final bool allowRadiusExpansion;
}

// Menjalankan RAPTOR + perluasan radius dalam 1 isolate agar _indexCache hanya dibangun 1 kali.
List<Itinerary> _computeRaptorPlan(_RaptorPlanRequest req) {
  final initial = computeRaptorItineraries(
    RaptorComputeRequest(
      snapshot: req.snapshot,
      origin: req.origin,
      destination: req.destination,
      departureSec: req.departureSec,
      maxTransfers: req.maxTransfers,
      maxTransferWalkMeters: req.maxTransferWalkMeters,
      maxAccessWalkMeters: req.maxAccessWalkMeters,
      maxEgressWalkMeters: req.maxEgressWalkMeters,
      maxItineraries: req.maxItineraries,
    ),
  );
  if (initial.isNotEmpty || !req.allowRadiusExpansion) {
    return initial;
  }

  for (final expandedRadius in const <double>[1500.0, 3000.0]) {
    if (expandedRadius <= req.maxAccessWalkMeters &&
        expandedRadius <= req.maxEgressWalkMeters) {
      continue;
    }
    final expanded = computeRaptorItineraries(
      RaptorComputeRequest(
        snapshot: req.snapshot,
        origin: req.origin,
        destination: req.destination,
        departureSec: req.departureSec,
        maxTransfers: req.maxTransfers,
        maxTransferWalkMeters: req.maxTransferWalkMeters,
        maxAccessWalkMeters: math.max(req.maxAccessWalkMeters, expandedRadius),
        maxEgressWalkMeters: math.max(req.maxEgressWalkMeters, expandedRadius),
        maxItineraries: req.maxItineraries,
      ),
    );
    if (expanded.isNotEmpty) {
      final usedExtended = expandedRadius > defaultMaxAccessWalkMeters;
      return expanded
          .map(
            (Itinerary it) => usedExtended
                ? it.copyWith(usedExtendedWalkRadius: true)
                : it,
          )
          .toList();
    }
  }

  return const <Itinerary>[];
}

// Entry point Trip Planner: mengambil snapshot harian SQLite lalu menjalankan RAPTOR di Isolate.run.
Future<List<Itinerary>> planTrip(
  TransitRepository repo,
  PlanTripParams params, {
  bool useIsolate = true,
}) async {
  final departureMs =
      params.departureMs ?? DateTime.now().millisecondsSinceEpoch;
  final jst = getJakartaServiceTime(departureMs);
  final snapshot = await repo.getRoutingSnapshotForDate(
    RoutingSnapshotQuery(
      dateYyyymmdd: jst.dateYyyymmdd,
      weekdayBit: jst.weekdayBit,
      prevDateYyyymmdd: jst.prevDateYyyymmdd,
      prevWeekdayBit: jst.prevWeekdayBit,
      modes: params.modes,
    ),
  );

  final planRequest = _RaptorPlanRequest(
    snapshot: snapshot,
    origin: params.origin,
    destination: params.destination,
    departureSec: jst.secondsSinceMidnight,
    maxTransfers: params.maxTransfers,
    maxTransferWalkMeters: params.maxTransferWalkMeters,
    maxAccessWalkMeters: params.maxAccessWalkMeters,
    maxEgressWalkMeters: params.maxEgressWalkMeters,
    maxItineraries: params.maxItineraries,
    allowRadiusExpansion: params.allowRadiusExpansion,
  );

  if (useIsolate) {
    return Isolate.run<List<Itinerary>>(() => _computeRaptorPlan(planRequest));
  }
  return _computeRaptorPlan(planRequest);
}

// Menghitung progres Mode Pantau GPS foreground pada leg aktif itinerary.
// UI memicu HapticFeedback.heavyImpact() tepat saat isOneStopBeforeAlight bernilai true.
ActiveTripProgress computeActiveTripProgress(
  Itinerary itinerary,
  LatLon userPos,
  int activeLegIndex,
) {
  if (itinerary.legs.isEmpty) {
    return const ActiveTripProgress(
      activeLegIndex: 0,
      currentStopName: '',
      nextStopName: '',
      stopsRemainingInLeg: 0,
      isOneStopBeforeAlight: false,
      distanceToAlightMeters: 0.0,
      hasArrived: true,
    );
  }

  var currentIdx = activeLegIndex.clamp(0, itinerary.legs.length - 1);
  // Majukan indeks leg otomatis jika pengguna sudah berada di titik akhir leg berjalan/transit saat ini.
  while (currentIdx < itinerary.legs.length - 1) {
    final leg = itinerary.legs[currentIdx];
    switch (leg) {
      case final WalkLeg walkLeg:
        final distMeters = haversineDistanceMeters(
          userPos.latitude,
          userPos.longitude,
          walkLeg.toLat,
          walkLeg.toLon,
        );
        if (distMeters <= _walkArrivalThresholdMeters) {
          currentIdx += 1;
          continue;
        }
      case final TransitLeg transitLeg:
        final distanceToAlightMeters = haversineDistanceMeters(
          userPos.latitude,
          userPos.longitude,
          transitLeg.toLat,
          transitLeg.toLon,
        );
        if (distanceToAlightMeters <= _arrivalThresholdMeters) {
          currentIdx += 1;
          continue;
        }
    }
    break;
  }

  final activeLeg = itinerary.legs[currentIdx];
  final isLastLeg = currentIdx == itinerary.legs.length - 1;

  switch (activeLeg) {
    case final WalkLeg leg:
      final distMeters = haversineDistanceMeters(
        userPos.latitude,
        userPos.longitude,
        leg.toLat,
        leg.toLon,
      );
      return ActiveTripProgress(
        activeLegIndex: currentIdx,
        currentStopName: leg.fromName,
        nextStopName: leg.toName,
        stopsRemainingInLeg: 0,
        isOneStopBeforeAlight: false,
        distanceToAlightMeters: distMeters,
        hasArrived: isLastLeg && distMeters <= _walkArrivalThresholdMeters,
      );
    case final TransitLeg leg:
      final stopNames = <String>[
        leg.fromStopName,
        for (final stop in leg.intermediateStops) stop.stopName,
        leg.toStopName,
      ];
      final stopCoords = <LatLon>[
        LatLon(latitude: leg.fromLat, longitude: leg.fromLon),
        for (final stop in leg.intermediateStops)
          LatLon(latitude: stop.lat, longitude: stop.lon),
        LatLon(latitude: leg.toLat, longitude: leg.toLon),
      ];

      var nearestIdx = 0;
      var nearestDist = double.infinity;
      for (var i = 0; i < stopCoords.length; i += 1) {
        final dist = haversineDistanceMeters(
          userPos.latitude,
          userPos.longitude,
          stopCoords[i].latitude,
          stopCoords[i].longitude,
        );
        if (dist < nearestDist) {
          nearestDist = dist;
          nearestIdx = i;
        }
      }

      final lastStopIdx = stopCoords.length - 1;
      final stopsRemaining = lastStopIdx - nearestIdx;
      final distanceToAlightMeters = haversineDistanceMeters(
        userPos.latitude,
        userPos.longitude,
        leg.toLat,
        leg.toLon,
      );
      final nextIdx = nearestIdx < lastStopIdx ? nearestIdx + 1 : lastStopIdx;
      final hasArrived =
          isLastLeg && distanceToAlightMeters <= _arrivalThresholdMeters;

      return ActiveTripProgress(
        activeLegIndex: currentIdx,
        currentStopName: stopNames[nearestIdx],
        nextStopName: stopNames[nextIdx],
        stopsRemainingInLeg: stopsRemaining,
        isOneStopBeforeAlight: stopsRemaining == 1,
        distanceToAlightMeters: distanceToAlightMeters,
        hasArrived: hasArrived,
      );
  }
}
