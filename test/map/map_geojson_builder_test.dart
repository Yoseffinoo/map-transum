import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/map/map_geojson_builder.dart';
import 'package:transum_map/models/transit_models.dart';

void main() {
  test('decodePolylineToLngLat mendekode koordinat [lon, lat]', () {
    // Contoh klasik polyline Google: (38.5, -120.2), (40.7, -120.95), (43.252, -126.453).
    final coords = decodePolylineToLngLat('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    expect(coords.length, 3);
    expect(coords[0][0], closeTo(-120.2, 1e-5));
    expect(coords[0][1], closeTo(38.5, 1e-5));
    expect(coords[1][0], closeTo(-120.95, 1e-5));
    expect(coords[1][1], closeTo(40.7, 1e-5));
    expect(coords[2][0], closeTo(-126.453, 1e-5));
    expect(coords[2][1], closeTo(43.252, 1e-5));
  });

  test('hasNestedZoomExpression mendeteksi zoom di dalam case dan match', () {
    const valid = <Object>[
      'interpolate',
      <Object>['linear'],
      <Object>['zoom'],
      9,
      2.6,
      12.9,
      4.2,
    ];
    const invalidCase = <Object>[
      'case',
      <Object>[
        '==',
        <Object>['get', 'selected'],
        1,
      ],
      9,
      <Object>[
        'interpolate',
        <Object>['linear'],
        <Object>['zoom'],
        10,
        5,
        14,
        8,
      ],
    ];
    const invalidMatch = <Object>[
      'match',
      <Object>['get', 'mode'],
      'krl',
      <Object>['zoom'],
      4,
    ];

    expect(hasNestedZoomExpression(valid), isFalse);
    expect(hasNestedZoomExpression(invalidCase), isTrue);
    expect(hasNestedZoomExpression(invalidMatch), isTrue);
  });

  test('buildVehiclesGeoJson memisahkan bus dan kereta tanpa panah arah', () {
    const bus = VehicleEstimate(
      id: 'bus-1',
      tripId: 101,
      routeId: 1,
      mode: TransitMode.tjBrt,
      routeShortName: '1',
      routeColor: '#00529B',
      headsign: 'Kota',
      latitude: -6.175,
      longitude: 106.827,
      bearing: 90,
      progressRatio: 0.4,
      nextStopId: 10,
      nextStopName: 'Monas',
      nextStopSequence: 4,
      etaNextStopSec: 120,
      isFrequencyBased: false,
      isRail: false,
      freshness: FreshnessLevel.fresh,
    );
    const train = VehicleEstimate(
      id: 'krl-1',
      tripId: 202,
      routeId: 2,
      mode: TransitMode.krl,
      routeShortName: 'Bogor',
      routeColor: '#d71920',
      headsign: 'Jakarta Kota',
      latitude: -6.185,
      longitude: 106.832,
      bearing: -15,
      progressRatio: 0.6,
      nextStopId: 20,
      nextStopName: 'Gondangdia',
      nextStopSequence: 7,
      etaNextStopSec: 90,
      isFrequencyBased: false,
      isRail: true,
      freshness: FreshnessLevel.fresh,
    );

    final bundle = buildVehiclesGeoJson(
      const <VehicleEstimate>[bus, train],
      'krl-1',
    );

    final busFeatures =
        bundle.busFeatures['features']! as List<Map<String, dynamic>>;
    final railFeatures =
        bundle.railFeatures['features']! as List<Map<String, dynamic>>;

    expect(busFeatures.length, 1);
    expect(railFeatures.length, 1);
    expect(bundle.usedColors, <String>{'#00529B', '#D71920'});

    final busProps = busFeatures.first['properties']! as Map<String, dynamic>;
    expect(busProps['iconKey'], 'bus_icon_00529B');
    expect(busProps['selected'], 0);
    expect(busProps.containsKey('bearing'), isFalse);
    expect(busProps.containsKey('heading'), isFalse);

    final railProps = railFeatures.first['properties']! as Map<String, dynamic>;
    expect(railProps['capsuleKey'], 'rail_capsule_D71920');
    expect(railProps['railIconKey'], 'rail_icon_D71920');
    expect(railProps['bearing'], 345.0);
    expect(railProps['selected'], 1);
    expect(railProps.containsKey('heading'), isFalse);
    expect(railProps.containsKey('arrow'), isFalse);
  });

  test('buildVehicleRouteHighlightGeoJson menghasilkan garis dan halte ke depan',
      () {
    const train = VehicleEstimate(
      id: 'mrt-1',
      tripId: 301,
      routeId: 3,
      mode: TransitMode.mrt,
      routeShortName: 'M',
      routeColor: '#0055A5',
      headsign: 'Bundaran HI',
      latitude: -6.224,
      longitude: 106.801,
      bearing: 0,
      progressRatio: 0.5,
      nextStopId: 30,
      nextStopName: 'Senayan Mastercard',
      nextStopSequence: 8,
      etaNextStopSec: 60,
      isFrequencyBased: false,
      isRail: true,
      freshness: FreshnessLevel.fresh,
    );
    const detail = VehicleRouteDetail(
      vehicle: train,
      encodedPolyline: '_p~iF~ps|U_ulLnnqC',
      upcomingStops: <UpcomingStop>[
        UpcomingStop(
          stopId: 30,
          stopName: 'Senayan Mastercard',
          stopSequence: 8,
          lat: -6.224,
          lon: 106.801,
          arrivalSec: 36000,
          departureSec: 36020,
          isPassThroughOnly: false,
        ),
        UpcomingStop(
          stopId: 31,
          stopName: 'Istora Mandiri',
          stopSequence: 9,
          lat: -6.222,
          lon: 106.808,
          arrivalSec: 36140,
          departureSec: 36160,
          isPassThroughOnly: false,
        ),
      ],
    );

    final bundle = buildVehicleRouteHighlightGeoJson(detail);
    final lines = bundle.line['features']! as List<Map<String, dynamic>>;
    final stops = bundle.stops['features']! as List<Map<String, dynamic>>;

    expect(lines.length, 1);
    expect(stops.length, 2);
    expect(
      (stops[0]['properties']! as Map<String, dynamic>)['isNext'],
      1,
    );
    expect(
      (stops[1]['properties']! as Map<String, dynamic>)['isNext'],
      0,
    );
  });

  test('buildStopsGeoJson memisahkan halte utama dan lokal', () {
    const stops = <StopRecord>[
      StopRecord(
        id: 1,
        gtfsId: 'ST_1',
        name: 'Stasiun Gambir',
        lat: -6.176,
        lon: 106.830,
        locationType: 1,
        parentStationId: null,
        primaryMode: TransitMode.krl,
        isBoarding: true,
        isPassThroughOnly: false,
        minZoom: 12,
      ),
      StopRecord(
        id: 2,
        gtfsId: 'ST_2',
        name: 'JakLingko Menteng',
        lat: -6.192,
        lon: 106.835,
        locationType: 0,
        parentStationId: null,
        primaryMode: TransitMode.mikrotrans,
        isBoarding: true,
        isPassThroughOnly: false,
        minZoom: 14,
      ),
    ];

    final bundle = buildStopsGeoJson(stops, 1);
    final major = bundle.major['features']! as List<Map<String, dynamic>>;
    final minor = bundle.minor['features']! as List<Map<String, dynamic>>;

    expect(major.length, 1);
    expect(minor.length, 1);
    expect((major.first['properties']! as Map<String, dynamic>)['selected'], 1);
    expect((minor.first['properties']! as Map<String, dynamic>)['selected'], 0);
  });
}
