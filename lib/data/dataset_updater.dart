// Pembaruan dataset offline dari GitHub Releases (data-latest) dengan streaming download,
// verifikasi ukuran + SHA-256 + PRAGMA integrity_check, dan atomic swap dengan rollback.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/transit_models.dart';
import 'asset_bootstrap.dart';

const int supportedSchemaVersion = 1;
const String envReleaseRepo = String.fromEnvironment('RELEASE_REPO');
const String envReleaseTag = String.fromEnvironment(
  'RELEASE_TAG',
  defaultValue: 'data-latest',
);

const String _defaultReleaseTag = 'data-latest';
const Duration _manifestTimeout = Duration(seconds: 15);
const Duration _downloadIdleTimeout = Duration(seconds: 45);
const String _updaterUserAgent =
    'TransumMap/1.0.0 (Android offline dataset updater)';
final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');
const List<int> _pmtilesMagicBytes = <int>[80, 77, 84, 105, 108, 101, 115];

class ReleaseSourceConfig {
  const ReleaseSourceConfig({
    this.repo = envReleaseRepo,
    this.tag = envReleaseTag,
    this.manifestUrl,
    this.baseUrl,
  });

  final String repo;
  final String tag;
  final String? manifestUrl;
  final String? baseUrl;

  bool get isConfigured =>
      (manifestUrl != null && manifestUrl!.isNotEmpty) ||
      (baseUrl != null && baseUrl!.isNotEmpty) ||
      repo.trim().contains('/');
}

class DownloadProgressInfo {
  const DownloadProgressInfo({
    required this.bytesWritten,
    required this.totalBytes,
    required this.ratio,
  });

  final int bytesWritten;
  final int totalBytes;
  final double ratio;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.hasUpdate,
    required this.currentVersion,
    required this.latestVersion,
    required this.manifest,
    required this.sqliteNeedsUpdate,
    required this.pmtilesNeedsUpdate,
    required this.checkedAtMs,
  });

  final bool hasUpdate;
  final String currentVersion;
  final String latestVersion;
  final DatasetManifest manifest;
  final bool sqliteNeedsUpdate;
  final bool pmtilesNeedsUpdate;
  final int checkedAtMs;
}

class DatasetUpdateResult {
  const DatasetUpdateResult({
    required this.target,
    required this.datasetVersion,
    required this.filename,
    required this.sizeBytes,
    required this.sha256,
    required this.destinationPath,
  });

  final String target;
  final String datasetVersion;
  final String filename;
  final int sizeBytes;
  final String sha256;
  final String destinationPath;
}

abstract interface class UpdaterFileSystem implements BootstrapFileSystem {
  Future<void> downloadFile(
    String url,
    String destPath, {
    Map<String, String>? headers,
    void Function(DownloadProgressInfo progress)? onProgress,
  });

  Future<String> sha256File(String filePath);

  Future<Uint8List> readHeaderBytes(String filePath, int byteLength);
}

