// Penyalinan aset perdana offline (transit.sqlite, jabodetabek.pmtiles, manifest.json)
// dari APK ke filesDir memakai MethodChannel streaming buffer 64 KB di MainActivity.kt.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/transit_models.dart';

const String assetsChannelName = 'com.personal.transummap/assets';
const String sqliteFilename = 'transit.sqlite';
const String pmtilesFilename = 'jabodetabek.pmtiles';
const String bundledManifestFilename = 'manifest.json';
const String bootstrapMarkerFilename = '.asset-bootstrap-version.json';
const String defaultFallbackAssetVersion = 'bundled-v1';

final RegExp _dateVersionPattern = RegExp(r'^\d{4}\.\d{2}\.\d{2}(?:\.\d+)?$');
final RegExp _windowsBackslashPattern = RegExp(r'\\');

class BootstrapMarker {
  const BootstrapMarker({
    required this.assetVersion,
    required this.installedDatasetVersion,
    required this.sqliteSize,
    required this.pmtilesSize,
    this.pmtilesVersion,
    this.sqliteSha256,
    this.pmtilesSha256,
    this.bootstrappedAtMs = 0,
  });

  final String assetVersion;
  final String installedDatasetVersion;
  final int sqliteSize;
  final int pmtilesSize;
  final String? pmtilesVersion;
  final String? sqliteSha256;
  final String? pmtilesSha256;
  final int bootstrappedAtMs;

  BootstrapMarker copyWith({
    String? assetVersion,
    String? installedDatasetVersion,
    int? sqliteSize,
    int? pmtilesSize,
    String? pmtilesVersion,
    String? sqliteSha256,
    String? pmtilesSha256,
    int? bootstrappedAtMs,
  }) {
    return BootstrapMarker(
      assetVersion: assetVersion ?? this.assetVersion,
      installedDatasetVersion:
          installedDatasetVersion ?? this.installedDatasetVersion,
      sqliteSize: sqliteSize ?? this.sqliteSize,
      pmtilesSize: pmtilesSize ?? this.pmtilesSize,
      pmtilesVersion: pmtilesVersion ?? this.pmtilesVersion,
      sqliteSha256: sqliteSha256 ?? this.sqliteSha256,
      pmtilesSha256: pmtilesSha256 ?? this.pmtilesSha256,
      bootstrappedAtMs: bootstrappedAtMs ?? this.bootstrappedAtMs,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'assetVersion': assetVersion,
        'installedDatasetVersion': installedDatasetVersion,
        'sqliteSize': sqliteSize,
        'pmtilesSize': pmtilesSize,
        'pmtilesVersion': pmtilesVersion,
        'sqliteSha256': sqliteSha256,
        'pmtilesSha256': pmtilesSha256,
        'bootstrappedAtMs': bootstrappedAtMs,
      };

  static BootstrapMarker? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw) as Object?;
      if (decoded is! Map<String, Object?>) {
        return null;
      }
      final assetVersion = decoded['assetVersion'];
      final installedDatasetVersion = decoded['installedDatasetVersion'];
      final sqliteSize = decoded['sqliteSize'];
      final pmtilesSize = decoded['pmtilesSize'];
      if (assetVersion is! String ||
          installedDatasetVersion is! String ||
          sqliteSize is! num ||
          pmtilesSize is! num) {
        return null;
      }
      final pmtilesVersion = decoded['pmtilesVersion'];
      final sqliteSha256 = decoded['sqliteSha256'];
      final pmtilesSha256 = decoded['pmtilesSha256'];
      final bootstrappedAtMs = decoded['bootstrappedAtMs'];
      return BootstrapMarker(
        assetVersion: assetVersion,
        installedDatasetVersion: installedDatasetVersion,
        sqliteSize: sqliteSize.toInt(),
        pmtilesSize: pmtilesSize.toInt(),
        pmtilesVersion: pmtilesVersion is String ? pmtilesVersion : null,
        sqliteSha256: sqliteSha256 is String ? sqliteSha256 : null,
        pmtilesSha256: pmtilesSha256 is String ? pmtilesSha256 : null,
        bootstrappedAtMs:
            bootstrappedAtMs is num ? bootstrappedAtMs.toInt() : 0,
      );
    } on Object {
      return null;
    }
  }
}

