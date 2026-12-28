import { createHash } from 'node:crypto';
import {
  copyFile,
  mkdtemp,
  open,
  readFile,
  rename,
  rm,
  stat,
  writeFile,
} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  BOOTSTRAP_MARKER_FILENAME,
  PMTILES_FILENAME,
  SQLITE_FILENAME,
  bootstrapOfflineAssets,
  readBootstrapMarker,
  stripFileScheme,
  toPmtilesUri,
  type BootstrapFileSystem,
} from '../../src/data/asset-bootstrap';
import {
  applyPmtilesUpdate,
  applySqliteUpdate,
  buildGitHubReleaseAssetUrl,
  checkForDatasetUpdate,
  parseAndValidateManifest,
  type UpdaterFileSystem,
} from '../../src/data/dataset-updater';
import type { BootstrapProgress, DatasetManifest } from '../../src/types/transit';

const tempDirs: string[] = [];

async function makeTempDir(): Promise<string> {
  const dir = await mkdtemp(path.join(os.tmpdir(), 'transum-updater-test-'));
  tempDirs.push(dir);
  return dir;
}

afterEach(async () => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) {
      await rm(dir, { recursive: true, force: true });
    }
  }
});

function createValidSqliteFile(filePath: string, datasetVersion: string): void {
  const db = new DatabaseSync(filePath);
  db.exec(`
    CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
    INSERT INTO meta (key, value) VALUES ('schema_version', '1');
    INSERT INTO meta (key, value) VALUES ('dataset_version', '${datasetVersion}');
  `);
  db.close();
}

function readDatasetVersionFromSqlite(filePath: string): string | null {
  const db = new DatabaseSync(filePath, { readOnly: true });
  try {
    const row = db
      .prepare("SELECT value FROM meta WHERE key = 'dataset_version'")
      .get() as { value?: string } | undefined;
    return row?.value ?? null;
  } finally {
    db.close();
  }
}

async function verifyNodeSqliteIntegrity(uri: string): Promise<boolean> {
  const fsPath = stripFileScheme(uri);
  let db: DatabaseSync | null = null;
  try {
    db = new DatabaseSync(fsPath, { readOnly: true });
    const rows = db.prepare('PRAGMA integrity_check').all() as Array<{
      integrity_check?: string;
    }>;
    if (rows.length !== 1 || rows[0]?.integrity_check !== 'ok') {
      return false;
    }
    const meta = db
      .prepare("SELECT value FROM meta WHERE key = 'schema_version'")
      .get() as { value?: string } | undefined;
    return typeof meta?.value === 'string' && meta.value.length > 0;
  } catch {
    return false;
  } finally {
    db?.close();
  }
}

async function sha256OfFile(filePath: string): Promise<string> {
  const buf = await readFile(filePath);
  return createHash('sha256').update(buf).digest('hex');
}

function createNodeFileSystem(
  documentDir: string,
  bundleDir: string,
  downloadMap?: ReadonlyMap<string, string | Error>,
): UpdaterFileSystem {
  const toFsPath = (uri: string): string => {
    if (uri.startsWith('asset:///')) {
      return path.join(bundleDir, uri.slice('asset:///'.length));
    }
    return stripFileScheme(uri);
  };

  return {
    getDocumentDirUri(): string {
      return `file://${documentDir.replace(/\\/g, '/')}`;
    },
    getBundleAssetUri(filename: string): string {
      return `asset:///${filename.replace(/^\/+/, '')}`;
    },
    async exists(uri: string): Promise<boolean> {
      try {
        await stat(toFsPath(uri));
        return true;
      } catch {
        return false;
      }
    },
    async getSize(uri: string): Promise<number> {
      try {
        const info = await stat(toFsPath(uri));
        return info.size;
      } catch {
        return 0;
      }
    },
    async readText(uri: string): Promise<string> {
      return readFile(toFsPath(uri), 'utf8');
    },
    async writeText(uri: string, content: string): Promise<void> {
      await writeFile(toFsPath(uri), content, 'utf8');
    },
    async copyFile(sourceUri: string, destUri: string): Promise<void> {
      await copyFile(toFsPath(sourceUri), toFsPath(destUri));
    },
    async moveFile(sourceUri: string, destUri: string): Promise<void> {
      await rename(toFsPath(sourceUri), toFsPath(destUri));
    },
    async deleteIfExists(uri: string): Promise<void> {
      await rm(toFsPath(uri), { force: true });
    },
    async downloadFile(url: string, destUri: string, options): Promise<void> {
      const source = downloadMap?.get(url);
      if (source instanceof Error) {
        throw source;
      }
      if (!source) {
        throw new Error(`URL uji tidak ditemukan: ${url}`);
      }
      const data = await readFile(source);
      await writeFile(toFsPath(destUri), data);
      options?.onProgress?.({
        bytesWritten: data.byteLength,
        totalBytes: data.byteLength,
        ratio: 1,
      });
    },
    async sha256File(uri: string): Promise<string> {
      return sha256OfFile(toFsPath(uri));
    },
    async readHeaderBytes(uri: string, byteLength: number): Promise<Uint8Array> {
      const fh = await open(toFsPath(uri), 'r');
      try {
        const buffer = Buffer.alloc(byteLength);
        const { bytesRead } = await fh.read(buffer, 0, byteLength, 0);
        return new Uint8Array(buffer.subarray(0, bytesRead));
      } finally {
        await fh.close();
      }
    },
  };
}

