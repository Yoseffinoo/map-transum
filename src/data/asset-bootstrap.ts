import type { BootstrapProgress, DatasetManifest } from '../types/transit';

export const SQLITE_FILENAME = 'transit.sqlite';
export const PMTILES_FILENAME = 'jabodetabek.pmtiles';
export const BUNDLED_MANIFEST_FILENAME = 'manifest.json';
export const BOOTSTRAP_MARKER_FILENAME = '.asset-bootstrap-version.json';

export interface BootstrapMarker {
  readonly assetVersion: string;
  readonly installedDatasetVersion: string;
  readonly sqliteSize: number;
  readonly pmtilesSize: number;
  readonly pmtilesVersion: string | null;
  readonly sqliteSha256: string | null;
  readonly pmtilesSha256: string | null;
  readonly bootstrappedAtMs: number;
}

export interface BootstrapResult {
  readonly sqlitePath: string;
  readonly sqliteUri: string;
  readonly sqliteDirectory: string;
  readonly sqliteFilename: string;
  readonly pmtilesPath: string;
  readonly pmtilesUri: string;
  readonly assetVersion: string;
  readonly copied: boolean;
}

export interface BootstrapFileSystem {
  getDocumentDirUri(): string;
  getBundleAssetUri(filename: string): string;
  exists(uri: string): Promise<boolean>;
  getSize(uri: string): Promise<number>;
  readText(uri: string): Promise<string>;
  writeText(uri: string, content: string): Promise<void>;
  copyFile(sourceUri: string, destUri: string): Promise<void>;
  moveFile(sourceUri: string, destUri: string): Promise<void>;
  deleteIfExists(uri: string): Promise<void>;
}

export interface BootstrapOptions {
  readonly assetVersion?: string;
  readonly onProgress?: (progress: BootstrapProgress) => void;
  readonly fs?: BootstrapFileSystem;
  readonly verifySqliteIntegrity?: (sqliteUri: string) => Promise<boolean>;
}

// Menghapus skema file:// agar cocok untuk argumen direktori expo-sqlite.
export function stripFileScheme(uriOrPath: string): string {
  if (uriOrPath.startsWith('file://')) {
    return decodeURIComponent(uriOrPath.slice('file://'.length));
  }
  return uriOrPath;
}

// Memastikan URI PMTiles berformat pmtiles://file:///... sesuai kontrak MapLibre Native Android 13.6.1.
export function toPmtilesUri(localFileUriOrPath: string): string {
  const trimmed = localFileUriOrPath.trim();
  if (trimmed.startsWith('pmtiles://file://')) {
    return trimmed;
  }
  if (trimmed.startsWith('pmtiles://')) {
    const rest = trimmed.slice('pmtiles://'.length);
    return toPmtilesUri(rest);
  }
  if (trimmed.startsWith('file://')) {
    return `pmtiles://${trimmed}`;
  }
  const normalized = trimmed.replace(/\\/g, '/');
  if (normalized.startsWith('/')) {
    return `pmtiles://file://${normalized}`;
  }
  return `pmtiles://file:///${normalized}`;
}

export function joinUri(baseUri: string, filename: string): string {
  const cleanBase = baseUri.replace(/\/+$/, '');
  const cleanName = filename.replace(/^\/+/, '');
  return `${cleanBase}/${cleanName}`;
}

async function createExpoBootstrapFileSystem(): Promise<BootstrapFileSystem> {
  const fsMod = await import('expo-file-system');
  const { File, Paths } = fsMod;

  return {
    getDocumentDirUri(): string {
      return Paths.document.uri;
    },
    getBundleAssetUri(filename: string): string {
      const cleanName = filename.replace(/^\/+/, '');
      const bundleUri = Paths.bundle.uri;
      // Pada Android, Paths.bundle.uri adalah "asset://"; AssetFile.kt membaca uri.path setelah "asset:///".
      if (bundleUri === 'asset://' || bundleUri === 'asset:///') {
        return `asset:///${cleanName}`;
      }
      return joinUri(bundleUri, cleanName);
    },
    async exists(uri: string): Promise<boolean> {
      const file = new File(uri);
      return file.exists;
    },
    async getSize(uri: string): Promise<number> {
      const file = new File(uri);
      return file.exists ? file.size : 0;
    },
    async readText(uri: string): Promise<string> {
      const file = new File(uri);
      return file.text();
    },
    async writeText(uri: string, content: string): Promise<void> {
      const file = new File(uri);
      await file.write(content);
    },
    async copyFile(sourceUri: string, destUri: string): Promise<void> {
      const source = new File(sourceUri);
      const dest = new File(destUri);
      await source.copy(dest, { overwrite: true });
    },
    async moveFile(sourceUri: string, destUri: string): Promise<void> {
      const source = new File(sourceUri);
      const dest = new File(destUri);
      await source.move(dest, { overwrite: true });
    },
    async deleteIfExists(uri: string): Promise<void> {
      const file = new File(uri);
      if (file.exists) {
        file.delete();
      }
    },
  };
}

