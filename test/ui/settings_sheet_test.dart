import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transum_map/models/transit_models.dart';
import 'package:transum_map/theme/app_theme.dart';
import 'package:transum_map/widgets/settings_sheet.dart';

void main() {
  testWidgets(
    'SettingsSheet mengubah tema dari Terang default ke Gelap dan kembali',
    (WidgetTester tester) async {
      await tester.pumpWidget(const _SettingsThemeHarness());
      await tester.pumpAndSettle();

      Brightness currentBrightness() =>
          Theme.of(tester.element(find.byType(SettingsSheet))).brightness;

      expect(currentBrightness(), Brightness.light);
      expect(find.text('Tema Gelap'), findsOneWidget);
      expect(find.text('2026-12-28'), findsOneWidget);
      expect(find.text('Periksa Pembaruan Data'), findsOneWidget);

      final switchFinder = find.byType(Switch);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);

      await tester.tap(find.text('Tema Gelap'));
      await tester.pumpAndSettle();

      expect(currentBrightness(), Brightness.dark);
      expect(tester.widget<Switch>(switchFinder).value, isTrue);

      await tester.tap(find.text('Tema Gelap'));
      await tester.pumpAndSettle();

      expect(currentBrightness(), Brightness.light);
      expect(tester.widget<Switch>(switchFinder).value, isFalse);
    },
  );
}

class _SettingsThemeHarness extends StatefulWidget {
  const _SettingsThemeHarness();

  @override
  State<_SettingsThemeHarness> createState() => _SettingsThemeHarnessState();
}

class _SettingsThemeHarnessState extends State<_SettingsThemeHarness> {
  bool _isDarkMode = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SettingsSheet(
              isDarkMode: _isDarkMode,
              onThemeChanged: (bool value) {
                setState(() {
                  _isDarkMode = value;
                });
              },
              status: const DatasetUpdateStatus(
                readiness: DatasetReadiness.ready,
                datasetVersion: '2026-12-28',
                sqlitePath: '/data/transit.sqlite',
                pmtilesUri: 'pmtiles://file:///data/jabodetabek.pmtiles',
                builtAtUtc: '2026-12-28T10:00:00Z',
                countsByMode: <TransitMode, ModeCountSummary>{
                  TransitMode.krl: ModeCountSummary(
                    routes: 6,
                    boardingStops: 80,
                  ),
                  TransitMode.mrt: ModeCountSummary(
                    routes: 1,
                    boardingStops: 13,
                  ),
                },
              ),
              isCheckingUpdate: false,
              isDownloadingSqlite: false,
              isDownloadingPmtiles: false,
              canCheckRemoteUpdate: true,
              onCheckUpdate: () {},
            ),
          ),
        ),
      );
}