// Abstraksi jembatan aset native Android (MethodChannel) agar dapat diuji tanpa perangkat asli.
abstract interface class BootstrapPlatform {
  Future<bool> assetExists(String assetName);
  Future<String> readAssetText(String assetName);
  Future<int> copyAssetToFile(String assetName, String destPath);
}

// Abstraksi sistem berkas lokal agar bootstrap dan updater dapat diuji di Dart VM murni.
abstract interface class BootstrapFileSystem {
  Future<String> getStorageDirectoryPath();
  Future<bool> exists(String filePath);
  Future<int> getSize(String filePath);
  Future<String> readText(String filePath);
  Future<void> writeText(String filePath, String content);
  Future<void> renameFile(String sourcePath, String destPath);
  Future<void> deleteIfExists(String filePath);
}

class MethodChannelBootstrapPlatform implements BootstrapPlatform {
  const MethodChannelBootstrapPlatform({
    MethodChannel channel = const MethodChannel(assetsChannelName),
  }) : _channel = channel;

  final MethodChannel _channel;

  @override
  Future<bool> assetExists(String assetName) async {
    final result = await _channel.invokeMethod<bool>(
      'assetExists',
      <String, Object?>{'assetName': assetName},
    );
    return result ?? false;
  }

  @override
  Future<String> readAssetText(String assetName) async {
    final result = await _channel.invokeMethod<String>(
      'readAssetText',
      <String, Object?>{'assetName': assetName},
    );
    if (result == null) {
      throw StateError('Aset teks $assetName tidak mengembalikan data.');
    }
    return result;
  }

  @override
  Future<int> copyAssetToFile(String assetName, String destPath) async {
    final result = await _channel.invokeMethod<int>(
      'copyAssetToFile',
      <String, Object?>{
        'assetName': assetName,
        'destPath': destPath,
      },
    );
    return result ?? 0;
  }
}

class IoBootstrapFileSystem implements BootstrapFileSystem {
  const IoBootstrapFileSystem({this.directoryOverride});

  final String? directoryOverride;

  @override
  Future<String> getStorageDirectoryPath() async {
    if (directoryOverride != null) {
      final dir = Directory(directoryOverride!);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir.path;
    }
    // Gunakan filesDir (getApplicationSupportDirectory) agar selaras dengan whitelist MainActivity.kt.
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  }

  @override
  Future<bool> exists(String filePath) {
    return File(stripFileScheme(filePath)).exists();
  }

  @override
  Future<int> getSize(String filePath) async {
    final file = File(stripFileScheme(filePath));
    if (!await file.exists()) {
      return 0;
    }
    return file.length();
  }

  @override
  Future<String> readText(String filePath) {
    return File(stripFileScheme(filePath)).readAsString();
  }

  @override
  Future<void> writeText(String filePath, String content) async {
    final file = File(stripFileScheme(filePath));
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    await file.writeAsString(content, flush: true);
  }

  @override
  Future<void> renameFile(String sourcePath, String destPath) async {
    final source = File(stripFileScheme(sourcePath));
    final targetPath = stripFileScheme(destPath);
    final dest = File(targetPath);
    if (await dest.exists()) {
      await dest.delete();
    }
    await source.rename(targetPath);
  }

  @override
  Future<void> deleteIfExists(String filePath) async {
    final file = File(stripFileScheme(filePath));
    if (await file.exists()) {
      await file.delete();
    }
  }
}

// Menghapus awalan file:// bila pemanggil mengirim URI lokal.
String stripFileScheme(String pathOrUri) {
  final trimmed = pathOrUri.trim();
  if (trimmed.startsWith('file://')) {
    return Uri.decodeComponent(trimmed.substring('file://'.length));
  }
  return trimmed;
}

