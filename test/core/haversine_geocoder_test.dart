import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/routing/geocoder.dart';
import 'package:transum_map/routing/haversine.dart';

class _FakeStopSearchRepo implements TransitRepository {
  _FakeStopSearchRepo(
    this.stops, {
    this.nearbyStops = const <NearbyStopRecord>[],
  });

  final List<StopRecord> stops;
  final List<NearbyStopRecord> nearbyStops;

  @override
  Future<List<StopRecord>> searchStops(String query, {int limit = 25}) async {
    return stops;
  }

  @override
  Future<List<NearbyStopRecord>> getNearbyStops(NearbyStopsQuery params) async {
    return nearbyStops;
  }

  @override
  Future<void> close() async {}

  @override
  Future<List<VehicleEstimate>> estimateVehiclesInBounds(TransitFeedQuery params) {
    throw UnimplementedError();
  }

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
  Future<ShapeRecord?> getShapeById(int shapeId) {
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
  Future<List<TransferRecord>> getTransfersFromStops(List<int> stopIds) {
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
}

void main() {
  group('haversine dan estimasi jalan kaki', () {
    test('menghitung jarak, faktor 1.3x, dan bounding box', () {
      final monasToHi = haversineDistanceMeters(
        -6.17539,
        106.82715,
        -6.19505,
        106.82301,
      );
      expect(monasToHi, greaterThan(2100.0));
      expect(monasToHi, lessThan(2400.0));

      expect(estimateWalkDistanceMeters(500.0), (500.0 * walkRouteFactor).round());
      expect(estimateWalkDurationSec(500.0), (650.0 / 1.2).ceil());
      expect(
        estimateWalkDurationSec(
          50.0,
          transferBufferSec: 30,
          minSec: 60,
        ),
        greaterThanOrEqualTo(60),
      );

      final bbox = computeBoundingBox(-6.2, 106.82, 1000.0);
      expect(isPointInBounds(-6.2, 106.82, bbox), isTrue);
      expect(isPointInBounds(-6.25, 106.82, bbox), isFalse);
    });
  });

  group('geocoder offline dan online terbatas bbox Jabodetabek', () {
    test('geocodePhoton memfilter luar bbox dan mengirim User-Agent kustom', () async {
      String? capturedUserAgent;
      final client = MockClient((http.Request request) async {
        capturedUserAgent = request.headers['User-Agent'];
        return http.Response(
          jsonEncode(<String, Object?>{
            'features': <Map<String, Object?>>[
              <String, Object?>{
                'geometry': <String, Object?>{
                  'type': 'Point',
                  'coordinates': <double>[106.823, -6.195],
                },
                'properties': <String, Object?>{
                  'osm_type': 'N',
                  'osm_id': 101,
                  'name': 'Bundaran HI',
                  'street': 'Jalan MH Thamrin',
                  'city': 'Jakarta Pusat',
                },
              },
              <String, Object?>{
                'geometry': <String, Object?>{
                  'type': 'Point',
                  'coordinates': <double>[107.6191, -6.9175],
                },
                'properties': <String, Object?>{
                  'osm_type': 'N',
                  'osm_id': 202,
                  'name': 'Gedung Sate',
                  'city': 'Bandung',
                },
              },
            ],
          }),
          200,
          headers: const <String, String>{'content-type': 'application/json'},
        );
      });

      final results = await geocodePhoton('Bundaran HI', client: client);
      expect(results.length, 1);
      expect(results.first.name, 'Bundaran HI');
      expect(results.first.source, GeocodingSource.photon);
      expect(results.first.subtitle, contains('Jakarta Pusat'));
      expect(capturedUserAgent, contains('TransumMap'));
    });

    test('geocodeNominatim memparse hasil di dalam bbox dan membuang luar bbox', () async {
      String? boundedParam;
      String? capturedUserAgent;
      final client = MockClient((http.Request request) async {
        boundedParam = request.url.queryParameters['bounded'];
        capturedUserAgent = request.headers['User-Agent'];
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'osm_type': 'node',
              'osm_id': 55,
              'name': 'Stasiun Gambir',
              'display_name': 'Stasiun Gambir, Gambir, Jakarta Pusat, DKI Jakarta',
              'lat': '-6.1766',
              'lon': '106.8306',
            },
            <String, Object?>{
              'osm_type': 'node',
              'osm_id': 66,
              'name': 'Surabaya',
              'display_name': 'Surabaya, Jawa Timur',
              'lat': '-7.2575',
              'lon': '112.7521',
            },
          ]),
          200,
        );
      });

      final results = await geocodeNominatim('Gambir', client: client);
      expect(boundedParam, '1');
      expect(capturedUserAgent, contains('TransumMap'));
      expect(results.length, 1);
      expect(results.first.name, 'Stasiun Gambir');
      expect(results.first.source, GeocodingSource.nominatim);
    });

