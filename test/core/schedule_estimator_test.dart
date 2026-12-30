import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/feed/polyline.dart';
import 'package:transum_map/feed/schedule_estimator.dart';
import 'package:transum_map/models/transit_models.dart';

const ViewportBounds _centralJakartaBounds = ViewportBounds(
  west: 106.79,
  south: -6.25,
  east: 106.86,
  north: -6.16,
);

class _FakeFeedRepository implements TransitRepository {
  _FakeFeedRepository({
    required this.activeTrips,
    required this.upcomingStops,
  });

  final List<ActiveTripForEstimation> activeTrips;
  final List<UpcomingStop> upcomingStops;
  int activeTripsCallCount = 0;

  @override
  Future<List<ActiveTripForEstimation>> getActiveTripsInBounds(
    TransitFeedQuery params,
  ) async {
    activeTripsCallCount += 1;
    return activeTrips;
  }

  @override
  Future<List<UpcomingStop>> getUpcomingStopsForTrip({
    required int tripId,
    required int fromStopSequence,
    required int nowMs,
  }) async {
    return upcomingStops;
  }

  @override
  Future<void> close() async {}

  @override
  Future<List<int>> getActiveServiceIds(int dateYyyymmdd, int weekdayBit) {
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
  Future<RoutingNetworkSnapshot> getRoutingSnapshotForDate(
    RoutingSnapshotQuery params,
  ) {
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
  Future<List<StopRecord>> searchStops(String query, {int limit = 25}) {
    throw UnimplementedError();
  }
}

VehicleEstimate _makeVehicle(String id, TransitMode mode, int index) {
  final lat = -6.24 + (index % 20) * 0.0035;
  final lon = 106.795 + ((index ~/ 20) % 20) * 0.003;
  return VehicleEstimate(
    id: id,
    tripId: index,
    routeId: mode.index + 1,
    mode: mode,
    routeShortName: mode.shortLabel,
    routeColor: '#00529B',
    headsign: 'Kota',
    latitude: lat,
    longitude: lon,
    bearing: 90.0,
    progressRatio: 0.5,
    nextStopId: 100,
    nextStopName: 'Halte Uji',
    nextStopSequence: 2,
    etaNextStopSec: 120,
    isFrequencyBased: !mode.isRail,
    isRail: mode.isRail,
    freshness: FreshnessLevel.fresh,
  );
}

void main() {
  group('ScheduleFeedProvider dan spatial thinning Exynos 850', () {
    test('menginterpolasi timetable dan frequencies lengkap dengan nextStop dan isRail', () async {
      final mrtLine = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.24, lon: 106.82),
          PolylinePoint(lat: -6.22, lon: 106.82),
          PolylinePoint(lat: -6.2, lon: 106.82),
        ],
      );
      final tjLine = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.23, lon: 106.81),
          PolylinePoint(lat: -6.21, lon: 106.83),
          PolylinePoint(lat: -6.19, lon: 106.85),
        ],
      );
      final nowMs = DateTime.utc(2026, 12, 28, 1, 15).millisecondsSinceEpoch;

