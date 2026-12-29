import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/screens/search_screen.dart';
import 'package:transum_map/theme/app_theme.dart';

void main() {
  testWidgets(
    'SearchScreen tetap di atas keyboard lunak dan mengembalikan hasil pilihan',
    (WidgetTester tester) async {
      SearchSelectionResult? poppedResult;
      const sampleResults = <GeocodingResult>[
        GeocodingResult(
          id: 'stop:101',
          name: 'Stasiun Dukuh Atas',
          subtitle: 'Stasiun MRT',
          latitude: -6.2008,
          longitude: 106.8229,
          source: GeocodingSource.offlineStop,
          stopId: 101,
        ),
        GeocodingResult(
          id: 'photon:202',
          name: 'Gedung Dukuh Atas',
          subtitle: 'Jakarta Pusat',
          latitude: -6.2020,
          longitude: 106.8235,
          source: GeocodingSource.photon,
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: ThemeMode.light,
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    final result =
                        await Navigator.of(context).push<SearchSelectionResult>(
                      MaterialPageRoute<SearchSelectionResult>(
                        builder: (BuildContext routeContext) =>
                            const MediaQuery(
                          data: MediaQueryData(
                            size: Size(412, 915),
                            viewInsets: EdgeInsets.only(bottom: 300),
                            padding: EdgeInsets.only(top: 24, bottom: 16),
                          ),
                          child: _SearchScreenTestWrapper(
                            results: sampleResults,
                          ),
                        ),
                      ),
                    );
                    poppedResult = result;
                  },
                  child: const Text('Buka Pencarian'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Pencarian'));
      await tester.pumpAndSettle();

      final scaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(SearchScreen),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.resizeToAvoidBottomInset, isTrue);

      final inputFinder = find.byKey(const ValueKey<String>('search-input-field'));
      expect(inputFinder, findsOneWidget);

      final inputRect = tester.getRect(inputFinder);
      expect(inputRect.top, lessThan(160));
      expect(inputRect.bottom, lessThan(915 - 300));

      expect(find.text('Lokasi Saya'), findsOneWidget);
      expect(find.text('Pilih di Peta'), findsOneWidget);

      await tester.enterText(inputFinder, 'Dukuh');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final resultFinder = find.byKey(const ValueKey<String>('stop:101'));
      expect(resultFinder, findsOneWidget);
      expect(find.text('Stasiun Dukuh Atas'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);

      await tester.tap(resultFinder);
      await tester.pumpAndSettle();

      expect(poppedResult, isNotNull);
      expect(poppedResult!.kind, SearchSelectionKind.place);
      expect(poppedResult!.place?.stopId, 101);
      expect(poppedResult!.place?.name, 'Stasiun Dukuh Atas');
    },
  );

  testWidgets(
    'SearchScreen membedakan ikon hasil halte offline dan hasil alamat nominatim/photon',
    (WidgetTester tester) async {
      const results = <GeocodingResult>[
        GeocodingResult(
          id: 'stop:101',
          name: 'Halte Senayan',
          subtitle: 'Halte TJ BRT',
          latitude: -6.2266,
          longitude: 106.8025,
          source: GeocodingSource.offlineStop,
          stopId: 101,
        ),
        GeocodingResult(
          id: 'osm:303',
          name: 'Stadion Utama GBK',
          subtitle: 'Senayan, Jakarta Pusat',
          latitude: -6.2186,
          longitude: 106.8021,
          source: GeocodingSource.nominatim,
        ),
        GeocodingResult(
          id: 'photon:404',
          name: 'Plaza Senayan',
          subtitle: 'Tanah Abang, Jakarta Pusat',
          latitude: -6.2255,
          longitude: 106.7990,
          source: GeocodingSource.photon,
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: _SearchScreenTestWrapper(results: results),
        ),
      );

      final inputFinder = find.byKey(const ValueKey<String>('search-input-field'));
      await tester.enterText(inputFinder, 'Senayan');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.commute), findsOneWidget);
      expect(find.byIcon(Icons.place_outlined), findsNWidgets(2));
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Online'), findsNWidgets(2));
    },
  );
}

class _SearchScreenTestWrapper extends StatelessWidget {
  const _SearchScreenTestWrapper({required this.results});

  final List<GeocodingResult> results;

  @override
  Widget build(BuildContext context) => SearchScreen(
        hasUserLocation: true,
        allowPickOnMap: true,
        onSearch: (String query) async {
          final q = query.toLowerCase();
          return results
              .where(
                (GeocodingResult item) =>
                    item.name.toLowerCase().contains(q) ||
                    item.subtitle.toLowerCase().contains(q),
              )
              .toList(growable: false);
        },
      );
}
