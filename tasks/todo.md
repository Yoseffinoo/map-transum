# Daftar Tugas Penyempurnaan Hybrid dan trafik.live

## Selesai (Kode Siap Audit/Commit)
- [x] `lib/models/transit_models.dart`: enum `GeocodingSource` + field opsional & `copyWith` (`WalkLeg`, `TransitLeg`, `VehicleRouteDetail`, `Itinerary`)
- [x] `lib/routing/raptor.dart`: simpan `shapeDistRatios`, isi `boardShapeDistRatio`/`alightShapeDistRatio`, perluasan radius bertahap di `planTrip`
- [x] `lib/routing/geocoder.dart`: fallback Photon -> Nominatim + deduplikasi `< 40 m` + `reverseGeocodeWithOfflineFallback`
- [x] `lib/routing/walking_router.dart`: `OsrmWalkingRouter` dan `enrichItineraryWalkingLegs`
- [x] `lib/data/transit_db.dart` & `lib/feed/schedule_estimator.dart`: `getActiveHeadwayForTrip` dan pengisian `VehicleRouteDetail.headwaySec`
- [x] `lib/map/map_geojson_builder.dart` & `lib/map/transit_map_view.dart`: `slicePolylineForLeg`, `WalkLeg.walkingCoordinates`, Z-order 27 layer, halte ring putih, dan `vehicle-route-stops-label`
- [x] `lib/screens/main_map_screen.dart`: mode crosshair Pilih di Peta, kartu Rute ke Sini, integrasi `OsrmWalkingRouter`, dan `_fitItineraryOnMap` presisi
- [x] `lib/screens/search_screen.dart`: placeholder baru dan exhaustive `switch (item.source)`
- [x] `lib/widgets/vehicle_route_sheet.dart`: `Jeda armada` + ETA relatif `+mnt`/`Tiba` + ikon `chevron_right`
- [x] `lib/widgets/route_planner_sheet.dart`: subjudul Online & Offline + banner info jarak jauh ramah
- [x] Unit & widget tests: `test/core/walking_router_test.dart`, `test/core/raptor_test.dart`, `test/core/haversine_geocoder_test.dart`, `test/core/schedule_estimator_test.dart`, `test/map/map_geojson_builder_test.dart`, `test/ui/vehicle_route_sheet_test.dart`, `test/ui/route_planner_sheet_test.dart`, `test/ui/search_screen_test.dart`
- [x] Audit integrasi lintas modul Tahap 3A (oleh `integrator-verifier`)

## Tindak Lanjut dari Audit Tahap 3A
- [ ] (`flutter-ui`) Perbaiki posisi `_CenterCrosshairPin` di `lib/screens/main_map_screen.dart` agar tepat berada di titik `cameraPosition.target` (`_center` pada `0.50 * screenHeight`), bukan di tengah kotak `Positioned(top: 140, bottom: sheetHeight)` yang bergeser ~40 px pada sheet compact dan ~159 px pada sheet medium.
- [ ] (`flutter-ui`) Panggil `_cancelMapPicking()` di callback `onClose` milik `RoutePlannerSheet` pada `lib/screens/main_map_screen.dart` agar `_reverseGeocodeTimer` dan label picking ikut dibersihkan.
- [ ] (`dart-core`, opsional non-blocking) Hilangkan circular import `lib/data/transit_db.dart <-> lib/feed/schedule_estimator.dart` (mis. lewat callback `headwayLookup` opsional di `ScheduleFeedProvider` atau interface ringan di `lib/models/transit_models.dart`).

## Verifikasi Tertunda
- [ ] Commit dan push seluruh perubahan (setelah perbaikan audit diputuskan)
- [ ] Jalankan CI `build-apk.yml` (`flutter analyze --no-fatal-infos`, `flutter test`, build APK arm64-v8a) karena SDK Flutter/Dart tidak terpasang lokal
- [ ] Verifikasi visual dan fungsional pada emulator Android / perangkat fisik
