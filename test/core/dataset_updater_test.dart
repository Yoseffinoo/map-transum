import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:transum_map/data/asset_bootstrap.dart';
import 'package:transum_map/data/dataset_updater.dart';
import 'package:transum_map/models/transit_models.dart';

class _MockUpdaterFs extends IoUpdaterFileSystem {
  _MockUpdaterFs({
    required super.directoryOverride,
    required this.payloadsByUrl,
    this.failSwapOnce = false,
  });

  final Map<String, Object> payloadsByUrl;
  bool failSwapOnce;
  final List<String> renameLog = <String>[];

  @override
  Future<void> downloadFile(
    String url,
    String destPath, {
    Map<String, String>? headers,
    void Function(DownloadProgressInfo progress)? onProgress,
  }) async {
    final payload = payloadsByUrl[url];
    if (payload == null) {
      throw StateError('URL uji tidak ditemukan: $url');
    }
    if (payload is Exception) {
      throw payload;
    }
    final bytes = payload as List<int>;
    await File(destPath).writeAsBytes(bytes, flush: true);
    onProgress?.call(
      DownloadProgressInfo(
        bytesWritten: bytes.length,
        totalBytes: bytes.length,
        ratio: 1.0,
      ),
    );
  }

  @override
  Future<void> renameFile(String sourcePath, String destPath) async {
    renameLog.add('${p.basename(sourcePath)}->${p.basename(destPath)}');
    if (failSwapOnce && sourcePath.endsWith('.download.tmp')) {
      failSwapOnce = false;
      throw const FileSystemException('Simulasi gagal rename saat atomic swap');
    }
    await super.renameFile(sourcePath, destPath);
  }
}

