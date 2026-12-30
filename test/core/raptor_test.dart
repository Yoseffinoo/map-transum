import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/feed/polyline.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/routing/raptor.dart';

StopRecord _makeStop(
  int id,
  String name,
  double lat,
  double lon, {
  TransitMode mode = TransitMode.tjBrt,
  bool isPassThroughOnly = false,
}) {
  return StopRecord(
    id: id,
    gtfsId: '${mode.dbValue}:S$id',
    name: name,
    lat: lat,
    lon: lon,
    locationType: 0,
    parentStationId: null,
    primaryMode: mode,
    isBoarding: true,
    isPassThroughOnly: isPassThroughOnly,
    minZoom: 12,
  );
}

RouteRecord _makeRoute(
  int id,
  TransitMode mode,
  String shortName,
  int baseFareIdr,
) {
  return RouteRecord(
    id: id,
    gtfsId: '${mode.dbValue}:R$id',
    agencyId: 1,
    mode: mode,
    shortName: shortName,
    longName: 'Rute $shortName',
    color: '#00529B',
    textColor: '#FFFFFF',
    baseFareIdr: baseFareIdr,
    minZoom: 12,
  );
}

void main() {
  group('RAPTOR multimodal dengan intermediateStops dan nextDepartures', () {
    test('mengisi intermediateStops tergeser dispatchSec, sequence, dan maks 3 nextDepartures', () {
      final tjPoly = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.24, lon: 106.8),
          PolylinePoint(lat: -6.23, lon: 106.81),
          PolylinePoint(lat: -6.22, lon: 106.82),
        ],
      );
      final krlPoly = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.221, lon: 106.821),
          PolylinePoint(lat: -6.20, lon: 106.825),
          PolylinePoint(lat: -6.18, lon: 106.83),
        ],
      );

      final snapshot = RoutingNetworkSnapshot(
        stops: <StopRecord>[
          _makeStop(1, 'Blok M', -6.24, 106.8),
          _makeStop(2, 'Senayan', -6.23, 106.81),
          _makeStop(3, 'Dukuh Atas TJ', -6.22, 106.82),
          _makeStop(4, 'Stasiun Sudirman', -6.221, 106.821, mode: TransitMode.krl),
          _makeStop(5, 'Stasiun Cikini', -6.20, 106.825, mode: TransitMode.krl),
          _makeStop(6, 'Stasiun Gondangdia', -6.18, 106.83, mode: TransitMode.krl),
        ],
        routes: <RouteRecord>[
          _makeRoute(1, TransitMode.tjBrt, '1', 3500),
          _makeRoute(2, TransitMode.krl, 'BOG', 3000),
        ],
        trips: const <TripRecord>[
          TripRecord(
            id: 10,
            gtfsId: 'tj:t10',
            routeId: 1,
            serviceId: 1,
            shapeId: 1,
            headsign: 'Kota',
            directionId: 0,
            startSec: 28800,
            endSec: 36000,
            isFrequencyBased: true,
          ),
          TripRecord(
            id: 20,
            gtfsId: 'krl:t20',
            routeId: 2,
            serviceId: 1,
            shapeId: 2,
            headsign: 'Jakarta Kota',
            directionId: 0,
            startSec: 30000,
            endSec: 30900,
            isFrequencyBased: false,
          ),
          TripRecord(
            id: 21,
            gtfsId: 'krl:t21',
            routeId: 2,
            serviceId: 1,
            shapeId: 2,
            headsign: 'Jakarta Kota',
            directionId: 0,
            startSec: 30600,
            endSec: 31500,
            isFrequencyBased: false,
          ),
          TripRecord(
            id: 22,
            gtfsId: 'krl:t22',
            routeId: 2,
            serviceId: 1,
            shapeId: 2,
            headsign: 'Jakarta Kota',
            directionId: 0,
            startSec: 31200,
            endSec: 32100,
            isFrequencyBased: false,
          ),
        ],
        stopTimes: const <StopTimeRecord>[
          StopTimeRecord(
            tripId: 10,
            stopSequence: 1,
            stopId: 1,
            arrivalSec: 18000,
            departureSec: 18000,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 10,
            stopSequence: 2,
            stopId: 2,
            arrivalSec: 18300,
            departureSec: 18300,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 10,
            stopSequence: 3,
            stopId: 3,
            arrivalSec: 18600,
            departureSec: 18600,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 20,
            stopSequence: 10,
            stopId: 4,
            arrivalSec: 30000,
            departureSec: 30000,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 20,
            stopSequence: 11,
            stopId: 5,
            arrivalSec: 30450,
            departureSec: 30450,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 20,
            stopSequence: 12,
            stopId: 6,
            arrivalSec: 30900,
            departureSec: 30900,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 21,
            stopSequence: 10,
            stopId: 4,
            arrivalSec: 30600,
            departureSec: 30600,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 21,
            stopSequence: 11,
            stopId: 5,
            arrivalSec: 31050,
            departureSec: 31050,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 21,
            stopSequence: 12,
            stopId: 6,
            arrivalSec: 31500,
            departureSec: 31500,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 22,
            stopSequence: 10,
            stopId: 4,
            arrivalSec: 31200,
            departureSec: 31200,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 22,
            stopSequence: 11,
            stopId: 5,
            arrivalSec: 31650,
            departureSec: 31650,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 22,
            stopSequence: 12,
            stopId: 6,
            arrivalSec: 32100,
            departureSec: 32100,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
        ],
        frequencies: const <FrequencyRecord>[
          FrequencyRecord(
            id: 1,
            tripId: 10,
            startSec: 28800,
            endSec: 36000,
            headwaySec: 300,
            exactTimes: 0,
          ),
        ],
        transfers: const <TransferRecord>[
          TransferRecord(
            fromStopId: 3,
            toStopId: 4,
            walkDistM: 204,
            walkSec: 200,
            source: TransferSource.spatial,
          ),
        ],
        shapes: <ShapePolylineEntry>[
          ShapePolylineEntry(id: 1, encodedPolyline: tjPoly),
          ShapePolylineEntry(id: 2, encodedPolyline: krlPoly),
        ],
      );

      final itineraries = computeRaptorItineraries(
        RaptorComputeRequest(
          snapshot: snapshot,
          origin: const TripEndpoint(
            label: 'Blok M',
            latitude: -6.24,
            longitude: 106.8,
            stopId: 1,
          ),
          destination: const TripEndpoint(
            label: 'Gondangdia',
            latitude: -6.18,
            longitude: 106.83,
            stopId: 6,
          ),
          departureSec: 28800,
        ),
      );

      expect(itineraries, isNotEmpty);
      final best = itineraries.first;
      expect(best.transferCount, 1);
      expect(best.totalFareIdr, 6500);
      expect(best.arrivalSec, 30900);

      final transitLegs = best.legs.whereType<TransitLeg>().toList();
      expect(transitLegs.length, 2);

      final tjLeg = transitLegs[0];
      expect(tjLeg.fromStopSequence, 1);
      expect(tjLeg.toStopSequence, 3);
      expect(tjLeg.boardShapeDistRatio, 0.0);
      expect(tjLeg.alightShapeDistRatio, 1.0);
      expect(tjLeg.intermediateStops.length, 1);
      expect(tjLeg.intermediateStops.first.stopName, 'Senayan');
      expect(tjLeg.intermediateStops.first.arrivalSec, 29100);
      expect(tjLeg.nextDepartures.length, 3);
      expect(tjLeg.nextDepartures[0].departureSec, 28800);
      expect(tjLeg.nextDepartures[1].departureSec, 29100);
      expect(tjLeg.nextDepartures[2].departureSec, 29400);

      final krlLeg = transitLegs[1];
      expect(krlLeg.fromStopSequence, 10);
      expect(krlLeg.toStopSequence, 12);
      expect(krlLeg.boardShapeDistRatio, 0.0);
      expect(krlLeg.alightShapeDistRatio, 1.0);
      expect(krlLeg.intermediateStops.length, 1);
      expect(krlLeg.intermediateStops.first.stopName, 'Stasiun Cikini');
      expect(krlLeg.intermediateStops.first.arrivalSec, 30450);
      expect(krlLeg.nextDepartures.length, 3);
      expect(krlLeg.nextDepartures[0].departureSec, 30000);
      expect(krlLeg.nextDepartures[1].departureSec, 30600);
      expect(krlLeg.nextDepartures[2].departureSec, 31200);
    });

    test('menolak pickup_type=1 dan drop_off_type=1 serta mendukung overtaking', () {
      final snapshot = RoutingNetworkSnapshot(
        stops: <StopRecord>[
          _makeStop(1, 'Bogor', -6.59, 106.79, mode: TransitMode.krl),
          _makeStop(2, 'Depok', -6.4, 106.82, mode: TransitMode.krl),
          _makeStop(3, 'Manggarai', -6.21, 106.85, mode: TransitMode.krl),
        ],
        routes: <RouteRecord>[
          _makeRoute(1, TransitMode.krl, 'BOG', 3000),
        ],
        trips: const <TripRecord>[
          TripRecord(
            id: 201,
            gtfsId: 'krl:slow',
            routeId: 1,
            serviceId: 1,
            shapeId: null,
            headsign: 'Manggarai',
            directionId: 0,
            startSec: 28800,
            endSec: 31200,
            isFrequencyBased: false,
          ),
          TripRecord(
            id: 202,
            gtfsId: 'krl:fast',
            routeId: 1,
            serviceId: 1,
            shapeId: null,
            headsign: 'Manggarai',
            directionId: 0,
            startSec: 29100,
            endSec: 30300,
            isFrequencyBased: false,
          ),
          TripRecord(
            id: 203,
            gtfsId: 'krl:blocked',
            routeId: 1,
            serviceId: 1,
            shapeId: null,
            headsign: 'Manggarai',
            directionId: 0,
            startSec: 28750,
            endSec: 29000,
            isFrequencyBased: false,
          ),
        ],
        stopTimes: const <StopTimeRecord>[
          StopTimeRecord(
            tripId: 201,
            stopSequence: 1,
            stopId: 1,
            arrivalSec: 28800,
            departureSec: 28800,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 201,
            stopSequence: 2,
            stopId: 2,
            arrivalSec: 30000,
            departureSec: 30000,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 201,
            stopSequence: 3,
            stopId: 3,
            arrivalSec: 31200,
            departureSec: 31200,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 202,
            stopSequence: 1,
            stopId: 1,
            arrivalSec: 29100,
            departureSec: 29100,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 202,
            stopSequence: 2,
            stopId: 2,
            arrivalSec: 29700,
            departureSec: 29700,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 202,
            stopSequence: 3,
            stopId: 3,
            arrivalSec: 30300,
            departureSec: 30300,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 203,
            stopSequence: 1,
            stopId: 1,
            arrivalSec: 28750,
            departureSec: 28750,
            pickupType: 1,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 203,
            stopSequence: 2,
            stopId: 2,
            arrivalSec: 28900,
            departureSec: 28900,
            pickupType: 0,
            dropOffType: 1,
            shapeDistRatio: 0.5,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 203,
            stopSequence: 3,
            stopId: 3,
            arrivalSec: 29000,
            departureSec: 29000,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
        ],
        frequencies: const <FrequencyRecord>[],
        transfers: const <TransferRecord>[],
        shapes: const <ShapePolylineEntry>[],
      );

      final result = computeRaptorItineraries(
        RaptorComputeRequest(
          snapshot: snapshot,
          origin: const TripEndpoint(
            label: 'Bogor',
            latitude: -6.59,
            longitude: 106.79,
            stopId: 1,
          ),
          destination: const TripEndpoint(
            label: 'Manggarai',
            latitude: -6.21,
            longitude: 106.85,
            stopId: 3,
          ),
          departureSec: 28700,
          maxAccessWalkMeters: 0.0,
          maxEgressWalkMeters: 0.0,
        ),
      );

      expect(result.length, 1);
      expect(result.first.arrivalSec, 30300);
      final leg = result.first.legs.first as TransitLeg;
      expect(leg.tripId, 202);
    });

    test('computeActiveTripProgress mendeteksi 1 halte sebelum turun dan tiba', () {
      const itinerary = Itinerary(
        id: 'it-pantau',
        departureSec: 28800,
        arrivalSec: 29400,
        totalDurationSec: 600,
        totalWalkMeters: 0.0,
        totalFareIdr: 3000,
        transferCount: 0,
        legs: <ItineraryLeg>[
          TransitLeg(
            mode: TransitMode.mrt,
            routeId: 1,
            routeGtfsId: 'mrt:M1',
            routeShortName: 'M1',
            routeLongName: 'MRT',
            routeColor: '#0055A5',
            headsign: 'Bundaran HI',
            tripId: 1,
            fromStopId: 1,
            fromStopName: 'Blok M',
            fromStopSequence: 1,
            fromLat: -6.244,
            fromLon: 106.798,
            toStopId: 3,
            toStopName: 'Bundaran HI',
            toStopSequence: 3,
            toLat: -6.193,
            toLon: 106.823,
            departureSec: 28800,
            arrivalSec: 29400,
            durationSec: 600,
            stopCount: 2,
            baseFareIdr: 3000,
            encodedPolyline: null,
            isFrequencyBased: false,
            intermediateStops: <LegIntermediateStop>[
              LegIntermediateStop(
                stopId: 2,
                stopName: 'Senayan',
                stopSequence: 2,
                lat: -6.224,
                lon: 106.809,
                arrivalSec: 29100,
                departureSec: 29100,
              ),
            ],
          ),
        ],
      );

      final oneBefore = computeActiveTripProgress(
        itinerary,
        const LatLon(latitude: -6.224, longitude: 106.809),
        0,
      );
      expect(oneBefore.currentStopName, 'Senayan');
      expect(oneBefore.nextStopName, 'Bundaran HI');
      expect(oneBefore.stopsRemainingInLeg, 1);
      expect(oneBefore.isOneStopBeforeAlight, isTrue);
      expect(oneBefore.hasArrived, isFalse);

      final arrived = computeActiveTripProgress(
        itinerary,
        const LatLon(latitude: -6.193, longitude: 106.823),
        0,
      );
      expect(arrived.stopsRemainingInLeg, 0);
      expect(arrived.isOneStopBeforeAlight, isFalse);
      expect(arrived.hasArrived, isTrue);
    });

    test('computeActiveTripProgress maju otomatis WalkLeg -> TransitLeg -> TransitLeg', () {
      const multiLegItinerary = Itinerary(
        id: 'it-auto-advance',
        departureSec: 28800,
        arrivalSec: 30000,
        totalDurationSec: 1200,
        totalWalkMeters: 300.0,
        totalFareIdr: 6500,
        transferCount: 1,
        legs: <ItineraryLeg>[
          WalkLeg(
            fromName: 'Rumah',
            toName: 'Halte A',
            fromLat: -6.2500,
            fromLon: 106.8000,
            toLat: -6.2470,
            toLon: 106.8000,
            distanceMeters: 330.0,
            durationSec: 280,
          ),
          TransitLeg(
            mode: TransitMode.tjBrt,
            routeId: 1,
            routeGtfsId: 'tj:1',
            routeShortName: '1',
            routeLongName: 'Koridor 1',
            routeColor: '#00529B',
            headsign: 'Kota',
            tripId: 10,
            fromStopId: 1,
            fromStopName: 'Halte A',
            fromStopSequence: 1,
            fromLat: -6.2470,
            fromLon: 106.8000,
            toStopId: 3,
            toStopName: 'Halte C',
            toStopSequence: 3,
            toLat: -6.2200,
            toLon: 106.8000,
            departureSec: 29100,
            arrivalSec: 29500,
            durationSec: 400,
            stopCount: 2,
            baseFareIdr: 3500,
            encodedPolyline: null,
            isFrequencyBased: true,
            intermediateStops: <LegIntermediateStop>[
              LegIntermediateStop(
                stopId: 2,
                stopName: 'Halte B',
                stopSequence: 2,
                lat: -6.2330,
                lon: 106.8000,
                arrivalSec: 29300,
                departureSec: 29300,
              ),
            ],
          ),
          TransitLeg(
            mode: TransitMode.mrt,
            routeId: 2,
            routeGtfsId: 'mrt:M1',
            routeShortName: 'M1',
            routeLongName: 'MRT Jakarta',
            routeColor: '#0055A5',
            headsign: 'Bundaran HI',
            tripId: 20,
            fromStopId: 3,
            fromStopName: 'Halte C',
            fromStopSequence: 1,
            fromLat: -6.2200,
            fromLon: 106.8000,
            toStopId: 4,
            toStopName: 'Bundaran HI',
            toStopSequence: 2,
            toLat: -6.1930,
            toLon: 106.8230,
            departureSec: 29600,
            arrivalSec: 30000,
            durationSec: 400,
            stopCount: 1,
            baseFareIdr: 3000,
            encodedPolyline: null,
            isFrequencyBased: false,
          ),
        ],
      );

      // Jauh dari halte naik -> tetap di leg 0 (WalkLeg).
      final onWalk = computeActiveTripProgress(
        multiLegItinerary,
        const LatLon(latitude: -6.2495, longitude: 106.8000),
        0,
      );
      expect(onWalk.activeLegIndex, 0);
      expect(onWalk.hasArrived, isFalse);

      // Dekat <= 50 m dari halte naik (0.0002 deg ~ 22 m) -> maju ke leg 1.
      final reachedBoard = computeActiveTripProgress(
        multiLegItinerary,
        const LatLon(latitude: -6.2472, longitude: 106.8000),
        0,
      );
      expect(reachedBoard.activeLegIndex, 1);
      expect(reachedBoard.currentStopName, 'Halte A');

      // 1 halte sebelum turun di leg 1 (di Halte B).
      final oneBeforeAlight = computeActiveTripProgress(
        multiLegItinerary,
        const LatLon(latitude: -6.2330, longitude: 106.8000),
        1,
      );
      expect(oneBeforeAlight.activeLegIndex, 1);
      expect(oneBeforeAlight.stopsRemainingInLeg, 1);
      expect(oneBeforeAlight.isOneStopBeforeAlight, isTrue);

      // Dekat <= 100 m dari halte turun leg 1 (0.0004 deg ~ 44 m) -> maju dari leg 1 ke leg 2.
      final transferred = computeActiveTripProgress(
        multiLegItinerary,
        const LatLon(latitude: -6.2204, longitude: 106.8000),
        1,
      );
      expect(transferred.activeLegIndex, 2);
      expect(transferred.currentStopName, 'Halte C');
      expect(transferred.hasArrived, isFalse);

      // Tiba di halte akhir leg 2.
      final finalStop = computeActiveTripProgress(
        multiLegItinerary,
        const LatLon(latitude: -6.1930, longitude: 106.8230),
        2,
      );
      expect(finalStop.activeLegIndex, 2);
      expect(finalStop.hasArrived, isTrue);
    });

    test('planTrip memperluas radius otomatis ke 1500 m bila kosong pada 800 m', () async {
      // Stop 1 berada ~1.3 km di selatan titik asal (-6.2117 -> -6.2000).
      final snapshot = RoutingNetworkSnapshot(
        stops: <StopRecord>[
          _makeStop(1, 'Halte Selatan', -6.2117, 106.8200),
          _makeStop(2, 'Halte Utara', -6.1850, 106.8200),
        ],
        routes: <RouteRecord>[
          _makeRoute(1, TransitMode.tjBrt, '1', 3500),
        ],
        trips: const <TripRecord>[
          TripRecord(
            id: 100,
            gtfsId: 'tj:ext100',
            routeId: 1,
            serviceId: 1,
            shapeId: null,
            headsign: 'Utara',
            directionId: 0,
            startSec: 28800,
            endSec: 29400,
            isFrequencyBased: false,
          ),
        ],
        stopTimes: const <StopTimeRecord>[
          StopTimeRecord(
            tripId: 100,
            stopSequence: 1,
            stopId: 1,
            arrivalSec: 28800,
            departureSec: 28800,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 0.0,
            timepoint: 1,
          ),
          StopTimeRecord(
            tripId: 100,
            stopSequence: 2,
            stopId: 2,
            arrivalSec: 29400,
            departureSec: 29400,
            pickupType: 0,
            dropOffType: 0,
            shapeDistRatio: 1.0,
            timepoint: 1,
          ),
        ],
        frequencies: const <FrequencyRecord>[],
        transfers: const <TransferRecord>[],
        shapes: const <ShapePolylineEntry>[],
      );

      // computeRaptorItineraries langsung tetap mematuhi batas ketat 800 m.
      final strictResult = computeRaptorItineraries(
        RaptorComputeRequest(
          snapshot: snapshot,
          origin: const TripEndpoint(
            label: 'Asal Jauh',
            latitude: -6.2000,
            longitude: 106.8200,
          ),
          destination: const TripEndpoint(
            label: 'Halte Utara',
            latitude: -6.1850,
            longitude: 106.8200,
            stopId: 2,
          ),
          departureSec: 27000,
        ),
      );
      expect(strictResult, isEmpty);

      // planTrip memperluas radius otomatis dan menandai usedExtendedWalkRadius=true.
      final repo = _FakeSnapshotRepo(snapshot);
      final departureMs = DateTime.utc(2026, 12, 28, 0, 30).millisecondsSinceEpoch;
      final expandedResult = await planTrip(
        repo,
        const PlanTripParams(
          origin: TripEndpoint(
            label: 'Asal Jauh',
            latitude: -6.2000,
            longitude: 106.8200,
          ),
          destination: TripEndpoint(
            label: 'Halte Utara',
            latitude: -6.1850,
            longitude: 106.8200,
            stopId: 2,
          ),
        ).withDeparture(departureMs),
        useIsolate: false,
      );
      expect(expandedResult.length, 1);
      expect(expandedResult.first.usedExtendedWalkRadius, isTrue);
    });
  });
}