// Memastikan URI PMTiles berformat pmtiles://file:///... (3 slash untuk path absolut Android)
// sesuai kontrak MapLibre Native.
String toPmtilesUri(String localPath) {
  final trimmed = localPath.trim();
  if (trimmed.startsWith('pmtiles://file:///')) {
    return trimmed;
  }
  if (trimmed.startsWith('pmtiles://file://')) {
    final rest = trimmed.substring('pmtiles://file://'.length);
    return rest.startsWith('/')
        ? 'pmtiles://file://$rest'
        : 'pmtiles://file:///$rest';
  }
  if (trimmed.startsWith('pmtiles://')) {
    return toPmtilesUri(trimmed.substring('pmtiles://'.length));
  }
  if (trimmed.startsWith('file://')) {
    return toPmtilesUri(trimmed.substring('file://'.length));
  }
  final normalized = trimmed.replaceAll(_windowsBackslashPattern, '/');
  if (normalized.startsWith('/')) {
    return 'pmtiles://file://$normalized';
  }
  return 'pmtiles://file:///$normalized';
}

// Menghapus file sidecar SQLite (-wal, -shm, -journal) pada berkas sementara atau aktif.
Future<void> cleanupSqliteSidecarFiles(
  BootstrapFileSystem fs,
  String sqlitePath,
) async {
  final base = stripFileScheme(sqlitePath);
  await Future.wait<void>(<Future<void>>[
    _ignoreError(() => fs.deleteIfExists('$base-wal')),
    _ignoreError(() => fs.deleteIfExists('$base-shm')),
    _ignoreError(() => fs.deleteIfExists('$base-journal')),
  ]);
}

Future<void> _ignoreError(Future<void> Function() action) async {
  try {
    await action();
  } on Object {
    // Kegagalan hapus sidecar bersifat non-fatal.
  }
}

// Memverifikasi integritas berkas transit.sqlite lewat PRAGMA integrity_check dalam mode read-only.
Future<bool> verifySqfliteFileIntegrity(String sqlitePath) async {
  final cleanPath = stripFileScheme(sqlitePath);
  Database? db;
  try {
    db = await openDatabase(
      cleanPath,
      readOnly: true,
      singleInstance: false,
    );
    final rows = await db.rawQuery('PRAGMA integrity_check');
    if (rows.length != 1) {
      return false;
    }
    final status = rows.first['integrity_check'];
    if (status is! String || status.toLowerCase() != 'ok') {
      return false;
    }
    final metaRows = await db.rawQuery(
      "SELECT value FROM meta WHERE key = 'schema_version' LIMIT 1",
    );
    if (metaRows.isEmpty) {
      return false;
    }
    final value = metaRows.first['value'];
    return value is String && value.isNotEmpty;
  } on Object {
    return false;
  } finally {
    if (db != null) {
      await db.close();
    }
  }
}

// Membandingkan versi dataset tanpa membiarkan fallback 'bundled-v1' mengalahkan versi tanggal OTA.
bool isDatasetVersionNewer(String candidate, String current) {
  if (candidate == current) {
    return false;
  }
  final candIsDate = _dateVersionPattern.hasMatch(candidate);
  final currIsDate = _dateVersionPattern.hasMatch(current);
  if (candIsDate && !currIsDate) {
    return true;
  }
  if (!candIsDate && currIsDate) {
    return false;
  }
  if (candIsDate && currIsDate) {
    final candParts = candidate
        .split('.')
        .map((String part) => int.tryParse(part) ?? 0)
        .toList();
    final currParts = current
        .split('.')
        .map((String part) => int.tryParse(part) ?? 0)
        .toList();
    final maxLen =
        candParts.length > currParts.length ? candParts.length : currParts.length;
    for (var i = 0; i < maxLen; i += 1) {
      final a = i < candParts.length ? candParts[i] : 0;
      final b = i < currParts.length ? currParts[i] : 0;
      if (a != b) {
        return a > b;
      }
    }
    return false;
  }
  return candidate.compareTo(current) > 0;
}

Future<BootstrapMarker?> readBootstrapMarker({
  BootstrapFileSystem? fs,
  String? storageDirPath,
}) async {
  final activeFs = fs ?? const IoBootstrapFileSystem();
  final dirPath = storageDirPath ?? await activeFs.getStorageDirectoryPath();
  final markerPath = p.join(dirPath, bootstrapMarkerFilename);
  if (!await activeFs.exists(markerPath)) {
    return null;
  }
  try {
    final raw = await activeFs.readText(markerPath);
    return BootstrapMarker.tryParse(raw);
  } on Object {
    return null;
  }
}

