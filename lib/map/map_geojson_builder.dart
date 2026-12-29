import '../models/transit_models.dart';

const double _polylineScale = 1e5;

const Map<TransitMode, String> _defaultModeHex = <TransitMode, String>{
  TransitMode.tjBrt: '#00529B',
  TransitMode.tjNonBrt: '#0369A1',
  TransitMode.mikrotrans: '#0F766E',
  TransitMode.krl: '#D71920',
  TransitMode.mrt: '#0055A5',
  TransitMode.lrtJkt: '#C80010',
  TransitMode.lrtJbk: '#0E6938',
};

const Set<TransitMode> _majorModes = <TransitMode>{
  TransitMode.krl,
  TransitMode.mrt,
  TransitMode.lrtJkt,
  TransitMode.lrtJbk,
  TransitMode.tjBrt,
};

const String _railNeutralLightHex = '#94A3B8';
const String _railNeutralDarkHex = '#475569';
const String _passThroughStopHex = '#B45309';
const String _originPinHex = '#2563EB';
const String _destinationPinHex = '#C2410C';

final RegExp _hexRgbRegex = RegExp(r'^#?([0-9a-fA-F]{6})$');
final RegExp _hexArgbRegex = RegExp(r'^#?([0-9a-fA-F]{8})$');

/// Menormalisasi warna koridor menjadi 6 digit hex kapital tanpa tanda `#`
/// agar warna yang sama berbagi satu sprite di memori GPU.
String normalizeIconKey(String hexColor) {
  final trimmed = hexColor.trim();
  final rgbMatch = _hexRgbRegex.firstMatch(trimmed);
  if (rgbMatch != null) {
    return rgbMatch.group(1)!.toUpperCase();
  }
  final argbMatch = _hexArgbRegex.firstMatch(trimmed);
  if (argbMatch != null) {
    return argbMatch.group(1)!.substring(2).toUpperCase();
  }
  return '00529B';
}

/// Mengembalikan ID sprite kapsul kereta untuk zoom out.
String railCapsuleImageId(String hexColor) =>
    'rail_capsule_${normalizeIconKey(hexColor)}';

/// Mengembalikan ID sprite ikon vektor bus untuk zoom in.
String busIconImageId(String hexColor) =>
    'bus_icon_${normalizeIconKey(hexColor)}';

/// Mengembalikan ID sprite ikon vektor kereta untuk zoom in.
String railIconImageId(String hexColor) =>
    'rail_icon_${normalizeIconKey(hexColor)}';

/// Memastikan string warna berupa `#RRGGBB` valid atau kembali ke [fallback].
String resolveValidHexString(String? raw, String fallback) {
  if (raw == null) return fallback;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return fallback;

  final rgbMatch = _hexRgbRegex.firstMatch(trimmed);
  if (rgbMatch != null) {
    return '#${rgbMatch.group(1)!.toUpperCase()}';
  }
  final argbMatch = _hexArgbRegex.firstMatch(trimmed);
  if (argbMatch != null) {
    return '#${argbMatch.group(1)!.substring(2).toUpperCase()}';
  }
  return fallback;
}

String _modeFallbackColor(TransitMode mode) =>
    _defaultModeHex[mode] ?? '#00529B';

double _normalizeBearing(double bearing) {
  if (!bearing.isFinite) return 0;
  final mod = bearing % 360.0;
  return mod < 0 ? mod + 360.0 : mod;
}

Map<String, dynamic> emptyFeatureCollection() => <String, dynamic>{
      'type': 'FeatureCollection',
      'features': <Map<String, dynamic>>[],
    };

class ShapesGeoJsonBundle {
  const ShapesGeoJsonBundle({
    required this.major,
    required this.minor,
  });

  final Map<String, dynamic> major;
  final Map<String, dynamic> minor;
}

class StopsGeoJsonBundle {
  const StopsGeoJsonBundle({
    required this.major,
    required this.minor,
  });

  final Map<String, dynamic> major;
  final Map<String, dynamic> minor;
}

class VehiclesGeoJsonBundle {
  const VehiclesGeoJsonBundle({
    required this.busFeatures,
    required this.railFeatures,
    required this.usedColors,
  });