extension on PlanTripParams {
  PlanTripParams withDeparture(int departureMs) {
    return PlanTripParams(
      origin: origin,
      destination: destination,
      departureMs: departureMs,
      modes: modes,
      maxTransfers: maxTransfers,
      maxTransferWalkMeters: maxTransferWalkMeters,
      maxAccessWalkMeters: maxAccessWalkMeters,
      maxEgressWalkMeters: maxEgressWalkMeters,
      maxItineraries: maxItineraries,
      allowRadiusExpansion: allowRadiusExpansion,
    );
  }
}

class _FakeSnapshotRepo implements TransitRepository {
  _FakeSnapshotRepo(this._snapshot);

  final RoutingNetworkSnapshot _snapshot;

  @override
  Future<RoutingNetworkSnapshot> getRoutingSnapshotForDate(
    RoutingSnapshotQuery params,
  ) async {
    return _snapshot;
  }

  @override
  Future<void> close() async {}

  @override
  Future<List<int>> getActiveServiceIds(int dateYyyymmdd, int weekdayBit) {
    throw UnimplementedError();
  }

  @override
  Future<List<ActiveTripForEstimation>> getActiveTripsInBounds(
    TransitFeedQuery params,
  ) {
    throw UnimplementedError();
  }

  @override
  Future<List<AgencyRecord>> getAgencies() {
    throw UnimplementedError();
  }

