// Kontrak model immutable bersama lintas modul TransumMap Flutter.
// Diselaraskan dengan PRD.md, SPEC-data-pipeline.md, dan SPEC-flutter-v2.md.

enum TransitMode {
  tjBrt(
    dbValue: 'tj_brt',
    isRail: false,
    isBus: true,
    label: 'TJ BRT',
    shortLabel: 'BRT',
    defaultZoomMin: 12,
  ),
  tjNonBrt(
    dbValue: 'tj_non_brt',
    isRail: false,
    isBus: true,
    label: 'TJ Non-BRT',
    shortLabel: 'Non-BRT',
    defaultZoomMin: 14,
  ),
  mikrotrans(
    dbValue: 'mikrotrans',
    isRail: false,
    isBus: true,
    label: 'Mikrotrans',
    shortLabel: 'JakLingko',
    defaultZoomMin: 14,
  ),
  krl(
    dbValue: 'krl',
    isRail: true,
    isBus: false,
    label: 'KRL Commuter',
    shortLabel: 'KRL',
    defaultZoomMin: 12,
  ),
  mrt(
    dbValue: 'mrt',
    isRail: true,
    isBus: false,
    label: 'MRT Jakarta',
    shortLabel: 'MRT',
    defaultZoomMin: 12,
  ),
  lrtJkt(
    dbValue: 'lrt_jkt',
    isRail: true,
    isBus: false,
    label: 'LRT Jakarta',
    shortLabel: 'LRT JKT',
    defaultZoomMin: 12,
  ),
  lrtJbk(
    dbValue: 'lrt_jbk',
    isRail: true,
    isBus: false,
    label: 'LRT Jabodebek',
    shortLabel: 'LRT JBK',
    defaultZoomMin: 12,
  );

  const TransitMode({
    required this.dbValue,
    required this.isRail,
    required this.isBus,
    required this.label,
    required this.shortLabel,
    required this.defaultZoomMin,
  });

  final String dbValue;
  final bool isRail;
  final bool isBus;
  final String label;
  final String shortLabel;
  final int defaultZoomMin;

  static const List<TransitMode> allModes = <TransitMode>[
    TransitMode.tjBrt,
    TransitMode.tjNonBrt,
    TransitMode.mikrotrans,
    TransitMode.krl,
    TransitMode.mrt,
    TransitMode.lrtJkt,
    TransitMode.lrtJbk,
  ];

  static const List<TransitMode> majorModes = <TransitMode>[
    TransitMode.krl,
    TransitMode.mrt,
    TransitMode.lrtJkt,
    TransitMode.lrtJbk,
    TransitMode.tjBrt,
  ];

  static TransitMode fromDbValue(String value) {
    for (final mode in TransitMode.values) {
      if (mode.dbValue == value) {
        return mode;
      }
    }
    throw ArgumentError.value(value, 'value', 'Nilai TransitMode tidak dikenal.');
  }

  static TransitMode? tryParseDbValue(String? value) {
    if (value == null) return null;
    for (final mode in TransitMode.values) {
      if (mode.dbValue == value) {
        return mode;
      }
    }
    return null;
  }
}

enum FreshnessLevel {
  fresh,
  aging,
  stale,
}

enum DataFreshness {
  scheduleEstimate(dbValue: 'schedule_estimate', label: 'Estimasi Jadwal'),
  live(dbValue: 'live', label: 'Live');

  const DataFreshness({required this.dbValue, required this.label});

  final String dbValue;
  final String label;
}

enum TransferSource {
  gtfs(dbValue: 'gtfs'),
  spatial(dbValue: 'spatial');

  const TransferSource({required this.dbValue});

  final String dbValue;

  static TransferSource fromDbValue(String value) {
    if (value == 'gtfs') return TransferSource.gtfs;
    if (value == 'spatial') return TransferSource.spatial;
    throw ArgumentError.value(value, 'value', 'Sumber transfer tidak dikenal.');
  }
}

enum GeocodingSource {
  photon,
  nominatim,
  reverseGeocode,
  offlineStop,
}

enum DatasetReadiness {
  initializing,
  ready,
  updating,
  error,
}

