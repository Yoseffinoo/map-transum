# Rencana Perbaikan dan Optimasi Audit TransumMap Flutter

## Status Sebelumnya
Migrasi penuh TransumMap ke Flutter dan penyempurnaan hybrid online-offline serta tampilan ala trafik.live sudah selesai di commit `3fb86eb` (CI run `52477021682` hijau, terverifikasi di `emulator-5554`).

## Batch Perbaikan dan Optimasi Audit Saat Ini
Cakupan temuan yang dikerjakan: #1, #2, #3, #4, #5, #6, #7, #8, #9, #10, #11, #13, dan #15 (#12 dan #14 sengaja ditunda).

1. Tahap 1 (`dart-core`, #77) selesai:
   - Fix #1: `computeActiveTripProgress` di `lib/routing/raptor.dart` memajukan `currentIdx` otomatis via loop `while` saat dekat titik akhir `WalkLeg` (`<= 50 m`) atau `TransitLeg` (`<= 100 m`).
   - Fix #2 & #15: `VehicleEstimate.headwaySec` terisi langsung dari jendela frekuensi aktif; `ScheduleFeedProvider` menambah cache `activeTrips` 2 menit (`expandedBy(0.02)`, `timeBucket`, `modesKey`, `_boundsContains`, `clearCache`).
   - Fix #6: `planTrip` menjalankan radius awal dan perluasan `1500.0`/`3000.0` m dalam 1 kali `Isolate.run` melalui `_RaptorPlanRequest` dan `_computeRaptorPlan` agar `_indexCache` dibangun 1 kali.
   - Fix #9: hapus method `TransitRepository` yang tidak terpakai (`getShapeById`, `getTransfersFromStops`, `estimateVehiclesInBounds`), hapus kode mati di `transit_db.dart` (`getNextDeparturesForRouteStop`, `getLegIntermediateStops`, `getActiveHeadwayForTrip`, `_polylineCache`), dan hapus `interpolateStopTimeRatio` di `schedule_estimator.dart`.
   - Fix #10: putus circular import `lib/feed/schedule_estimator.dart -> lib/data/transit_db.dart`.
   - Fix #11: hapus subquery berkorelasi `(SELECT st0.departure_sec ...)` di `_fetchNextDeparturesForStops`, ganti dengan cache `_cachedFreqTripOriginDepSec` (`_getFreqTripOriginDepSecMap()`).
   - Fix #13: `OsrmWalkingRouter` memakai ulang `_ownedClient` keep-alive dan menambah `dispose()`; `enrichItineraryWalkingLegs` ikut membuang router internal di `finally`.

2. Tahap 2A (`flutter-map`, #80) selesai:
   - Fix #3: tambah `pmtilesRevision` pada `TransitMapView` agar `_reloadStyle` terpanggil pasca swap OTA walau `pmtilesUri` sama.
   - Fix #7: hapus `minorRoutesSource` dan `minorRoutesLineLayer` yang selalu kosong (kini 26 layer unik).
   - Fix #8: hapus duplikasi `decodePolylineToLngLat` di `map_geojson_builder.dart`, ganti dengan `import`/`export` dari `../feed/polyline.dart`.
   - Fix #9: hapus fungsi mati `clearMarkerSpriteCache()` dan `markerSpriteIdsForColors()` di `marker_icon_generator.dart`.

3. Tahap 2B (`flutter-ui`, #81) selesai:
   - Fix #3 & #5: `lib/app.dart` melacak `_pmtilesRevision` saat `applyPmtilesUpdate` sukses dan memuat `getStopNamesMap()` pada seluruh 3 titik pembuatan `ScheduleFeedProvider`.
   - Fix #2, #3, #4, #7, #13: `MainMapScreen` meneruskan `pmtilesRevision`, menambah `WidgetsBindingObserver` untuk pause/resume `_vehicleTimer`, melewati `_refreshVehicles()` saat rute A ke B aktif (plus refresh saat `RoutePlannerSheet` ditutup), memfilter `railModes` sebelum `getShapesInBounds`, menurunkan sheet ke `_sheetSnapCompact` via `addPostFrameCallback` + `jumpTo` di `_startMapPicking`, dan memanggil `_walkingRouter.dispose()` di `dispose()`.
   - Fix #15: rapikan spasi atas dan naikkan padding bawah `VehicleRouteSheet` menjadi `bottomInset + TransumSpacing.xxl` (32 dp) agar lega pada snap `0.50`.

4. Tahap 3A (`integrator-verifier`) selesai:
   - Audit silang seluruh 15 berkas kode/test: 0 sisa simbol mati, 0 circular import, 0 error konten/kurung/lint statis, 0 duplicate layer ID, dan seluruh kontrak lintas modul cocok.
   - Menunggu commit/push, verifikasi CI `build-apk.yml`, serta uji ulang emulator dan Samsung Galaxy A14.
