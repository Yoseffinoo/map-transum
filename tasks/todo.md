# Daftar Tugas TransumMap Flutter

## Selesai (Batch Hybrid & trafik.live, commit `3fb86eb`)
- [x] Kontrak model hybrid, RAPTOR perluasan radius, geocoder Photon/Nominatim/reverse, `OsrmWalkingRouter`, dan pembaruan peta/UI ala `trafik.live`.
- [x] Perbaikan audit Tahap 3A sebelumnya (`_CenterCrosshairPin` `Positioned.fill` dan reset state picking di `onClose`).
- [x] CI run `52477021682` (24/24 step, 48 test lulus, APK `arm64-v8a` & `x86_64`) dan uji `emulator-5554`.

## Selesai (Batch Perbaikan & Optimasi Audit #1-#11, #13, #15)
- [x] (#1) `lib/routing/raptor.dart`: auto-advance `currentIdx` di `computeActiveTripProgress` untuk `WalkLeg` (`<= 50 m`) dan `TransitLeg` (`<= 100 m`) + unit test `WalkLeg -> TransitLeg -> TransitLeg`.
- [x] (#2, #15) `lib/models/transit_models.dart`, `lib/feed/schedule_estimator.dart`: `VehicleEstimate.headwaySec` dari jendela frekuensi aktif, cache `activeTrips` 2 menit (`expandedBy(0.02)`, `_boundsContains`, `modesKey`, `clearCache`), dan unit test 2 jendela frekuensi + cache.
- [x] (#3) `lib/app.dart`, `lib/screens/main_map_screen.dart`, `lib/map/transit_map_view.dart`: `pmtilesRevision` untuk reload style pasca update OTA PMTiles.
- [x] (#4) `lib/screens/main_map_screen.dart`: `_startMapPicking` menurunkan sheet ke `_sheetSnapCompact` via `addPostFrameCallback` + `jumpTo`.
- [x] (#5) `lib/app.dart`: muat `getStopNamesMap()` pada seluruh 3 titik pembuatan `ScheduleFeedProvider` (bootstrap, `onAfterSwap`, recovery).
- [x] (#6) `lib/routing/raptor.dart`: `_RaptorPlanRequest` & `_computeRaptorPlan` agar perluasan radius berjalan dalam 1 kali `Isolate.run`.
- [x] (#7) `lib/map/transit_map_view.dart`, `lib/screens/main_map_screen.dart`: hapus `minorRoutesSource`/`minorRoutesLineLayer` (26 layer) dan filter `railModes` sebelum `getShapesInBounds`.
- [x] (#8) `lib/map/map_geojson_builder.dart`: ganti duplikasi `decodePolylineToLngLat` dengan `import`/`export` dari `../feed/polyline.dart`.
- [x] (#9) Hapus kode mati di `transit_models.dart`, `transit_db.dart`, `schedule_estimator.dart`, `marker_icon_generator.dart`, dan stub fake repo di `test/core/`.
- [x] (#10) Putus circular import `lib/feed/schedule_estimator.dart <-> lib/data/transit_db.dart`.
- [x] (#11) `lib/data/transit_db.dart`: ganti subquery berkorelasi `st0` dengan cache `_cachedFreqTripOriginDepSec`.
- [x] (#13) `lib/routing/walking_router.dart`, `lib/screens/main_map_screen.dart`: reuse `_ownedClient` keep-alive dan panggil `dispose()`.
- [x] (#2 lifecycle) `lib/screens/main_map_screen.dart`: `WidgetsBindingObserver` pause/resume `_vehicleTimer` dan skip `_refreshVehicles()` saat rute A ke B aktif (plus refresh saat `RoutePlannerSheet` ditutup).
- [x] (#15 UI) `lib/widgets/vehicle_route_sheet.dart`: rapikan spasi vertikal dan naikkan padding bawah menjadi `bottomInset + TransumSpacing.xxl`.
- [x] Audit integrasi lintas modul Tahap 3A (oleh `integrator-verifier`): 0 isu bloking.

## Sengaja Ditunda
- [ ] (#12) dan (#14) sengaja ditunda sesuai arahan coordinator.

## Verifikasi Tertunda
- [ ] Commit dan push batch perbaikan & optimasi audit saat ini.
- [ ] Jalankan CI `build-apk.yml` (`flutter analyze --no-fatal-infos`, `flutter test`, build APK `arm64-v8a` & `x86_64`) karena SDK Flutter/Dart tidak terpasang lokal.
- [ ] Verifikasi ulang di `emulator-5554` (skenario sheet penuh -> `Pilih di Peta` dan jarak disclaimer `VehicleRouteSheet` di snap `0.50`).
- [ ] Uji perangkat fisik Samsung Galaxy A14 (`arm64-v8a`) dan uji mode pesawat penuh.