class IoUpdaterFileSystem extends IoBootstrapFileSystem
    implements UpdaterFileSystem {
  const IoUpdaterFileSystem({
    super.directoryOverride,
    http.Client? httpClient,
  }) : _httpClient = httpClient;

  final http.Client? _httpClient;

  @override
  Future<void> downloadFile(
    String url,
    String destPath, {
    Map<String, String>? headers,
    void Function(DownloadProgressInfo progress)? onProgress,
  }) async {
    final cleanDest = stripFileScheme(destPath);
    final file = File(cleanDest);
    final parent = file.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    if (await file.exists()) {
      await file.delete();
    }

    final ownsClient = _httpClient == null;
    final client = _httpClient ?? http.Client();
    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(url));
      if (headers != null) {
        request.headers.addAll(headers);
      }
      final streamed = await client.send(request).timeout(_downloadIdleTimeout);
      if (streamed.statusCode != 200) {
        throw HttpException(
          'Unduhan gagal dengan status HTTP ${streamed.statusCode}.',
          uri: Uri.parse(url),
        );
      }

      final totalBytes = streamed.contentLength ?? 0;
      var bytesWritten = 0;
      sink = file.openWrite();

      await for (final chunk in streamed.stream.timeout(_downloadIdleTimeout)) {
        sink.add(chunk);
        bytesWritten += chunk.length;
        if (onProgress != null) {
          final ratio = totalBytes > 0
              ? (bytesWritten / totalBytes).clamp(0.0, 1.0)
              : 0.0;
          onProgress(
            DownloadProgressInfo(
              bytesWritten: bytesWritten,
              totalBytes: totalBytes,
              ratio: ratio,
            ),
          );
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
    } on Object {
      if (sink != null) {
        try {
          await sink.close();
        } on Object {
          // Abaikan error penutupan sink saat pembersihan.
        }
      }
      await deleteIfExists(cleanDest);
      rethrow;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  @override
  Future<String> sha256File(String filePath) async {
    final file = File(stripFileScheme(filePath));
    // Hitung SHA-256 secara streaming agar hemat RAM di HP.
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  @override
  Future<Uint8List> readHeaderBytes(String filePath, int byteLength) async {
    final file = File(stripFileScheme(filePath));
    final raf = await file.open();
    try {
      return await raf.read(byteLength);
    } finally {
      await raf.close();
    }
  }
}

void _assertSafeFilename(String filename, String label) {
  if (filename.isEmpty ||
      filename.contains('/') ||
      filename.contains(r'\') ||
      filename.contains('..')) {
    throw FormatException('Nama file $label pada manifest tidak aman: $filename');
  }
}

String buildGitHubReleaseAssetUrl(
  String repo,
  String tag,
  String filename,
) {
  final cleanRepo = repo.trim().replaceAll(RegExp(r'^/+|/+$'), '');
  if (cleanRepo.isEmpty || !cleanRepo.contains('/')) {
    throw const FormatException(
      'Format repositori GitHub tidak valid (harus owner/repo).',
    );
  }
  _assertSafeFilename(filename, 'aset rilis');
  final cleanTag = tag.trim().isEmpty ? _defaultReleaseTag : tag.trim();
  if (cleanTag == 'latest') {
    return 'https://github.com/$cleanRepo/releases/latest/download/${Uri.encodeComponent(filename)}';
  }
  return 'https://github.com/$cleanRepo/releases/download/${Uri.encodeComponent(cleanTag)}/${Uri.encodeComponent(filename)}';
}

String _resolveAssetUrl(ReleaseSourceConfig source, String filename) {
  _assertSafeFilename(filename, 'aset');
  final baseUrl = source.baseUrl;
  if (baseUrl != null && baseUrl.isNotEmpty) {
    final cleanBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
    return '$cleanBase/${Uri.encodeComponent(filename)}';
  }
  return buildGitHubReleaseAssetUrl(source.repo, source.tag, filename);
}

// Memvalidasi ketat isi manifest.json eksternal sebelum dipakai mengunduh biner.
DatasetManifest parseAndValidateManifest(Object? raw) {
  if (raw is! Map<String, Object?>) {
    throw const FormatException('Isi manifest.json tidak berbentuk objek JSON.');
  }

  final schemaVersion = raw['schema_version'];
  if (schemaVersion is! int) {
    throw const FormatException(
      'manifest.json tidak memiliki schema_version yang valid.',
    );
  }
  if (schemaVersion != supportedSchemaVersion) {
    throw FormatException(
      'Versi skema data ($schemaVersion) tidak kompatibel dengan aplikasi ini (mendukung versi $supportedSchemaVersion). Perbarui APK TransumMap terlebih dahulu.',
    );
  }

  final datasetVersion = raw['dataset_version'];
  if (datasetVersion is! String || datasetVersion.trim().isEmpty) {
    throw const FormatException(
      'manifest.json tidak memiliki dataset_version yang valid.',
    );
  }
  final builtAtUtc = raw['built_at_utc'];
  if (builtAtUtc is! String || builtAtUtc.trim().isEmpty) {
    throw const FormatException(
      'manifest.json tidak memiliki built_at_utc yang valid.',
    );
  }

  final sqliteRaw = raw['sqlite'];
  if (sqliteRaw is! Map<String, Object?>) {
    throw const FormatException(
      'Bagian sqlite pada manifest.json tidak ditemukan.',
    );
  }
  final sqliteName = sqliteRaw['filename'];
  final sqliteSize = sqliteRaw['size_bytes'];
  final sqliteSha = sqliteRaw['sha256'];
  if (sqliteName is! String ||
      sqliteSize is! num ||
      sqliteSize <= 0 ||
      sqliteSha is! String ||
      !_sha256HexPattern.hasMatch(sqliteSha)) {
    throw const FormatException(
      'Bagian sqlite pada manifest.json tidak valid atau checksum rusak.',
    );
  }
  _assertSafeFilename(sqliteName, 'sqlite');

  final pmtilesRaw = raw['pmtiles'];
  if (pmtilesRaw is! Map<String, Object?>) {
    throw const FormatException(
      'Bagian pmtiles pada manifest.json tidak ditemukan.',
    );
  }
  final pmtilesName = pmtilesRaw['filename'];
  final pmtilesSize = pmtilesRaw['size_bytes'];
  final pmtilesSha = pmtilesRaw['sha256'];
  final maxzoom = pmtilesRaw['maxzoom'];
  final protomapsBuild = pmtilesRaw['protomaps_build'];
  if (pmtilesName is! String ||
      pmtilesSize is! num ||
      pmtilesSize <= 0 ||
      pmtilesSha is! String ||
      !_sha256HexPattern.hasMatch(pmtilesSha) ||
      maxzoom is! num ||
      maxzoom <= 0 ||
      protomapsBuild is! String) {
    throw const FormatException(
      'Bagian pmtiles pada manifest.json tidak valid atau checksum rusak.',
    );
  }
  _assertSafeFilename(pmtilesName, 'pmtiles');

  return DatasetManifest.fromJson(raw);
}

Future<UpdateCheckResult> checkForDatasetUpdate({
  required ReleaseSourceConfig source,
  required String currentVersion,
  String? currentSqliteSha256,
  String? currentPmtilesSha256,
  String? currentPmtilesVersion,
  Duration timeout = _manifestTimeout,
  http.Client? client,
}) async {
  final manifestUrl =
      source.manifestUrl ?? _resolveAssetUrl(source, bundledManifestFilename);
  final ownsClient = client == null;
  final activeClient = client ?? http.Client();
  Object? payload;
  try {
    final response = await activeClient
        .get(
          Uri.parse(manifestUrl),
          headers: const <String, String>{
            'Accept': 'application/json',
            'User-Agent': _updaterUserAgent,
          },
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw HttpException(
        'Gagal memeriksa pembaruan data (HTTP ${response.statusCode}).',
        uri: Uri.parse(manifestUrl),
      );
    }
    payload = jsonDecode(response.body) as Object?;
  } finally {
    if (ownsClient) {
      activeClient.close();
    }
  }

  final manifest = parseAndValidateManifest(payload);

  final sqliteNeedsUpdate =
      (currentSqliteSha256 != null && currentSqliteSha256.isNotEmpty)
          ? manifest.sqlite.sha256.toLowerCase() !=
              currentSqliteSha256.toLowerCase()
          : manifest.datasetVersion != currentVersion;

  final pmtilesNeedsUpdate =
      (currentPmtilesSha256 != null && currentPmtilesSha256.isNotEmpty)
          ? manifest.pmtiles.sha256.toLowerCase() !=
              currentPmtilesSha256.toLowerCase()
          : (currentPmtilesVersion != null && currentPmtilesVersion.isNotEmpty)
              ? manifest.protomapsBuild != currentPmtilesVersion
              : manifest.datasetVersion != currentVersion;

  return UpdateCheckResult(
    hasUpdate: sqliteNeedsUpdate || pmtilesNeedsUpdate,
    currentVersion: currentVersion,
    latestVersion: manifest.datasetVersion,
    manifest: manifest,
    sqliteNeedsUpdate: sqliteNeedsUpdate,
    pmtilesNeedsUpdate: pmtilesNeedsUpdate,
    checkedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
}

Future<void> _atomicSwapFile(
  UpdaterFileSystem fs,
  String tmpPath,
  String activePath,
) async {
  final backupPath = '$activePath.rollback.bak';
  final hadActive = await fs.exists(activePath);

  if (!hadActive) {
    await fs.renameFile(tmpPath, activePath);
    try {
      await fs.deleteIfExists(backupPath);
    } on Object {
      // Abaikan.
    }
    return;
  }

  await fs.deleteIfExists(backupPath);
  await fs.renameFile(activePath, backupPath);
  try {
    await fs.renameFile(tmpPath, activePath);
  } on Object {
    if (await fs.exists(backupPath)) {
      try {
        await fs.renameFile(backupPath, activePath);
      } on Object {
        // Abaikan jika pemulihan cadangan juga gagal agar error asli tetap diteruskan.
      }
    }
    rethrow;
  }
  try {
    await fs.deleteIfExists(backupPath);
  } on Object {
    // Abaikan.
  }
}

Future<void> _updateMarkerAfterSwap(
  UpdaterFileSystem fs,
  String storageDirPath, {
  String? installedDatasetVersion,
  int? sqliteSize,
  int? pmtilesSize,
  String? pmtilesVersion,
  String? sqliteSha256,
  String? pmtilesSha256,
}) async {
  final current = await readBootstrapMarker(
    fs: fs,
    storageDirPath: storageDirPath,
  );
  final next = BootstrapMarker(
    assetVersion: current?.assetVersion ?? installedDatasetVersion ?? 'updated',
    installedDatasetVersion:
        installedDatasetVersion ?? current?.installedDatasetVersion ?? 'updated',
    sqliteSize: sqliteSize ?? current?.sqliteSize ?? 0,
    pmtilesSize: pmtilesSize ?? current?.pmtilesSize ?? 0,
    pmtilesVersion: pmtilesVersion ?? current?.pmtilesVersion,
    sqliteSha256: sqliteSha256 ?? current?.sqliteSha256,
    pmtilesSha256: pmtilesSha256 ?? current?.pmtilesSha256,
    bootstrappedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
  await writeBootstrapMarker(next, fs: fs, storageDirPath: storageDirPath);
}

bool _hasPmtilesMagicHeader(Uint8List bytes) {
  if (bytes.length < _pmtilesMagicBytes.length) {
    return false;
  }
  for (var i = 0; i < _pmtilesMagicBytes.length; i += 1) {
    if (bytes[i] != _pmtilesMagicBytes[i]) {
      return false;
    }
  }
  return true;
}

// Mengunduh transit.sqlite ke berkas sementara, memverifikasi ukuran, SHA-256, dan PRAGMA integrity_check,
// lalu menukar berkas aktif secara atomik dengan rollback bila gagal.
Future<DatasetUpdateResult> applySqliteUpdate({
  required ReleaseSourceConfig source,
  required DatasetManifest manifest,
  required String activeSqlitePath,
  String? storageDirPath,
  void Function(DownloadProgressInfo progress)? onProgress,
  Future<void> Function()? onBeforeSwap,
  Future<void> Function(String sqlitePath)? onAfterSwap,
  UpdaterFileSystem? fs,
  Future<bool> Function(String sqlitePath)? verifySqliteIntegrity,
}) async {
  final activeFs = fs ?? const IoUpdaterFileSystem();
  final verifyIntegrity = verifySqliteIntegrity ?? verifySqfliteFileIntegrity;
  final info = manifest.sqlite;
  final downloadUrl = _resolveAssetUrl(source, info.filename);
  final cleanActivePath = stripFileScheme(activeSqlitePath);
  final tmpPath = '$cleanActivePath.download.tmp';
  final dirPath = storageDirPath ?? p.dirname(cleanActivePath);

  await activeFs.deleteIfExists(tmpPath);
  try {
    await activeFs.downloadFile(
      downloadUrl,
      tmpPath,
      headers: const <String, String>{'User-Agent': _updaterUserAgent},
      onProgress: onProgress,
    );

    final actualSize = await activeFs.getSize(tmpPath);
    if (actualSize != info.sizeBytes) {
      throw StateError(
        'Ukuran file $sqliteFilename tidak cocok (dapat $actualSize byte, seharusnya ${info.sizeBytes} byte).',
      );
    }

    final actualSha = (await activeFs.sha256File(tmpPath)).toLowerCase();
    if (actualSha != info.sha256.toLowerCase()) {
      throw StateError(
        'Checksum SHA-256 $sqliteFilename tidak cocok. Basis data lama tetap dipertahankan.',
      );
    }

    final integrityOk = await verifyIntegrity(tmpPath);
    await cleanupSqliteSidecarFiles(activeFs, tmpPath);
    if (!integrityOk) {
      throw StateError(
        'Pemeriksaan PRAGMA integrity_check pada $sqliteFilename gagal. Basis data lama tetap dipertahankan.',
      );
    }

    if (onBeforeSwap != null) {
      await onBeforeSwap();
    }
    await _atomicSwapFile(activeFs, tmpPath, cleanActivePath);
    await cleanupSqliteSidecarFiles(activeFs, cleanActivePath);

    await _updateMarkerAfterSwap(
      activeFs,
      dirPath,
      installedDatasetVersion: manifest.datasetVersion,
      sqliteSize: actualSize,
      sqliteSha256: actualSha,
    );

    if (onAfterSwap != null) {
      await onAfterSwap(cleanActivePath);
    }

    return DatasetUpdateResult(
      target: 'sqlite',
      datasetVersion: manifest.datasetVersion,
      filename: info.filename,
      sizeBytes: actualSize,
      sha256: actualSha,
      destinationPath: cleanActivePath,
    );
  } on Object {
    try {
      await activeFs.deleteIfExists(tmpPath);
    } on Object {
      // Abaikan.
    }
    await cleanupSqliteSidecarFiles(activeFs, tmpPath);
    rethrow;
  }
}

// Mengunduh jabodetabek.pmtiles ke berkas sementara, memverifikasi ukuran, SHA-256, dan magic header PMTiles,
// lalu melakukan atomic swap dengan rollback bila gagal.
Future<DatasetUpdateResult> applyPmtilesUpdate({
  required ReleaseSourceConfig source,
  required DatasetManifest manifest,
  required String activePmtilesPath,
  String? storageDirPath,
  void Function(DownloadProgressInfo progress)? onProgress,
  Future<void> Function()? onBeforeSwap,
  Future<void> Function(String pmtilesPath)? onAfterSwap,
  UpdaterFileSystem? fs,
}) async {
  final activeFs = fs ?? const IoUpdaterFileSystem();
  final info = manifest.pmtiles;
  final downloadUrl = _resolveAssetUrl(source, info.filename);
  final cleanActivePath = stripFileScheme(activePmtilesPath);
  final tmpPath = '$cleanActivePath.download.tmp';
  final dirPath = storageDirPath ?? p.dirname(cleanActivePath);

  await activeFs.deleteIfExists(tmpPath);
  try {
    await activeFs.downloadFile(
      downloadUrl,
      tmpPath,
      headers: const <String, String>{'User-Agent': _updaterUserAgent},
      onProgress: onProgress,
    );

    final actualSize = await activeFs.getSize(tmpPath);
    if (actualSize != info.sizeBytes) {
      throw StateError(
        'Ukuran file $pmtilesFilename tidak cocok (dapat $actualSize byte, seharusnya ${info.sizeBytes} byte).',
      );
    }

    final actualSha = (await activeFs.sha256File(tmpPath)).toLowerCase();
    if (actualSha != info.sha256.toLowerCase()) {
      throw StateError(
        'Checksum SHA-256 $pmtilesFilename tidak cocok. Peta offline lama tetap dipertahankan.',
      );
    }

    final header =
        await activeFs.readHeaderBytes(tmpPath, _pmtilesMagicBytes.length);
    if (!_hasPmtilesMagicHeader(header)) {
      throw StateError(
        'Header arsip PMTiles tidak valid. Peta offline lama tetap dipertahankan.',
      );
    }

    if (onBeforeSwap != null) {
      await onBeforeSwap();
    }
    await _atomicSwapFile(activeFs, tmpPath, cleanActivePath);

    await _updateMarkerAfterSwap(
      activeFs,
      dirPath,
      pmtilesSize: actualSize,
      pmtilesVersion: manifest.protomapsBuild,
      pmtilesSha256: actualSha,
    );

    if (onAfterSwap != null) {
      await onAfterSwap(cleanActivePath);
    }

    return DatasetUpdateResult(
      target: 'pmtiles',
      datasetVersion: manifest.datasetVersion,
      filename: info.filename,
      sizeBytes: actualSize,
      sha256: actualSha,
      destinationPath: cleanActivePath,
    );
  } on Object {
    try {
      await activeFs.deleteIfExists(tmpPath);
    } on Object {
      // Abaikan.
    }
    rethrow;
  }
}