function buildManifest(params: {
  version: string;
  sqliteSize: number;
  sqliteSha256: string;
  pmtilesSize: number;
  pmtilesSha256: string;
  protomapsBuild?: string;
}): DatasetManifest {
  return {
    schema_version: 1,
    dataset_version: params.version,
    built_at_utc: '2026-12-28T08:00:00Z',
    sqlite: {
      filename: SQLITE_FILENAME,
      size_bytes: params.sqliteSize,
      sha256: params.sqliteSha256,
      counts_by_mode: {
        tj_brt: { routes: 31, boarding_stops: 536 },
        tj_non_brt: { routes: 112, boarding_stops: 2616 },
        mikrotrans: { routes: 98, boarding_stops: 4723 },
        krl: { routes: 6, boarding_stops: 84 },
        mrt: { routes: 1, boarding_stops: 13 },
        lrt_jkt: { routes: 1, boarding_stops: 11 },
        lrt_jbk: { routes: 2, boarding_stops: 18 },
      },
    },
    pmtiles: {
      filename: PMTILES_FILENAME,
      size_bytes: params.pmtilesSize,
      sha256: params.pmtilesSha256,
      bbox: [106.2, -6.66, 107.23, -5.98],
      maxzoom: 14,
      protomaps_build: params.protomapsBuild ?? '20261227.pmtiles',
    },
    sources: [
      {
        feed: 'tj',
        version: '2026-11-20',
        url: 'https://gtfs.transjakarta.co.id/files/file_gtfs.zip',
        used_fallback: false,
      },
    ],
    attributions: [
      'Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.',
      'Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0.',
    ],
  };
}

