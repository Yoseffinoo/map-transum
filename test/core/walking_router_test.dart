import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/routing/walking_router.dart';

void main() {
  group('OsrmWalkingRouter dan enrichItineraryWalkingLegs', () {
    test('memparse respons OSRM valid, memakai cache hit, dan menolak jarak abnormal/pendek', () async {
      var httpCalls = 0;
      final client = MockClient((http.Request request) async {
        httpCalls += 1;
        expect(request.headers['User-Agent'], contains('TransumMap'));
        return http.Response(
          jsonEncode(<String, Object?>{
            'code': 'Ok',
            'routes': <Map<String, Object?>>[
              <String, Object?>{
                'distance': 420.5,
                'duration': 310.4,
                'geometry': <String, Object?>{
                  'type': 'LineString',
                  'coordinates': <List<double>>[
                    <double>[106.8200, -6.2000],
                    <double>[106.8215, -6.2010],
                    <double>[106.8230, -6.2020],
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final router = OsrmWalkingRouter(httpClient: client, maxCacheEntries: 2);
      final first = await router.fetchWalkingRoute(
        fromLat: -6.2000,
        fromLon: 106.8200,
        toLat: -6.2020,
        toLon: 106.8230,
      );
      expect(first, isNotNull);
      expect(first!.coordinates.length, 3);
      expect(first.distanceMeters, closeTo(420.5, 0.01));
      expect(first.durationSec, 310);
      expect(router.lastCallUsedNetwork, isTrue);
      expect(httpCalls, 1);

      // Panggilan kedua memakai cache tanpa memanggil HTTP lagi.
      final cached = await router.fetchWalkingRoute(
        fromLat: -6.20001,
        fromLon: 106.82001,
        toLat: -6.20201,
        toLon: 106.82301,
      );
      expect(cached, isNotNull);
      expect(router.lastCallUsedNetwork, isFalse);
      expect(httpCalls, 1);

      // Jarak < 35 m langsung mengembalikan null tanpa HTTP.
      final tooShort = await router.fetchWalkingRoute(
        fromLat: -6.2000,
        fromLon: 106.8200,
        toLat: -6.2001,
        toLon: 106.8201,
      );
      expect(tooShort, isNull);
      expect(httpCalls, 1);

      // Respons jarak abnormal ditolak.
      final abnormalRouter = OsrmWalkingRouter(
        httpClient: MockClient((http.Request request) async {
          return http.Response(
            jsonEncode(<String, Object?>{
              'code': 'Ok',
              'routes': <Map<String, Object?>>[
                <String, Object?>{
                  'distance': 50000.0,
                  'duration': 30000.0,
                  'geometry': <String, Object?>{
                    'type': 'LineString',
                    'coordinates': <List<double>>[
                      <double>[106.8200, -6.2000],
                      <double>[106.8230, -6.2020],
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      final abnormal = await abnormalRouter.fetchWalkingRoute(
        fromLat: -6.2000,
        fromLon: 106.8200,
        toLat: -6.2020,
        toLon: 106.8230,
      );
      expect(abnormal, isNull);

      // Kegagalan HTTP jatuh balik null tanpa throw.
      final failingRouter = OsrmWalkingRouter(
        httpClient: MockClient((http.Request request) async {
          throw http.ClientException('Timeout');
        }),
      );
      expect(
        await failingRouter.fetchWalkingRoute(
          fromLat: -6.2000,
          fromLon: 106.8200,
          toLat: -6.2050,
          toLon: 106.8250,
        ),
        isNull,
      );
    });

    test('enrichItineraryWalkingLegs memperbarui koordinat, durasi, jarak, dan jeda antar network call', () async {
      final delays = <Duration>[];
      var calls = 0;
      final client = MockClient((http.Request request) async {
        calls += 1;
        return http.Response(
          jsonEncode(<String, Object?>{
            'code': 'Ok',
            'routes': <Map<String, Object?>>[
              <String, Object?>{
                'distance': 350.0,
                'duration': 260.0,
                'geometry': <String, Object?>{
                  'type': 'LineString',
                  'coordinates': <List<double>>[
                    <double>[106.8200, -6.2000],
                    <double>[106.8220, -6.2020],
                  ],
                },
              },
            ],
          }),
          200,
        );
      });

      final router = OsrmWalkingRouter(httpClient: client);
      const baseItinerary = Itinerary(
        id: 'it-walk',
        departureSec: 28800,
        arrivalSec: 29400,
        totalDurationSec: 600,
        totalWalkMeters: 400.0,
        totalFareIdr: 3500,
        transferCount: 0,
        legs: <ItineraryLeg>[
          WalkLeg(
            fromName: 'Asal',
            toName: 'Halte A',
            fromLat: -6.2000,
            fromLon: 106.8200,
            toLat: -6.2020,
            toLon: 106.8220,
            distanceMeters: 200.0,
            durationSec: 200,
          ),
          WalkLeg(
            fromName: 'Halte B',
            toName: 'Tujuan',
            fromLat: -6.2100,
            fromLon: 106.8300,
            toLat: -6.2120,
            toLon: 106.8320,
            distanceMeters: 200.0,
            durationSec: 200,
          ),
        ],
      );

      final enriched = await enrichItineraryWalkingLegs(
        baseItinerary,
        provider: router,
        delayFn: (Duration d) async {
          delays.add(d);
        },
      );

      expect(calls, 2);
      expect(delays.length, 1);
      expect(delays.first, osrmRequestSpacing);
      expect(enriched.totalWalkMeters, closeTo(700.0, 0.01));
      expect(enriched.totalDurationSec, 720);
      expect(enriched.arrivalSec, 29520);
      final firstWalk = enriched.legs.first as WalkLeg;
      expect(firstWalk.walkingCoordinates?.length, 2);

      // Verifikasi dispose membersihkan cache dan aman dipanggil berulang.
      router.dispose();
      router.dispose();
    });
  });
}
