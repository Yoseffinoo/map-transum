import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/theme/app_theme.dart';
import 'package:transum_map/widgets/route_planner_sheet.dart';

Itinerary _buildSampleItinerary() => const Itinerary(
      id: 'it-1',
      departureSec: 10 * 3600 + 38 * 60,
      arrivalSec: 10 * 3600 + 56 * 60,
      totalDurationSec: 18 * 60,
      totalWalkMeters: 220,
      totalFareIdr: 10000,
      transferCount: 0,
      legs: <ItineraryLeg>[
        WalkLeg(
          fromName: 'Lokasi Saya',
          toName: 'Stasiun Blok M BCA',
          fromLat: -6.2448,
          fromLon: 106.7980,
          toLat: -6.2444,
          toLon: 106.7982,
          distanceMeters: 220,
          durationSec: 240,
        ),
        TransitLeg(
          mode: TransitMode.mrt,
          routeId: 10,
          routeGtfsId: 'MRT-NS',
          routeShortName: 'MRT',
          routeLongName: 'Lin Utara-Selatan',
          routeColor: '#0055A5',
          headsign: 'Bundaran HI',
          tripId: 901,
          fromStopId: 1,
          fromStopName: 'Stasiun Blok M BCA',
          fromStopSequence: 4,
          fromLat: -6.2444,
          fromLon: 106.7982,
          toStopId: 5,
          toStopName: 'Stasiun Dukuh Atas BNI',
          toStopSequence: 8,
          toLat: -6.2008,
          toLon: 106.8229,
          departureSec: 10 * 3600 + 42 * 60,
          arrivalSec: 10 * 3600 + 56 * 60,
          durationSec: 14 * 60,
          stopCount: 4,
          baseFareIdr: 10000,
          encodedPolyline: null,
          isFrequencyBased: false,
          intermediateStops: <LegIntermediateStop>[
            LegIntermediateStop(
              stopId: 2,
              stopName: 'Stasiun ASEAN',
              stopSequence: 5,
              lat: -6.2389,
              lon: 106.7984,
              arrivalSec: 10 * 3600 + 45 * 60,
              departureSec: 10 * 3600 + 45 * 60,
            ),
            LegIntermediateStop(
              stopId: 3,
              stopName: 'Stasiun Senayan Mastercard',
              stopSequence: 6,
              lat: -6.2266,
              lon: 106.8025,
              arrivalSec: 10 * 3600 + 48 * 60,
              departureSec: 10 * 3600 + 48 * 60,
            ),
            LegIntermediateStop(
              stopId: 4,
              stopName: 'Stasiun Bendungan Hilir',
              stopSequence: 7,
              lat: -6.2150,
              lon: 106.8179,
              arrivalSec: 10 * 3600 + 52 * 60,
              departureSec: 10 * 3600 + 52 * 60,
            ),
          ],
          nextDepartures: <UpcomingDeparture>[
            UpcomingDeparture(
              departureSec: 10 * 3600 + 42 * 60,
              countdownSec: 180,
              isFrequencyBased: false,
            ),
            UpcomingDeparture(
              departureSec: 10 * 3600 + 50 * 60,
              countdownSec: 660,
              isFrequencyBased: false,
            ),
            UpcomingDeparture(
              departureSec: 10 * 3600 + 58 * 60,
              countdownSec: 1140,
              isFrequencyBased: false,
            ),
          ],
        ),
      ],
    );

