import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../feed/polyline.dart';
import '../feed/schedule_estimator.dart';
import '../map/transit_map_view.dart';
import '../models/transit_models.dart';
import '../routing/geocoder.dart';
import '../routing/haversine.dart';
import '../routing/raptor.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';
import '../widgets/formatters.dart';
import '../widgets/mode_filter_bar.dart';
import '../widgets/nearby_stops_sheet.dart';
import '../widgets/route_planner_sheet.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/vehicle_route_sheet.dart';
import 'search_screen.dart';

enum _SheetMode {
  nearbyStops,
  vehicleRoute,
  routePlanner,
}

enum _MapPickTarget {
  origin,
  destination,
}

const double _sheetSnapCompact = 0.24;
const double _sheetSnapMedium = 0.50;
const double _sheetSnapFull = 0.88;

const ViewportBounds _initialBounds = ViewportBounds(
  west: 106.7072,
  south: -6.2754,
  east: 106.9472,
  north: -6.0754,
);

/// Layar peta utama TransumMap Jabodetabek dengan tata letak ala Google Maps.
class MainMapScreen extends StatefulWidget {
  const MainMapScreen({
    super.key,
    required this.repository,
    required this.feedProvider,
    required this.pmtilesUri,
    required this.datasetStatus,
    required this.isDarkMode,
    required this.onThemeChanged,
    required this.canCheckRemoteUpdate,
    required this.onCheckUpdate,
    this.isCheckingUpdate = false,
    this.isDownloadingSqlite = false,
    this.isDownloadingPmtiles = false,
    this.downloadProgress,
    this.updateMessage,
    this.updateError,
    this.onDownloadSqlite,
    this.onDownloadPmtiles,
    this.settingsStateListenable,
  });

  final TransitRepository repository;
  final TransitFeedProvider feedProvider;
  final String pmtilesUri;
  final DatasetUpdateStatus datasetStatus;
  final bool isDarkMode;
  final ValueChanged<bool> onThemeChanged;
  final bool canCheckRemoteUpdate;
  final VoidCallback onCheckUpdate;
  final bool isCheckingUpdate;
  final bool isDownloadingSqlite;
  final bool isDownloadingPmtiles;
  final double? downloadProgress;
  final String? updateMessage;
  final String? updateError;
  final VoidCallback? onDownloadSqlite;
  final VoidCallback? onDownloadPmtiles;
  final Listenable? settingsStateListenable;

  @override
  State<MainMapScreen> createState() => _MainMapScreenState();
}

class _MainMapScreenState extends State<MainMapScreen> {
  final TransitMapViewController _mapController = TransitMapViewController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();

  List<TransitMode> _activeModes = List<TransitMode>.from(TransitMode.allModes);
  ViewportBounds _bounds = _initialBounds;
  double _zoom = TransumMapZoom.initial;
  LatLon _center = jabodetabekDefaultCenter;

  List<ShapeRecord> _shapes = const <ShapeRecord>[];
  List<StopRecord> _stops = const <StopRecord>[];
  List<VehicleEstimate> _vehicles = const <VehicleEstimate>[];
  Map<int, RouteRecord> _routesById = const <int, RouteRecord>{};

  LatLon? _userLocation;
  String _locationSourceLabel = 'Berdasarkan pusat peta aktif';

  List<NearbyStopRecord> _nearbyStops = const <NearbyStopRecord>[];
  bool _isLoadingNearby = true;

  StopRecord? _selectedStop;
  List<RouteRecord> _selectedStopRoutes = const <RouteRecord>[];
  List<StopDeparture> _selectedStopDepartures = const <StopDeparture>[];
  bool _isLoadingStopDetail = false;

  VehicleEstimate? _selectedVehicle;
  VehicleRouteDetail? _selectedVehicleDetail;
  bool _isLoadingVehicleDetail = false;

  _SheetMode _sheetMode = _SheetMode.nearbyStops;
  _MapPickTarget? _pickingTarget;

  TripEndpoint? _tripOrigin;
  TripEndpoint? _tripDestination;
  List<Itinerary> _itineraries = const <Itinerary>[];
  String? _selectedItineraryId;
  bool _isSearchingRoutes = false;
  String? _routeError;

  bool _isTrackingTrip = false;
  int _activeLegIndex = 0;
  ActiveTripProgress? _activeTripProgress;
  StreamSubscription<Position>? _trackingSubscription;