DatasetManifest _makeManifest({
  required String version,
  required List<int> sqliteBytes,
  required List<int> pmtilesBytes,
  String? sqliteShaOverride,
}) {
  return parseAndValidateManifest(<String, Object?>{
    'schema_version': 1,
    'dataset_version': version,
    'built_at_utc': '2026-12-29T08:00:00Z',
    'sqlite': <String, Object?>{
      'filename': sqliteFilename,
      'size_bytes': sqliteBytes.length,
      'sha256': sqliteShaOverride ?? sha256.convert(sqliteBytes).toString(),
      'counts_by_mode': <String, Object?>{},
    },
    'pmtiles': <String, Object?>{
      'filename': pmtilesFilename,
      'size_bytes': pmtilesBytes.length,
      'sha256': sha256.convert(pmtilesBytes).toString(),
      'bbox': <double>[106.2, -6.66, 107.23, -5.98],
      'maxzoom': 14,
      'protomaps_build': '20261229.pmtiles',
    },
    'sources': const <Object?>[],
    'attributions': const <String>[],
  });
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('transum_updater_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('parseAndValidateManifest menolak path traversal dan schema_version baru', () {
    expect(
      buildGitHubReleaseAssetUrl('user/transum-map', 'data-latest', 'manifest.json'),
      'https://github.com/user/transum-map/releases/download/data-latest/manifest.json',
    );

    expect(
      () => parseAndValidateManifest(<String, Object?>{
        'schema_version': 1,
        'dataset_version': '2026.12.29',
        'built_at_utc': '2026-12-29T00:00:00Z',
        'sqlite': <String, Object?>{
          'filename': '../evil.sqlite',
          'size_bytes': 100,
          'sha256': 'a' * 64,
        },
        'pmtiles': <String, Object?>{
          'filename': pmtilesFilename,
          'size_bytes': 100,
          'sha256': 'b' * 64,
          'maxzoom': 14,
          'protomaps_build': '20261229.pmtiles',
        },
      }),
      throwsA(isA<FormatException>()),
    );

    expect(
      () => parseAndValidateManifest(<String, Object?>{
        'schema_version': 2,
        'dataset_version': '2027.01.01',
        'built_at_utc': '2027-01-01T00:00:00Z',
        'sqlite': <String, Object?>{
          'filename': sqliteFilename,
          'size_bytes': 100,
          'sha256': 'a' * 64,
        },
        'pmtiles': <String, Object?>{
          'filename': pmtilesFilename,
          'size_bytes': 100,
          'sha256': 'b' * 64,
          'maxzoom': 14,
          'protomaps_build': '20270101.pmtiles',
        },
      }),
      throwsA(
        isA<FormatException>().having(
          (FormatException e) => e.message,
          'message',
          contains('Perbarui APK'),
        ),
      ),
    );
  });

  test('checkForDatasetUpdate membandingkan SHA-256 sqlite dan pmtiles terpisah', () async {
    final manifestJson = <String, Object?>{
      'schema_version': 1,
      'dataset_version': '2026.12.29',
      'built_at_utc': '2026-12-29T08:00:00Z',
      'sqlite': <String, Object?>{
        'filename': sqliteFilename,
        'size_bytes': 1024,
        'sha256': '1' * 64,
      },
      'pmtiles': <String, Object?>{
        'filename': pmtilesFilename,
        'size_bytes': 2048,
        'sha256': '2' * 64,
        'bbox': <double>[106.2, -6.66, 107.23, -5.98],
        'maxzoom': 14,
        'protomaps_build': '20261229.pmtiles',
      },
    };
    final client = MockClient((http.Request request) async {
      return http.Response(jsonEncode(manifestJson), 200);
    });

    final check = await checkForDatasetUpdate(
      source: const ReleaseSourceConfig(
        repo: 'user/transum-map',
        tag: 'data-latest',
      ),
      currentVersion: '2026.12.28',
      currentSqliteSha256: '9' * 64,
      currentPmtilesSha256: '2' * 64,
      client: client,
    );

    expect(check.hasUpdate, isTrue);
    expect(check.sqliteNeedsUpdate, isTrue);
    expect(check.pmtilesNeedsUpdate, isFalse);
  });

  test('gagal SHA-256 atau gagal swap melakukan rollback tanpa merusak DB lama', () async {
    final activeSqlite = p.join(tempDir.path, sqliteFilename);
    await File(activeSqlite).writeAsString('OLD_SQLITE_DB', flush: true);

    final newSqliteBytes = utf8.encode('NEW_SQLITE_DB');
    final pmtilesBytes = Uint8List.fromList(utf8.encode('PMTiles\x03new-map'));
    const source = ReleaseSourceConfig(
      repo: 'user/transum-map',
      tag: 'data-latest',
    );
    final sqliteUrl = buildGitHubReleaseAssetUrl(
      'user/transum-map',
      'data-latest',
      sqliteFilename,
    );

    final badFs = _MockUpdaterFs(
      directoryOverride: tempDir.path,
      payloadsByUrl: <String, Object>{sqliteUrl: newSqliteBytes},
    );

    await expectLater(
      applySqliteUpdate(
        source: source,
        manifest: _makeManifest(
          version: '2026.12.29',
          sqliteBytes: newSqliteBytes,
          pmtilesBytes: pmtilesBytes,
          sqliteShaOverride: 'f' * 64,
        ),
        activeSqlitePath: activeSqlite,
        fs: badFs,
        verifySqliteIntegrity: (String path) async => true,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await File(activeSqlite).readAsString(), 'OLD_SQLITE_DB');

    final rollbackFs = _MockUpdaterFs(
      directoryOverride: tempDir.path,
      payloadsByUrl: <String, Object>{sqliteUrl: newSqliteBytes},
      failSwapOnce: true,
    );
    await expectLater(
      applySqliteUpdate(
        source: source,
        manifest: _makeManifest(
          version: '2026.12.29',
          sqliteBytes: newSqliteBytes,
          pmtilesBytes: pmtilesBytes,
        ),
        activeSqlitePath: activeSqlite,
        fs: rollbackFs,
        verifySqliteIntegrity: (String tmpPath) async {
          await File('$tmpPath-wal').writeAsString('wal');
          return true;
        },
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await File(activeSqlite).readAsString(), 'OLD_SQLITE_DB');
    expect(await File('$activeSqlite.download.tmp').exists(), isFalse);
    expect(await File('$activeSqlite.download.tmp-wal').exists(), isFalse);
    expect(rollbackFs.renameLog.first, 'transit.sqlite->transit.sqlite.rollback.bak');
  });

  test('applySqliteUpdate dan applyPmtilesUpdate sukses melakukan atomic swap', () async {
    final activeSqlite = p.join(tempDir.path, sqliteFilename);
    final activePmtiles = p.join(tempDir.path, pmtilesFilename);
    await File(activeSqlite).writeAsString('OLD_SQLITE', flush: true);
    await File(activePmtiles).writeAsString('PMTiles\x03old', flush: true);

    final newSqliteBytes = utf8.encode('NEW_SQLITE_OK');
    final newPmtilesBytes = utf8.encode('PMTiles\x03new-v2');
    const source = ReleaseSourceConfig(
      repo: 'user/transum-map',
      tag: 'data-latest',
    );
    final sqliteUrl = buildGitHubReleaseAssetUrl(
      'user/transum-map',
      'data-latest',
      sqliteFilename,
    );
    final pmtilesUrl = buildGitHubReleaseAssetUrl(
      'user/transum-map',
      'data-latest',
      pmtilesFilename,
    );
    final fs = _MockUpdaterFs(
      directoryOverride: tempDir.path,
      payloadsByUrl: <String, Object>{
        sqliteUrl: newSqliteBytes,
        pmtilesUrl: newPmtilesBytes,
      },
    );
    final manifest = _makeManifest(
      version: '2026.12.29',
      sqliteBytes: newSqliteBytes,
      pmtilesBytes: newPmtilesBytes,
    );

    final sqliteRes = await applySqliteUpdate(
      source: source,
      manifest: manifest,
      activeSqlitePath: activeSqlite,
      fs: fs,
      verifySqliteIntegrity: (String path) async => true,
    );
    expect(sqliteRes.datasetVersion, '2026.12.29');
    expect(await File(activeSqlite).readAsString(), 'NEW_SQLITE_OK');

    final pmtilesRes = await applyPmtilesUpdate(
      source: source,
      manifest: manifest,
      activePmtilesPath: activePmtiles,
      fs: fs,
    );
    expect(pmtilesRes.target, 'pmtiles');
    expect(await File(activePmtiles).readAsString(), 'PMTiles\x03new-v2');

    final marker = await readBootstrapMarker(
      fs: fs,
      storageDirPath: tempDir.path,
    );
    expect(marker?.installedDatasetVersion, '2026.12.29');
    expect(marker?.sqliteSha256, sha256.convert(newSqliteBytes).toString());
    expect(marker?.pmtilesSha256, sha256.convert(newPmtilesBytes).toString());
  });
}