export async function verifyExpoSqliteFileIntegrity(sqliteUri: string): Promise<boolean> {
  const SQLite = await import('expo-sqlite');
  const fsPath = stripFileScheme(sqliteUri);
  const slashIdx = fsPath.lastIndexOf('/');
  const directory = slashIdx > 0 ? fsPath.slice(0, slashIdx) : undefined;
  const dbName = slashIdx > 0 ? fsPath.slice(slashIdx + 1) : fsPath;

  const db = await SQLite.openDatabaseAsync(
    dbName,
    { useNewConnection: true },
    directory,
  );
  try {
    const rows = await db.getAllAsync<{ readonly integrity_check?: string }>(
      'PRAGMA integrity_check',
    );
    if (rows.length !== 1) {
      return false;
    }
    const status = rows[0]?.integrity_check;
    if (typeof status !== 'string' || status.toLowerCase() !== 'ok') {
      return false;
    }
    const metaRow = await db.getFirstAsync<{ readonly value?: string }>(
      "SELECT value FROM meta WHERE key = 'schema_version'",
    );
    return typeof metaRow?.value === 'string' && metaRow.value.length > 0;
  } catch {
    return false;
  } finally {
    await db.closeAsync();
  }
}

function parseMarker(raw: string): BootstrapMarker | null {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object') {
      return null;
    }
    const rec = parsed as Record<string, unknown>;
    if (
      typeof rec.assetVersion !== 'string' ||
      typeof rec.installedDatasetVersion !== 'string' ||
      typeof rec.sqliteSize !== 'number' ||
      typeof rec.pmtilesSize !== 'number'
    ) {
      return null;
    }
    return {
      assetVersion: rec.assetVersion,
      installedDatasetVersion: rec.installedDatasetVersion,
      sqliteSize: rec.sqliteSize,
      pmtilesSize: rec.pmtilesSize,
      pmtilesVersion: typeof rec.pmtilesVersion === 'string' ? rec.pmtilesVersion : null,
      sqliteSha256: typeof rec.sqliteSha256 === 'string' ? rec.sqliteSha256 : null,
      pmtilesSha256: typeof rec.pmtilesSha256 === 'string' ? rec.pmtilesSha256 : null,
      bootstrappedAtMs:
        typeof rec.bootstrappedAtMs === 'number' ? rec.bootstrappedAtMs : 0,
    };
  } catch {
    return null;
  }
}

function parseBundledManifest(raw: string): Partial<DatasetManifest> | null {
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object') {
      return null;
    }
    return parsed as Partial<DatasetManifest>;
  } catch {
    return null;
  }
}

export const DEFAULT_FALLBACK_ASSET_VERSION = 'bundled-v1';
const DATE_VERSION_PATTERN = /^\d{4}\.\d{2}\.\d{2}(?:\.\d+)?$/;

export async function cleanupSqliteSidecarFiles(
  fs: Pick<BootstrapFileSystem, 'deleteIfExists'>,
  sqliteUri: string,
): Promise<void> {
  await Promise.all([
    fs.deleteIfExists(`${sqliteUri}-wal`).catch(() => undefined),
    fs.deleteIfExists(`${sqliteUri}-shm`).catch(() => undefined),
    fs.deleteIfExists(`${sqliteUri}-journal`).catch(() => undefined),
  ]);
}

// Membandingkan versi dataset tanpa membiarkan fallback 'bundled-v1' mengalahkan versi tanggal OTA.
function isVersionNewer(candidate: string, current: string): boolean {
  if (candidate === current) {
    return false;
  }
  const candIsDate = DATE_VERSION_PATTERN.test(candidate);
  const currIsDate = DATE_VERSION_PATTERN.test(current);
  if (candIsDate && !currIsDate) {
    return true;
  }
  if (!candIsDate && currIsDate) {
    return false;
  }
  if (candIsDate && currIsDate) {
    const candParts = candidate.split('.').map((p) => Number.parseInt(p, 10));
    const currParts = current.split('.').map((p) => Number.parseInt(p, 10));
    const maxLen = Math.max(candParts.length, currParts.length);
    for (let i = 0; i < maxLen; i += 1) {
      const a = candParts[i] ?? 0;
      const b = currParts[i] ?? 0;
      if (a !== b) {
        return a > b;
      }
    }
    return false;
  }
  return candidate.localeCompare(current, undefined, { numeric: true }) > 0;
}