  final Map<String, dynamic> busFeatures;
  final Map<String, dynamic> railFeatures;
  final Set<String> usedColors;
}

class VehicleRouteHighlightGeoJsonBundle {
  const VehicleRouteHighlightGeoJsonBundle({
    required this.line,
    required this.stops,
  });

  final Map<String, dynamic> line;
  final Map<String, dynamic> stops;
}

class ItineraryGeoJsonBundle {
  const ItineraryGeoJsonBundle({
    required this.transitLines,
    required this.walkLines,
    required this.itineraryStops,
    required this.tripPins,
  });

  final Map<String, dynamic> transitLines;
  final Map<String, dynamic> walkLines;
  final Map<String, dynamic> itineraryStops;
  final Map<String, dynamic> tripPins;
}

/// Mendekode Google Encoded Polyline presisi 1e5 menjadi daftar koordinat `[lon, lat]`.
List<List<double>> decodePolylineToLngLat(String encoded) {
  if (encoded.isEmpty) {
    return <List<double>>[];
  }

  final coords = <List<double>>[];
  var index = 0;
  final length = encoded.length;
  var lat = 0;
  var lon = 0;

  while (index < length) {
    var shift = 0;
    var result = 0;
    var completed = false;

    while (index < length) {
      final byte = encoded.codeUnitAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) break;
    final deltaLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lat += deltaLat;

    shift = 0;
    result = 0;
    completed = false;

    while (index < length) {
      final byte = encoded.codeUnitAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
      if (byte < 0x20) {
        completed = true;
        break;
      }
    }
    if (!completed) break;
    final deltaLon = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lon += deltaLon;

    coords.add(<double>[lon / _polylineScale, lat / _polylineScale]);
  }

  return coords;
}

/// Membangun koleksi jalur rel abu-abu netral tipis untuk tampilan default.
/// Jalur bus tidak dirender agar peta tetap bersih seperti trafik.live.
ShapesGeoJsonBundle buildShapesGeoJson(
  List<ShapeRecord> shapes,
  bool isLight, {
  bool dimmed = false,
  bool hideAll = false,
}) {
  if (hideAll) {
    return ShapesGeoJsonBundle(
      major: emptyFeatureCollection(),
      minor: emptyFeatureCollection(),
    );
  }

  final majorFeatures = <Map<String, dynamic>>[];
  final railColor = isLight ? _railNeutralLightHex : _railNeutralDarkHex;
  final railOpacity = dimmed ? 0.22 : (isLight ? 0.62 : 0.52);

  for (final shape in shapes) {
    if (!shape.mode.isRail) continue;

    final coords = decodePolylineToLngLat(shape.encodedPolyline);
    if (coords.length < 2) continue;

    final shortName = (shape.routeShortName?.trim().isNotEmpty ?? false)
        ? shape.routeShortName!.trim()
        : shape.mode.shortLabel;

    majorFeatures.add(<String, dynamic>{
      'type': 'Feature',
      'id': shape.id.toString(),
      'geometry': <String, dynamic>{
        'type': 'LineString',
        'coordinates': coords,
      },
      'properties': <String, dynamic>{
        'color': railColor,
        'mode': shape.mode.dbValue,
        'routeShortName': shortName,
        'opacity': railOpacity,
        'casingOpacity': 0.0,
      },
    });
  }

  return ShapesGeoJsonBundle(
    major: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': majorFeatures,
    },
    minor: emptyFeatureCollection(),
  );
}

/// Membangun koleksi halte/stasiun terpisah antara moda utama dan moda lokal.
StopsGeoJsonBundle buildStopsGeoJson(
  List<StopRecord> stops,
  int? selectedStopId, {
  bool hideAll = false,
}) {
  if (hideAll) {
    return StopsGeoJsonBundle(
      major: emptyFeatureCollection(),
      minor: emptyFeatureCollection(),
    );
  }

  final majorFeatures = <Map<String, dynamic>>[];
  final minorFeatures = <Map<String, dynamic>>[];

  for (final stop in stops) {
    final color = stop.isPassThroughOnly
        ? _passThroughStopHex
        : _modeFallbackColor(stop.primaryMode);
    final isSelected = stop.id == selectedStopId;

    final feature = <String, dynamic>{
      'type': 'Feature',
      'id': stop.id.toString(),
      'geometry': <String, dynamic>{
        'type': 'Point',
        'coordinates': <double>[stop.lon, stop.lat],
      },
      'properties': <String, dynamic>{
        'stopId': stop.id,
        'name': stop.name,
        'mode': stop.primaryMode.dbValue,
        'color': color,
        'passThrough': stop.isPassThroughOnly ? 1 : 0,
        'selected': isSelected ? 1 : 0,
      },
    };

    if (_majorModes.contains(stop.primaryMode)) {
      majorFeatures.add(feature);
    } else {
      minorFeatures.add(feature);
    }
  }

  return StopsGeoJsonBundle(
    major: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': majorFeatures,
    },
    minor: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': minorFeatures,
    },
  );
}