      final repo = _FakeFeedRepository(
        activeTrips: <ActiveTripForEstimation>[
          ActiveTripForEstimation(
            tripId: 10,
            routeId: 1,
            routeGtfsId: 'mrt:M1',
            routeShortName: 'M1',
            routeLongName: 'Lebak Bulus - Bundaran HI',
            routeColor: '#0055A5',
            mode: TransitMode.mrt,
            baseFareIdr: 3000,
            headsign: 'Bundaran HI',
            shapeId: 100,
            encodedPolyline: mrtLine,
            totalDistM: 4440.0,
            startSec: 28800,
            endSec: 30600,
            isFrequencyBased: false,
            serviceDayOffset: 0,
            frequencies: const <FrequencyRecord>[],
            stopTimes: const <ActiveTripStopTime>[
              ActiveTripStopTime(
                stopSequence: 1,
                stopId: 1,
                arrivalSec: 28800,
                departureSec: 28800,
                shapeDistRatio: 0.0,
              ),
              ActiveTripStopTime(
                stopSequence: 2,
                stopId: 2,
                arrivalSec: 29700,
                departureSec: 29760,
                shapeDistRatio: 0.5,
              ),
              ActiveTripStopTime(
                stopSequence: 3,
                stopId: 3,
                arrivalSec: 30600,
                departureSec: 30600,
                shapeDistRatio: 1.0,
              ),
            ],
          ),
          ActiveTripForEstimation(
            tripId: 20,
            routeId: 2,
            routeGtfsId: 'tj:1',
            routeShortName: '1',
            routeLongName: 'Blok M - Kota',
            routeColor: '#00529B',
            mode: TransitMode.tjBrt,
            baseFareIdr: 3500,
            headsign: 'Kota',
            shapeId: 200,
            encodedPolyline: tjLine,
            totalDistM: 6000.0,
            startSec: 28800,
            endSec: 32400,
            isFrequencyBased: true,
            serviceDayOffset: 0,
            frequencies: const <FrequencyRecord>[
              FrequencyRecord(
                id: 1,
                tripId: 20,
                startSec: 28800,
                endSec: 32400,
                headwaySec: 600,
                exactTimes: 0,
              ),
            ],
            stopTimes: const <ActiveTripStopTime>[
              ActiveTripStopTime(
                stopSequence: 1,
                stopId: 11,
                arrivalSec: 18000,
                departureSec: 18000,
                shapeDistRatio: 0.0,
              ),
              ActiveTripStopTime(
                stopSequence: 2,
                stopId: 12,
                arrivalSec: 18900,
                departureSec: 18900,
                shapeDistRatio: 0.5,
              ),
              ActiveTripStopTime(
                stopSequence: 3,
                stopId: 13,
                arrivalSec: 19800,
                departureSec: 19800,
                shapeDistRatio: 1.0,
              ),
            ],
          ),
        ],
        upcomingStops: const <UpcomingStop>[
          UpcomingStop(
            stopId: 3,
            stopName: 'Bundaran HI',
            stopSequence: 3,
            lat: -6.2,
            lon: 106.82,
            arrivalSec: 30600,
            departureSec: 30600,
            isPassThroughOnly: false,
          ),
        ],
      );

      final provider = ScheduleFeedProvider(
        repo,
        stopNamesById: const <int, String>{3: 'Bundaran HI', 12: 'Dukuh Atas'},
      );
      expect(provider.freshness, DataFreshness.scheduleEstimate);

      final vehicles = await provider.getVehiclesWithZoom(
        TransitFeedQuery(
          nowMs: nowMs,
          bounds: _centralJakartaBounds,
          modes: const <TransitMode>[TransitMode.mrt, TransitMode.tjBrt],
        ),
        zoom: 12.0,
      );

      final mrtVehicles =
          vehicles.where((VehicleEstimate v) => v.mode == TransitMode.mrt).toList();
      final brtVehicles =
          vehicles.where((VehicleEstimate v) => v.mode == TransitMode.tjBrt).toList();

      expect(mrtVehicles.length, 1);
      expect(mrtVehicles.first.isRail, isTrue);
      expect(mrtVehicles.first.tripId, 10);
      expect(mrtVehicles.first.nextStopSequence, 3);
      expect(mrtVehicles.first.nextStopName, 'Bundaran HI');
      expect(mrtVehicles.first.etaNextStopSec, 900);
      expect(mrtVehicles.first.dataFreshness, DataFreshness.scheduleEstimate);
      expect(mrtVehicles.first.latitude, closeTo(-6.22, 0.001));

      expect(brtVehicles.length, 2);
      expect(brtVehicles.every((VehicleEstimate v) => !v.isRail), isTrue);

      final detail = await provider.getVehicleRouteDetail(
        mrtVehicles.first,
        nowMs: nowMs,
      );
      expect(detail, isNotNull);
      expect(detail!.encodedPolyline, mrtLine);
      expect(detail.headwaySec, isNull);
      expect(detail.upcomingStops.length, 1);
      expect(detail.upcomingStops.first.stopName, 'Bundaran HI');

