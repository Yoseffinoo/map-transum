# Rencana Penyempurnaan Hybrid Online-Offline dan Interaksi ala trafik.live

## Tujuan
Menyempurnakan akurasi rute, pencarian lokasi, dan interaksi peta TransumMap Flutter agar tetap mandiri offline sekaligus memanfaatkan layanan publik gratis (Photon, Nominatim, FOSSGIS OSRM v5 foot) saat koneksi tersedia.

## Tahapan dan Status
1. Tahap 1 (Core hybrid oleh `dart-core`, #63) selesai ditulis dan diaudit statis:
   - Penambahan `GeocodingSource.nominatim` dan `GeocodingSource.reverseGeocode`.
   - Penambahan `WalkLeg.walkingCoordinates`, `TransitLeg.boardShapeDistRatio`/`alightShapeDistRatio`, `VehicleRouteDetail.headwaySec`, dan `Itinerary.usedExtendedWalkRadius` beserta `copyWith`.
   - Perluasan radius akses/egress bertahap otomatis (1500 m lalu 3000 m) pada `planTrip` dengan batas ketat tetap terjaga di `computeRaptorItineraries`.
   - Pencarian hybrid offline -> Photon -> Nominatim dengan deduplikasi jarak `< 40 m`, serta `reverseGeocodeWithOfflineFallback` (Photon -> Nominatim -> halte terdekat <= 1500 m -> koordinat mentah).
   - Pengambil rute jalan kaki `OsrmWalkingRouter` (FOSSGIS OSRM v5 foot, cache 128 entri, validasi jarak, jeda 1100 ms antar request network) dan `enrichItineraryWalkingLegs`.
   - Resolusi `headwaySec` pada `ScheduleFeedProvider.getVehicleRouteDetail` dan `SqliteTransitRepository.getActiveHeadwayForTrip`.
2. Tahap 2A (Peta oleh `flutter-map`, #67) selesai ditulis dan diaudit statis:
   - Pemotongan polyline rute `slicePolylineForLeg` berdasarkan `boardShapeDistRatio`/`alightShapeDistRatio` dengan fallback indeks terdekat dan snap halte `< 150 m`.
   - Pemakaian `WalkLeg.walkingCoordinates` saat tersedia dengan fallback garis lurus 2 titik.
   - Tampilan halte putih berpinggiran warna moda, cluster lebih ringkas, Z-order 27 layer (seluruh layer kendaraan di paling atas), dan label `vehicle-route-stops-label` untuk halte berikutnya dan tujuan akhir.
3. Tahap 2B (UI oleh `flutter-ui`, #68) selesai ditulis dan diaudit statis:
   - Mode Pilih di Peta dengan pin crosshair tengah layar, debounce reverse geocoding 350 ms anti-race, dan kartu konfirmasi.
   - Aksi cepat Rute ke Sini untuk hasil pencarian non-halte, serta pembaruan placeholder dan exhaustive `switch` ikon `GeocodingSource` di `SearchScreen`.
   - Integrasi asinkron `OsrmWalkingRouter` + `enrichItineraryWalkingLegs` dan pemotongan polyline di `_fitItineraryOnMap`.
   - Tampilan `Jeda armada` (`Setiap X mnt`) dan ETA relatif (`Tiba` / `+X mnt`) pada `VehicleRouteSheet`.
   - Banner info ramah pada `RoutePlannerSheet` bila `usedExtendedWalkRadius == true` atau ada `WalkLeg` > 900 m.
4. Tahap 3A (Audit integrasi oleh `integrator-verifier`):
   - Audit lintas kontrak, lint, null safety, circular import, Z-order, dan cakupan unit/widget test selesai.
   - Menunggu tindak lanjut 1 bug akurasi posisi crosshair, 2 catatan minor, serta commit/push + verifikasi CI dan emulator.