/// Membangun fitur bus dan kereta secara terpisah tanpa fitur panah arah.
VehiclesGeoJsonBundle buildVehiclesGeoJson(
  List<VehicleEstimate> vehicles,
  String? selectedVehicleId, {
  bool hideAll = false,
  bool onlySelected = false,
}) {
  if (hideAll) {
    return VehiclesGeoJsonBundle(
      busFeatures: emptyFeatureCollection(),
      railFeatures: emptyFeatureCollection(),
      usedColors: <String>{},
    );
  }

  final busList = <Map<String, dynamic>>[];
  final railList = <Map<String, dynamic>>[];
  final usedColors = <String>{};

  for (final vehicle in vehicles) {
    if (onlySelected &&
        selectedVehicleId != null &&
        vehicle.id != selectedVehicleId) {
      continue;
    }

    final color = resolveValidHexString(
      vehicle.routeColor,
      _modeFallbackColor(vehicle.mode),
    );
    usedColors.add(color);

    final label = vehicle.routeShortName.trim().isNotEmpty
        ? vehicle.routeShortName.trim()
        : vehicle.mode.shortLabel;
    final selectedFlag = vehicle.id == selectedVehicleId ? 1 : 0;

    if (vehicle.isRail) {
      railList.add(<String, dynamic>{
        'type': 'Feature',
        'id': vehicle.id,
        'geometry': <String, dynamic>{
          'type': 'Point',
          'coordinates': <double>[vehicle.longitude, vehicle.latitude],
        },
        'properties': <String, dynamic>{
          'vehicleId': vehicle.id,
          'mode': vehicle.mode.dbValue,
          'color': color,
          'label': label,
          'bearing': _normalizeBearing(vehicle.bearing),
          'capsuleKey': railCapsuleImageId(color),
          'railIconKey': railIconImageId(color),
          'selected': selectedFlag,
        },
      });
    } else {
      busList.add(<String, dynamic>{
        'type': 'Feature',
        'id': vehicle.id,
        'geometry': <String, dynamic>{
          'type': 'Point',
          'coordinates': <double>[vehicle.longitude, vehicle.latitude],
        },
        'properties': <String, dynamic>{
          'vehicleId': vehicle.id,
          'mode': vehicle.mode.dbValue,
          'color': color,
          'label': label,
          'iconKey': busIconImageId(color),
          'selected': selectedFlag,
        },
      });
    }
  }

  return VehiclesGeoJsonBundle(
    busFeatures: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': busList,
    },
    railFeatures: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': railList,
    },
    usedColors: usedColors,
  );
}

