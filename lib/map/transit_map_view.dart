import 'dart:async' show unawaited;
import 'dart:math' show Point;

import 'package:flutter/widgets.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../models/transit_models.dart';
import '../theme/mode_tokens.dart';
import 'map_geojson_builder.dart';
import 'map_style_builder.dart';
import 'marker_icon_generator.dart';

abstract final class _MapIds {
  static const String majorRoutesSource = 'major-routes-source';
  static const String minorRoutesSource = 'minor-routes-source';
  static const String majorStopsSource = 'major-stops-source';
  static const String minorStopsSource = 'minor-stops-source';
  static const String vehicleRouteLineSource = 'vehicle-route-line-source';
  static const String vehicleRouteStopsSource = 'vehicle-route-stops-source';
  static const String itineraryWalkSource = 'itinerary-walk-source';
  static const String itineraryTransitSource = 'itinerary-transit-source';
  static const String itineraryStopsSource = 'itinerary-stops-source';
  static const String itineraryPinsSource = 'itinerary-pins-source';
  static const String userLocationSource = 'user-location-source';
  static const String vehiclesBusSource = 'vehicles-bus-source';
  static const String vehiclesRailSource = 'vehicles-rail-source';

  static const String majorRoutesLineLayer = 'major-routes-line';
  static const String minorRoutesLineLayer = 'minor-routes-line';

  static const String itineraryWalkLayer = 'itinerary-walk-line';
  static const String itineraryTransitCasingLayer = 'itinerary-transit-casing';
  static const String itineraryTransitLineLayer = 'itinerary-transit-line';
  static const String itineraryStopsCircleLayer = 'itinerary-stops-circle';
  static const String itineraryStopsLabelLayer = 'itinerary-stops-label';

  static const String vehicleRouteCasingLayer = 'vehicle-route-casing';
  static const String vehicleRouteLineLayer = 'vehicle-route-line';
  static const String vehicleRouteStopsLayer = 'vehicle-route-stops-circle';
  static const String vehicleRouteStopsLabelLayer = 'vehicle-route-stops-label';

  static const String majorStopsCircleLayer = 'major-stops-circle';
  static const String majorStopsSelectedLayer = 'major-stops-selected-circle';
  static const String majorStopsLabelLayer = 'major-stops-label';

  static const String minorStopsClusterCircleLayer =
      'minor-stops-cluster-circle';
  static const String minorStopsClusterCountLayer = 'minor-stops-cluster-count';
  static const String minorStopsUnclusteredLayer = 'minor-stops-unclustered';
  static const String minorStopsSelectedLayer = 'minor-stops-selected';

  static const String itineraryPinsLayer = 'itinerary-pins-circle';
  static const String userLocationHaloLayer = 'user-location-halo';
  static const String userLocationDotLayer = 'user-location-dot';

  static const String vehiclesBusSelectedHaloLayer =
      'vehicles-bus-selected-halo';
  static const String vehiclesBusDotLayer = 'vehicles-bus-dot';
  static const String vehiclesRailCapsuleLayer = 'vehicles-rail-capsule';
  static const String vehiclesRailSelectedHaloLayer =
      'vehicles-rail-selected-halo';
  static const String vehiclesBusIconLayer = 'vehicles-bus-icon';
  static const String vehiclesRailIconLayer = 'vehicles-rail-icon';

  static const Set<String> vehicleLayerIds = <String>{
    vehiclesBusSelectedHaloLayer,
    vehiclesBusDotLayer,
    vehiclesRailCapsuleLayer,
    vehiclesRailSelectedHaloLayer,
    vehiclesBusIconLayer,
    vehiclesRailIconLayer,
  };

  static const Set<String> stopLayerIds = <String>{
    majorStopsCircleLayer,
    majorStopsSelectedLayer,
    majorStopsLabelLayer,
    minorStopsUnclusteredLayer,
    minorStopsSelectedLayer,
    vehicleRouteStopsLayer,
  };

  static const Set<String> clusterLayerIds = <String>{
    minorStopsClusterCircleLayer,
    minorStopsClusterCountLayer,
  };
}

/// Kontroler kamera untuk memindahkan atau memfokuskan viewport [TransitMapView].
class TransitMapViewController {
  MapLibreMapController? _controller;

  void _attach(MapLibreMapController controller) {
    _controller = controller;
  }

  void _detach() {
    _controller = null;
  }

  /// Menggerakkan kamera peta ke koordinat [target] dengan zoom pilihan.
  Future<void> animateTo(LatLon target, {double zoom = 15}) async {
    final controller = _controller;
    if (controller == null) return;
    final clampedZoom = zoom.clamp(TransumMapZoom.min, TransumMapZoom.max);
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(target.latitude, target.longitude),
        clampedZoom,
      ),
    );
  }

  /// Menyesuaikan kamera agar seluruh area [bounds] tampak di layar.
  Future<void> fitBounds(
    ViewportBounds bounds, {
    double left = 48,
    double top = 148,
    double right = 48,
    double bottom = 280,
  }) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(bounds.south, bounds.west),
          northeast: LatLng(bounds.north, bounds.east),
        ),
        left: left,
        top: top,
        right: right,
        bottom: bottom,
      ),
    );
  }
}