  Timer? _viewportDebounceTimer;
  Timer? _vehicleTimer;
  bool _isFetchingVehicles = false;
  double _currentSheetFraction = _sheetSnapCompact;

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_handleSheetExtentChanged);
    unawaited(_loadRouteCatalog());
    unawaited(_requestCurrentLocation(recenter: false));
    unawaited(_loadViewportLayers());
    unawaited(_loadNearbyStops());
    unawaited(_refreshVehicles());
    _startVehicleTicker();
  }

  @override
  void didUpdateWidget(covariant MainMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      unawaited(_loadRouteCatalog());
      unawaited(_loadViewportLayers());
      unawaited(_loadNearbyStops());
    }
    if (oldWidget.feedProvider != widget.feedProvider) {
      unawaited(_refreshVehicles());
    }
  }

  @override
  void dispose() {
    _viewportDebounceTimer?.cancel();
    _vehicleTimer?.cancel();
    unawaited(_trackingSubscription?.cancel());
    _sheetController.removeListener(_handleSheetExtentChanged);
    _sheetController.dispose();
    super.dispose();
  }

  void _handleSheetExtentChanged() {
    if (!_sheetController.isAttached) {
      return;
    }
    final nextSize = _sheetController.size;
    if ((nextSize - _currentSheetFraction).abs() > 0.005) {
      setState(() {
        _currentSheetFraction = nextSize;
      });
    }
  }

  void _animateSheetTo(double target) {
    if (!_sheetController.isAttached) {
      return;
    }
    unawaited(
      _sheetController.animateTo(
        target,
        duration: TransumMotion.sheet,
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _startVehicleTicker() {
    _vehicleTimer?.cancel();
    _vehicleTimer = Timer.periodic(TransumMotion.vehicleTick, (_) {
      unawaited(_refreshVehicles());
    });
  }

  Future<void> _loadRouteCatalog() async {
    try {
      final routes = await widget.repository.getRoutes();
      if (!mounted) {
        return;
      }
      final map = <int, RouteRecord>{
        for (final route in routes) route.id: route,
      };
      _routesById = map;
    } on Object {
      // Abaikan bila repository sedang diganti saat pembaruan OTA.
    }
  }

  Future<void> _requestCurrentLocation({required bool recenter}) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _locationSourceLabel = 'Layanan GPS mati, memakai pusat peta';
          });
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _locationSourceLabel =
                'Izin GPS tidak aktif, menampilkan sekitar pusat peta';
          });
        }
        return;
      }

      final lastKnown = await Geolocator.getLastKnownPosition();
      if (lastKnown != null && mounted) {
        final coords = LatLon(
          latitude: lastKnown.latitude,
          longitude: lastKnown.longitude,
        );
        setState(() {
          _userLocation = coords;
          _locationSourceLabel = 'Berdasarkan lokasi GPS Anda';
        });
        if (recenter) {
          unawaited(_mapController.animateTo(coords, zoom: 15));
        }
      }

      final current = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
        ),
      );
      if (!mounted) {
        return;
      }
      final fresh = LatLon(
        latitude: current.latitude,
        longitude: current.longitude,
      );
      setState(() {
        _userLocation = fresh;
        _locationSourceLabel = 'Berdasarkan lokasi GPS Anda';
      });
      if (recenter) {
        unawaited(_mapController.animateTo(fresh, zoom: 15));
      }
      unawaited(_loadNearbyStops());
    } on Object {
      if (mounted) {
        setState(() {
          _locationSourceLabel = 'GPS tidak tersedia, memakai pusat peta';
        });
      }
    }
  }

  Future<void> _loadViewportLayers() async {
    if (_activeModes.isEmpty) {
      if (mounted) {
        setState(() {
          _shapes = const <ShapeRecord>[];
          _stops = const <StopRecord>[];
        });
      }
      return;
    }

    try {
      final shapesFuture = widget.repository.getShapesInBounds(
        ShapesInBoundsQuery(
          bounds: _bounds,
          zoom: _zoom,
          modes: _activeModes,
        ),
      );
      final stopsFuture = _zoom >= TransumMapZoom.majorStopsMin
          ? widget.repository.getStopsInBounds(
              StopsInBoundsQuery(
                bounds: _bounds,
                zoom: _zoom,
                modes: _activeModes,
                limit: _zoom >= TransumMapZoom.minorRoutesAndStopsMin
                    ? 600
                    : 250,
              ),
            )
          : Future<List<StopRecord>>.value(const <StopRecord>[]);

      final results = await Future.wait<Object>(<Future<Object>>[
        shapesFuture,
        stopsFuture,
      ]);
      if (!mounted) {
        return;
      }
      setState(() {
        _shapes = results[0] as List<ShapeRecord>;
        _stops = results[1] as List<StopRecord>;
      });
    } on Object {
      // Pertahankan layer sebelumnya saat query gagal sementara.
    }
  }

  Future<void> _refreshVehicles() async {
    if (_isFetchingVehicles || _activeModes.isEmpty) {
      if (_activeModes.isEmpty && _vehicles.isNotEmpty && mounted) {
        setState(() {
          _vehicles = const <VehicleEstimate>[];
        });
      }
      return;
    }

    _isFetchingVehicles = true;
    try {
      final query = TransitFeedQuery(
        nowMs: DateTime.now().millisecondsSinceEpoch,
        bounds: _bounds,
        modes: _activeModes,
      );
      final feed = widget.feedProvider;
      final List<VehicleEstimate> nextVehicles;
      if (feed is ScheduleFeedProvider) {
        nextVehicles = await feed.getVehiclesWithZoom(query, zoom: _zoom);
      } else {
        nextVehicles = await feed.getVehicles(query);
      }
      if (!mounted) {
        return;
      }
      VehicleEstimate? updatedSelected;
      final selectedId = _selectedVehicle?.id;
      if (selectedId != null) {
        for (final item in nextVehicles) {
          if (item.id == selectedId) {
            updatedSelected = item;
            break;
          }
        }
      }
      setState(() {
        _vehicles = nextVehicles;
        if (updatedSelected != null) {
          _selectedVehicle = updatedSelected;
        }
      });
    } on Object {
      // Abaikan error sementara agar peta tetap responsif.
    } finally {
      _isFetchingVehicles = false;
    }
  }

  Future<void> _loadNearbyStops() async {
    if (_activeModes.isEmpty) {
      if (mounted) {
        setState(() {
          _nearbyStops = const <NearbyStopRecord>[];
          _isLoadingNearby = false;
        });
      }
      return;
    }

    final anchor = _userLocation ?? _center;
    if (mounted) {
      setState(() {
        _isLoadingNearby = true;
      });
    }

    try {
      final results = await widget.repository.getNearbyStops(
        NearbyStopsQuery(
          latitude: anchor.latitude,
          longitude: anchor.longitude,
          radiusMeters: 2000,
          limit: 10,
          modes: _activeModes,
          includePassThrough: true,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _nearbyStops = results;
        _isLoadingNearby = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _nearbyStops = const <NearbyStopRecord>[];
          _isLoadingNearby = false;
        });
      }
    }
  }

  void _handleViewportChanged(
    ViewportBounds bounds,
    double zoom,
    LatLon center,
  ) {
    _bounds = bounds;
    _zoom = zoom;
    _center = center;
    _viewportDebounceTimer?.cancel();
    _viewportDebounceTimer = Timer(const Duration(milliseconds: 180), () {
      unawaited(_loadViewportLayers());
      unawaited(_refreshVehicles());
    });
  }

  void _handleToggleMode(TransitMode mode) {
    setState(() {
      if (_activeModes.contains(mode)) {
        if (_activeModes.length == 1) {
          _activeModes = List<TransitMode>.from(TransitMode.allModes);
        } else {
          _activeModes = _activeModes
              .where((TransitMode item) => item != mode)
              .toList(growable: false);
        }
      } else {
        _activeModes = <TransitMode>[..._activeModes, mode];
      }
    });
    unawaited(_loadViewportLayers());
    unawaited(_loadNearbyStops());
    unawaited(_refreshVehicles());
  }

  void _handleResetAllModes() {
    setState(() {
      _activeModes = List<TransitMode>.from(TransitMode.allModes);
    });
    unawaited(_loadViewportLayers());
    unawaited(_loadNearbyStops());
    unawaited(_refreshVehicles());
  }

  Future<void> _openStopDetail(StopRecord stop) async {
    setState(() {
      _selectedVehicle = null;
      _selectedVehicleDetail = null;
      _selectedStop = stop;
      _sheetMode = _SheetMode.nearbyStops;
      _isLoadingStopDetail = true;
    });

    unawaited(
      _mapController.animateTo(
        LatLon(latitude: stop.lat, longitude: stop.lon),
        zoom: math.max(_zoom, 15),
      ),
    );
    _animateSheetTo(_sheetSnapMedium);

    List<RouteRecord> cachedRoutes = const <RouteRecord>[];
    for (final item in _nearbyStops) {
      if (item.stop.id == stop.id) {
        cachedRoutes = item.routes;
        break;
      }
    }
    _selectedStopRoutes = cachedRoutes;

    if (stop.isPassThroughOnly) {
      _selectedStopDepartures = const <StopDeparture>[];
      if (cachedRoutes.isEmpty) {
        try {
          final nearby = await widget.repository.getNearbyStops(
            NearbyStopsQuery(
              latitude: stop.lat,
              longitude: stop.lon,
              radiusMeters: 80,
              limit: 5,
              includePassThrough: true,
              nowMs: DateTime.now().millisecondsSinceEpoch,
            ),
          );
          for (final item in nearby) {
            if (item.stop.id == stop.id) {
              cachedRoutes = item.routes;
              break;
            }
          }
        } on Object {
          // Biarkan daftar rute kosong bila gagal.
        }
      }
      if (mounted) {
        setState(() {
          _selectedStopRoutes = cachedRoutes;
          _isLoadingStopDetail = false;
        });
      }
      return;
    }

    try {
      final departures = await widget.repository.getNextDeparturesForStop(
        NextDeparturesQuery(
          stopId: stop.id,
          nowMs: DateTime.now().millisecondsSinceEpoch,
          limit: 18,
          windowSec: 7200,
        ),
      );
      if (cachedRoutes.isEmpty) {
        final seen = <int>{};
        final derived = <RouteRecord>[];
        for (final dep in departures) {
          if (!seen.add(dep.routeId)) {
            continue;
          }
          final route = _routesById[dep.routeId];
          if (route != null) {
            derived.add(route);
          }
        }
        cachedRoutes = derived;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _selectedStopDepartures = departures;
        _selectedStopRoutes = cachedRoutes;
        _isLoadingStopDetail = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _selectedStopDepartures = const <StopDeparture>[];
          _isLoadingStopDetail = false;
        });
      }
    }
  }

  Future<void> _handleStopTapped(int stopId) async {
    StopRecord? resolved;
    for (final item in _nearbyStops) {
      if (item.stop.id == stopId) {
        resolved = item.stop;
        break;
      }
    }
    if (resolved == null) {
      for (final stop in _stops) {
        if (stop.id == stopId) {
          resolved = stop;
          break;
        }
      }
    }
    resolved ??= await widget.repository.getStopById(stopId);
    if (resolved == null || !mounted) {
      return;
    }

    if (_pickingTarget != null) {
      final pickedStop = resolved;
      if (pickedStop.isPassThroughOnly) {
        setState(() {
          _routeError =
              '${pickedStop.name} hanya dilintasi dan tidak melayani naik atau turun.';
          _pickingTarget = null;
          _sheetMode = _SheetMode.routePlanner;
        });
        return;
      }
      _applyPickedEndpoint(
        TripEndpoint(
          label: pickedStop.name,
          latitude: pickedStop.lat,
          longitude: pickedStop.lon,
          stopId: pickedStop.id,
        ),
      );
      return;
    }

    await _openStopDetail(resolved);
  }

  Future<void> _handleVehicleTapped(String vehicleId) async {
    VehicleEstimate? matched;
    for (final item in _vehicles) {
      if (item.id == vehicleId) {
        matched = item;
        break;
      }
    }
    if (matched == null) {
      return;
    }

    setState(() {
      _pickingTarget = null;
      _selectedStop = null;
      _selectedVehicle = matched;
      _selectedVehicleDetail = null;
      _sheetMode = _SheetMode.vehicleRoute;
      _isLoadingVehicleDetail = true;
    });
    _animateSheetTo(_sheetSnapMedium);

    try {
      final detail = await widget.feedProvider.getVehicleRouteDetail(
        matched,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted || _selectedVehicle?.id != matched.id) {
        return;
      }
      setState(() {
        _selectedVehicleDetail = detail;
        _isLoadingVehicleDetail = false;
      });
    } on Object {
      if (mounted && _selectedVehicle?.id == matched.id) {
        setState(() {
          _isLoadingVehicleDetail = false;
        });
      }
    }
  }

  void _handleMapTapped(LatLon coords) {
    if (_pickingTarget != null) {
      _applyPickedEndpoint(
        TripEndpoint(
          label:
              'Pin Peta (${coords.latitude.toStringAsFixed(4)}, ${coords.longitude.toStringAsFixed(4)})',
          latitude: coords.latitude,
          longitude: coords.longitude,
        ),
      );
      return;
    }

    if (_selectedVehicle != null) {
      setState(() {
        _selectedVehicle = null;
        _selectedVehicleDetail = null;
        _sheetMode = _SheetMode.nearbyStops;
      });
    }
  }

  void _applyPickedEndpoint(TripEndpoint endpoint) {
    final target = _pickingTarget;
    setState(() {
      if (target == _MapPickTarget.origin) {
        _tripOrigin = endpoint;
      } else {
        _tripDestination = endpoint;
      }
      _pickingTarget = null;
      _routeError = null;
      _sheetMode = _SheetMode.routePlanner;
    });
    _animateSheetTo(_sheetSnapMedium);
  }

  Future<void> _openSearchScreen({required _MapPickTarget? target}) async {
    final result = await Navigator.of(context).push<SearchSelectionResult>(
      MaterialPageRoute<SearchSelectionResult>(
        builder: (BuildContext context) => SearchScreen(
          title: target == _MapPickTarget.origin
              ? 'Pilih Titik Asal'
              : target == _MapPickTarget.destination
                  ? 'Pilih Titik Tujuan'
                  : 'Cari Lokasi',
          hintText: target == _MapPickTarget.origin
              ? 'Ketik halte, stasiun, atau alamat asal...'
              : target == _MapPickTarget.destination
                  ? 'Ketik halte, stasiun, atau alamat tujuan...'
                  : 'Cari halte, stasiun, atau rute...',
          hasUserLocation: _userLocation != null,
          allowPickOnMap: true,
          onSearch: (String query) => searchPlacesWithOfflineFallback(
            query,
            widget.repository,
            limit: 12,
          ),
        ),
      ),
    );

    if (result == null || !mounted) {
      return;
    }

    switch (result.kind) {
      case SearchSelectionKind.pickOnMap:
        setState(() {
          _pickingTarget = target ?? _MapPickTarget.destination;
          _sheetMode = _SheetMode.routePlanner;
        });
        _animateSheetTo(_sheetSnapCompact);
        return;
      case SearchSelectionKind.myLocation:
        final loc = _userLocation;
        if (loc == null) {
          return;
        }
        final endpoint = TripEndpoint(
          label: 'Lokasi Saya',
          latitude: loc.latitude,
          longitude: loc.longitude,
        );
        if (target == _MapPickTarget.origin || target == null) {
          setState(() {
            _tripOrigin = endpoint;
            _sheetMode = _SheetMode.routePlanner;
          });
        } else {
          setState(() {
            _tripDestination = endpoint;
            _sheetMode = _SheetMode.routePlanner;
          });
        }
        _animateSheetTo(_sheetSnapMedium);
        return;
      case SearchSelectionKind.place:
        final place = result.place;
        if (place == null) {
          return;
        }
        if (target != null) {
          final endpoint = TripEndpoint(
            label: place.name,
            latitude: place.latitude,
            longitude: place.longitude,
            stopId: place.stopId,
          );
          setState(() {
            if (target == _MapPickTarget.origin) {
              _tripOrigin = endpoint;
            } else {
              _tripDestination = endpoint;
            }
            _routeError = null;
            _sheetMode = _SheetMode.routePlanner;
          });
          _animateSheetTo(_sheetSnapMedium);
          return;
        }

        if (place.stopId != null) {
          final stop = await widget.repository.getStopById(place.stopId!);
          if (stop != null && mounted) {
            await _openStopDetail(stop);
            return;
          }
        }
        unawaited(
          _mapController.animateTo(
            LatLon(latitude: place.latitude, longitude: place.longitude),
            zoom: 15.5,
          ),
        );
        unawaited(_loadNearbyStops());
    }
  }

  void _openRoutePlanner() {
    setState(() {
      _selectedVehicle = null;
      _selectedVehicleDetail = null;
      _selectedStop = null;
      _sheetMode = _SheetMode.routePlanner;
      if (_tripOrigin == null && _userLocation != null) {
        _tripOrigin = TripEndpoint(
          label: 'Lokasi Saya',
          latitude: _userLocation!.latitude,
          longitude: _userLocation!.longitude,
        );
      }
    });
    _animateSheetTo(_sheetSnapMedium);
  }

  void _handleUseStopAsOrigin(StopRecord stop) {
    if (stop.isPassThroughOnly) {
      return;
    }
    setState(() {
      _tripOrigin = TripEndpoint(
        label: stop.name,
        latitude: stop.lat,
        longitude: stop.lon,
        stopId: stop.id,
      );
      _selectedStop = null;
      _routeError = null;
      _sheetMode = _SheetMode.routePlanner;
    });
    _animateSheetTo(_sheetSnapMedium);
  }

  void _handleUseStopAsDestination(StopRecord stop) {
    if (stop.isPassThroughOnly) {
      return;
    }
    setState(() {
      _tripDestination = TripEndpoint(
        label: stop.name,
        latitude: stop.lat,
        longitude: stop.lon,
        stopId: stop.id,
      );
      _selectedStop = null;
      _routeError = null;
      _sheetMode = _SheetMode.routePlanner;
    });
    _animateSheetTo(_sheetSnapMedium);
  }

  void _handleSwapEndpoints() {
    _stopTripTracking();
    setState(() {
      final oldOrigin = _tripOrigin;
      _tripOrigin = _tripDestination;
      _tripDestination = oldOrigin;
      _itineraries = const <Itinerary>[];
      _selectedItineraryId = null;
      _routeError = null;
    });
  }

  Future<void> _handleCalculateRoutes() async {
    final origin = _tripOrigin;
    final destination = _tripDestination;
    if (origin == null || destination == null) {
      setState(() {
        _routeError = 'Pilih titik asal dan titik tujuan terlebih dahulu.';
      });
      return;
    }

    _stopTripTracking();
    setState(() {
      _isSearchingRoutes = true;
      _routeError = null;
    });

    try {
      final results = await planTrip(
        widget.repository,
        PlanTripParams(
          origin: origin,
          destination: destination,
          departureMs: DateTime.now().millisecondsSinceEpoch,
          modes: _activeModes,
          maxTransfers: 3,
          maxItineraries: 5,
        ),
      );
      if (!mounted) {
        return;
      }

      if (results.isEmpty) {
        setState(() {
          _itineraries = const <Itinerary>[];
          _selectedItineraryId = null;
          _isSearchingRoutes = false;
          _routeError =
              'Tidak ditemukan rute yang sesuai pada jam layanan saat ini. Aktifkan lebih banyak moda atau geser titik lebih dekat ke halte atau stasiun.';
        });
        return;
      }

      final first = results.first;
      setState(() {
        _itineraries = results;
        _selectedItineraryId = first.id;
        _isSearchingRoutes = false;
      });
      _fitItineraryOnMap(first);
      _animateSheetTo(_sheetSnapMedium);
    } on Object {
      if (mounted) {
        setState(() {
          _isSearchingRoutes = false;
          _routeError =
              'Terjadi kendala saat menghitung rute lokal. Silakan coba lagi.';
        });
      }
    }
  }

  void _handleSelectItinerary(String itineraryId) {
    setState(() {
      _selectedItineraryId = itineraryId;
    });
    final found = _findSelectedItinerary();
    if (found != null) {
      _fitItineraryOnMap(found);
    }
  }

  void _fitItineraryOnMap(Itinerary itinerary) {
    var west = double.infinity;
    var south = double.infinity;
    var east = -double.infinity;
    var north = -double.infinity;

    void include(double lat, double lon) {
      if (!lat.isFinite || !lon.isFinite) {
        return;
      }
      if (lon < west) west = lon;
      if (lon > east) east = lon;
      if (lat < south) south = lat;
      if (lat > north) north = lat;
    }

    if (_tripOrigin != null) {
      include(_tripOrigin!.latitude, _tripOrigin!.longitude);
    }
    if (_tripDestination != null) {
      include(_tripDestination!.latitude, _tripDestination!.longitude);
    }

    for (final leg in itinerary.legs) {
      switch (leg) {
        case WalkLeg():
          include(leg.fromLat, leg.fromLon);
          include(leg.toLat, leg.toLon);
        case TransitLeg():
          include(leg.fromLat, leg.fromLon);
          include(leg.toLat, leg.toLon);
          final encoded = leg.encodedPolyline;
          if (encoded != null && encoded.isNotEmpty) {
            final points = decodePolylineToLngLat(encoded);
            for (final pt in points) {
              include(pt[1], pt[0]);
            }
          }
      }
    }

    if (!west.isFinite || !south.isFinite) {
      return;
    }
    const minSpan = 0.004;
    if (east - west < minSpan) {
      west -= minSpan / 2;
      east += minSpan / 2;
    }
    if (north - south < minSpan) {
      south -= minSpan / 2;
      north += minSpan / 2;
    }

    unawaited(
      _mapController.fitBounds(
        ViewportBounds(west: west, south: south, east: east, north: north),
      ),
    );
  }

  Itinerary? _findSelectedItinerary() {
    if (_itineraries.isEmpty) {
      return null;
    }
    final selectedId = _selectedItineraryId;
    if (selectedId == null) {
      return _itineraries.first;
    }
    for (final item in _itineraries) {
      if (item.id == selectedId) {
        return item;
      }
    }
    return _itineraries.first;
  }

  Future<void> _startTripTracking(Itinerary itinerary) async {
    await _trackingSubscription?.cancel();
    _activeLegIndex = 0;

    final initialPos = _userLocation ??
        (_tripOrigin != null
            ? LatLon(
                latitude: _tripOrigin!.latitude,
                longitude: _tripOrigin!.longitude,
              )
            : null);

    setState(() {
      _isTrackingTrip = true;
      _selectedItineraryId = itinerary.id;
      _activeTripProgress = initialPos != null
          ? computeActiveTripProgress(itinerary, initialPos, _activeLegIndex)
          : null;
    });

    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
      const settings = LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      );
      _trackingSubscription =
          Geolocator.getPositionStream(locationSettings: settings).listen(
        (Position pos) {
          if (!mounted || !_isTrackingTrip) {
            return;
          }
          final coords = LatLon(
            latitude: pos.latitude,
            longitude: pos.longitude,
          );
          final progress = computeActiveTripProgress(
            itinerary,
            coords,
            _activeLegIndex,
          );
          _activeLegIndex = progress.activeLegIndex;
          setState(() {
            _userLocation = coords;
            _locationSourceLabel = 'Berdasarkan lokasi GPS Anda';
            _activeTripProgress = progress;
          });
        },
        onError: (_) {
          // Biarkan status terakhir tetap tampil bila sinyal GPS melemah.
        },
      );
    } on Object {
      // Tetap aktif dengan lokasi terakhir bila stream gagal dimulai.
    }
  }

  void _stopTripTracking() {
    unawaited(_trackingSubscription?.cancel());
    _trackingSubscription = null;
    if (!mounted) {
      return;
    }
    setState(() {
      _isTrackingTrip = false;
      _activeLegIndex = 0;
      _activeTripProgress = null;
    });
  }

  void _openSettingsSheet() {
    unawaited(
      showSettingsSheet(
        context: context,
        builder: (BuildContext sheetContext) {
          final listenable = widget.settingsStateListenable;
          Widget buildSheet() => SettingsSheet(
                isDarkMode: widget.isDarkMode,
                onThemeChanged: widget.onThemeChanged,
                status: widget.datasetStatus,
                isCheckingUpdate: widget.isCheckingUpdate,
                isDownloadingSqlite: widget.isDownloadingSqlite,
                isDownloadingPmtiles: widget.isDownloadingPmtiles,
                downloadProgress: widget.downloadProgress,
                updateMessage: widget.updateMessage,
                updateError: widget.updateError,
                canCheckRemoteUpdate: widget.canCheckRemoteUpdate,
                onCheckUpdate: widget.onCheckUpdate,
                onDownloadSqlite: widget.onDownloadSqlite,
                onDownloadPmtiles: widget.onDownloadPmtiles,
                onClose: () => Navigator.of(sheetContext).pop(),
              );

          if (listenable == null) {
            return buildSheet();
          }
          return AnimatedBuilder(
            animation: listenable,
            builder: (BuildContext _, Widget? _) => buildSheet(),
          );
        },
      ),
    );
  }

  double? _selectedStopDistance() {
    final stop = _selectedStop;
    if (stop == null) {
      return null;
    }
    final anchor = _userLocation ?? _center;
    return haversineDistanceMeters(
      anchor.latitude,
      anchor.longitude,
      stop.lat,
      stop.lon,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final brightness = widget.isDarkMode ? Brightness.dark : Brightness.light;
    final selectedItinerary = _sheetMode == _SheetMode.routePlanner
        ? _findSelectedItinerary()
        : null;
    final gpsButtonBottom =
        (size.height * _currentSheetFraction).clamp(0.0, size.height * 0.72) +
            TransumSpacing.md;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: <Widget>[
          Positioned.fill(
            child: TransitMapView(
              controller: _mapController,
              pmtilesUri: widget.pmtilesUri,
              brightness: brightness,
              shapes: _shapes,
              stops: _stops,
              vehicles: _vehicles,
              selectedStopId: _selectedStop?.id,
              selectedVehicleId: _selectedVehicle?.id,
              selectedVehicleRoute: _selectedVehicleDetail,
              selectedItinerary: selectedItinerary,
              tripOrigin: _tripOrigin,
              tripDestination: _tripDestination,
              userLocation: _userLocation,
              onViewportChanged: _handleViewportChanged,
              onStopTapped: (int stopId) => unawaited(_handleStopTapped(stopId)),
              onVehicleTapped: (String vehicleId) =>
                  unawaited(_handleVehicleTapped(vehicleId)),
              onMapTapped: _handleMapTapped,
              attributionBottomMargin:
                  (size.height * _currentSheetFraction).clamp(
                        0.0,
                        size.height * 0.72,
                      ) +
                      8,
              compassTopMargin: 196,
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    TransumSpacing.lg,
                    TransumSpacing.sm,
                    TransumSpacing.lg,
                    TransumSpacing.sm,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: _FloatingSearchBar(
                          onTap: () => unawaited(_openSearchScreen(target: null)),
                        ),
                      ),
                      const SizedBox(width: TransumSpacing.sm),
                      Material(
                        color: theme.colorScheme.primary,
                        elevation: 3,
                        shadowColor: Colors.black.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(TransumRadius.pill),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _openRoutePlanner,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: TransumTouchTarget.minSize,
                              minWidth: TransumTouchTarget.minSize,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: TransumSpacing.md,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.directions,
                                    size: 18,
                                    color: theme.colorScheme.onPrimary,
                                  ),
                                  const SizedBox(width: TransumSpacing.xs),
                                  Text(
                                    'Rute',
                                    style:
                                        theme.textTheme.labelMedium?.copyWith(
                                      color: theme.colorScheme.onPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                ModeFilterBar(
                  activeModes: _activeModes,
                  onToggleMode: _handleToggleMode,
                  onResetAllModes: _handleResetAllModes,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    TransumSpacing.lg,
                    TransumSpacing.sm,
                    TransumSpacing.lg,
                    0,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: _buildTopContextBanner(context),
                      ),
                      const SizedBox(width: TransumSpacing.sm),
                      _MapFloatingIconButton(
                        icon: Icons.settings_outlined,
                        tooltip: 'Pengaturan dan status data',
                        onTap: _openSettingsSheet,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_currentSheetFraction < 0.78)
            Positioned(
              right: TransumSpacing.lg,
              bottom: gpsButtonBottom,
              child: _MapFloatingIconButton(
                icon: Icons.my_location,
                tooltip: 'Pusatkan ke lokasi GPS saya',
                onTap: () => unawaited(_requestCurrentLocation(recenter: true)),
              ),
            ),
          DraggableScrollableSheet(
            controller: _sheetController,
            initialChildSize: _sheetSnapCompact,
            minChildSize: _sheetSnapCompact,
            maxChildSize: _sheetSnapFull,
            snap: true,
            snapSizes: const <double>[
              _sheetSnapCompact,
              _sheetSnapMedium,
              _sheetSnapFull,
            ],
            builder: (BuildContext context, ScrollController scrollController) =>
                Material(
              color: ext.surface,
              elevation: 10,
              shadowColor: Colors.black.withValues(alpha: 0.22),
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(TransumRadius.xl),
                ),
                side: BorderSide(color: ext.borderSubtle),
              ),
              clipBehavior: Clip.antiAlias,
              child: _buildSheetContent(scrollController),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopContextBanner(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);

    if (_pickingTarget != null) {
      final label = _pickingTarget == _MapPickTarget.origin ? 'asal' : 'tujuan';
      return Material(
        color: ext.surfaceElevated,
        elevation: 3,
        borderRadius: BorderRadius.circular(TransumRadius.md),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            TransumSpacing.md,
            TransumSpacing.xs,
            TransumSpacing.xs,
            TransumSpacing.xs,
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.pin_drop_outlined,
                size: 18,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: TransumSpacing.xs),
              Expanded(
                child: Text(
                  'Ketuk peta untuk memilih titik $label',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              TextButton(
                onPressed: () {
                  setState(() {
                    _pickingTarget = null;
                  });
                },
                child: const Text('Batal'),
              ),
            ],
          ),
        ),
      );
    }

    final progress = _activeTripProgress;
    if (_isTrackingTrip && progress != null) {
      final isAlert = progress.isOneStopBeforeAlight;
      final isArrived = progress.hasArrived;
      final bgColor = isArrived
          ? ext.successSoft
          : isAlert
              ? ext.warningSoft
              : ext.surfaceElevated;
      final fgColor = isArrived
          ? ext.onSuccessSoft
          : isAlert
              ? ext.onWarningSoft
              : ext.textPrimary;
      final message = isArrived
          ? 'Anda telah tiba di tujuan'
          : isAlert
              ? 'Bersiap turun: ${progress.nextStopName}'
              : 'Sisa ${progress.stopsRemainingInLeg} pemberhentian (${formatDistance(progress.distanceToAlightMeters)})';

      return Material(
        color: bgColor,
        elevation: 3,
        borderRadius: BorderRadius.circular(TransumRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: TransumSpacing.md,
            vertical: TransumSpacing.sm,
          ),
          child: Row(
            children: <Widget>[
              Icon(
                isArrived
                    ? Icons.check_circle_outline
                    : isAlert
                        ? Icons.notifications_active_outlined
                        : Icons.navigation_outlined,
                size: 18,
                color: fgColor,
              ),
              const SizedBox(width: TransumSpacing.xs),
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: fgColor),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildSheetContent(ScrollController scrollController) =>
      switch (_sheetMode) {
        _SheetMode.vehicleRoute when _selectedVehicle != null =>
          VehicleRouteSheet(
            vehicle: _selectedVehicle!,
            detail: _selectedVehicleDetail,
            isLoading: _isLoadingVehicleDetail,
            scrollController: scrollController,
            onClose: () {
              setState(() {
                _selectedVehicle = null;
                _selectedVehicleDetail = null;
                _sheetMode = _SheetMode.nearbyStops;
              });
            },
            onFocusVehicle: () {
              final target = _selectedVehicle;
              if (target != null) {
                unawaited(
                  _mapController.animateTo(
                    LatLon(
                      latitude: target.latitude,
                      longitude: target.longitude,
                    ),
                    zoom: 15.5,
                  ),
                );
              }
            },
            onSelectUpcomingStop: (UpcomingStop upcoming) {
              unawaited(_handleStopTapped(upcoming.stopId));
            },
          ),
        _SheetMode.routePlanner => RoutePlannerSheet(
            origin: _tripOrigin,
            destination: _tripDestination,
            itineraries: _itineraries,
            selectedItineraryId: _selectedItineraryId,
            isSearchingRoutes: _isSearchingRoutes,
            routeError: _routeError,
            activeTripProgress: _activeTripProgress,
            isTrackingTrip: _isTrackingTrip,
            scrollController: scrollController,
            onTapOrigin: () =>
                unawaited(_openSearchScreen(target: _MapPickTarget.origin)),
            onTapDestination: () => unawaited(
              _openSearchScreen(target: _MapPickTarget.destination),
            ),
            onSwapEndpoints: _handleSwapEndpoints,
            onCalculateRoutes: () => unawaited(_handleCalculateRoutes()),
            onSelectItinerary: _handleSelectItinerary,
            onStartTracking: (Itinerary itinerary) =>
                unawaited(_startTripTracking(itinerary)),
            onStopTracking: _stopTripTracking,
            onClose: () {
              setState(() {
                _pickingTarget = null;
                _sheetMode = _SheetMode.nearbyStops;
              });
              _animateSheetTo(_sheetSnapCompact);
            },
          ),
        _ => NearbyStopsSheet(
            nearbyStops: _nearbyStops,
            selectedStop: _selectedStop,
            selectedStopRoutes: _selectedStopRoutes,
            selectedStopDepartures: _selectedStopDepartures,
            selectedStopDistanceMeters: _selectedStopDistance(),
            isLoadingNearby: _isLoadingNearby,
            isLoadingStopDetail: _isLoadingStopDetail,
            locationSourceLabel: _locationSourceLabel,
            scrollController: scrollController,
            onSelectStop: (StopRecord stop) => unawaited(_openStopDetail(stop)),
            onClearSelectedStop: () {
              setState(() {
                _selectedStop = null;
              });
            },
            onUseAsOrigin: _handleUseStopAsOrigin,
            onUseAsDestination: _handleUseStopAsDestination,
            onRefreshNearby: () => unawaited(_loadNearbyStops()),
          ),
      };
}

class _FloatingSearchBar extends StatelessWidget {
  const _FloatingSearchBar({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: 'Cari halte, stasiun, atau rute',
      child: Material(
        color: ext.surface,
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.16),
        shape: StadiumBorder(side: BorderSide(color: ext.borderSubtle)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TransumTouchTarget.minSize,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TransumSpacing.lg,
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.search, color: ext.textSecondary, size: 22),
                  const SizedBox(width: TransumSpacing.sm),
                  Expanded(
                    child: Text(
                      'Cari halte, stasiun, atau rute...',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: ext.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MapFloatingIconButton extends StatelessWidget {
  const _MapFloatingIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    return Material(
      color: ext.surface,
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      shape: CircleBorder(side: BorderSide(color: ext.borderSubtle)),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        onPressed: onTap,
        tooltip: tooltip,
        icon: Icon(icon, color: ext.textPrimary),
        constraints: const BoxConstraints(
          minWidth: TransumTouchTarget.minSize,
          minHeight: TransumTouchTarget.minSize,
        ),
      ),
    );
  }
}