export async function readBootstrapMarker(options?: {
  readonly documentDirUri?: string;
  readonly fs?: BootstrapFileSystem;
}): Promise<BootstrapMarker | null> {
  const fs = options?.fs ?? (await createExpoBootstrapFileSystem());
  const dirUri = options?.documentDirUri ?? fs.getDocumentDirUri();
  const markerUri = joinUri(dirUri, BOOTSTRAP_MARKER_FILENAME);
  if (!(await fs.exists(markerUri))) {
    return null;
  }
  try {
    const raw = await fs.readText(markerUri);
    return parseMarker(raw);
  } catch {
    return null;
  }
}

export async function writeBootstrapMarker(
  marker: BootstrapMarker,
  options?: {
    readonly documentDirUri?: string;
    readonly fs?: BootstrapFileSystem;
  },
): Promise<void> {
  const fs = options?.fs ?? (await createExpoBootstrapFileSystem());
  const dirUri = options?.documentDirUri ?? fs.getDocumentDirUri();
  const markerUri = joinUri(dirUri, BOOTSTRAP_MARKER_FILENAME);
  const tmpUri = `${markerUri}.tmp`;
  await fs.deleteIfExists(tmpUri);
  try {
    await fs.writeText(tmpUri, JSON.stringify(marker));
    await fs.moveFile(tmpUri, markerUri);
  } catch (error) {
    await fs.deleteIfExists(tmpUri);
    throw error;
  }
}