/// Widget peta offline MapLibre untuk menampilkan jalur, halte, kendaraan,
/// highlight rute terpilih, dan hasil trip planner TransumMap.
class TransitMapView extends StatefulWidget {
  const TransitMapView({
    super.key,
    required this.pmtilesUri,
    required this.brightness,
    required this.shapes,
    required this.stops,
    required this.vehicles,
    this.selectedStopId,
    this.selectedVehicleId,
    this.selectedVehicleRoute,
    this.selectedItinerary,
    this.tripOrigin,
    this.tripDestination,
    this.userLocation,
    this.controller,
    this.onViewportChanged,
    this.onStopTapped,
    this.onVehicleTapped,
    this.onMapTapped,
    this.attributionBottomMargin = 16,
    this.compassTopMargin = 132,
  });

  final String pmtilesUri;
  final Brightness brightness;
  final List<ShapeRecord> shapes;
  final List<StopRecord> stops;
  final List<VehicleEstimate> vehicles;
  final int? selectedStopId;
  final String? selectedVehicleId;
  final VehicleRouteDetail? selectedVehicleRoute;
  final Itinerary? selectedItinerary;
  final TripEndpoint? tripOrigin;
  final TripEndpoint? tripDestination;
  final LatLon? userLocation;
  final TransitMapViewController? controller;
  final void Function(ViewportBounds bounds, double zoom, LatLon center)?
      onViewportChanged;
  final void Function(int stopId)? onStopTapped;
  final void Function(String vehicleId)? onVehicleTapped;
  final void Function(LatLon coords)? onMapTapped;
  final double attributionBottomMargin;
  final double compassTopMargin;

  @override
  State<TransitMapView> createState() => TransitMapViewState();
}

class TransitMapViewState extends State<TransitMapView> {
  MapLibreMapController? _mapController;
  late String _activeStyleJson;
  bool _sourcesReady = false;
  int _styleGeneration = 0;
  int _lastFeatureTapMs = 0;
  final Set<String> _registeredImageIds = <String>{};

  // Referensi data terakhir untuk menghindari update source yang tidak perlu di Exynos 850.
  List<ShapeRecord>? _lastShapes;
  bool? _lastItineraryActive;
  bool? _lastVehicleFocusOnly;
  Brightness? _lastShapesBrightness;
  List<StopRecord>? _lastStops;
  int? _lastSelectedStopId;
  List<VehicleEstimate>? _lastVehicles;
  String? _lastSelectedVehicleId;
  VehicleRouteDetail? _lastVehicleRoute;
  Itinerary? _lastItinerary;
  TripEndpoint? _lastOrigin;
  TripEndpoint? _lastDestination;
  LatLon? _lastUserLocation;

  bool get _isItineraryActive => widget.selectedItinerary != null;

  bool get _isVehicleFocusOnly =>
      widget.selectedItinerary == null && widget.selectedVehicleRoute != null;

  bool get _isLight => widget.brightness != Brightness.dark;

  @override
  void initState() {
    super.initState();
    _activeStyleJson =
        buildOfflineMapStyleJson(widget.pmtilesUri, widget.brightness);
  }

  @override
  void didUpdateWidget(covariant TransitMapView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach();
      final activeController = _mapController;
      if (activeController != null) {
        widget.controller?._attach(activeController);
      }
    }

    if (oldWidget.pmtilesUri != widget.pmtilesUri ||
        oldWidget.brightness != widget.brightness) {
      final nextStyle =
          buildOfflineMapStyleJson(widget.pmtilesUri, widget.brightness);
      if (nextStyle != _activeStyleJson) {
        _activeStyleJson = nextStyle;
        unawaited(_reloadStyle(nextStyle));
      }
      return;
    }

