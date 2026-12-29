import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:transum_map/data/asset_bootstrap.dart';

class _MemoryAssetPlatform implements BootstrapPlatform {
  _MemoryAssetPlatform(this.assets);

  final Map<String, List<int>> assets;
  int copyCallCount = 0;

  @override
  Future<bool> assetExists(String assetName) async =>
      assets.containsKey(assetName);

  @override
  Future<String> readAssetText(String assetName) async {
    final bytes = assets[assetName];
    if (bytes == null) {
      throw StateError('Aset $assetName tidak ditemukan.');
    }
    return utf8.decode(bytes);
  }

  @override
  Future<int> copyAssetToFile(String assetName, String destPath) async {
    copyCallCount += 1;
    final bytes = assets[assetName];
    if (bytes == null) {
      throw StateError('Aset $assetName tidak ditemukan.');
    }
    final file = File(destPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsBytes(bytes, flush: true);
    return bytes.length;
  }
}

Map<String, Object?> _manifestJson({
  required String version,
  required List<int> sqliteBytes,
  required List<int> pmtilesBytes,
}) {
  return <String, Object?>{
    'schema_version': 1,
    'dataset_version': version,
    'built_at_utc': '2026-12-29T00:00:00Z',
    'sqlite': <String, Object?>{
      'filename': sqliteFilename,
      'size_bytes': sqliteBytes.length,
      'sha256': sha256.convert(sqliteBytes).toString(),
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
  };
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('transum_bootstrap_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('toPmtilesUri memformat path absolut Android menjadi 3 slash', () {
    expect(
      toPmtilesUri('/data/user/0/com.personal.transummap/files/jabodetabek.pmtiles'),
      'pmtiles://file:///data/user/0/com.personal.transummap/files/jabodetabek.pmtiles',
    );
    expect(
      toPmtilesUri('pmtiles://file:///data/files/jabodetabek.pmtiles'),
      'pmtiles://file:///data/files/jabodetabek.pmtiles',
    );
  });

  test('bootstrap menyalin sekali, idempoten, dan tidak menimpa OTA dengan bundled-v1', () async {
    final sqliteBytes = utf8.encode('SQLITE_MOCK_VALID_CONTENT');
    final pmtilesBytes = utf8.encode('PMTiles\x03mock-archive');
    final manifestBytes = utf8.encode(
      jsonEncode(
        _manifestJson(
          version: '2026.12.29',
          sqliteBytes: sqliteBytes,
          pmtilesBytes: pmtilesBytes,
        ),
      ),
    );

    final platform = _MemoryAssetPlatform(<String, List<int>>{
      sqliteFilename: sqliteBytes,
      pmtilesFilename: pmtilesBytes,
      bundledManifestFilename: manifestBytes,
    });
    final fs = IoBootstrapFileSystem(directoryOverride: tempDir.path);

    final first = await bootstrapOfflineAssets(
      platform: platform,
      fs: fs,
      verifySqliteIntegrity: (String path) async => true,
    );
    expect(first.copiedSqlite, isTrue);
    expect(first.copiedPmtiles, isTrue);
    expect(first.datasetVersion, '2026.12.29');
    expect(first.pmtilesUri, startsWith('pmtiles://file://'));
    expect(platform.copyCallCount, 3);

    // Pembukaan kedua tidak menyalin ulang.
    final second = await bootstrapOfflineAssets(
      platform: platform,
      fs: fs,
      verifySqliteIntegrity: (String path) async => true,
    );
    expect(second.copiedSqlite, isFalse);
    expect(second.copiedPmtiles, isFalse);
    expect(platform.copyCallCount, 3);

    // Versi fallback bundled-v1 tidak boleh menimpa dataset tanggal OTA.
    final fallbackCheck = await bootstrapOfflineAssets(
      platform: _MemoryAssetPlatform(<String, List<int>>{
        sqliteFilename: sqliteBytes,
        pmtilesFilename: pmtilesBytes,
      }),
      fs: fs,
      assetVersion: defaultFallbackAssetVersion,
      verifySqliteIntegrity: (String path) async => true,
    );
    expect(fallbackCheck.copiedSqlite, isFalse);
    expect(fallbackCheck.datasetVersion, '2026.12.29');
    expect(isDatasetVersionNewer('2026.12.29', 'bundled-v1'), isTrue);
    expect(isDatasetVersionNewer('bundled-v1', '2026.12.29'), isFalse);
  });

  test('kegagalan parsial membersihkan file sementara dan sidecar tanpa menulis marker', () async {
    final sqliteBytes = utf8.encode('SQLITE_MOCK');
    final platform = _MemoryAssetPlatform(<String, List<int>>{
      sqliteFilename: sqliteBytes,
    });
    final fs = IoBootstrapFileSystem(directoryOverride: tempDir.path);

    await expectLater(
      bootstrapOfflineAssets(
        platform: platform,
        fs: fs,
        assetVersion: '2026.12.29',
        verifySqliteIntegrity: (String tmpPath) async {
          await File('$tmpPath-wal').writeAsString('wal');
          await File('$tmpPath-shm').writeAsString('shm');
          return true;
        },
      ),
      throwsA(isA<StateError>()),
    );

    final sqlitePath = p.join(tempDir.path, sqliteFilename);
    expect(await File('$sqlitePath.bootstrap.tmp').exists(), isFalse);
    expect(await File('$sqlitePath.bootstrap.tmp-wal').exists(), isFalse);
    expect(await File('$sqlitePath.bootstrap.tmp-shm').exists(), isFalse);
    expect(await readBootstrapMarker(fs: fs, storageDirPath: tempDir.path), isNull);
  });
}