void main() {
  testWidgets(
    'RoutePlannerSheet menampilkan 3 jadwal berikutnya, ekspansi pemberhentian, dan penanda turun',
    (WidgetTester tester) async {
      final itinerary = _buildSampleItinerary();

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: ThemeMode.light,
          home: Scaffold(
            body: DraggableScrollableSheet(
              initialChildSize: 0.9,
              minChildSize: 0.5,
              maxChildSize: 0.95,
              builder: (BuildContext context, ScrollController controller) =>
                  RoutePlannerSheet(
                origin: const TripEndpoint(
                  label: 'Lokasi Saya',
                  latitude: -6.2448,
                  longitude: 106.7980,
                ),
                destination: const TripEndpoint(
                  label: 'Stasiun Dukuh Atas BNI',
                  latitude: -6.2008,
                  longitude: 106.8229,
                ),
                itineraries: <Itinerary>[itinerary],
                selectedItineraryId: itinerary.id,
                isSearchingRoutes: false,
                scrollController: controller,
                initiallyShowDetail: true,
                onTapOrigin: () {},
                onTapDestination: () {},
                onSwapEndpoints: () {},
                onCalculateRoutes: () {},
                onSelectItinerary: (_) {},
                onStartTracking: (_) {},
                onStopTracking: () {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('10.42, 10.50, 10.58 WIB'),
        findsOneWidget,
      );
      expect(find.text('Turun di Stasiun Dukuh Atas BNI'), findsOneWidget);
      expect(find.text('Stasiun ASEAN'), findsNothing);

      final expandFinder = find.text('Lihat 3 pemberhentian (14 mnt)');
      expect(expandFinder, findsOneWidget);
      await tester.tap(expandFinder);
      await tester.pumpAndSettle();

      expect(find.text('Stasiun ASEAN'), findsOneWidget);
      expect(find.text('Stasiun Senayan Mastercard'), findsOneWidget);
      expect(find.text('Stasiun Bendungan Hilir'), findsOneWidget);
      expect(find.text('10.45'), findsOneWidget);
    },
  );

  testWidgets(
    'RoutePlannerSheet memanggil peringatan getar tepat satu kali per leg saat 1 halte sebelum turun',
    (WidgetTester tester) async {
      final itinerary = _buildSampleItinerary();
      var alertCount = 0;

      Widget buildApp(ActiveTripProgress progress) => MaterialApp(
            theme: buildLightTheme(),
            home: Scaffold(
              body: DraggableScrollableSheet(
                initialChildSize: 0.9,
                minChildSize: 0.5,
                maxChildSize: 0.95,
                builder: (BuildContext context, ScrollController controller) =>
                    RoutePlannerSheet(
                  origin: const TripEndpoint(
                    label: 'Blok M',
                    latitude: -6.2448,
                    longitude: 106.7980,
                  ),
                  destination: const TripEndpoint(
                    label: 'Dukuh Atas',
                    latitude: -6.2008,
                    longitude: 106.8229,
                  ),
                  itineraries: <Itinerary>[itinerary],
                  selectedItineraryId: itinerary.id,
                  isSearchingRoutes: false,
                  isTrackingTrip: true,
                  activeTripProgress: progress,
                  scrollController: controller,
                  initiallyShowDetail: true,
                  onHapticAlert: () {
                    alertCount += 1;
                  },
                  onTapOrigin: () {},
                  onTapDestination: () {},
                  onSwapEndpoints: () {},
                  onCalculateRoutes: () {},
                  onSelectItinerary: (_) {},
                  onStartTracking: (_) {},
                  onStopTracking: () {},
                  onClose: () {},
                ),
              ),
            ),
          );

      const firstTick = ActiveTripProgress(
        activeLegIndex: 1,
        currentStopName: 'Stasiun Bendungan Hilir',
        nextStopName: 'Stasiun Dukuh Atas BNI',
        stopsRemainingInLeg: 1,
        isOneStopBeforeAlight: true,
        distanceToAlightMeters: 420,
        hasArrived: false,
      );
      const secondTick = ActiveTripProgress(
        activeLegIndex: 1,
        currentStopName: 'Stasiun Bendungan Hilir',
        nextStopName: 'Stasiun Dukuh Atas BNI',
        stopsRemainingInLeg: 1,
        isOneStopBeforeAlight: true,
        distanceToAlightMeters: 280,
        hasArrived: false,
      );

      await tester.pumpWidget(buildApp(firstTick));
      await tester.pumpAndSettle();
      expect(alertCount, 1);
      expect(
        find.text(
          'Bersiap turun di pemberhentian berikutnya: Stasiun Dukuh Atas BNI',
        ),
        findsOneWidget,
      );

      await tester.pumpWidget(buildApp(secondTick));
      await tester.pumpAndSettle();
      expect(alertCount, 1);
    },
  );

  testWidgets(
    'RoutePlannerSheet menampilkan banner info ramah saat usedExtendedWalkRadius aktif',
    (WidgetTester tester) async {
      final extendedItinerary = _buildSampleItinerary().copyWith(
        usedExtendedWalkRadius: true,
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
                  RoutePlannerSheet(
                origin: const TripEndpoint(
                  label: 'Perumahan',
                  latitude: -6.2550,
                  longitude: 106.7980,
                ),
                destination: const TripEndpoint(
                  label: 'Stasiun Dukuh Atas BNI',
                  latitude: -6.2008,
                  longitude: 106.8229,
                ),
                itineraries: <Itinerary>[extendedItinerary],
                selectedItineraryId: extendedItinerary.id,
                isSearchingRoutes: false,
                scrollController: controller,
                initiallyShowDetail: true,
                onTapOrigin: () {},
                onTapDestination: () {},
                onSwapEndpoints: () {},
                onCalculateRoutes: () {},
                onSelectItinerary: (_) {},
                onStartTracking: (_) {},
                onStopTracking: () {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Rute multimodal Jabodetabek (Online & Offline)'),
        findsOneWidget,
      );
      expect(
        find.textContaining('ojek online'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.info_outline), findsOneWidget);
    },
  );
}