Future<void> writeBootstrapMarker(
  BootstrapMarker marker, {
  BootstrapFileSystem? fs,
  String? storageDirPath,
}) async {
  final activeFs = fs ?? const IoBootstrapFileSystem();
  final dirPath = storageDirPath ?? await activeFs.getStorageDirectoryPath();
  final markerPath = p.join(dirPath, bootstrapMarkerFilename);
  final tmpPath = '$markerPath.tmp';
  await activeFs.deleteIfExists(tmpPath);
  try {
    await activeFs.writeText(tmpPath, jsonEncode(marker.toJson()));
    await activeFs.renameFile(tmpPath, markerPath);
  } on Object {
    await _ignoreError(() => activeFs.deleteIfExists(tmpPath));
    rethrow;
  }
}

DatasetManifest? _tryParseBundledManifest(String raw) {
  try {
    final decoded = jsonDecode(raw) as Object?;
    if (decoded is! Map<String, Object?>) {
      return null;
    }
    return DatasetManifest.fromJson(decoded);
  } on Object {
    return null;
  }
}

DatasetManifest _buildFallbackManifest({
  required String version,
  required int sqliteSize,
  required int pmtilesSize,
  String? sqliteSha256,
  String? pmtilesSha256,
  String? protomapsBuild,
}) {
  final safeSqliteSize = sqliteSize > 0 ? sqliteSize : 1;
  final safePmtilesSize = pmtilesSize > 0 ? pmtilesSize : 1;
  final zeroSha = '0' * 64;
  return DatasetManifest(
    schemaVersion: 1,
    datasetVersion: version,
    builtAtUtc: '',
    sqlite: ManifestFileEntry(
      filename: sqliteFilename,
      sizeBytes: safeSqliteSize,
      sha256: (sqliteSha256 != null && sqliteSha256.length == 64)
          ? sqliteSha256
          : zeroSha,
    ),
    pmtiles: ManifestFileEntry(
      filename: pmtilesFilename,
      sizeBytes: safePmtilesSize,
      sha256: (pmtilesSha256 != null && pmtilesSha256.length == 64)
          ? pmtilesSha256
          : zeroSha,
    ),
    countsByMode: const <TransitMode, ModeCountSummary>{},
    bbox: const <double>[106.2, -6.66, 107.23, -5.98],
    maxzoom: 14,
    protomapsBuild: protomapsBuild ?? '',
    sources: const <ManifestSourceInfo>[],
    attributions: const <String>[],
  );
}