  @override
  Future<Map<String, String>> getMeta() {
    throw UnimplementedError();
  }

  @override
  Future<List<NearbyStopRecord>> getNearbyStops(NearbyStopsQuery params) {
    throw UnimplementedError();
  }

  @override
  Future<List<StopDeparture>> getNextDeparturesForStop(
    NextDeparturesQuery params,
  ) {
    throw UnimplementedError();
  }

  @override
  Future<RouteRecord?> getRouteById(int routeId) {
    throw UnimplementedError();
  }

  @override
  Future<List<RouteRecord>> getRoutes({List<TransitMode>? modes}) {
    throw UnimplementedError();
  }

  @override
  Future<List<ShapeRecord>> getShapesInBounds(ShapesInBoundsQuery params) {
    throw UnimplementedError();
  }

  @override
  Future<StopRecord?> getStopById(int stopId) {
    throw UnimplementedError();
  }

  @override
  Future<List<StopRecord>> getStopsInBounds(StopsInBoundsQuery params) {
    throw UnimplementedError();
  }

  @override
  Future<List<UpcomingStop>> getUpcomingStopsForTrip({
    required int tripId,
    required int fromStopSequence,
    required int nowMs,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<List<StopRecord>> searchStops(String query, {int limit = 25}) {
    throw UnimplementedError();
  }
}