      final brtDetail = await provider.getVehicleRouteDetail(
        brtVehicles.first,
        nowMs: nowMs,
      );
      expect(brtDetail, isNotNull);
      expect(brtDetail!.headwaySec, 600);
    });

    test('headwaySec akurat dari 2 jendela frekuensi dan cache activeTrips 2 menit', () async {
      final tjLine = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.23, lon: 106.81),
          PolylinePoint(lat: -6.21, lon: 106.83),
          PolylinePoint(lat: -6.19, lon: 106.85),
        ],
      );
      // 08:25:00 WIB -> berada di jendela 1 (headway 300 s, 07:00-08:30) dan jendela 2 (headway 900 s, 08:30-10:00).
      final baseMs = DateTime.utc(2026, 12, 28, 1, 25).millisecondsSinceEpoch;
      final repo = _FakeFeedRepository(
        activeTrips: <ActiveTripForEstimation>[
          ActiveTripForEstimation(
            tripId: 77,
            routeId: 2,
            routeGtfsId: 'tj:9',
            routeShortName: '9',
            routeLongName: 'Pinang Ranti - Pluit',
            routeColor: '#00529B',
            mode: TransitMode.tjBrt,
            baseFareIdr: 3500,
            headsign: 'Pluit',
            shapeId: 770,
            encodedPolyline: tjLine,
            totalDistM: 6000.0,
            startSec: 25200,
            endSec: 36000,
            isFrequencyBased: true,
            serviceDayOffset: 0,
            frequencies: const <FrequencyRecord>[
              FrequencyRecord(
                id: 1,
                tripId: 77,
                startSec: 25200, // 07:00
                endSec: 30600, // 08:30
                headwaySec: 300,
                exactTimes: 0,
              ),
              FrequencyRecord(
                id: 2,
                tripId: 77,
                startSec: 30600, // 08:30
                endSec: 36000, // 10:00
                headwaySec: 900,
                exactTimes: 0,
              ),
            ],
            stopTimes: const <ActiveTripStopTime>[
              ActiveTripStopTime(
                stopSequence: 1,
                stopId: 11,
                arrivalSec: 18000,
                departureSec: 18000,
                shapeDistRatio: 0.0,
              ),
              ActiveTripStopTime(
                stopSequence: 2,
                stopId: 12,
                arrivalSec: 19800,
                departureSec: 19800,
                shapeDistRatio: 1.0,
              ),
            ],
          ),
        ],
        upcomingStops: const <UpcomingStop>[],
      );

      final provider = ScheduleFeedProvider(repo);

      // 5 panggilan beruntun dalam 10 detik pada bounds sama -> tepat 1x query repository.
      List<VehicleEstimate> lastList = const <VehicleEstimate>[];
      for (var i = 0; i < 5; i += 1) {
        lastList = await provider.getVehiclesWithZoom(
          TransitFeedQuery(
            nowMs: baseMs + i * 2000,
            bounds: _centralJakartaBounds,
            modes: const <TransitMode>[TransitMode.tjBrt],
          ),
          zoom: 12.0,
        );
      }
      expect(repo.activeTripsCallCount, 1);
      expect(lastList, isNotEmpty);
      expect(
        lastList.every((VehicleEstimate v) => v.headwaySec == 300),
        isTrue,
      );

      // Ganti bucket 2 menit (08:50 WIB) -> query ulang dan keberangkatan 08:45 di jendela 2 (900 s) aktif.
      final nextBucketMs =
          DateTime.utc(2026, 12, 28, 1, 50).millisecondsSinceEpoch;
      final afterSwitch = await provider.getVehiclesWithZoom(
        TransitFeedQuery(
          nowMs: nextBucketMs,
          bounds: _centralJakartaBounds,
          modes: const <TransitMode>[TransitMode.tjBrt],
        ),
        zoom: 12.0,
      );
      expect(repo.activeTripsCallCount, 2);
      expect(
        afterSwitch.any((VehicleEstimate v) => v.headwaySec == 900),
        isTrue,
      );

      // Geser bounds keluar margin 0.02 derajat -> query ulang dipanggil.
      const shiftedBounds = ViewportBounds(
        west: 106.82,
        south: -6.25,
        east: 106.90,
        north: -6.16,
      );
      await provider.getVehiclesWithZoom(
        TransitFeedQuery(
          nowMs: nextBucketMs,
          bounds: shiftedBounds,
          modes: const <TransitMode>[TransitMode.tjBrt],
        ),
        zoom: 12.0,
      );
      expect(repo.activeTripsCallCount, 3);
    });

    test('mendukung trip lintas tengah malam serviceDayOffset -1', () {
      final krlLine = encodePolyline(
        const <PolylinePoint>[
          PolylinePoint(lat: -6.22, lon: 106.85),
          PolylinePoint(lat: -6.18, lon: 106.83),
        ],
      );
      final nowMs = DateTime.utc(2026, 12, 28, 17, 50).millisecondsSinceEpoch;

      final vehicles = estimateVehiclesFromActiveTrips(
        <ActiveTripForEstimation>[
          ActiveTripForEstimation(
            tripId: 99,
            routeId: 4,
            routeGtfsId: 'krl:CIK',
            routeShortName: 'CIK',
            routeLongName: 'Cikarang Loop',
            routeColor: '#D71920',
            mode: TransitMode.krl,
            baseFareIdr: 3000,
            headsign: 'Manggarai',
            shapeId: 999,
            encodedPolyline: krlLine,
            totalDistM: 5000.0,
            startSec: 88500,
            endSec: 90300,
            isFrequencyBased: false,
            serviceDayOffset: -1,
            frequencies: const <FrequencyRecord>[],
            stopTimes: const <ActiveTripStopTime>[
              ActiveTripStopTime(
                stopSequence: 1,
                stopId: 1,
                arrivalSec: 88500,
                departureSec: 88500,
                shapeDistRatio: 0.0,
              ),
              ActiveTripStopTime(
                stopSequence: 2,
                stopId: 2,
                arrivalSec: 90300,
                departureSec: 90300,
                shapeDistRatio: 1.0,
              ),
            ],
          ),
        ],
        TransitFeedQuery(
          nowMs: nowMs,
          bounds: _centralJakartaBounds,
          modes: const <TransitMode>[TransitMode.krl],
        ),
      );

      expect(vehicles.length, 1);
      expect(vehicles.first.id, 'tt-99-prev');
      expect(vehicles.first.latitude, closeTo(-6.2, 0.01));
    });

    test('spatial thinning menjaga semua moda di zoom < 13 dan mematuhi cap', () {
      final allVehicles = <VehicleEstimate>[
        for (var i = 0; i < 80; i += 1) _makeVehicle('krl-$i', TransitMode.krl, i),
        for (var i = 0; i < 20; i += 1) _makeVehicle('mrt-$i', TransitMode.mrt, i),
        for (var i = 0; i < 20; i += 1)
          _makeVehicle('lrt-$i', TransitMode.lrtJkt, i),
        for (var i = 0; i < 200; i += 1)
          _makeVehicle('brt-$i', TransitMode.tjBrt, i),
        for (var i = 0; i < 300; i += 1)
          _makeVehicle('nbrt-$i', TransitMode.tjNonBrt, i),
        for (var i = 0; i < 300; i += 1)
          _makeVehicle('mik-$i', TransitMode.mikrotrans, i),
      ];

      final lowZoom = thinVehiclesForViewport(
        allVehicles,
        _centralJakartaBounds,
        zoom: 11.5,
      );
      expect(lowZoom.length, lessThanOrEqualTo(defaultLowZoomVehicleCap));
      expect(lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.krl), isTrue);
      expect(lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.mrt), isTrue);
      expect(lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.lrtJkt), isTrue);
      expect(lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.tjBrt), isTrue);
      expect(
        lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.tjNonBrt),
        isTrue,
      );
      expect(
        lowZoom.any((VehicleEstimate v) => v.mode == TransitMode.mikrotrans),
        isTrue,
      );

      final repeatLowZoom = thinVehiclesForViewport(
        allVehicles,
        _centralJakartaBounds,
        zoom: 11.5,
      );
      expect(
        repeatLowZoom.map((VehicleEstimate v) => v.id).toList(),
        lowZoom.map((VehicleEstimate v) => v.id).toList(),
      );

      final highZoom = thinVehiclesForViewport(
        allVehicles,
        _centralJakartaBounds,
        zoom: 14.0,
      );
      expect(highZoom.length, lessThanOrEqualTo(defaultHighZoomVehicleCap));

      final tinyCap = thinVehiclesForViewport(
        allVehicles,
        _centralJakartaBounds,
        zoom: 11.0,
        lowZoomCap: 12,
      );
      expect(tinyCap.length, lessThanOrEqualTo(12));
    });
  });
}