// Menyalin aset offline dari APK ke filesDir secara atomik sekali per dataset_version.
Future<BootstrapResult> bootstrapOfflineAssets({
  String? assetVersion,
  void Function(BootstrapProgress progress)? onProgress,
  BootstrapPlatform? platform,
  BootstrapFileSystem? fs,
  Future<bool> Function(String sqlitePath)? verifySqliteIntegrity,
}) async {
  final stopwatch = Stopwatch()..start();
  final activePlatform = platform ?? const MethodChannelBootstrapPlatform();
  final activeFs = fs ?? const IoBootstrapFileSystem();
  final verifyIntegrity = verifySqliteIntegrity ?? verifySqfliteFileIntegrity;

  void emit(
    BootstrapStage stage,
    double progress,
    String message, {
    int bytesCopied = 0,
    int totalBytes = 0,
  }) {
    onProgress?.call(
      BootstrapProgress(
        stage: stage,
        progress: progress,
        message: message,
        bytesCopied: bytesCopied,
        totalBytes: totalBytes,
      ),
    );
  }

  emit(
    BootstrapStage.checking,
    0.05,
    'Memeriksa ketersediaan data peta dan jadwal lokal...',
  );

  final storageDir = await activeFs.getStorageDirectoryPath();
  final sqlitePath = p.join(storageDir, sqliteFilename);
  final pmtilesPath = p.join(storageDir, pmtilesFilename);
  final localManifestPath = p.join(storageDir, bundledManifestFilename);
  final pmtilesUri = toPmtilesUri(pmtilesPath);

  DatasetManifest? bundledManifest;
  if (await activePlatform.assetExists(bundledManifestFilename)) {
    try {
      final raw = await activePlatform.readAssetText(bundledManifestFilename);
      bundledManifest = _tryParseBundledManifest(raw);
    } on Object {
      bundledManifest = null;
    }
  }

  final hasExplicitOrManifestVersion =
      (assetVersion != null && assetVersion.isNotEmpty) ||
      bundledManifest != null;
  final targetVersion = (assetVersion != null && assetVersion.isNotEmpty)
      ? assetVersion
      : (bundledManifest?.datasetVersion ?? defaultFallbackAssetVersion);

  final existingMarker = await readBootstrapMarker(
    fs: activeFs,
    storageDirPath: storageDir,
  );
  final sqliteExists = await activeFs.exists(sqlitePath);
  final pmtilesExists = await activeFs.exists(pmtilesPath);
  final sqliteSize = sqliteExists ? await activeFs.getSize(sqlitePath) : 0;
  final pmtilesSize = pmtilesExists ? await activeFs.getSize(pmtilesPath) : 0;

  final filesIntact =
      sqliteExists && sqliteSize > 0 && pmtilesExists && pmtilesSize > 0;
  final alreadyUpToDate =
      filesIntact &&
      existingMarker != null &&
      (!hasExplicitOrManifestVersion ||
          existingMarker.assetVersion == targetVersion ||
          isDatasetVersionNewer(
            existingMarker.installedDatasetVersion,
            targetVersion,
          ));

  if (alreadyUpToDate) {
    DatasetManifest? localManifest;
    if (await activeFs.exists(localManifestPath)) {
      try {
        localManifest = _tryParseBundledManifest(
          await activeFs.readText(localManifestPath),
        );
      } on Object {
        localManifest = null;
      }
    }
    final resolvedManifest =
        localManifest ??
        bundledManifest ??
        _buildFallbackManifest(
          version: existingMarker.installedDatasetVersion,
          sqliteSize: sqliteSize,
          pmtilesSize: pmtilesSize,
          sqliteSha256: existingMarker.sqliteSha256,
          pmtilesSha256: existingMarker.pmtilesSha256,
          protomapsBuild: existingMarker.pmtilesVersion,
        );
    emit(BootstrapStage.ready, 1.0, 'Data offline siap digunakan.');
    stopwatch.stop();
    return BootstrapResult(
      datasetVersion: existingMarker.installedDatasetVersion,
      sqlitePath: sqlitePath,
      pmtilesPath: pmtilesPath,
      pmtilesUri: pmtilesUri,
      manifest: resolvedManifest,
      copiedSqlite: false,
      copiedPmtiles: false,
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
  }

  final sqliteTmpPath = '$sqlitePath.bootstrap.tmp';
  final pmtilesTmpPath = '$pmtilesPath.bootstrap.tmp';
  final manifestTmpPath = '$localManifestPath.bootstrap.tmp';

  try {
    emit(
      BootstrapStage.copyingSqlite,
      0.15,
      'Menyiapkan basis data jadwal transportasi Jabodetabek...',
      totalBytes: bundledManifest?.sqlite.sizeBytes ?? 0,
    );
    if (!await activePlatform.assetExists(sqliteFilename)) {
      throw StateError(
        'Aset bundel $sqliteFilename tidak ditemukan di paket aplikasi.',
      );
    }

    await activeFs.deleteIfExists(sqliteTmpPath);
    final reportedSqliteBytes =
        await activePlatform.copyAssetToFile(sqliteFilename, sqliteTmpPath);
    final diskSqliteSize = await activeFs.getSize(sqliteTmpPath);
    final copiedSqliteSize =
        diskSqliteSize > 0 ? diskSqliteSize : reportedSqliteBytes;
    if (copiedSqliteSize <= 0) {
      throw StateError('Salinan sementara $sqliteFilename kosong.');
    }
    final expectedSqliteSize = bundledManifest?.sqlite.sizeBytes;
    if (expectedSqliteSize != null && copiedSqliteSize != expectedSqliteSize) {
      throw StateError(
        'Ukuran $sqliteFilename tidak sesuai bundel ($copiedSqliteSize vs $expectedSqliteSize byte).',
      );
    }

    emit(
      BootstrapStage.verifying,
      0.4,
      'Memverifikasi integritas basis data jadwal...',
      bytesCopied: copiedSqliteSize,
      totalBytes: copiedSqliteSize,
    );
    final integrityOk = await verifyIntegrity(sqliteTmpPath);
    await cleanupSqliteSidecarFiles(activeFs, sqliteTmpPath);
    if (!integrityOk) {
      throw StateError(
        'Verifikasi PRAGMA integrity_check pada aset $sqliteFilename gagal.',
      );
    }

    emit(
      BootstrapStage.copyingPmtiles,
      0.55,
      'Menyiapkan peta vektor offline Jabodetabek...',
      totalBytes: bundledManifest?.pmtiles.sizeBytes ?? 0,
    );
    if (!await activePlatform.assetExists(pmtilesFilename)) {
      throw StateError(
        'Aset bundel $pmtilesFilename tidak ditemukan di paket aplikasi.',
      );
    }

    await activeFs.deleteIfExists(pmtilesTmpPath);
    final reportedPmtilesBytes =
        await activePlatform.copyAssetToFile(pmtilesFilename, pmtilesTmpPath);
    final diskPmtilesSize = await activeFs.getSize(pmtilesTmpPath);
    final copiedPmtilesSize =
        diskPmtilesSize > 0 ? diskPmtilesSize : reportedPmtilesBytes;
    if (copiedPmtilesSize <= 0) {
      throw StateError('Salinan sementara $pmtilesFilename kosong.');
    }
    final expectedPmtilesSize = bundledManifest?.pmtiles.sizeBytes;
    if (expectedPmtilesSize != null &&
        copiedPmtilesSize != expectedPmtilesSize) {
      throw StateError(
        'Ukuran $pmtilesFilename tidak sesuai bundel ($copiedPmtilesSize vs $expectedPmtilesSize byte).',
      );
    }

    emit(
      BootstrapStage.verifying,
      0.9,
      'Mengaktifkan data offline lokal...',
      bytesCopied: copiedPmtilesSize,
      totalBytes: copiedPmtilesSize,
    );
    await activeFs.renameFile(sqliteTmpPath, sqlitePath);
    await activeFs.renameFile(pmtilesTmpPath, pmtilesPath);

    if (await activePlatform.assetExists(bundledManifestFilename)) {
      await activeFs.deleteIfExists(manifestTmpPath);
      await activePlatform.copyAssetToFile(
        bundledManifestFilename,
        manifestTmpPath,
      );
      await activeFs.renameFile(manifestTmpPath, localManifestPath);
    }

    final marker = BootstrapMarker(
      assetVersion: targetVersion,
      installedDatasetVersion: targetVersion,
      sqliteSize: copiedSqliteSize,
      pmtilesSize: copiedPmtilesSize,
      pmtilesVersion: bundledManifest?.protomapsBuild,
      sqliteSha256: bundledManifest?.sqlite.sha256,
      pmtilesSha256: bundledManifest?.pmtiles.sha256,
      bootstrappedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await writeBootstrapMarker(
      marker,
      fs: activeFs,
      storageDirPath: storageDir,
    );

    final finalManifest =
        bundledManifest ??
        _buildFallbackManifest(
          version: targetVersion,
          sqliteSize: copiedSqliteSize,
          pmtilesSize: copiedPmtilesSize,
        );

    emit(
      BootstrapStage.ready,
      1.0,
      'Data peta dan jadwal offline siap digunakan.',
    );
    stopwatch.stop();
    return BootstrapResult(
      datasetVersion: targetVersion,
      sqlitePath: sqlitePath,
      pmtilesPath: pmtilesPath,
      pmtilesUri: pmtilesUri,
      manifest: finalManifest,
      copiedSqlite: true,
      copiedPmtiles: true,
      elapsedMs: stopwatch.elapsedMilliseconds,
    );
  } on Object {
    await Future.wait<void>(<Future<void>>[
      _ignoreError(() => activeFs.deleteIfExists(sqliteTmpPath)),
      cleanupSqliteSidecarFiles(activeFs, sqliteTmpPath),
      _ignoreError(() => activeFs.deleteIfExists(pmtilesTmpPath)),
      _ignoreError(() => activeFs.deleteIfExists(manifestTmpPath)),
    ]);
    rethrow;
  }
}