// Menyalin transit.sqlite dan jabodetabek.pmtiles dari aset APK ke filesDir sekali per asset_version.
export async function bootstrapOfflineAssets(
  options?: BootstrapOptions,
): Promise<BootstrapResult> {
  const fs = options?.fs ?? (await createExpoBootstrapFileSystem());
  const emit = (
    stage: BootstrapProgress['stage'],
    progress: number,
    message: string,
  ): void => {
    options?.onProgress?.({ stage, progress, message });
  };

  emit('checking', 0.05, 'Memeriksa ketersediaan data peta dan jadwal lokal...');

  const documentDirUri = fs.getDocumentDirUri();
  const sqliteUri = joinUri(documentDirUri, SQLITE_FILENAME);
  const pmtilesUriLocal = joinUri(documentDirUri, PMTILES_FILENAME);
  const sqlitePath = stripFileScheme(sqliteUri);
  const pmtilesPath = stripFileScheme(pmtilesUriLocal);
  const sqliteDirectory = stripFileScheme(documentDirUri).replace(/\/+$/, '');
  const pmtilesUri = toPmtilesUri(pmtilesUriLocal);

  let bundledManifest: Partial<DatasetManifest> | null = null;
  const bundledManifestUri = fs.getBundleAssetUri(BUNDLED_MANIFEST_FILENAME);
  if (await fs.exists(bundledManifestUri)) {
    try {
      bundledManifest = parseBundledManifest(await fs.readText(bundledManifestUri));
    } catch {
      bundledManifest = null;
    }
  }

  const hasManifestOrExplicitVersion =
    Boolean(options?.assetVersion) ||
    (typeof bundledManifest?.dataset_version === 'string' &&
      bundledManifest.dataset_version.length > 0);

  const targetAssetVersion =
    options?.assetVersion ??
    (typeof bundledManifest?.dataset_version === 'string' &&
    bundledManifest.dataset_version.length > 0
      ? bundledManifest.dataset_version
      : DEFAULT_FALLBACK_ASSET_VERSION);

  const existingMarker = await readBootstrapMarker({ documentDirUri, fs });
  const [sqliteExists, pmtilesExists] = await Promise.all([
    fs.exists(sqliteUri),
    fs.exists(pmtilesUriLocal),
  ]);
  const [sqliteSize, pmtilesSize] = await Promise.all([
    sqliteExists ? fs.getSize(sqliteUri) : Promise.resolve(0),
    pmtilesExists ? fs.getSize(pmtilesUriLocal) : Promise.resolve(0),
  ]);

  const filesIntact = sqliteExists && sqliteSize > 0 && pmtilesExists && pmtilesSize > 0;
  const alreadyUpToDate =
    filesIntact &&
    existingMarker !== null &&
    (!hasManifestOrExplicitVersion ||
      existingMarker.assetVersion === targetAssetVersion ||
      isVersionNewer(existingMarker.installedDatasetVersion, targetAssetVersion));

  if (alreadyUpToDate) {
    emit('ready', 1, 'Data offline siap digunakan.');
    return {
      sqlitePath,
      sqliteUri,
      sqliteDirectory,
      sqliteFilename: SQLITE_FILENAME,
      pmtilesPath,
      pmtilesUri,
      assetVersion: existingMarker.installedDatasetVersion,
      copied: false,
    };
  }

  const sqliteSourceUri = fs.getBundleAssetUri(SQLITE_FILENAME);
  const pmtilesSourceUri = fs.getBundleAssetUri(PMTILES_FILENAME);
  const sqliteTmpUri = `${sqliteUri}.bootstrap.tmp`;
  const pmtilesTmpUri = `${pmtilesUriLocal}.bootstrap.tmp`;

  const verifyIntegrity =
    options?.verifySqliteIntegrity ?? verifyExpoSqliteFileIntegrity;

  // Salin ke file sementara terlebih dahulu agar kegagalan parsial tidak meninggalkan file korup.
  try {
    emit('copying_sqlite', 0.15, 'Menyiapkan basis data jadwal 6 moda Jabodetabek...');
    if (!(await fs.exists(sqliteSourceUri))) {
      throw new Error(
        `Aset bundel ${SQLITE_FILENAME} tidak ditemukan di paket aplikasi.`,
      );
    }

    await fs.deleteIfExists(sqliteTmpUri);
    await fs.copyFile(sqliteSourceUri, sqliteTmpUri);

    const copiedSqliteSize = await fs.getSize(sqliteTmpUri);
    const expectedSqliteSize = bundledManifest?.sqlite?.size_bytes;
    if (copiedSqliteSize <= 0) {
      throw new Error('Salinan sementara transit.sqlite kosong.');
    }
    if (
      typeof expectedSqliteSize === 'number' &&
      expectedSqliteSize > 0 &&
      copiedSqliteSize !== expectedSqliteSize
    ) {
      throw new Error(
        `Ukuran transit.sqlite tidak sesuai bundel (${copiedSqliteSize} vs ${expectedSqliteSize} byte).`,
      );
    }

    emit('verifying', 0.4, 'Memverifikasi integritas basis data jadwal...');
    const integrityOk = await verifyIntegrity(sqliteTmpUri);
    await cleanupSqliteSidecarFiles(fs, sqliteTmpUri);
    if (!integrityOk) {
      throw new Error('Verifikasi PRAGMA integrity_check pada aset transit.sqlite gagal.');
    }

    emit('copying_pmtiles', 0.5, 'Menyiapkan peta vektor offline Jabodetabek...');
    if (!(await fs.exists(pmtilesSourceUri))) {
      throw new Error(
        `Aset bundel ${PMTILES_FILENAME} tidak ditemukan di paket aplikasi.`,
      );
    }

    await fs.deleteIfExists(pmtilesTmpUri);
    await fs.copyFile(pmtilesSourceUri, pmtilesTmpUri);

    const copiedPmtilesSize = await fs.getSize(pmtilesTmpUri);
    const expectedPmtilesSize = bundledManifest?.pmtiles?.size_bytes;
    if (copiedPmtilesSize <= 0) {
      throw new Error('Salinan sementara jabodetabek.pmtiles kosong.');
    }
    if (
      typeof expectedPmtilesSize === 'number' &&
      expectedPmtilesSize > 0 &&
      copiedPmtilesSize !== expectedPmtilesSize
    ) {
      throw new Error(
        `Ukuran jabodetabek.pmtiles tidak sesuai bundel (${copiedPmtilesSize} vs ${expectedPmtilesSize} byte).`,
      );
    }

    emit('verifying', 0.9, 'Mengaktifkan data offline lokal...');
    await fs.moveFile(sqliteTmpUri, sqliteUri);
    await fs.moveFile(pmtilesTmpUri, pmtilesUriLocal);

    const marker: BootstrapMarker = {
      assetVersion: targetAssetVersion,
      installedDatasetVersion: targetAssetVersion,
      sqliteSize: copiedSqliteSize,
      pmtilesSize: copiedPmtilesSize,
      pmtilesVersion: bundledManifest?.pmtiles?.protomaps_build ?? null,
      sqliteSha256: bundledManifest?.sqlite?.sha256 ?? null,
      pmtilesSha256: bundledManifest?.pmtiles?.sha256 ?? null,
      bootstrappedAtMs: Date.now(),
    };
    await writeBootstrapMarker(marker, { documentDirUri, fs });

    emit('ready', 1, 'Data peta dan jadwal offline siap digunakan.');
    return {
      sqlitePath,
      sqliteUri,
      sqliteDirectory,
      sqliteFilename: SQLITE_FILENAME,
      pmtilesPath,
      pmtilesUri,
      assetVersion: targetAssetVersion,
      copied: true,
    };
  } catch (error) {
    await Promise.all([
      fs.deleteIfExists(sqliteTmpUri).catch(() => undefined),
      cleanupSqliteSidecarFiles(fs, sqliteTmpUri),
      fs.deleteIfExists(pmtilesTmpUri).catch(() => undefined),
    ]);
    throw error;
  }
}