describe('asset-bootstrap first-launch offline & idempotensi', () => {
  it('menyalin aset sekali saja, memformat pmtiles://file://, dan tidak menyalin ulang saat dibuka kembali', async () => {
    const docDir = await makeTempDir();
    const bundleDir = await makeTempDir();

    const bundledSqlite = path.join(bundleDir, SQLITE_FILENAME);
    const bundledPmtiles = path.join(bundleDir, PMTILES_FILENAME);
    createValidSqliteFile(bundledSqlite, '2026.12.28');
    await writeFile(bundledPmtiles, Buffer.from('PMTiles\x03mock-vector-archive'));

    const sqliteInfo = await stat(bundledSqlite);
    const pmtilesInfo = await stat(bundledPmtiles);
    const manifest = buildManifest({
      version: '2026.12.28',
      sqliteSize: sqliteInfo.size,
      sqliteSha256: await sha256OfFile(bundledSqlite),
      pmtilesSize: pmtilesInfo.size,
      pmtilesSha256: await sha256OfFile(bundledPmtiles),
    });
    await writeFile(path.join(bundleDir, 'manifest.json'), JSON.stringify(manifest));

    const fs = createNodeFileSystem(docDir, bundleDir);
    const events: BootstrapProgress[] = [];

    const first = await bootstrapOfflineAssets({
      fs,
      verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      onProgress: (ev) => events.push(ev),
    });

    expect(first.copied).toBe(true);
    expect(first.assetVersion).toBe('2026.12.28');
    expect(first.pmtilesUri.startsWith('pmtiles://file://')).toBe(true);
    expect(events.map((e) => e.stage)).toContain('copying_sqlite');
    expect(events.map((e) => e.stage)).toContain('copying_pmtiles');
    expect(events[events.length - 1]?.stage).toBe('ready');

    // Pembukaan kedua: tidak menyalin ulang sama sekali!
    const copySpy = vi.spyOn(fs, 'copyFile');
    const second = await bootstrapOfflineAssets({
      fs,
      verifySqliteIntegrity: verifyNodeSqliteIntegrity,
    });

    expect(second.copied).toBe(false);
    expect(copySpy).not.toHaveBeenCalled();

    const marker = await readBootstrapMarker({ fs });
    expect(marker?.assetVersion).toBe('2026.12.28');
    expect(toPmtilesUri('/data/user/0/com.personal.transummap/files/jabodetabek.pmtiles')).toBe(
      'pmtiles://file:///data/user/0/com.personal.transummap/files/jabodetabek.pmtiles',
    );
  });

  it('aman terhadap kegagalan parsial tanpa menulis marker atau meninggalkan file sementara', async () => {
    const docDir = await makeTempDir();
    const bundleDir = await makeTempDir();

    const bundledSqlite = path.join(bundleDir, SQLITE_FILENAME);
    createValidSqliteFile(bundledSqlite, '2026.12.28');
    // Sengaja TIDAK menaruh jabodetabek.pmtiles agar gagal di tahap kedua.

    const baseFs = createNodeFileSystem(docDir, bundleDir);
    const fs: BootstrapFileSystem = baseFs;

    await expect(
      bootstrapOfflineAssets({
        fs,
        assetVersion: '2026.12.28',
        verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      }),
    ).rejects.toThrow(/jabodetabek\.pmtiles/i);

    // Marker tidak boleh ditulis dan .tmp harus bersih.
    expect(await baseFs.exists(path.join(docDir, BOOTSTRAP_MARKER_FILENAME))).toBe(false);
    expect(
      await baseFs.exists(path.join(docDir, `${SQLITE_FILENAME}.bootstrap.tmp`)),
    ).toBe(false);
    expect(
      await baseFs.exists(path.join(docDir, `${PMTILES_FILENAME}.bootstrap.tmp`)),
    ).toBe(false);
  });
});

