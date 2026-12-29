import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/theme/app_theme.dart';
import 'package:transum_map/widgets/vehicle_route_sheet.dart';

VehicleEstimate _buildSampleVehicle() {
  // 2026-12-29 10.40.00 WIB = 03.40.00 UTC
  final nowWibAsUtc = DateTime.utc(2026, 12, 29, 3, 40, 0).millisecondsSinceEpoch;
  return VehicleEstimate(
    id: 'fq-101-1',
    tripId: 101,
    routeId: 1,
    mode: TransitMode.tjBrt,
    routeShortName: '1',
    routeColor: '#00529B',
    headsign: 'Kota',
    latitude: -6.1944,
    longitude: 106.8229,
    bearing: 0,
    progressRatio: 0.4,
    nextStopId: 11,
    nextStopName: 'Halte Bundaran HI',
    nextStopSequence: 5,
    etaNextStopSec: 300,
    isFrequencyBased: true,
    isRail: false,
    freshness: FreshnessLevel.fresh,
    routeLongName: 'Blok M - Kota',
    baseFareIdr: 3500,
    updatedAtMs: nowWibAsUtc,
  );
}

void main() {
  testWidgets(
    'VehicleRouteSheet menampilkan Jeda armada Setiap 10 mnt dan ETA +mnt pada pemberhentian',
    (WidgetTester tester) async {
      final vehicle = _buildSampleVehicle();
      final detail = VehicleRouteDetail(
        vehicle: vehicle,
        encodedPolyline: null,
        headwaySec: 600,
        upcomingStops: const <UpcomingStop>[
          UpcomingStop(
            stopId: 11,
            stopName: 'Halte Bundaran HI',
            stopSequence: 5,
            lat: -6.1930,
            lon: 106.8229,
            arrivalSec: 10 * 3600 + 40 * 60 + 20,
            departureSec: 10 * 3600 + 40 * 60 + 40,
            isPassThroughOnly: false,
          ),
          UpcomingStop(
            stopId: 12,
            stopName: 'Halte Sarinah',
            stopSequence: 6,
            lat: -6.1878,
            lon: 106.8230,
            arrivalSec: 10 * 3600 + 45 * 60,
            departureSec: 10 * 3600 + 45 * 60 + 20,
            isPassThroughOnly: false,
          ),
        ],
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: DraggableScrollableSheet(
              initialChildSize: 0.9,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              builder: (BuildContext context, ScrollController controller) =>
                  VehicleRouteSheet(
                vehicle: vehicle,
                detail: detail,
                isLoading: false,
                scrollController: controller,
                onClose: () {},
                onFocusVehicle: () {},
                onSelectUpcomingStop: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Jeda armada'), findsOneWidget);
      expect(find.text('Setiap 10 mnt'), findsOneWidget);
      expect(find.text('Arah gerak'), findsNothing);
      expect(find.text('Tiba'), findsOneWidget);
      expect(find.text('+5 mnt'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsNWidgets(2));
    },
  );

  testWidgets(
    'VehicleRouteSheet jatuh balik ke Arah gerak saat headwaySec null',
    (WidgetTester tester) async {
      final vehicle = _buildSampleVehicle();
      final detail = VehicleRouteDetail(
        vehicle: vehicle,
        encodedPolyline: null,
        upcomingStops: const <UpcomingStop>[],
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: DraggableScrollableSheet(
              initialChildSize: 0.9,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              builder: (BuildContext context, ScrollController controller) =>
                  VehicleRouteSheet(
                vehicle: vehicle,
                detail: detail,
                isLoading: false,
                scrollController: controller,
                onClose: () {},
                onFocusVehicle: () {},
                onSelectUpcomingStop: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Arah gerak'), findsOneWidget);
      expect(find.text('Jeda armada'), findsNothing);
    },
  );
}