/// Membangun garis rute aktif dan daftar halte ke depan untuk kendaraan yang diketuk.
VehicleRouteHighlightGeoJsonBundle buildVehicleRouteHighlightGeoJson(
  VehicleRouteDetail? detail,
) {
  if (detail == null) {
    return VehicleRouteHighlightGeoJsonBundle(
      line: emptyFeatureCollection(),
      stops: emptyFeatureCollection(),
    );
  }

  final vehicle = detail.vehicle;
  final color = resolveValidHexString(
    vehicle.routeColor,
    _modeFallbackColor(vehicle.mode),
  );

  List<List<double>> coords = <List<double>>[];
  final encoded = detail.encodedPolyline;
  if (encoded != null && encoded.isNotEmpty) {
    coords = decodePolylineToLngLat(encoded);
  }
  if (coords.length < 2 && detail.upcomingStops.isNotEmpty) {
    coords = <List<double>>[
      <double>[vehicle.longitude, vehicle.latitude],
      for (final stop in detail.upcomingStops) <double>[stop.lon, stop.lat],
    ];
  }

  final lineFeatures = <Map<String, dynamic>>[];
  if (coords.length >= 2) {
    lineFeatures.add(<String, dynamic>{
      'type': 'Feature',
      'id': 'vehicle-route-${vehicle.id}',
      'geometry': <String, dynamic>{
        'type': 'LineString',
        'coordinates': coords,
      },
      'properties': <String, dynamic>{
        'vehicleId': vehicle.id,
        'mode': vehicle.mode.dbValue,
        'color': color,
      },
    });
  }

  final stopFeatures = <Map<String, dynamic>>[];
  for (var i = 0; i < detail.upcomingStops.length; i += 1) {
    final stop = detail.upcomingStops[i];
    stopFeatures.add(<String, dynamic>{
      'type': 'Feature',
      'id': stop.stopId.toString(),
      'geometry': <String, dynamic>{
        'type': 'Point',
        'coordinates': <double>[stop.lon, stop.lat],
      },
      'properties': <String, dynamic>{
        'stopId': stop.stopId,
        'name': stop.stopName,
        'sequence': stop.stopSequence,
        'color': stop.isPassThroughOnly ? _passThroughStopHex : color,
        'isNext': i == 0 ? 1 : 0,
        'passThrough': stop.isPassThroughOnly ? 1 : 0,
      },
    });
  }

  return VehicleRouteHighlightGeoJsonBundle(
    line: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': lineFeatures,
    },
    stops: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': stopFeatures,
    },
  );
}

/// Membangun koleksi garis transit, jalan kaki, halte perjalanan, dan pin asal/tujuan dari hasil trip planner.
ItineraryGeoJsonBundle buildItineraryGeoJson(
  Itinerary? itinerary,
  TripEndpoint? origin,
  TripEndpoint? destination,
) {
  final transitFeatures = <Map<String, dynamic>>[];
  final walkFeatures = <Map<String, dynamic>>[];
  final stopFeatures = <Map<String, dynamic>>[];
  final pinFeatures = <Map<String, dynamic>>[];

  if (itinerary != null) {
    for (var i = 0; i < itinerary.legs.length; i += 1) {
      final leg = itinerary.legs[i];
      if (leg is WalkLeg) {
        walkFeatures.add(<String, dynamic>{
          'type': 'Feature',
          'id': 'walk-$i',
          'geometry': <String, dynamic>{
            'type': 'LineString',
            'coordinates': <List<double>>[
              <double>[leg.fromLon, leg.fromLat],
              <double>[leg.toLon, leg.toLat],
            ],
          },
          'properties': <String, dynamic>{},
        });
      } else if (leg is TransitLeg) {
        final encoded = leg.encodedPolyline;
        final decoded = (encoded != null && encoded.isNotEmpty)
            ? decodePolylineToLngLat(encoded)
            : <List<double>>[];
        final coordinates = decoded.length >= 2
            ? decoded
            : <List<double>>[
                <double>[leg.fromLon, leg.fromLat],
                <double>[leg.toLon, leg.toLat],
              ];
        final color = resolveValidHexString(
          leg.routeColor,
          _modeFallbackColor(leg.mode),
        );
        transitFeatures.add(<String, dynamic>{
          'type': 'Feature',
          'id': 'transit-$i',
          'geometry': <String, dynamic>{
            'type': 'LineString',
            'coordinates': coordinates,
          },
          'properties': <String, dynamic>{
            'color': color,
            'mode': leg.mode.dbValue,
            'routeShortName': leg.routeShortName,
          },
        });

        stopFeatures.add(<String, dynamic>{
          'type': 'Feature',
          'id': 'itin-board-$i',
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[leg.fromLon, leg.fromLat],
          },
          'properties': <String, dynamic>{
            'kind': 'board',
            'color': color,
            'label': leg.fromStopName,
            'isMajor': 1,
          },
        });

        for (final stop in leg.intermediateStops) {
          stopFeatures.add(<String, dynamic>{
            'type': 'Feature',
            'id': 'itin-mid-$i-${stop.stopId}-${stop.stopSequence}',
            'geometry': <String, dynamic>{
              'type': 'Point',
              'coordinates': <double>[stop.lon, stop.lat],
            },
            'properties': <String, dynamic>{
              'kind': 'intermediate',
              'color': color,
              'label': '',
              'isMajor': 0,
            },
          });
        }

        stopFeatures.add(<String, dynamic>{
          'type': 'Feature',
          'id': 'itin-alight-$i',
          'geometry': <String, dynamic>{
            'type': 'Point',
            'coordinates': <double>[leg.toLon, leg.toLat],
          },
          'properties': <String, dynamic>{
            'kind': 'alight',
            'color': color,
            'label': leg.toStopName,
            'isMajor': 1,
          },
        });
      }
    }
  }

  if (origin != null) {
    pinFeatures.add(<String, dynamic>{
      'type': 'Feature',
      'id': 'trip-origin',
      'geometry': <String, dynamic>{
        'type': 'Point',
        'coordinates': <double>[origin.longitude, origin.latitude],
      },
      'properties': <String, dynamic>{
        'kind': 'origin',
        'color': _originPinHex,
        'label': 'Asal',
      },
    });
  }

  if (destination != null) {
    pinFeatures.add(<String, dynamic>{
      'type': 'Feature',
      'id': 'trip-destination',
      'geometry': <String, dynamic>{
        'type': 'Point',
        'coordinates': <double>[destination.longitude, destination.latitude],
      },
      'properties': <String, dynamic>{
        'kind': 'destination',
        'color': _destinationPinHex,
        'label': 'Tujuan',
      },
    });
  }

  return ItineraryGeoJsonBundle(
    transitLines: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': transitFeatures,
    },
    walkLines: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': walkFeatures,
    },
    itineraryStops: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': stopFeatures,
    },
    tripPins: <String, dynamic>{
      'type': 'FeatureCollection',
      'features': pinFeatures,
    },
  );
}