describe('dataset-updater: SHA-256, PRAGMA integrity_check, dan atomic file swap', () => {
  it('memvalidasi manifest.json dan menolak nama file path traversal', () => {
    const url = buildGitHubReleaseAssetUrl('user/transum-map', 'data-latest', 'manifest.json');
    expect(url).toBe('https://github.com/user/transum-map/releases/download/data-latest/manifest.json');

    expect(() =>
      parseAndValidateManifest({
        schema_version: 1,
        dataset_version: '2026.12.29',
        built_at_utc: '2026-12-29T00:00:00Z',
        sqlite: {
          filename: '../evil.sqlite',
          size_bytes: 100,
          sha256: 'a'.repeat(64),
          counts_by_mode: {},
        },
        pmtiles: {
          filename: 'jabodetabek.pmtiles',
          size_bytes: 100,
          sha256: 'b'.repeat(64),
          bbox: [106.2, -6.66, 107.23, -5.98],
          maxzoom: 14,
          protomaps_build: '20261227.pmtiles',
        },
        sources: [],
        attributions: [],
      }),
    ).toThrow(/tidak aman/i);

    expect(() =>
      parseAndValidateManifest({
        schema_version: 2,
        dataset_version: '2027.01.01',
        built_at_utc: '2027-01-01T00:00:00Z',
        sqlite: {
          filename: SQLITE_FILENAME,
          size_bytes: 100,
          sha256: 'a'.repeat(64),
          counts_by_mode: {},
        },
        pmtiles: {
          filename: PMTILES_FILENAME,
          size_bytes: 100,
          sha256: 'b'.repeat(64),
          bbox: [106.2, -6.66, 107.23, -5.98],
          maxzoom: 14,
          protomaps_build: '20270101.pmtiles',
        },
        sources: [],
        attributions: [],
      }),
    ).toThrow(/Perbarui APK/i);
  });

  it('checkForDatasetUpdate mendeteksi pembaruan sqlite dan pmtiles secara terpisah', async () => {
    const manifest = buildManifest({
      version: '2026.12.29',
      sqliteSize: 1024,
      sqliteSha256: '1'.repeat(64),
      pmtilesSize: 2048,
      pmtilesSha256: '2'.repeat(64),
      protomapsBuild: '20261228.pmtiles',
    });

    const mockFetch = vi.fn<typeof fetch>().mockResolvedValue(
      new Response(JSON.stringify(manifest), { status: 200 }),
    );

    const check = await checkForDatasetUpdate({
      source: { repo: 'user/transum-map', tag: 'data-latest' },
      currentVersion: '2026.12.28',
      currentSqliteSha256: '9'.repeat(64),
      currentPmtilesSha256: '2'.repeat(64), // PMTiles sama persis!
      fetchImpl: mockFetch,
    });

    expect(check.hasUpdate).toBe(true);
    expect(check.sqliteNeedsUpdate).toBe(true);
    expect(check.pmtilesNeedsUpdate).toBe(false);
    expect(check.latestVersion).toBe('2026.12.29');

    // Jika kedua SHA-256 identik walau dataset_version berbeda, hasUpdate harus false.
    const sameChecksumCheck = await checkForDatasetUpdate({
      source: { repo: 'user/transum-map', tag: 'data-latest' },
      currentVersion: '2026.12.28',
      currentSqliteSha256: '1'.repeat(64),
      currentPmtilesSha256: '2'.repeat(64),
      fetchImpl: vi.fn<typeof fetch>().mockResolvedValue(
        new Response(JSON.stringify(manifest), { status: 200 }),
      ),
    });
    expect(sameChecksumCheck.sqliteNeedsUpdate).toBe(false);
    expect(sameChecksumCheck.pmtilesNeedsUpdate).toBe(false);
    expect(sameChecksumCheck.hasUpdate).toBe(false);
  });

  it('applySqliteUpdate gagal checksum SHA-256 TIDAK merusak DB lama dan membersihkan file sementara', async () => {
    const docDir = await makeTempDir();
    const remoteDir = await makeTempDir();

    const activePath = path.join(docDir, SQLITE_FILENAME);
    const activeUri = `file://${activePath.replace(/\\/g, '/')}`;
    createValidSqliteFile(activePath, '2026.12.28');

    const newRemotePath = path.join(remoteDir, SQLITE_FILENAME);
    createValidSqliteFile(newRemotePath, '2026.12.29');
    const newInfo = await stat(newRemotePath);

    // SHA-256 di manifest sengaja tidak cocok dengan file yang diunduh!
    const badManifest = buildManifest({
      version: '2026.12.29',
      sqliteSize: newInfo.size,
      sqliteSha256: 'f'.repeat(64),
      pmtilesSize: 100,
      pmtilesSha256: 'a'.repeat(64),
    });

    const downloadUrl = buildGitHubReleaseAssetUrl(
      'user/transum-map',
      'data-latest',
      SQLITE_FILENAME,
    );
    const fs = createNodeFileSystem(
      docDir,
      remoteDir,
      new Map([[downloadUrl, newRemotePath]]),
    );

    const onBeforeSwap = vi.fn();

    await expect(
      applySqliteUpdate({
        source: { repo: 'user/transum-map', tag: 'data-latest' },
        manifest: badManifest,
        activeSqliteUri: activeUri,
        fs,
        onBeforeSwap,
        verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      }),
    ).rejects.toThrow(/SHA-256/i);

    // DB lama harus tetap utuh pada versi lama dan onBeforeSwap tidak pernah dipanggil.
    expect(onBeforeSwap).not.toHaveBeenCalled();
    expect(readDatasetVersionFromSqlite(activePath)).toBe('2026.12.28');
    expect(await fs.exists(`${activeUri}.download.tmp`)).toBe(false);
  });

  it('applySqliteUpdate gagal PRAGMA integrity_check atau gagal jaringan TIDAK merusak DB lama', async () => {
    const docDir = await makeTempDir();
    const remoteDir = await makeTempDir();

    const activePath = path.join(docDir, SQLITE_FILENAME);
    const activeUri = `file://${activePath.replace(/\\/g, '/')}`;
    createValidSqliteFile(activePath, '2026.12.28');

    // File korup non-SQLite, walau SHA-256 di manifest cocok dengan file korup tersebut.
    const corruptRemotePath = path.join(remoteDir, SQLITE_FILENAME);
    await writeFile(corruptRemotePath, Buffer.from('BUKAN_SQLITE_KORUP_1234567890'));
    const corruptInfo = await stat(corruptRemotePath);
    const corruptSha = await sha256OfFile(corruptRemotePath);

    const manifest = buildManifest({
      version: '2026.12.29',
      sqliteSize: corruptInfo.size,
      sqliteSha256: corruptSha,
      pmtilesSize: 100,
      pmtilesSha256: 'a'.repeat(64),
    });

    const downloadUrl = buildGitHubReleaseAssetUrl(
      'user/transum-map',
      'data-latest',
      SQLITE_FILENAME,
    );
    const fsCorrupt = createNodeFileSystem(
      docDir,
      remoteDir,
      new Map([[downloadUrl, corruptRemotePath]]),
    );

    await expect(
      applySqliteUpdate({
        source: { repo: 'user/transum-map', tag: 'data-latest' },
        manifest,
        activeSqliteUri: activeUri,
        fs: fsCorrupt,
        verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      }),
    ).rejects.toThrow(/integrity_check/i);

    expect(readDatasetVersionFromSqlite(activePath)).toBe('2026.12.28');

    // Simulasi koneksi terputus saat mengunduh.
    const fsNetErr = createNodeFileSystem(
      docDir,
      remoteDir,
      new Map([[downloadUrl, new Error('Koneksi terputus')]]),
    );
    await expect(
      applySqliteUpdate({
        source: { repo: 'user/transum-map', tag: 'data-latest' },
        manifest,
        activeSqliteUri: activeUri,
        fs: fsNetErr,
        verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      }),
    ).rejects.toThrow(/Koneksi terputus/i);

    expect(readDatasetVersionFromSqlite(activePath)).toBe('2026.12.28');
  });

  it('applySqliteUpdate dan applyPmtilesUpdate sukses melakukan atomic swap terpisah ketika valid', async () => {
    const docDir = await makeTempDir();
    const remoteDir = await makeTempDir();

    const activeSqlite = path.join(docDir, SQLITE_FILENAME);
    const activeSqliteUri = `file://${activeSqlite.replace(/\\/g, '/')}`;
    createValidSqliteFile(activeSqlite, '2026.12.28');

    const activePmtiles = path.join(docDir, PMTILES_FILENAME);
    const activePmtilesUri = `file://${activePmtiles.replace(/\\/g, '/')}`;
    await writeFile(activePmtiles, Buffer.from('PMTiles\x03old-basemap'));

    const remoteSqlite = path.join(remoteDir, SQLITE_FILENAME);
    createValidSqliteFile(remoteSqlite, '2026.12.29');
    const remoteSqliteInfo = await stat(remoteSqlite);
    const remoteSqliteSha = await sha256OfFile(remoteSqlite);

    const remotePmtiles = path.join(remoteDir, PMTILES_FILENAME);
    await writeFile(remotePmtiles, Buffer.from('PMTiles\x03new-basemap-v2'));
    const remotePmtilesInfo = await stat(remotePmtiles);
    const remotePmtilesSha = await sha256OfFile(remotePmtiles);

    const manifest = buildManifest({
      version: '2026.12.29',
      sqliteSize: remoteSqliteInfo.size,
      sqliteSha256: remoteSqliteSha,
      pmtilesSize: remotePmtilesInfo.size,
      pmtilesSha256: remotePmtilesSha,
      protomapsBuild: '20261229.pmtiles',
    });

    const sqliteUrl = buildGitHubReleaseAssetUrl('user/transum-map', 'data-latest', SQLITE_FILENAME);
    const pmtilesUrl = buildGitHubReleaseAssetUrl('user/transum-map', 'data-latest', PMTILES_FILENAME);

    const fs = createNodeFileSystem(
      docDir,
      remoteDir,
      new Map([
        [sqliteUrl, remoteSqlite],
        [pmtilesUrl, remotePmtiles],
      ]),
    );

    const events: string[] = [];
    const sqliteResult = await applySqliteUpdate({
      source: { repo: 'user/transum-map', tag: 'data-latest' },
      manifest,
      activeSqliteUri,
      fs,
      verifySqliteIntegrity: verifyNodeSqliteIntegrity,
      onBeforeSwap: async () => {
        events.push('before-sqlite');
      },
      onAfterSwap: async () => {
        events.push('after-sqlite');
      },
    });

    expect(sqliteResult.datasetVersion).toBe('2026.12.29');
    expect(events).toEqual(['before-sqlite', 'after-sqlite']);
    expect(readDatasetVersionFromSqlite(activeSqlite)).toBe('2026.12.29');
    // Peta PMTiles lama belum disentuh oleh update SQLite.
    expect((await readFile(activePmtiles)).toString()).toBe('PMTiles\x03old-basemap');

    // Update PMTiles dijalankan secara terpisah.
    const pmtilesResult = await applyPmtilesUpdate({
      source: { repo: 'user/transum-map', tag: 'data-latest' },
      manifest,
      activePmtilesUri,
      fs,
    });

    expect(pmtilesResult.target).toBe('pmtiles');
    expect((await readFile(activePmtiles)).toString()).toBe('PMTiles\x03new-basemap-v2');

    // Pastikan bootstrap berikutnya tidak menimpa data OTA 2026.12.29 dengan aset APK lama 2026.12.28.
    const checkBootstrap = await bootstrapOfflineAssets({
      fs,
      assetVersion: '2026.12.28',
      verifySqliteIntegrity: verifyNodeSqliteIntegrity,
    });
    expect(checkBootstrap.copied).toBe(false);
    expect(checkBootstrap.assetVersion).toBe('2026.12.29');

    // Pastikan fallback 'bundled-v1' (ketika manifest.json bundel tidak ada) juga tidak menimpa data OTA 2026.12.29.
    const checkFallbackBootstrap = await bootstrapOfflineAssets({
      fs,
      verifySqliteIntegrity: verifyNodeSqliteIntegrity,
    });
    expect(checkFallbackBootstrap.copied).toBe(false);
    expect(checkFallbackBootstrap.assetVersion).toBe('2026.12.29');
  });

  it('melakukan backup sebelum swap dan rollback DB aktif lama jika pemindahan file baru gagal, serta membersihkan sidecar tmp', async () => {
    const docDir = await makeTempDir();
    const remoteDir = await makeTempDir();

    const activeSqlite = path.join(docDir, SQLITE_FILENAME);
    const activeSqliteUri = `file://${activeSqlite.replace(/\\/g, '/')}`;
    createValidSqliteFile(activeSqlite, '2026.12.28');

    const remoteSqlite = path.join(remoteDir, SQLITE_FILENAME);
    createValidSqliteFile(remoteSqlite, '2026.12.29');
    const remoteInfo = await stat(remoteSqlite);
    const remoteSha = await sha256OfFile(remoteSqlite);

    const manifest = buildManifest({
      version: '2026.12.29',
      sqliteSize: remoteInfo.size,
      sqliteSha256: remoteSha,
      pmtilesSize: 100,
      pmtilesSha256: 'a'.repeat(64),
    });

    const sqliteUrl = buildGitHubReleaseAssetUrl('user/transum-map', 'data-latest', SQLITE_FILENAME);
    const baseFs = createNodeFileSystem(
      docDir,
      remoteDir,
      new Map([[sqliteUrl, remoteSqlite]]),
    );

    const moveCalls: Array<[string, string]> = [];
    const flakyFs: UpdaterFileSystem = {
      ...baseFs,
      async moveFile(sourceUri: string, destUri: string): Promise<void> {
        moveCalls.push([sourceUri, destUri]);
        // Gagal tepat saat memindahkan .download.tmp ke file aktif (setelah backup dibuat).
        if (sourceUri.endsWith('.download.tmp') && destUri === activeSqliteUri) {
          throw new Error('Simulasi kegagalan I/O saat swap');
        }
        await baseFs.moveFile(sourceUri, destUri);
      },
    };

    const verifyWithSidecar = async (tmpUri: string): Promise<boolean> => {
      // Simulasikan SQLite meninggalkan file sidecar -wal/-shm saat verifikasi.
      await flakyFs.writeText(`${tmpUri}-wal`, 'dummy-wal');
      await flakyFs.writeText(`${tmpUri}-shm`, 'dummy-shm');
      return verifyNodeSqliteIntegrity(tmpUri);
    };

    await expect(
      applySqliteUpdate({
        source: { repo: 'user/transum-map', tag: 'data-latest' },
        manifest,
        activeSqliteUri,
        fs: flakyFs,
        verifySqliteIntegrity: verifyWithSidecar,
      }),
    ).rejects.toThrow(/Simulasi kegagalan I\/O/i);

    // Langkah pertama wajib backup active -> .rollback.bak, lalu rollback .rollback.bak -> active.
    expect(moveCalls[0]?.[0]).toBe(activeSqliteUri);
    expect(moveCalls[0]?.[1]).toBe(`${activeSqliteUri}.rollback.bak`);
    expect(readDatasetVersionFromSqlite(activeSqlite)).toBe('2026.12.28');
    // Semua file sementara dan sidecar harus bersih.
    expect(await baseFs.exists(`${activeSqliteUri}.download.tmp`)).toBe(false);
    expect(await baseFs.exists(`${activeSqliteUri}.download.tmp-wal`)).toBe(false);
    expect(await baseFs.exists(`${activeSqliteUri}.download.tmp-shm`)).toBe(false);
  });
});