enum BootstrapStage {
  checking,
  copyingSqlite,
  copyingPmtiles,
  verifying,
  ready,
}

class LatLon {
  const LatLon({
    required this.latitude,
    required this.longitude,
  });

  final double latitude;
  final double longitude;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LatLon &&
          runtimeType == other.runtimeType &&
          latitude == other.latitude &&
          longitude == other.longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);
}

class ViewportBounds {
  const ViewportBounds({
    required this.west,
    required this.south,
    required this.east,
    required this.north,
  });

  final double west;
  final double south;
  final double east;
  final double north;

  bool contains(double latitude, double longitude) =>
      latitude >= south &&
      latitude <= north &&
      longitude >= west &&
      longitude <= east;

  ViewportBounds expandedBy(double deltaDegrees) => ViewportBounds(
        west: west - deltaDegrees,
        south: south - deltaDegrees,
        east: east + deltaDegrees,
        north: north + deltaDegrees,
      );
}

class ModeCountSummary {
  const ModeCountSummary({
    required this.routes,
    required this.boardingStops,
  });

  final int routes;
  final int boardingStops;

  factory ModeCountSummary.fromJson(Map<String, Object?> json) => ModeCountSummary(
        routes: (json['routes'] as num?)?.toInt() ?? 0,
        boardingStops: (json['boarding_stops'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'routes': routes,
        'boarding_stops': boardingStops,
      };
}

class ManifestFileEntry {
  const ManifestFileEntry({
    required this.filename,
    required this.sizeBytes,
    required this.sha256,
  });

  final String filename;
  final int sizeBytes;
  final String sha256;

  factory ManifestFileEntry.fromJson(Map<String, Object?> json) {
    final filename = json['filename'];
    final sizeBytes = json['size_bytes'];
    final sha256 = json['sha256'];
    if (filename is! String || filename.isEmpty) {
      throw const FormatException('Field filename pada manifest tidak valid.');
    }
    if (sizeBytes is! num || sizeBytes <= 0) {
      throw const FormatException('Field size_bytes pada manifest tidak valid.');
    }
    if (sha256 is! String || sha256.length != 64) {
      throw const FormatException('Field sha256 pada manifest tidak valid.');
    }
    return ManifestFileEntry(
      filename: filename,
      sizeBytes: sizeBytes.toInt(),
      sha256: sha256.toLowerCase(),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'filename': filename,
        'size_bytes': sizeBytes,
        'sha256': sha256,
      };
}

class ManifestSourceInfo {
  const ManifestSourceInfo({
    required this.feed,
    required this.version,
    required this.url,
    required this.usedFallback,
  });

  final String feed;
  final String version;
  final String url;
  final bool usedFallback;

  factory ManifestSourceInfo.fromJson(Map<String, Object?> json) =>
      ManifestSourceInfo(
        feed: (json['feed'] as String?) ?? '',
        version: (json['version'] as String?) ?? '',
        url: (json['url'] as String?) ?? '',
        usedFallback: (json['used_fallback'] as bool?) ?? false,
      );
}

class DatasetManifest {
  const DatasetManifest({
    required this.schemaVersion,
    required this.datasetVersion,
    required this.builtAtUtc,
    required this.sqlite,
    required this.pmtiles,
    required this.countsByMode,
    required this.bbox,
    required this.maxzoom,
    required this.protomapsBuild,
    required this.sources,
    required this.attributions,
  });

  final int schemaVersion;
  final String datasetVersion;
  final String builtAtUtc;
  final ManifestFileEntry sqlite;
  final ManifestFileEntry pmtiles;
  final Map<TransitMode, ModeCountSummary> countsByMode;
  final List<double> bbox;
  final int maxzoom;
  final String protomapsBuild;
  final List<ManifestSourceInfo> sources;
  final List<String> attributions;

  factory DatasetManifest.fromJson(Map<String, Object?> json) {
    final datasetVersion = json['dataset_version'];
    if (datasetVersion is! String || datasetVersion.isEmpty) {
      throw const FormatException('Field dataset_version pada manifest tidak valid.');
    }
    final sqliteRaw = json['sqlite'];
    final pmtilesRaw = json['pmtiles'];
    if (sqliteRaw is! Map<String, Object?> || pmtilesRaw is! Map<String, Object?>) {
      throw const FormatException('Bagian sqlite atau pmtiles pada manifest tidak lengkap.');
    }

    final counts = <TransitMode, ModeCountSummary>{};
    final countsRaw = sqliteRaw['counts_by_mode'];
    if (countsRaw is Map<String, Object?>) {
      for (final entry in countsRaw.entries) {
        final mode = TransitMode.tryParseDbValue(entry.key);
        final value = entry.value;
        if (mode != null && value is Map<String, Object?>) {
          counts[mode] = ModeCountSummary.fromJson(value);
        }
      }
    }

    final bboxRaw = pmtilesRaw['bbox'];
    final bbox = <double>[];
    if (bboxRaw is List<Object?>) {
      for (final item in bboxRaw) {
        if (item is num) {
          bbox.add(item.toDouble());
        }
      }
    }

    final sources = <ManifestSourceInfo>[];
    final sourcesRaw = json['sources'];
    if (sourcesRaw is List<Object?>) {
      for (final item in sourcesRaw) {
        if (item is Map<String, Object?>) {
          sources.add(ManifestSourceInfo.fromJson(item));
        }
      }
    }

    final attributions = <String>[];
    final attrRaw = json['attributions'];
    if (attrRaw is List<Object?>) {
      for (final item in attrRaw) {
        if (item is String && item.isNotEmpty) {
          attributions.add(item);
        }
      }
    }

    return DatasetManifest(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      datasetVersion: datasetVersion,
      builtAtUtc: (json['built_at_utc'] as String?) ?? '',
      sqlite: ManifestFileEntry.fromJson(sqliteRaw),
      pmtiles: ManifestFileEntry.fromJson(pmtilesRaw),
      countsByMode: Map<TransitMode, ModeCountSummary>.unmodifiable(counts),
      bbox: List<double>.unmodifiable(bbox),
      maxzoom: (pmtilesRaw['maxzoom'] as num?)?.toInt() ?? 14,
      protomapsBuild: (pmtilesRaw['protomaps_build'] as String?) ?? '',
      sources: List<ManifestSourceInfo>.unmodifiable(sources),
      attributions: List<String>.unmodifiable(attributions),
    );
  }
}

class BootstrapProgress {
  const BootstrapProgress({
    required this.stage,
    required this.progress,
    required this.message,
    this.bytesCopied = 0,
    this.totalBytes = 0,
  });

  final BootstrapStage stage;
  final double progress;
  final String message;
  final int bytesCopied;
  final int totalBytes;
}

class BootstrapResult {
  const BootstrapResult({
    required this.datasetVersion,
    required this.sqlitePath,
    required this.pmtilesPath,
    required this.pmtilesUri,
    required this.manifest,
    required this.copiedSqlite,
    required this.copiedPmtiles,
    required this.elapsedMs,
  });

  final String datasetVersion;
  final String sqlitePath;
  final String pmtilesPath;
  final String pmtilesUri;
  final DatasetManifest manifest;
  final bool copiedSqlite;
  final bool copiedPmtiles;
  final int elapsedMs;
}

// 10 tabel inti dari SPEC-data-pipeline.md.

class MetaRecord {
  const MetaRecord({
    required this.key,
    required this.value,
  });

  final String key;
  final String value;
}

class AgencyRecord {
  const AgencyRecord({
    required this.id,
    required this.gtfsId,
    required this.name,
    required this.url,
    required this.timezone,
    required this.license,
    required this.attributionText,
  });

  final int id;
  final String gtfsId;
  final String name;
  final String? url;
  final String timezone;
  final String license;
  final String attributionText;
}

class RouteRecord {
  const RouteRecord({
    required this.id,
    required this.gtfsId,
    required this.agencyId,
    required this.mode,
    required this.shortName,
    required this.longName,
    required this.color,
    required this.textColor,
    required this.baseFareIdr,
    required this.minZoom,
  });

  final int id;
  final String gtfsId;
  final int agencyId;
  final TransitMode mode;
  final String shortName;
  final String longName;
  final String color;
  final String textColor;
  final int baseFareIdr;
  final int minZoom;
}

class StopRecord {
  const StopRecord({
    required this.id,
    required this.gtfsId,
    required this.name,
    required this.lat,
    required this.lon,
    required this.locationType,
    required this.parentStationId,
    required this.primaryMode,
    required this.isBoarding,
    required this.isPassThroughOnly,
    required this.minZoom,
  });

  final int id;
  final String gtfsId;
  final String name;
  final double lat;
  final double lon;
  final int locationType;
  final int? parentStationId;
  final TransitMode primaryMode;
  final bool isBoarding;
  final bool isPassThroughOnly;
  final int minZoom;
}

class ShapeRecord {
  const ShapeRecord({
    required this.id,
    required this.gtfsId,
    required this.mode,
    required this.encodedPolyline,
    required this.totalDistM,
    required this.minLat,
    required this.maxLat,
    required this.minLon,
    required this.maxLon,
    required this.minZoom,
    this.routeId,
    this.routeShortName,
    this.routeColor,
  });

  final int id;
  final String gtfsId;
  final TransitMode mode;
  final String encodedPolyline;
  final double totalDistM;
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;
  final int minZoom;
  final int? routeId;
  final String? routeShortName;
  final String? routeColor;
}

class CalendarRecord {
  const CalendarRecord({
    required this.id,
    required this.gtfsId,
    required this.weekdayMask,
    required this.startDate,
    required this.endDate,
  });

  final int id;
  final String gtfsId;
  final int weekdayMask;
  final int startDate;
  final int endDate;
}

class TripRecord {
  const TripRecord({
    required this.id,
    required this.gtfsId,
    required this.routeId,
    required this.serviceId,
    required this.shapeId,
    required this.headsign,
    required this.directionId,
    required this.startSec,
    required this.endSec,
    required this.isFrequencyBased,
  });

  final int id;
  final String gtfsId;
  final int routeId;
  final int serviceId;
  final int? shapeId;
  final String headsign;
  final int directionId;
  final int startSec;
  final int endSec;
  final bool isFrequencyBased;
}

class StopTimeRecord {
  const StopTimeRecord({
    required this.tripId,
    required this.stopSequence,
    required this.stopId,
    required this.arrivalSec,
    required this.departureSec,
    required this.pickupType,
    required this.dropOffType,
    required this.shapeDistRatio,
    required this.timepoint,
  });

  final int tripId;
  final int stopSequence;
  final int stopId;
  final int arrivalSec;
  final int departureSec;
  final int pickupType;
  final int dropOffType;
  final double shapeDistRatio;
  final int timepoint;
}

class FrequencyRecord {
  const FrequencyRecord({
    required this.id,
    required this.tripId,
    required this.startSec,
    required this.endSec,
    required this.headwaySec,
    required this.exactTimes,
  });

  final int id;
  final int tripId;
  final int startSec;
  final int endSec;
  final int headwaySec;
  final int exactTimes;
}

class TransferRecord {
  const TransferRecord({
    required this.fromStopId,
    required this.toStopId,
    required this.walkDistM,
    required this.walkSec,
    required this.source,
  });

  final int fromStopId;
  final int toStopId;
  final int walkDistM;
  final int walkSec;
  final TransferSource source;
}

// Model keberangkatan halte, kendaraan, dan detail rute.

class StopDeparture {
  const StopDeparture({
    required this.routeId,
    required this.routeShortName,
    required this.routeLongName,
    required this.mode,
    required this.routeColor,
    required this.headsign,
    required this.departureSec,
    required this.countdownSec,
    required this.baseFareIdr,
    required this.isFrequencyBased,
    this.headwaySec,
    this.tripId,
    this.routeGtfsId,
    this.pickupType = 0,
    this.dropOffType = 0,
    this.dataFreshness = DataFreshness.scheduleEstimate,
  });

  final int routeId;
  final String routeShortName;
  final String routeLongName;
  final TransitMode mode;
  final String routeColor;
  final String headsign;
  final int departureSec;
  final int countdownSec;
  final int baseFareIdr;
  final bool isFrequencyBased;
  final int? headwaySec;
  final int? tripId;
  final String? routeGtfsId;
  final int pickupType;
  final int dropOffType;
  final DataFreshness dataFreshness;
}

class NearbyStopRecord {
  const NearbyStopRecord({
    required this.stop,
    required this.distanceMeters,
    required this.routes,
    required this.nextDepartures,
  });

  final StopRecord stop;
  final double distanceMeters;
  final List<RouteRecord> routes;
  final List<StopDeparture> nextDepartures;
}

class UpcomingStop {
  const UpcomingStop({
    required this.stopId,
    required this.stopName,
    required this.stopSequence,
    required this.lat,
    required this.lon,
    required this.arrivalSec,
    required this.departureSec,
    required this.isPassThroughOnly,
  });

  final int stopId;
  final String stopName;
  final int stopSequence;
  final double lat;
  final double lon;
  final int arrivalSec;
  final int departureSec;
  final bool isPassThroughOnly;
}

class VehicleEstimate {
  const VehicleEstimate({
    required this.id,
    required this.tripId,
    required this.routeId,
    required this.mode,
    required this.routeShortName,
    required this.routeColor,
    required this.headsign,
    required this.latitude,
    required this.longitude,
    required this.bearing,
    required this.progressRatio,
    required this.nextStopId,
    required this.nextStopName,
    required this.nextStopSequence,
    required this.etaNextStopSec,
    required this.isFrequencyBased,
    required this.isRail,
    required this.freshness,
    this.routeLongName,
    this.baseFareIdr = 0,
    this.dataFreshness = DataFreshness.scheduleEstimate,
    this.updatedAtMs = 0,
  });

  final String id;
  final int tripId;
  final int routeId;
  final TransitMode mode;
  final String routeShortName;
  final String routeColor;
  final String headsign;
  final double latitude;
  final double longitude;
  final double bearing;
  final double progressRatio;
  final int? nextStopId;
  final String? nextStopName;
  final int? nextStopSequence;
  final int? etaNextStopSec;
  final bool isFrequencyBased;
  final bool isRail;
  final FreshnessLevel freshness;
  final String? routeLongName;
  final int baseFareIdr;
  final DataFreshness dataFreshness;
  final int updatedAtMs;
}

class VehicleRouteDetail {
  const VehicleRouteDetail({
    required this.vehicle,
    required this.encodedPolyline,
    required this.upcomingStops,
    this.headwaySec,
  });

  final VehicleEstimate vehicle;
  final String? encodedPolyline;
  final List<UpcomingStop> upcomingStops;
  final int? headwaySec;
}

// Model trip planner dan Mode Pantau GPS foreground.

class LegIntermediateStop {
  const LegIntermediateStop({
    required this.stopId,
    required this.stopName,
    required this.stopSequence,
    required this.lat,
    required this.lon,
    required this.arrivalSec,
    required this.departureSec,
  });

  final int stopId;
  final String stopName;
  final int stopSequence;
  final double lat;
  final double lon;
  final int arrivalSec;
  final int departureSec;
}

class UpcomingDeparture {
  const UpcomingDeparture({
    required this.departureSec,
    required this.countdownSec,
    required this.isFrequencyBased,
    this.headwaySec,
  });

  final int departureSec;
  final int countdownSec;
  final bool isFrequencyBased;
  final int? headwaySec;
}

sealed class ItineraryLeg {
  const ItineraryLeg({
    required this.durationSec,
  });

  final int durationSec;
}

final class WalkLeg extends ItineraryLeg {
  const WalkLeg({
    required this.fromName,
    required this.toName,
    required this.fromLat,
    required this.fromLon,
    required this.toLat,
    required this.toLon,
    required this.distanceMeters,
    required super.durationSec,
    this.walkingCoordinates,
  });

  final String fromName;
  final String toName;
  final double fromLat;
  final double fromLon;
  final double toLat;
  final double toLon;
  final double distanceMeters;
  final List<List<double>>? walkingCoordinates;

  WalkLeg copyWith({
    List<List<double>>? walkingCoordinates,
    double? distanceMeters,
    int? durationSec,
  }) {
    return WalkLeg(
      fromName: fromName,
      toName: toName,
      fromLat: fromLat,
      fromLon: fromLon,
      toLat: toLat,
      toLon: toLon,
      distanceMeters: distanceMeters ?? this.distanceMeters,
      durationSec: durationSec ?? this.durationSec,
      walkingCoordinates: walkingCoordinates ?? this.walkingCoordinates,
    );
  }
}

final class TransitLeg extends ItineraryLeg {
  const TransitLeg({
    required this.mode,
    required this.routeId,
    required this.routeGtfsId,
    required this.routeShortName,
    required this.routeLongName,
    required this.routeColor,
    required this.headsign,
    required this.tripId,
    required this.fromStopId,
    required this.fromStopName,
    required this.fromStopSequence,
    required this.fromLat,
    required this.fromLon,
    required this.toStopId,
    required this.toStopName,
    required this.toStopSequence,
    required this.toLat,
    required this.toLon,
    required this.departureSec,
    required this.arrivalSec,
    required super.durationSec,
    required this.stopCount,
    required this.baseFareIdr,
    required this.encodedPolyline,
    required this.isFrequencyBased,
    this.headwaySec,
    this.boardShapeDistRatio,
    this.alightShapeDistRatio,
    this.intermediateStops = const <LegIntermediateStop>[],
    this.nextDepartures = const <UpcomingDeparture>[],
  });

  final TransitMode mode;
  final int routeId;
  final String routeGtfsId;
  final String routeShortName;
  final String routeLongName;
  final String routeColor;
  final String headsign;
  final int tripId;
  final int fromStopId;
  final String fromStopName;
  final int fromStopSequence;
  final double fromLat;
  final double fromLon;
  final int toStopId;
  final String toStopName;
  final int toStopSequence;
  final double toLat;
  final double toLon;
  final int departureSec;
  final int arrivalSec;
  final int stopCount;
  final int baseFareIdr;
  final String? encodedPolyline;
  final bool isFrequencyBased;
  final int? headwaySec;
  final double? boardShapeDistRatio;
  final double? alightShapeDistRatio;
  final List<LegIntermediateStop> intermediateStops;
  final List<UpcomingDeparture> nextDepartures;
}

class Itinerary {
  const Itinerary({
    required this.id,
    required this.departureSec,
    required this.arrivalSec,
    required this.totalDurationSec,
    required this.totalWalkMeters,
    required this.totalFareIdr,
    required this.transferCount,
    required this.legs,
    this.freshness = DataFreshness.scheduleEstimate,
    this.usedExtendedWalkRadius = false,
  });

  final String id;
  final int departureSec;
  final int arrivalSec;
  final int totalDurationSec;
  final double totalWalkMeters;
  final int totalFareIdr;
  final int transferCount;
  final List<ItineraryLeg> legs;
  final DataFreshness freshness;
  final bool usedExtendedWalkRadius;

  Itinerary copyWith({
    List<ItineraryLeg>? legs,
    double? totalWalkMeters,
    int? totalDurationSec,
    int? arrivalSec,
    bool? usedExtendedWalkRadius,
  }) {
    return Itinerary(
      id: id,
      departureSec: departureSec,
      arrivalSec: arrivalSec ?? this.arrivalSec,
      totalDurationSec: totalDurationSec ?? this.totalDurationSec,
      totalWalkMeters: totalWalkMeters ?? this.totalWalkMeters,
      totalFareIdr: totalFareIdr,
      transferCount: transferCount,
      legs: legs ?? this.legs,
      freshness: freshness,
      usedExtendedWalkRadius:
          usedExtendedWalkRadius ?? this.usedExtendedWalkRadius,
    );
  }
}

class TripEndpoint {
  const TripEndpoint({
    required this.label,
    required this.latitude,
    required this.longitude,
    this.stopId,
  });

  final String label;
  final double latitude;
  final double longitude;
  final int? stopId;
}

class GeocodingResult {
  const GeocodingResult({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.latitude,
    required this.longitude,
    required this.source,
    this.stopId,
  });

  final String id;
  final String name;
  final String subtitle;
  final double latitude;
  final double longitude;
  final GeocodingSource source;
  final int? stopId;
}

class DatasetUpdateStatus {
  const DatasetUpdateStatus({
    required this.readiness,
    required this.datasetVersion,
    required this.sqlitePath,
    required this.pmtilesUri,
    this.latestVersion,
    this.hasUpdate = false,
    this.sqliteNeedsUpdate = false,
    this.pmtilesNeedsUpdate = false,
    this.builtAtUtc,
    this.protomapsBuild,
    this.sqliteSizeBytes,
    this.pmtilesSizeBytes,
    this.freshness = DataFreshness.scheduleEstimate,
    this.attributions = const <String>[],
    this.overridesApplied = const <String>[],
    this.countsByMode = const <TransitMode, ModeCountSummary>{},
    this.lastCheckedAtMs,
    this.errorMessage,
  });

  final DatasetReadiness readiness;
  final String datasetVersion;
  final String sqlitePath;
  final String pmtilesUri;
  final String? latestVersion;
  final bool hasUpdate;
  final bool sqliteNeedsUpdate;
  final bool pmtilesNeedsUpdate;
  final String? builtAtUtc;
  final String? protomapsBuild;
  final int? sqliteSizeBytes;
  final int? pmtilesSizeBytes;
  final DataFreshness freshness;
  final List<String> attributions;
  final List<String> overridesApplied;
  final Map<TransitMode, ModeCountSummary> countsByMode;
  final int? lastCheckedAtMs;
  final String? errorMessage;
}

class ActiveTripProgress {
  const ActiveTripProgress({
    required this.activeLegIndex,
    required this.currentStopName,
    required this.nextStopName,
    required this.stopsRemainingInLeg,
    required this.isOneStopBeforeAlight,
    required this.distanceToAlightMeters,
    required this.hasArrived,
  });

  final int activeLegIndex;
  final String currentStopName;
  final String nextStopName;
  final int stopsRemainingInLeg;
  final bool isOneStopBeforeAlight;
  final double distanceToAlightMeters;
  final bool hasArrived;
}

// Parameter query dan batch snapshot tanpa N+1 query SQLite.

class TransitFeedQuery {
  const TransitFeedQuery({
    required this.nowMs,
    required this.bounds,
    required this.modes,
  });

  final int nowMs;
  final ViewportBounds bounds;
  final List<TransitMode> modes;
}

class ActiveTripStopTime {
  const ActiveTripStopTime({
    required this.stopSequence,
    required this.stopId,
    required this.arrivalSec,
    required this.departureSec,
    required this.shapeDistRatio,
  });

  final int stopSequence;
  final int stopId;
  final int arrivalSec;
  final int departureSec;
  final double shapeDistRatio;
}

class ActiveTripForEstimation {
  const ActiveTripForEstimation({
    required this.tripId,
    required this.routeId,
    required this.routeGtfsId,
    required this.routeShortName,
    required this.routeLongName,
    required this.routeColor,
    required this.mode,
    required this.baseFareIdr,
    required this.headsign,
    required this.shapeId,
    required this.encodedPolyline,
    required this.totalDistM,
    required this.startSec,
    required this.endSec,
    required this.isFrequencyBased,
    required this.serviceDayOffset,
    required this.frequencies,
    required this.stopTimes,
  });

  final int tripId;
  final int routeId;
  final String routeGtfsId;
  final String routeShortName;
  final String routeLongName;
  final String routeColor;
  final TransitMode mode;
  final int baseFareIdr;
  final String headsign;
  final int shapeId;
  final String encodedPolyline;
  final double totalDistM;
  final int startSec;
  final int endSec;
  final bool isFrequencyBased;
  final int serviceDayOffset;
  final List<FrequencyRecord> frequencies;
  final List<ActiveTripStopTime> stopTimes;
}

class ShapePolylineEntry {
  const ShapePolylineEntry({
    required this.id,
    required this.encodedPolyline,
  });

  final int id;
  final String encodedPolyline;
}

class RoutingNetworkSnapshot {
  const RoutingNetworkSnapshot({
    required this.stops,
    required this.routes,
    required this.trips,
    required this.stopTimes,
    required this.frequencies,
    required this.transfers,
    required this.shapes,
  });

  final List<StopRecord> stops;
  final List<RouteRecord> routes;
  final List<TripRecord> trips;
  final List<StopTimeRecord> stopTimes;
  final List<FrequencyRecord> frequencies;
  final List<TransferRecord> transfers;
  final List<ShapePolylineEntry> shapes;
}

class NearbyStopsQuery {
  const NearbyStopsQuery({
    required this.latitude,
    required this.longitude,
    this.radiusMeters = 1000,
    this.limit = 10,
    this.modes,
    this.includePassThrough = true,
    this.nowMs,
  });

  final double latitude;
  final double longitude;
  final double radiusMeters;
  final int limit;
  final List<TransitMode>? modes;
  final bool includePassThrough;
  final int? nowMs;
}

class StopsInBoundsQuery {
  const StopsInBoundsQuery({
    required this.bounds,
    required this.zoom,
    required this.modes,
    this.limit = 600,
  });

  final ViewportBounds bounds;
  final double zoom;
  final List<TransitMode> modes;
  final int limit;
}

class ShapesInBoundsQuery {
  const ShapesInBoundsQuery({
    required this.bounds,
    required this.zoom,
    required this.modes,
  });

  final ViewportBounds bounds;
  final double zoom;
  final List<TransitMode> modes;
}

class NextDeparturesQuery {
  const NextDeparturesQuery({
    required this.stopId,
    required this.nowMs,
    this.limit = 15,
    this.windowSec = 7200,
  });

  final int stopId;
  final int nowMs;
  final int limit;
  final int windowSec;
}

class RoutingSnapshotQuery {
  const RoutingSnapshotQuery({
    required this.dateYyyymmdd,
    required this.weekdayBit,
    required this.prevDateYyyymmdd,
    required this.prevWeekdayBit,
    this.modes,
  });

  final int dateYyyymmdd;
  final int weekdayBit;
  final int prevDateYyyymmdd;
  final int prevWeekdayBit;
  final List<TransitMode>? modes;
}

abstract interface class TransitFeedProvider {
  DataFreshness get freshness;

  Future<List<VehicleEstimate>> getVehicles(TransitFeedQuery params);

  Future<VehicleRouteDetail?> getVehicleRouteDetail(
    VehicleEstimate vehicle, {
    required int nowMs,
  });
}

abstract interface class TransitRepository {
  Future<Map<String, String>> getMeta();

  Future<List<AgencyRecord>> getAgencies();

  Future<List<RouteRecord>> getRoutes({List<TransitMode>? modes});

  Future<RouteRecord?> getRouteById(int routeId);

  Future<StopRecord?> getStopById(int stopId);

  Future<List<NearbyStopRecord>> getNearbyStops(NearbyStopsQuery params);

  Future<List<StopRecord>> searchStops(String query, {int limit = 25});

  Future<List<StopRecord>> getStopsInBounds(StopsInBoundsQuery params);

  Future<List<ShapeRecord>> getShapesInBounds(ShapesInBoundsQuery params);

  Future<ShapeRecord?> getShapeById(int shapeId);

  Future<List<StopDeparture>> getNextDeparturesForStop(NextDeparturesQuery params);

  Future<List<ActiveTripForEstimation>> getActiveTripsInBounds(
    TransitFeedQuery params,
  );

  Future<List<VehicleEstimate>> estimateVehiclesInBounds(TransitFeedQuery params);

  Future<List<UpcomingStop>> getUpcomingStopsForTrip({
    required int tripId,
    required int fromStopSequence,
    required int nowMs,
  });

  Future<List<int>> getActiveServiceIds(int dateYyyymmdd, int weekdayBit);

  Future<List<TransferRecord>> getTransfersFromStops(List<int> stopIds);

  Future<RoutingNetworkSnapshot> getRoutingSnapshotForDate(
    RoutingSnapshotQuery params,
  );

  Future<void> close();
}