/// Membangun koleksi GeoJSON lokasi GPS foreground pengguna.
Map<String, dynamic> buildUserLocationGeoJson(LatLon? userLocation) {
  if (userLocation == null) {
    return emptyFeatureCollection();
  }
  return <String, dynamic>{
    'type': 'FeatureCollection',
    'features': <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'Feature',
        'id': 'user-gps',
        'geometry': <String, dynamic>{
          'type': 'Point',
          'coordinates': <double>[
            userLocation.longitude,
            userLocation.latitude,
          ],
        },
        'properties': <String, dynamic>{},
      },
    ],
  };
}

/// Memeriksa secara rekursif apakah terdapat ekspresi `['zoom']` bersarang
/// di dalam operator `['case']` atau `['match']` (dilarang oleh MapLibre).
bool hasNestedZoomExpression(Object? value, {bool insideConditional = false}) {
  if (value is List<Object?>) {
    if (value.isEmpty) return false;
    final op = value.first;
    if (op == 'zoom' && value.length == 1) {
      return insideConditional;
    }
    final nextInside =
        insideConditional || op == 'case' || op == 'match';
    for (var i = 1; i < value.length; i += 1) {
      if (hasNestedZoomExpression(value[i], insideConditional: nextInside)) {
        return true;
      }
    }
    return false;
  }

  if (value is Map<Object?, Object?>) {
    for (final entry in value.entries) {
      if (hasNestedZoomExpression(
        entry.value,
        insideConditional: insideConditional,
      )) {
        return true;
      }
    }
  }

  return false;
}

/// Mengembalikan daftar ID layer yang memiliki ekspresi `['zoom']` bersarang
/// di dalam `case` atau `match`.
List<String> findNestedZoomViolations(Map<String, Object?> styleMap) {
  final violations = <String>[];
  final layersRaw = styleMap['layers'];
  if (layersRaw is! List<Object?>) {
    return violations;
  }

  for (final layer in layersRaw) {
    if (layer is! Map<Object?, Object?>) continue;
    final layerId = layer['id'];
    final idLabel = layerId is String ? layerId : 'unknown';
    if (hasNestedZoomExpression(layer['paint']) ||
        hasNestedZoomExpression(layer['layout']) ||
        hasNestedZoomExpression(layer['filter'])) {
      violations.add(idLabel);
    }
  }

  return violations;
}