    if (_sourcesReady) {
      unawaited(_syncChangedSources());
    }
  }

  @override
  void dispose() {
    widget.controller?._detach();
    _mapController?.onFeatureTapped.remove(_handleFeatureTapped);
    _mapController = null;
    super.dispose();
  }

  /// Menggerakkan kamera ke [target] bila controller siap.
  Future<void> animateTo(LatLon target, {double zoom = 15}) async {
    final controller = _mapController;
    if (controller == null) return;
    final clampedZoom = zoom.clamp(TransumMapZoom.min, TransumMapZoom.max);
    await controller.animateCamera(
      CameraUpdate.newLatLngZoom(
        LatLng(target.latitude, target.longitude),
        clampedZoom,
      ),
    );
  }

  /// Menyesuaikan kamera agar seluruh area [bounds] tampak di layar.
  Future<void> fitBounds(
    ViewportBounds bounds, {
    double left = 48,
    double top = 148,
    double right = 48,
    double bottom = 280,
  }) async {
    final controller = _mapController;
    if (controller == null) return;
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(bounds.south, bounds.west),
          northeast: LatLng(bounds.north, bounds.east),
        ),
        left: left,
        top: top,
        right: right,
        bottom: bottom,
      ),
    );
  }

  void _onMapCreated(MapLibreMapController controller) {
    _mapController = controller;
    widget.controller?._attach(controller);
    controller.onFeatureTapped.add(_handleFeatureTapped);
  }

  void _onStyleLoaded() {
    unawaited(_initializeOverlays());
  }

  Future<void> _reloadStyle(String nextStyleJson) async {
    final controller = _mapController;
    if (controller == null) return;
    _styleGeneration += 1;
    _sourcesReady = false;
    _registeredImageIds.clear();
    _resetDataSnapshots();
    try {
      await controller.setStyle(nextStyleJson);
    } catch (_) {
      // Abaikan bila platform view sedang ditutup saat pergantian tema.
    }
  }

  void _resetDataSnapshots() {
    _lastShapes = null;
    _lastItineraryActive = null;
    _lastVehicleFocusOnly = null;
    _lastShapesBrightness = null;
    _lastStops = null;
    _lastSelectedStopId = null;
    _lastVehicles = null;
    _lastSelectedVehicleId = null;
    _lastVehicleRoute = null;
    _lastItinerary = null;
    _lastOrigin = null;
    _lastDestination = null;
    _lastUserLocation = null;
  }

  Future<void> _initializeOverlays() async {
    final controller = _mapController;
    if (controller == null || !mounted) return;
    final generation = ++_styleGeneration;
    _sourcesReady = false;
    _registeredImageIds.clear();
    _resetDataSnapshots();

    final isLight = _isLight;
    final surfaceHex = isLight ? '#FFFFFF' : '#111827';
    final textHex = isLight ? '#0F172A' : '#F8FAFC';
    final primaryHex = isLight ? '#2563EB' : '#60A5FA';
    final walkHex = isLight ? '#334155' : '#CBD5E1';
    final userHaloHex = isLight ? '#2563EB' : '#60A5FA';
    final warningHex = isLight ? '#B45309' : '#FBBF24';
    final mikrotransHex = getTransitModeStyle(TransitMode.mikrotrans).hexColor;

    final itineraryActive = _isItineraryActive;
    final vehicleFocusOnly = _isVehicleFocusOnly;

    final shapesBundle = buildShapesGeoJson(
      widget.shapes,
      isLight,
      dimmed: vehicleFocusOnly,
      hideAll: itineraryActive,
    );
    final stopsBundle = buildStopsGeoJson(
      widget.stops,
      widget.selectedStopId,
      hideAll: itineraryActive,
    );
    final vehiclesBundle = buildVehiclesGeoJson(
      widget.vehicles,
      widget.selectedVehicleId,
      hideAll: itineraryActive,
      onlySelected: vehicleFocusOnly,
    );
    final routeHighlightBundle =
        buildVehicleRouteHighlightGeoJson(widget.selectedVehicleRoute);
    final itineraryBundle = buildItineraryGeoJson(
      widget.selectedItinerary,
      widget.tripOrigin,
      widget.tripDestination,
    );
    final userLocationGeoJson = buildUserLocationGeoJson(widget.userLocation);

    try {
      // Daftarkan sprite warna kendaraan sebelum GeoJSON source kendaraan dipasang.
      await _ensureSpritesRegistered(
        controller,
        vehiclesBundle.usedColors,
        generation,
      );
      if (!_isCurrentGeneration(generation)) return;

      await controller.addGeoJsonSource(
        _MapIds.majorRoutesSource,
        shapesBundle.major,
      );
      await controller.addGeoJsonSource(
        _MapIds.minorRoutesSource,
        shapesBundle.minor,
      );
      await controller.addGeoJsonSource(
        _MapIds.majorStopsSource,
        stopsBundle.major,
      );
      await controller.addSource(
        _MapIds.minorStopsSource,
        GeojsonSourceProperties(
          data: stopsBundle.minor,
          cluster: true,
          clusterRadius: 44,
          clusterMaxZoom: 16,
        ),
      );
      await controller.addGeoJsonSource(
        _MapIds.vehicleRouteLineSource,
        routeHighlightBundle.line,
      );
      await controller.addGeoJsonSource(
        _MapIds.vehicleRouteStopsSource,
        routeHighlightBundle.stops,
      );
      await controller.addGeoJsonSource(
        _MapIds.itineraryWalkSource,
        itineraryBundle.walkLines,
      );
      await controller.addGeoJsonSource(
        _MapIds.itineraryTransitSource,
        itineraryBundle.transitLines,
      );
      await controller.addGeoJsonSource(
        _MapIds.itineraryStopsSource,
        itineraryBundle.itineraryStops,
      );
      await controller.addGeoJsonSource(
        _MapIds.itineraryPinsSource,
        itineraryBundle.tripPins,
      );
      await controller.addGeoJsonSource(
        _MapIds.userLocationSource,
        userLocationGeoJson,
      );
      await controller.addGeoJsonSource(
        _MapIds.vehiclesBusSource,
        vehiclesBundle.busFeatures,
      );
      await controller.addGeoJsonSource(
        _MapIds.vehiclesRailSource,
        vehiclesBundle.railFeatures,
      );
      if (!_isCurrentGeneration(generation)) return;

      // 1. Jalur rel abu-abu netral tipis (tanpa casing agar tampilan default bersih).
      await controller.addLineLayer(
        _MapIds.majorRoutesSource,
        _MapIds.majorRoutesLineLayer,
        const LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: <Object>['get', 'color'],
          lineWidth: <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            1.2,
            12,
            1.8,
            16,
            2.8,
          ],
          lineOpacity: <Object>['get', 'opacity'],
        ),
        minzoom: TransumMapZoom.min,
        enableInteraction: false,
      );
      await controller.addLineLayer(
        _MapIds.minorRoutesSource,
        _MapIds.minorRoutesLineLayer,
        const LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: <Object>['get', 'color'],
          lineWidth: <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            14,
            2,
            17,
            4,
          ],
          lineOpacity: <Object>['get', 'opacity'],
        ),
        minzoom: TransumMapZoom.minorRoutesAndStopsMin,
        enableInteraction: false,
      );

      // 2. Seluruh layer halte dan cluster (di atas jalur rel, di bawah rute aktif dan kendaraan).
      await controller.addCircleLayer(
        _MapIds.majorStopsSource,
        _MapIds.majorStopsCircleLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            3.8,
            15,
            5.2,
            17,
            6.4,
          ],
          circleColor: surfaceHex,
          circleStrokeWidth: 2.2,
          circleStrokeColor: <Object>[
            'case',
            <Object>[
              '==',
              <Object>['get', 'passThrough'],
              1,
            ],
            warningHex,
            const <Object>['get', 'color'],
          ],
        ),
        minzoom: 13.0,
      );
      await controller.addCircleLayer(
        _MapIds.majorStopsSource,
        _MapIds.majorStopsSelectedLayer,
        CircleLayerProperties(
          circleRadius: 8.5,
          circleColor: const <Object>['get', 'color'],
          circleStrokeWidth: 3.0,
          circleStrokeColor: surfaceHex,
        ),
        minzoom: 13.0,
        filter: const <Object>[
          '==',
          <Object>['get', 'selected'],
          1,
        ],
      );
      await controller.addSymbolLayer(
        _MapIds.majorStopsSource,
        _MapIds.majorStopsLabelLayer,
        SymbolLayerProperties(
          textField: const <Object>['get', 'name'],
          textFont: const <String>['NotoSansRegular'],
          textSize: 11.0,
          textOffset: const <double>[0, 1.15],
          textAnchor: 'top',
          textMaxWidth: 10.0,
          textAllowOverlap: false,
          textColor: textHex,
          textHaloColor: surfaceHex,
          textHaloWidth: 1.5,
        ),
        minzoom: 13.4,
      );
      await controller.addCircleLayer(
        _MapIds.minorStopsSource,
        _MapIds.minorStopsClusterCircleLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'step',
            <Object>['get', 'point_count'],
            11,
            10,
            14,
            30,
            17,
          ],
          circleColor: mikrotransHex,
          circleStrokeWidth: 2.0,
          circleStrokeColor: surfaceHex,
        ),
        minzoom: TransumMapZoom.minorRoutesAndStopsMin,
        filter: const <Object>['has', 'point_count'],
      );
      await controller.addSymbolLayer(
        _MapIds.minorStopsSource,
        _MapIds.minorStopsClusterCountLayer,
        const SymbolLayerProperties(
          textField: <Object>['get', 'point_count_abbreviated'],
          textFont: <String>['NotoSansMedium'],
          textSize: 11.5,
          textAllowOverlap: true,
          textColor: '#FFFFFF',
        ),
        minzoom: TransumMapZoom.minorRoutesAndStopsMin,
        filter: const <Object>['has', 'point_count'],
      );
      await controller.addCircleLayer(
        _MapIds.minorStopsSource,
        _MapIds.minorStopsUnclusteredLayer,
        CircleLayerProperties(
          circleRadius: 4.0,
          circleColor: surfaceHex,
          circleStrokeWidth: 1.6,
          circleStrokeColor: <Object>[
            'case',
            <Object>[
              '==',
              <Object>['get', 'passThrough'],
              1,
            ],
            warningHex,
            const <Object>['get', 'color'],
          ],
        ),
        minzoom: TransumMapZoom.minorRoutesAndStopsMin,
        filter: const <Object>[
          '!',
          <Object>['has', 'point_count'],
        ],
      );
      await controller.addCircleLayer(
        _MapIds.minorStopsSource,
        _MapIds.minorStopsSelectedLayer,
        CircleLayerProperties(
          circleRadius: 7.5,
          circleColor: const <Object>['get', 'color'],
          circleStrokeWidth: 2.4,
          circleStrokeColor: surfaceHex,
        ),
        minzoom: TransumMapZoom.minorRoutesAndStopsMin,
        filter: const <Object>[
          'all',
          <Object>[
            '!',
            <Object>['has', 'point_count'],
          ],
          <Object>[
            '==',
            <Object>['get', 'selected'],
            1,
          ],
        ],
      );

      // 3. Highlight rute kendaraan dan itinerary, halte fokus, pin, serta lokasi pengguna.
      await controller.addLineLayer(
        _MapIds.itineraryWalkSource,
        _MapIds.itineraryWalkLayer,
        LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: walkHex,
          lineWidth: 4.5,
          lineDasharray: const <double>[2, 2],
        ),
        enableInteraction: false,
      );
      await controller.addLineLayer(
        _MapIds.itineraryTransitSource,
        _MapIds.itineraryTransitCasingLayer,
        LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: surfaceHex,
          lineWidth: 11.0,
        ),
        enableInteraction: false,
      );
      await controller.addLineLayer(
        _MapIds.itineraryTransitSource,
        _MapIds.itineraryTransitLineLayer,
        const LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: <Object>['get', 'color'],
          lineWidth: 6.5,
        ),
        enableInteraction: false,
      );
      await controller.addLineLayer(
        _MapIds.vehicleRouteLineSource,
        _MapIds.vehicleRouteCasingLayer,
        LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: surfaceHex,
          lineWidth: 9.5,
        ),
        enableInteraction: false,
      );
      await controller.addLineLayer(
        _MapIds.vehicleRouteLineSource,
        _MapIds.vehicleRouteLineLayer,
        const LineLayerProperties(
          lineCap: 'round',
          lineJoin: 'round',
          lineColor: <Object>['get', 'color'],
          lineWidth: 5.5,
        ),
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.itineraryStopsSource,
        _MapIds.itineraryStopsCircleLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'case',
            <Object>[
              '==',
              <Object>['get', 'isMajor'],
              1,
            ],
            6.8,
            4.0,
          ],
          circleColor: surfaceHex,
          circleStrokeWidth: 2.6,
          circleStrokeColor: const <Object>['get', 'color'],
        ),
        enableInteraction: false,
      );
      await controller.addSymbolLayer(
        _MapIds.itineraryStopsSource,
        _MapIds.itineraryStopsLabelLayer,
        SymbolLayerProperties(
          textField: const <Object>['get', 'label'],
          textFont: const <String>['NotoSansMedium'],
          textSize: 11.5,
          textOffset: const <double>[0, 1.25],
          textAnchor: 'top',
          textColor: textHex,
          textHaloColor: surfaceHex,
          textHaloWidth: 1.8,
          textAllowOverlap: false,
        ),
        filter: const <Object>[
          '==',
          <Object>['get', 'isMajor'],
          1,
        ],
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.vehicleRouteStopsSource,
        _MapIds.vehicleRouteStopsLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'case',
            <Object>[
              '==',
              <Object>['get', 'isNext'],
              1,
            ],
            6.5,
            4.8,
          ],
          circleColor: surfaceHex,
          circleStrokeWidth: 2.5,
          circleStrokeColor: const <Object>['get', 'color'],
        ),
      );
      await controller.addSymbolLayer(
        _MapIds.vehicleRouteStopsSource,
        _MapIds.vehicleRouteStopsLabelLayer,
        SymbolLayerProperties(
          textField: const <Object>['get', 'name'],
          textFont: const <String>['NotoSansMedium'],
          textSize: 11.0,
          textOffset: const <double>[0, 1.25],
          textAnchor: 'top',
          textColor: textHex,
          textHaloColor: surfaceHex,
          textHaloWidth: 1.7,
          textAllowOverlap: false,
        ),
        filter: const <Object>[
          'any',
          <Object>[
            '==',
            <Object>['get', 'isNext'],
            1,
          ],
          <Object>[
            '==',
            <Object>['get', 'isEndpoint'],
            1,
          ],
        ],
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.itineraryPinsSource,
        _MapIds.itineraryPinsLayer,
        CircleLayerProperties(
          circleRadius: 8.5,
          circleColor: const <Object>['get', 'color'],
          circleStrokeWidth: 3.0,
          circleStrokeColor: surfaceHex,
        ),
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.userLocationSource,
        _MapIds.userLocationHaloLayer,
        CircleLayerProperties(
          circleRadius: 16.0,
          circleColor: userHaloHex,
          circleOpacity: 0.24,
        ),
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.userLocationSource,
        _MapIds.userLocationDotLayer,
        CircleLayerProperties(
          circleRadius: 7.0,
          circleColor: primaryHex,
          circleStrokeWidth: 2.5,
          circleStrokeColor: surfaceHex,
        ),
        enableInteraction: false,
      );

      // 4. Seluruh layer kendaraan tanpa panah arah di urutan paling atas.
      await controller.addCircleLayer(
        _MapIds.vehiclesBusSource,
        _MapIds.vehiclesBusSelectedHaloLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            9,
            12,
            12,
            15,
            16,
            17,
            19,
          ],
          circleColor: primaryHex,
          circleOpacity: 0.28,
        ),
        filter: const <Object>[
          '==',
          <Object>['get', 'selected'],
          1,
        ],
        enableInteraction: false,
      );
      await controller.addCircleLayer(
        _MapIds.vehiclesBusSource,
        _MapIds.vehiclesBusDotLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            2.6,
            11,
            3.2,
            12.9,
            4.2,
          ],
          circleColor: const <Object>['get', 'color'],
          circleStrokeColor: surfaceHex,
          circleStrokeWidth: 1.0,
        ),
        maxzoom: 13.0,
      );
      await controller.addSymbolLayer(
        _MapIds.vehiclesRailSource,
        _MapIds.vehiclesRailCapsuleLayer,
        const SymbolLayerProperties(
          iconImage: <Object>['get', 'capsuleKey'],
          iconRotate: <Object>['get', 'bearing'],
          iconRotationAlignment: 'map',
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
          iconSize: <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            0.55,
            11,
            0.72,
            12.9,
            0.90,
          ],
        ),
        maxzoom: 13.0,
      );

      // 8. Kendaraan tanpa panah arah: zoom in (>= 13).
      await controller.addCircleLayer(
        _MapIds.vehiclesRailSource,
        _MapIds.vehiclesRailSelectedHaloLayer,
        CircleLayerProperties(
          circleRadius: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            9,
            10,
            13,
            14,
            15,
            17,
            17,
            20,
          ],
          circleColor: primaryHex,
          circleOpacity: 0.28,
        ),
        filter: const <Object>[
          '==',
          <Object>['get', 'selected'],
          1,
        ],
        enableInteraction: false,
      );
      await controller.addSymbolLayer(
        _MapIds.vehiclesBusSource,
        _MapIds.vehiclesBusIconLayer,
        SymbolLayerProperties(
          iconImage: const <Object>['get', 'iconKey'],
          iconAllowOverlap: true,
          iconSize: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            0.58,
            15,
            0.72,
            17,
            0.86,
          ],
          textField: const <Object>['get', 'label'],
          textFont: const <String>['NotoSansMedium'],
          textSize: 10.0,
          textOffset: const <double>[0, 1.35],
          textAnchor: 'top',
          textAllowOverlap: false,
          textColor: textHex,
          textHaloColor: surfaceHex,
          textHaloWidth: 1.5,
        ),
        minzoom: 13.0,
      );
      await controller.addSymbolLayer(
        _MapIds.vehiclesRailSource,
        _MapIds.vehiclesRailIconLayer,
        SymbolLayerProperties(
          iconImage: const <Object>['get', 'railIconKey'],
          iconAllowOverlap: true,
          iconSize: const <Object>[
            'interpolate',
            <Object>['linear'],
            <Object>['zoom'],
            13,
            0.62,
            15,
            0.76,
            17,
            0.90,
          ],
          textField: const <Object>['get', 'label'],
          textFont: const <String>['NotoSansMedium'],
          textSize: 10.0,
          textOffset: const <double>[0, 1.4],
          textAnchor: 'top',
          textAllowOverlap: false,
          textColor: textHex,
          textHaloColor: surfaceHex,
          textHaloWidth: 1.5,
        ),
        minzoom: 13.0,
      );

      if (!_isCurrentGeneration(generation)) return;

      _recordCurrentSnapshots();
      _sourcesReady = true;
      await _emitViewportChanged();
    } catch (_) {
      // Jangan jatuhkan aplikasi jika style belum siap atau sedang diganti.
    }
  }

  void _recordCurrentSnapshots() {
    _lastShapes = widget.shapes;
    _lastItineraryActive = _isItineraryActive;
    _lastVehicleFocusOnly = _isVehicleFocusOnly;
    _lastShapesBrightness = widget.brightness;
    _lastStops = widget.stops;
    _lastSelectedStopId = widget.selectedStopId;
    _lastVehicles = widget.vehicles;
    _lastSelectedVehicleId = widget.selectedVehicleId;
    _lastVehicleRoute = widget.selectedVehicleRoute;
    _lastItinerary = widget.selectedItinerary;
    _lastOrigin = widget.tripOrigin;
    _lastDestination = widget.tripDestination;
    _lastUserLocation = widget.userLocation;
  }

  bool _isCurrentGeneration(int generation) =>
      mounted && generation == _styleGeneration && _mapController != null;

  Future<void> _ensureSpritesRegistered(
    MapLibreMapController controller,
    Iterable<String> hexColors,
    int generation,
  ) async {
    final missingColors = <String>[];
    for (final rawColor in hexColors) {
      final key = normalizeIconKey(rawColor);
      final capsuleId = railCapsuleImageId(key);
      final busId = busIconImageId(key);
      final railId = railIconImageId(key);
      if (!_registeredImageIds.contains(capsuleId) ||
          !_registeredImageIds.contains(busId) ||
          !_registeredImageIds.contains(railId)) {
        missingColors.add(rawColor);
      }
    }
    if (missingColors.isEmpty) return;

    final sprites = await generateMarkerSprites(missingColors);
    if (!_isCurrentGeneration(generation)) return;

    for (final entry in sprites.entries) {
      if (_registeredImageIds.contains(entry.key)) continue;
      await controller.addImage(entry.key, entry.value);
      _registeredImageIds.add(entry.key);
      if (!_isCurrentGeneration(generation)) return;
    }
  }

  Future<void> _syncChangedSources() async {
    final controller = _mapController;
    if (controller == null || !_sourcesReady || !mounted) return;
    final generation = _styleGeneration;

    try {
      final itineraryActive = _isItineraryActive;
      final vehicleFocusOnly = _isVehicleFocusOnly;
      final focusModeChanged = _lastItineraryActive != itineraryActive ||
          _lastVehicleFocusOnly != vehicleFocusOnly;

      if (!identical(_lastShapes, widget.shapes) ||
          focusModeChanged ||
          _lastShapesBrightness != widget.brightness) {
        final shapesBundle = buildShapesGeoJson(
          widget.shapes,
          _isLight,
          dimmed: vehicleFocusOnly,
          hideAll: itineraryActive,
        );
        await controller.setGeoJsonSource(
          _MapIds.majorRoutesSource,
          shapesBundle.major,
        );
        await controller.setGeoJsonSource(
          _MapIds.minorRoutesSource,
          shapesBundle.minor,
        );
        _lastShapes = widget.shapes;
        _lastShapesBrightness = widget.brightness;
      }

      if (!identical(_lastStops, widget.stops) ||
          _lastSelectedStopId != widget.selectedStopId ||
          focusModeChanged) {
        final stopsBundle = buildStopsGeoJson(
          widget.stops,
          widget.selectedStopId,
          hideAll: itineraryActive,
        );
        await controller.setGeoJsonSource(
          _MapIds.majorStopsSource,
          stopsBundle.major,
        );
        await controller.setGeoJsonSource(
          _MapIds.minorStopsSource,
          stopsBundle.minor,
        );
        _lastStops = widget.stops;
        _lastSelectedStopId = widget.selectedStopId;
      }

      if (!identical(_lastVehicleRoute, widget.selectedVehicleRoute)) {
        final routeBundle =
            buildVehicleRouteHighlightGeoJson(widget.selectedVehicleRoute);
        await controller.setGeoJsonSource(
          _MapIds.vehicleRouteLineSource,
          routeBundle.line,
        );
        await controller.setGeoJsonSource(
          _MapIds.vehicleRouteStopsSource,
          routeBundle.stops,
        );
        _lastVehicleRoute = widget.selectedVehicleRoute;
      }

      if (!identical(_lastItinerary, widget.selectedItinerary) ||
          !identical(_lastOrigin, widget.tripOrigin) ||
          !identical(_lastDestination, widget.tripDestination)) {
        final itineraryBundle = buildItineraryGeoJson(
          widget.selectedItinerary,
          widget.tripOrigin,
          widget.tripDestination,
        );
        await controller.setGeoJsonSource(
          _MapIds.itineraryWalkSource,
          itineraryBundle.walkLines,
        );
        await controller.setGeoJsonSource(
          _MapIds.itineraryTransitSource,
          itineraryBundle.transitLines,
        );
        await controller.setGeoJsonSource(
          _MapIds.itineraryStopsSource,
          itineraryBundle.itineraryStops,
        );
        await controller.setGeoJsonSource(
          _MapIds.itineraryPinsSource,
          itineraryBundle.tripPins,
        );
        _lastItinerary = widget.selectedItinerary;
        _lastOrigin = widget.tripOrigin;
        _lastDestination = widget.tripDestination;
      }

      if (_lastUserLocation != widget.userLocation) {
        await controller.setGeoJsonSource(
          _MapIds.userLocationSource,
          buildUserLocationGeoJson(widget.userLocation),
        );
        _lastUserLocation = widget.userLocation;
      }

      if (!identical(_lastVehicles, widget.vehicles) ||
          _lastSelectedVehicleId != widget.selectedVehicleId ||
          focusModeChanged) {
        final vehiclesBundle = buildVehiclesGeoJson(
          widget.vehicles,
          widget.selectedVehicleId,
          hideAll: itineraryActive,
          onlySelected: vehicleFocusOnly,
        );
        // Pastikan sprite warna terdaftar sebelum source kendaraan di-update.
        await _ensureSpritesRegistered(
          controller,
          vehiclesBundle.usedColors,
          generation,
        );
        if (!_isCurrentGeneration(generation)) return;

        await controller.setGeoJsonSource(
          _MapIds.vehiclesBusSource,
          vehiclesBundle.busFeatures,
        );
        await controller.setGeoJsonSource(
          _MapIds.vehiclesRailSource,
          vehiclesBundle.railFeatures,
        );
        _lastVehicles = widget.vehicles;
        _lastSelectedVehicleId = widget.selectedVehicleId;
      }

      _lastItineraryActive = itineraryActive;
      _lastVehicleFocusOnly = vehicleFocusOnly;
    } catch (_) {
      // Abaikan error transien bila style sedang berpindah saat tick kendaraan tiba.
    }
  }

  void _handleFeatureTapped(
    Point<double> point,
    LatLng coordinates,
    String id,
    String layerId,
    Annotation? annotation,
  ) {
    _lastFeatureTapMs = DateTime.now().millisecondsSinceEpoch;

    if (_MapIds.vehicleLayerIds.contains(layerId)) {
      if (id.isNotEmpty) {
        widget.onVehicleTapped?.call(id);
      } else {
        unawaited(_queryVehicleIdAtPoint(point, layerId));
      }
      return;
    }

    if (_MapIds.clusterLayerIds.contains(layerId)) {
      final currentZoom =
          _mapController?.cameraPosition?.zoom ?? TransumMapZoom.initial;
      final nextZoom =
          (currentZoom + 1.5).clamp(TransumMapZoom.min, TransumMapZoom.max);
      final controller = _mapController;
      if (controller != null) {
        unawaited(
          controller.animateCamera(
            CameraUpdate.newLatLngZoom(coordinates, nextZoom),
          ),
        );
      }
      return;
    }

    if (_MapIds.stopLayerIds.contains(layerId)) {
      final directStopId = int.tryParse(id);
      if (directStopId != null) {
        widget.onStopTapped?.call(directStopId);
      } else {
        unawaited(_queryStopIdAtPoint(point, layerId));
      }
    }
  }

  Future<void> _queryVehicleIdAtPoint(
    Point<double> point,
    String layerId,
  ) async {
    final controller = _mapController;
    if (controller == null) return;
    try {
      final features = await controller.queryRenderedFeatures(
        point,
        <String>[layerId],
        null,
      );
      if (features.isEmpty) return;
      final first = features.first;
      if (first is Map<Object?, Object?>) {
        final props = first['properties'];
        if (props is Map<Object?, Object?>) {
          final vehicleId = props['vehicleId'];
          if (vehicleId is String && vehicleId.isNotEmpty) {
            widget.onVehicleTapped?.call(vehicleId);
          }
        }
      }
    } catch (_) {
      // Abaikan bila fitur sudah hilang ketika query dijalankan.
    }
  }

  Future<void> _queryStopIdAtPoint(
    Point<double> point,
    String layerId,
  ) async {
    final controller = _mapController;
    if (controller == null) return;
    try {
      final features = await controller.queryRenderedFeatures(
        point,
        <String>[layerId],
        null,
      );
      if (features.isEmpty) return;
      final first = features.first;
      if (first is Map<Object?, Object?>) {
        final props = first['properties'];
        if (props is Map<Object?, Object?>) {
          final rawStopId = props['stopId'];
          if (rawStopId is num) {
            widget.onStopTapped?.call(rawStopId.toInt());
          } else if (rawStopId is String) {
            final parsed = int.tryParse(rawStopId);
            if (parsed != null) {
              widget.onStopTapped?.call(parsed);
            }
          }
        }
      }
    } catch (_) {
      // Abaikan bila fitur sudah hilang ketika query dijalankan.
    }
  }

  void _handleMapClick(Point<double> point, LatLng coordinates) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastFeatureTapMs < 120) {
      return;
    }
    widget.onMapTapped?.call(
      LatLon(
        latitude: coordinates.latitude,
        longitude: coordinates.longitude,
      ),
    );
  }

  void _onCameraIdle() {
    unawaited(_emitViewportChanged());
  }

  Future<void> _emitViewportChanged() async {
    final controller = _mapController;
    final callback = widget.onViewportChanged;
    if (controller == null || callback == null || !mounted) return;
    try {
      final visible = await controller.getVisibleRegion();
      final position = controller.cameraPosition;
      final center = position != null
          ? LatLon(
              latitude: position.target.latitude,
              longitude: position.target.longitude,
            )
          : LatLon(
              latitude:
                  (visible.southwest.latitude + visible.northeast.latitude) / 2,
              longitude:
                  (visible.southwest.longitude + visible.northeast.longitude) /
                      2,
            );
      final bounds = ViewportBounds(
        west: visible.southwest.longitude,
        south: visible.southwest.latitude,
        east: visible.northeast.longitude,
        north: visible.northeast.latitude,
      );
      callback(bounds, position?.zoom ?? TransumMapZoom.initial, center);
    } catch (_) {
      // Abaikan bila kamera belum siap dibaca saat startup awal.
    }
  }

  @override
  Widget build(BuildContext context) {
    return MapLibreMap(
      styleString: _activeStyleJson,
      initialCameraPosition: CameraPosition(
        target: LatLng(
          jabodetabekDefaultCenter.latitude,
          jabodetabekDefaultCenter.longitude,
        ),
        zoom: TransumMapZoom.initial,
      ),
      minMaxZoomPreference: const MinMaxZoomPreference(
        TransumMapZoom.min,
        TransumMapZoom.max,
      ),
      cameraTargetBounds: CameraTargetBounds(
        LatLngBounds(
          southwest: LatLng(jabodetabekBbox.south, jabodetabekBbox.west),
          northeast: LatLng(jabodetabekBbox.north, jabodetabekBbox.east),
        ),
      ),
      trackCameraPosition: true,
      rotateGesturesEnabled: true,
      tiltGesturesEnabled: false,
      myLocationEnabled: false,
      logoEnabled: false,
      compassEnabled: true,
      compassViewPosition: CompassViewPosition.topLeft,
      compassViewMargins: Point<num>(16, widget.compassTopMargin),
      attributionButtonPosition: AttributionButtonPosition.bottomLeft,
      attributionButtonMargins: Point<num>(12, widget.attributionBottomMargin),
      onMapCreated: _onMapCreated,
      onStyleLoadedCallback: _onStyleLoaded,
      onMapClick: _handleMapClick,
      onCameraIdle: _onCameraIdle,
    );
  }
}