    test('searchPlaces fallback Photon ke Nominatim dan dedupe < 40 m', () async {
      const offlineStop = StopRecord(
        id: 7,
        gtfsId: 'mrt:BHI',
        name: 'Bundaran HI',
        lat: -6.193,
        lon: 106.823,
        locationType: 0,
        parentStationId: null,
        primaryMode: TransitMode.mrt,
        isBoarding: true,
        isPassThroughOnly: false,
        minZoom: 12,
      );
      final repo = _FakeStopSearchRepo(const <StopRecord>[offlineStop]);
      final client = MockClient((http.Request request) async {
        if (request.url.host.contains('photon')) {
          return http.Response(
            jsonEncode(<String, Object?>{'features': const <Object?>[]}),
            200,
          );
        }
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'osm_type': 'node',
              'osm_id': 1,
              'name': 'Stasiun Bundaran HI',
              'display_name': 'Stasiun Bundaran HI, Jakarta Pusat',
              'lat': '-6.19305',
              'lon': '106.82305',
            },
            <String, Object?>{
              'osm_type': 'node',
              'osm_id': 2,
              'name': 'Plaza Indonesia',
              'display_name': 'Plaza Indonesia, Menteng, Jakarta Pusat',
              'lat': '-6.1932',
              'lon': '106.8219',
            },
          ]),
          200,
        );
      });

      final combined = await searchPlacesWithOfflineFallback(
        'Bundaran',
        repo,
        client: client,
      );
      expect(combined.length, 2);
      expect(combined[0].source, GeocodingSource.offlineStop);
      expect(combined[1].name, 'Plaza Indonesia');
      expect(combined[1].source, GeocodingSource.nominatim);
    });

    test('reverseGeocodeWithOfflineFallback mengikuti urutan Photon -> Nominatim -> halte -> koordinat', () async {
      const nearestStop = StopRecord(
        id: 11,
        gtfsId: 'mrt:BHI',
        name: 'Bundaran HI',
        lat: -6.193,
        lon: 106.823,
        locationType: 0,
        parentStationId: null,
        primaryMode: TransitMode.mrt,
        isBoarding: true,
        isPassThroughOnly: false,
        minZoom: 12,
      );
      final repoWithStop = _FakeStopSearchRepo(
        const <StopRecord>[],
        nearbyStops: const <NearbyStopRecord>[
          NearbyStopRecord(
            stop: nearestStop,
            distanceMeters: 120.4,
            routes: <RouteRecord>[],
            nextDepartures: <StopDeparture>[],
          ),
        ],
      );
      final emptyRepo = _FakeStopSearchRepo(const <StopRecord>[]);

      // 1. Photon sukses.
      final photonClient = MockClient((http.Request request) async {
        return http.Response(
          jsonEncode(<String, Object?>{
            'features': <Map<String, Object?>>[
              <String, Object?>{
                'geometry': <String, Object?>{
                  'type': 'Point',
                  'coordinates': <double>[106.823, -6.193],
                },
                'properties': <String, Object?>{
                  'osm_type': 'W',
                  'osm_id': 9,
                  'name': 'Jalan MH Thamrin',
                  'city': 'Jakarta Pusat',
                },
              },
            ],
          }),
          200,
        );
      });
      final revPhoton = await reverseGeocodeWithOfflineFallback(
        -6.193,
        106.823,
        repoWithStop,
        client: photonClient,
      );
      expect(revPhoton.source, GeocodingSource.reverseGeocode);
      expect(revPhoton.name, 'Jalan MH Thamrin');

      // 2. Photon gagal, Nominatim sukses.
      final nomClient = MockClient((http.Request request) async {
        if (request.url.host.contains('photon')) {
          return http.Response('error', 503);
        }
        expect(request.headers['Accept-Language'], 'id,en');
        expect(request.headers['User-Agent'], contains('TransumMap'));
        return http.Response(
          jsonEncode(<String, Object?>{
            'osm_type': 'way',
            'osm_id': 15,
            'name': 'Sarina',
            'display_name': 'Sarina, Menteng, Jakarta Pusat',
            'lat': '-6.1875',
            'lon': '106.8241',
          }),
          200,
        );
      });
      final revNom = await reverseGeocodeWithOfflineFallback(
        -6.1875,
        106.8241,
        repoWithStop,
        client: nomClient,
      );
      expect(revNom.source, GeocodingSource.reverseGeocode);
      expect(revNom.name, 'Sarina');

      // 3. Keduanya gagal, fallback halte terdekat offline.
      final failClient = MockClient((http.Request request) async {
        throw http.ClientException('Offline');
      });
      final revStop = await reverseGeocodeWithOfflineFallback(
        -6.193,
        106.823,
        repoWithStop,
        client: failClient,
      );
      expect(revStop.source, GeocodingSource.reverseGeocode);
      expect(revStop.name, 'Dekat Bundaran HI (~120 m)');
      expect(revStop.stopId, 11);

      // 4. Halte juga kosong, fallback koordinat mentah.
      final revPin = await reverseGeocodeWithOfflineFallback(
        -6.19312,
        106.82345,
        emptyRepo,
        client: failClient,
      );
      expect(revPin.source, GeocodingSource.reverseGeocode);
      expect(revPin.name, 'Pin Peta (-6.1931, 106.8235)');
    });

    test('fallback mengembalikan halte offline saat jaringan gagal', () async {
      final repo = _FakeStopSearchRepo(
        const <StopRecord>[
          StopRecord(
            id: 7,
            gtfsId: 'mrt:BHI',
            name: 'Bundaran HI',
            lat: -6.193,
            lon: 106.823,
            locationType: 0,
            parentStationId: null,
            primaryMode: TransitMode.mrt,
            isBoarding: true,
            isPassThroughOnly: false,
            minZoom: 12,
          ),
        ],
      );
      final failingClient = MockClient((http.Request request) async {
        throw http.ClientException('Offline');
      });

      final combined = await searchPlacesWithOfflineFallback(
        'Bundaran',
        repo,
        useNominatim: true,
        client: failingClient,
      );
      expect(combined.length, 1);
      expect(combined.first.source, GeocodingSource.offlineStop);
      expect(combined.first.stopId, 7);
    });
  });
}
