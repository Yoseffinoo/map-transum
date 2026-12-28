import {
  ALL_TRANSIT_MODES,
  type DatasetManifest,
  type ModeCountSummary,
  type TransitMode,
  type UpdateCheckResult,
} from '../types/transit';
import {
  cleanupSqliteSidecarFiles,
  readBootstrapMarker,
  verifyExpoSqliteFileIntegrity,
  writeBootstrapMarker,
  type BootstrapFileSystem,
  type BootstrapMarker,
} from './asset-bootstrap';

export const SUPPORTED_SCHEMA_VERSION = 1;

const DEFAULT_RELEASE_TAG = 'data-latest';
const MANIFEST_TIMEOUT_MS = 15_000;
const UPDATER_USER_AGENT = 'TransumMap/0.1.0 (Android offline dataset updater)';
const SHA256_HEX_PATTERN = /^[0-9a-f]{64}$/i;
const PMTILES_MAGIC_ASCII = 'PMTiles';

export interface ReleaseSourceConfig {
  readonly repo: string;
  readonly tag?: string;
  readonly manifestUrl?: string;
  readonly baseUrl?: string;
}

export interface DownloadProgressInfo {
  readonly bytesWritten: number;
  readonly totalBytes: number;
  readonly ratio: number;
}

export interface UpdaterFileSystem extends BootstrapFileSystem {
  downloadFile(
    url: string,
    destUri: string,
    options?: {
      readonly headers?: Readonly<Record<string, string>>;
      readonly onProgress?: (progress: DownloadProgressInfo) => void;
    },
  ): Promise<void>;
  sha256File(uri: string): Promise<string>;
  readHeaderBytes?(uri: string, byteLength: number): Promise<Uint8Array>;
}

export interface CheckUpdateParams {
  readonly source: ReleaseSourceConfig;
  readonly currentVersion: string;
  readonly currentSqliteSha256?: string | null;
  readonly currentPmtilesSha256?: string | null;
  readonly currentPmtilesVersion?: string | null;
  readonly timeoutMs?: number;
  readonly fetchImpl?: typeof fetch;
}

export interface ApplySqliteUpdateParams {
  readonly source: ReleaseSourceConfig;
  readonly manifest: DatasetManifest;
  readonly activeSqliteUri: string;
  readonly documentDirUri?: string;
  readonly onProgress?: (progress: DownloadProgressInfo) => void;
  readonly onBeforeSwap?: () => Promise<void>;
  readonly onAfterSwap?: (sqliteUri: string) => Promise<void>;
  readonly fs?: UpdaterFileSystem;
  readonly verifySqliteIntegrity?: (sqliteUri: string) => Promise<boolean>;
}

export interface ApplyPmtilesUpdateParams {
  readonly source: ReleaseSourceConfig;
  readonly manifest: DatasetManifest;
  readonly activePmtilesUri: string;
  readonly documentDirUri?: string;
  readonly onProgress?: (progress: DownloadProgressInfo) => void;
  readonly onBeforeSwap?: () => Promise<void>;
  readonly onAfterSwap?: (pmtilesUri: string) => Promise<void>;
  readonly fs?: UpdaterFileSystem;
}

export interface DatasetUpdateResult {
  readonly target: 'sqlite' | 'pmtiles';
  readonly datasetVersion: string;
  readonly filename: string;
  readonly sizeBytes: number;
  readonly sha256: string;
  readonly destinationUri: string;
}

function assertSafeFilename(filename: string, label: string): void {
  if (
    filename.length === 0 ||
    filename.includes('/') ||
    filename.includes('\\') ||
    filename.includes('..')
  ) {
    throw new Error(`Nama file ${label} pada manifest tidak aman: ${filename}`);
  }
}

export function buildGitHubReleaseAssetUrl(
  repo: string,
  tag: string,
  filename: string,
): string {
  const cleanRepo = repo.trim().replace(/^\/+|\/+$/g, '');
  if (!cleanRepo || !cleanRepo.includes('/')) {
    throw new Error('Format repositori GitHub tidak valid (harus owner/repo).');
  }
  assertSafeFilename(filename, 'aset rilis');
  const cleanTag = tag.trim() || DEFAULT_RELEASE_TAG;
  if (cleanTag === 'latest') {
    return `https://github.com/${cleanRepo}/releases/latest/download/${encodeURIComponent(filename)}`;
  }
  return `https://github.com/${cleanRepo}/releases/download/${encodeURIComponent(cleanTag)}/${encodeURIComponent(filename)}`;
}

function resolveAssetUrl(source: ReleaseSourceConfig, filename: string): string {
  assertSafeFilename(filename, 'aset');
  if (source.baseUrl) {
    const cleanBase = source.baseUrl.replace(/\/+$/, '');
    return `${cleanBase}/${encodeURIComponent(filename)}`;
  }
  return buildGitHubReleaseAssetUrl(
    source.repo,
    source.tag ?? DEFAULT_RELEASE_TAG,
    filename,
  );
}

// Memvalidasi ketat struktur manifest.json eksternal sebelum dipakai mengunduh biner.
export function parseAndValidateManifest(raw: unknown): DatasetManifest {
  if (!raw || typeof raw !== 'object') {
    throw new Error('Isi manifest.json tidak berbentuk objek JSON.');
  }
  const obj = raw as Record<string, unknown>;

  if (typeof obj.schema_version !== 'number' || !Number.isInteger(obj.schema_version)) {
    throw new Error('manifest.json tidak memiliki schema_version yang valid.');
  }
  if (obj.schema_version !== SUPPORTED_SCHEMA_VERSION) {
    throw new Error(
      `Versi skema data (${obj.schema_version}) tidak kompatibel dengan aplikasi ini (mendukung versi ${SUPPORTED_SCHEMA_VERSION}). Perbarui APK TransumMap terlebih dahulu.`,
    );
  }
  if (typeof obj.dataset_version !== 'string' || obj.dataset_version.trim().length === 0) {
    throw new Error('manifest.json tidak memiliki dataset_version yang valid.');
  }
  if (typeof obj.built_at_utc !== 'string' || obj.built_at_utc.trim().length === 0) {
    throw new Error('manifest.json tidak memiliki built_at_utc yang valid.');
  }

  const sqliteRaw = obj.sqlite as Record<string, unknown> | undefined;
  if (
    !sqliteRaw ||
    typeof sqliteRaw !== 'object' ||
    typeof sqliteRaw.filename !== 'string' ||
    typeof sqliteRaw.size_bytes !== 'number' ||
    sqliteRaw.size_bytes <= 0 ||
    typeof sqliteRaw.sha256 !== 'string' ||
    !SHA256_HEX_PATTERN.test(sqliteRaw.sha256)
  ) {
    throw new Error('Bagian sqlite pada manifest.json tidak valid atau checksum rusak.');
  }
  assertSafeFilename(sqliteRaw.filename, 'sqlite');

  const countsRaw = sqliteRaw.counts_by_mode as Record<string, unknown> | undefined;
  const countsByMode = {} as Record<TransitMode, ModeCountSummary>;
  for (let i = 0; i < ALL_TRANSIT_MODES.length; i += 1) {
    const mode = ALL_TRANSIT_MODES[i];
    if (!mode) {
      continue;
    }
    const entry = countsRaw?.[mode] as Record<string, unknown> | undefined;
    const routes = typeof entry?.routes === 'number' ? entry.routes : 0;
    const boardingStops =
      typeof entry?.boarding_stops === 'number' ? entry.boarding_stops : 0;
    countsByMode[mode] = { routes, boarding_stops: boardingStops };
  }

  const pmtilesRaw = obj.pmtiles as Record<string, unknown> | undefined;
  if (
    !pmtilesRaw ||
    typeof pmtilesRaw !== 'object' ||
    typeof pmtilesRaw.filename !== 'string' ||
    typeof pmtilesRaw.size_bytes !== 'number' ||
    pmtilesRaw.size_bytes <= 0 ||
    typeof pmtilesRaw.sha256 !== 'string' ||
    !SHA256_HEX_PATTERN.test(pmtilesRaw.sha256) ||
    typeof pmtilesRaw.maxzoom !== 'number' ||
    pmtilesRaw.maxzoom <= 0 ||
    typeof pmtilesRaw.protomaps_build !== 'string'
  ) {
    throw new Error('Bagian pmtiles pada manifest.json tidak valid atau checksum rusak.');
  }
  assertSafeFilename(pmtilesRaw.filename, 'pmtiles');

  const bboxRaw = pmtilesRaw.bbox;
  const bbox: [number, number, number, number] =
    Array.isArray(bboxRaw) &&
    bboxRaw.length === 4 &&
    bboxRaw.every((v) => typeof v === 'number' && Number.isFinite(v))
      ? [
          bboxRaw[0] as number,
          bboxRaw[1] as number,
          bboxRaw[2] as number,
          bboxRaw[3] as number,
        ]
      : [106.2, -6.66, 107.23, -5.98];

  const sourcesRaw = Array.isArray(obj.sources) ? obj.sources : [];
  const sources = sourcesRaw
    .filter((item): item is Record<string, unknown> => Boolean(item && typeof item === 'object'))
    .map((item) => ({
      feed: typeof item.feed === 'string' ? item.feed : 'unknown',
      version: typeof item.version === 'string' ? item.version : 'unknown',
      url: typeof item.url === 'string' ? item.url : '',
      used_fallback: Boolean(item.used_fallback),
    }));

  const attributionsRaw = Array.isArray(obj.attributions) ? obj.attributions : [];
  const attributions = attributionsRaw.filter(
    (item): item is string => typeof item === 'string' && item.trim().length > 0,
  );

  return {
    schema_version: obj.schema_version,
    dataset_version: obj.dataset_version.trim(),
    built_at_utc: obj.built_at_utc.trim(),
    sqlite: {
      filename: sqliteRaw.filename,
      size_bytes: sqliteRaw.size_bytes,
      sha256: sqliteRaw.sha256.toLowerCase(),
      counts_by_mode: countsByMode,
    },
    pmtiles: {
      filename: pmtilesRaw.filename,
      size_bytes: pmtilesRaw.size_bytes,
      sha256: pmtilesRaw.sha256.toLowerCase(),
      bbox,
      maxzoom: pmtilesRaw.maxzoom,
      protomaps_build: pmtilesRaw.protomaps_build,
    },
    sources,
    attributions,
  };
}

async function createExpoUpdaterFileSystem(): Promise<UpdaterFileSystem> {
  const fsMod = await import('expo-file-system');
  const { File, FileMode, Paths } = fsMod;

  return {
    getDocumentDirUri(): string {
      return Paths.document.uri;
    },
    getBundleAssetUri(filename: string): string {
      const cleanName = filename.replace(/^\/+/, '');
      return `asset:///${cleanName}`;
    },
    async exists(uri: string): Promise<boolean> {
      return new File(uri).exists;
    },
    async getSize(uri: string): Promise<number> {
      const file = new File(uri);
      return file.exists ? file.size : 0;
    },
    async readText(uri: string): Promise<string> {
      return new File(uri).text();
    },
    async writeText(uri: string, content: string): Promise<void> {
      await new File(uri).write(content);
    },
    async copyFile(sourceUri: string, destUri: string): Promise<void> {
      await new File(sourceUri).copy(new File(destUri), { overwrite: true });
    },
    async moveFile(sourceUri: string, destUri: string): Promise<void> {
      await new File(sourceUri).move(new File(destUri), { overwrite: true });
    },
    async deleteIfExists(uri: string): Promise<void> {
      const file = new File(uri);
      if (file.exists) {
        file.delete();
      }
    },
    async downloadFile(url, destUri, options): Promise<void> {
      const destFile = new File(destUri);
      if (destFile.exists) {
        destFile.delete();
      }
      const headers = options?.headers ? { ...options.headers } : undefined;
      if (options?.onProgress) {
        const onProgress = options.onProgress;
        const task = File.createDownloadTask(url, destFile, {
          headers,
          onProgress: ({ bytesWritten, totalBytes }) => {
            const ratio =
              totalBytes > 0 ? Math.max(0, Math.min(1, bytesWritten / totalBytes)) : 0;
            onProgress({ bytesWritten, totalBytes, ratio });
          },
        });
        try {
          const downloaded = await task.downloadAsync();
          if (!downloaded) {
            throw new Error('Unduhan dibatalkan sebelum selesai.');
          }
        } finally {
          task.release();
        }
        return;
      }
      await File.downloadFileAsync(url, destFile, {
        headers,
        idempotent: true,
      });
    },
    async sha256File(uri: string): Promise<string> {
      return new File(uri).digest('SHA-256');
    },
    async readHeaderBytes(uri: string, byteLength: number): Promise<Uint8Array> {
      const file = new File(uri);
      const handle = file.open(FileMode.ReadOnly);
      try {
        return await handle.readBytes(byteLength);
      } finally {
        handle.close();
      }
    },
  };
}

// Mengunduh manifest.json dari GitHub Releases dan membandingkannya dengan versi lokal.
export async function checkForDatasetUpdate(
  params: CheckUpdateParams,
): Promise<UpdateCheckResult> {
  const manifestUrl =
    params.source.manifestUrl ?? resolveAssetUrl(params.source, 'manifest.json');
  const fetchFn = params.fetchImpl ?? globalThis.fetch;
  if (typeof fetchFn !== 'function') {
    throw new Error('Klien HTTP fetch tidak tersedia pada lingkungan ini.');
  }

  const timeoutMs = Math.max(1000, params.timeoutMs ?? MANIFEST_TIMEOUT_MS);
  const controller = new AbortController();
  const timer = setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  let payload: unknown;
  try {
    const response = await fetchFn(manifestUrl, {
      method: 'GET',
      headers: {
        Accept: 'application/json',
        'User-Agent': UPDATER_USER_AGENT,
      },
      signal: controller.signal,
    });
    if (!response.ok) {
      throw new Error(
        `Gagal memeriksa pembaruan data (HTTP ${response.status}).`,
      );
    }
    payload = await response.json();
  } finally {
    clearTimeout(timer);
  }

  const manifest = parseAndValidateManifest(payload);

  const sqliteNeedsUpdate = params.currentSqliteSha256
    ? manifest.sqlite.sha256.toLowerCase() !== params.currentSqliteSha256.toLowerCase()
    : manifest.dataset_version !== params.currentVersion;

  const pmtilesNeedsUpdate = params.currentPmtilesSha256
    ? manifest.pmtiles.sha256.toLowerCase() !== params.currentPmtilesSha256.toLowerCase()
    : params.currentPmtilesVersion
      ? manifest.pmtiles.protomaps_build !== params.currentPmtilesVersion
      : manifest.dataset_version !== params.currentVersion;

  return {
    hasUpdate: sqliteNeedsUpdate || pmtilesNeedsUpdate,
    currentVersion: params.currentVersion,
    latestVersion: manifest.dataset_version,
    manifest,
    sqliteNeedsUpdate,
    pmtilesNeedsUpdate,
  };
}

function parentDirOfUri(uri: string): string {
  const idx = uri.lastIndexOf('/');
  return idx > 0 ? uri.slice(0, idx) : uri;
}

async function atomicSwapFile(
  fs: UpdaterFileSystem,
  tmpUri: string,
  activeUri: string,
): Promise<void> {
  const backupUri = `${activeUri}.rollback.bak`;
  const hadActive = await fs.exists(activeUri);

  // Pada Android expo-file-system, File.move(..., { overwrite: true }) menghapus tujuan dulu sebelum memindahkan sumber.
  // Oleh karena itu, selalu cadangkan file aktif ke backupUri lebih dulu sebelum memindahkan tmpUri.
  if (!hadActive) {
    await fs.moveFile(tmpUri, activeUri);
    await fs.deleteIfExists(backupUri).catch(() => undefined);
    return;
  }

  await fs.deleteIfExists(backupUri);
  await fs.moveFile(activeUri, backupUri);
  try {
    await fs.moveFile(tmpUri, activeUri);
  } catch (swapError) {
    // Pulihkan file aktif lama bila penggantian gagal di tengah jalan.
    if (await fs.exists(backupUri)) {
      await fs.moveFile(backupUri, activeUri).catch(() => undefined);
    }
    throw swapError;
  }
  await fs.deleteIfExists(backupUri).catch(() => undefined);
}

async function updateMarkerAfterSwap(
  fs: UpdaterFileSystem,
  documentDirUri: string,
  patch: Partial<BootstrapMarker>,
): Promise<void> {
  const current = await readBootstrapMarker({ documentDirUri, fs });
  const next: BootstrapMarker = {
    assetVersion: current?.assetVersion ?? patch.installedDatasetVersion ?? 'updated',
    installedDatasetVersion:
      patch.installedDatasetVersion ?? current?.installedDatasetVersion ?? 'updated',
    sqliteSize: patch.sqliteSize ?? current?.sqliteSize ?? 0,
    pmtilesSize: patch.pmtilesSize ?? current?.pmtilesSize ?? 0,
    pmtilesVersion:
      patch.pmtilesVersion !== undefined
        ? patch.pmtilesVersion
        : (current?.pmtilesVersion ?? null),
    sqliteSha256:
      patch.sqliteSha256 !== undefined
        ? patch.sqliteSha256
        : (current?.sqliteSha256 ?? null),
    pmtilesSha256:
      patch.pmtilesSha256 !== undefined
        ? patch.pmtilesSha256
        : (current?.pmtilesSha256 ?? null),
    bootstrappedAtMs: Date.now(),
  };
  await writeBootstrapMarker(next, { documentDirUri, fs });
}

// Mengunduh transit.sqlite baru ke file sementara, memverifikasi ukuran + SHA-256 + PRAGMA integrity_check, lalu atomic swap.
export async function applySqliteUpdate(
  params: ApplySqliteUpdateParams,
): Promise<DatasetUpdateResult> {
  const fs = params.fs ?? (await createExpoUpdaterFileSystem());
  const verifyIntegrity =
    params.verifySqliteIntegrity ?? verifyExpoSqliteFileIntegrity;
  const info = params.manifest.sqlite;
  const downloadUrl = resolveAssetUrl(params.source, info.filename);
  const tmpUri = `${params.activeSqliteUri}.download.tmp`;
  const documentDirUri = params.documentDirUri ?? parentDirOfUri(params.activeSqliteUri);

  await fs.deleteIfExists(tmpUri);

  try {
    await fs.downloadFile(downloadUrl, tmpUri, {
      headers: { 'User-Agent': UPDATER_USER_AGENT },
      onProgress: params.onProgress,
    });

    const actualSize = await fs.getSize(tmpUri);
    if (actualSize !== info.size_bytes) {
      throw new Error(
        `Ukuran file transit.sqlite tidak cocok (dapat ${actualSize} byte, seharusnya ${info.size_bytes} byte).`,
      );
    }

    const actualSha256 = (await fs.sha256File(tmpUri)).toLowerCase();
    if (actualSha256 !== info.sha256.toLowerCase()) {
      throw new Error(
        'Checksum SHA-256 transit.sqlite tidak cocok. Database lama tetap dipertahankan.',
      );
    }

    const integrityOk = await verifyIntegrity(tmpUri);
    await cleanupSqliteSidecarFiles(fs, tmpUri);
    if (!integrityOk) {
      throw new Error(
        'Pemeriksaan PRAGMA integrity_check pada transit.sqlite gagal. Database lama tetap dipertahankan.',
      );
    }

    await params.onBeforeSwap?.();
    await atomicSwapFile(fs, tmpUri, params.activeSqliteUri);

    // Bersihkan file jurnal sampingan jika pernah terbentuk.
    await cleanupSqliteSidecarFiles(fs, params.activeSqliteUri);

    await updateMarkerAfterSwap(fs, documentDirUri, {
      installedDatasetVersion: params.manifest.dataset_version,
      sqliteSize: actualSize,
      sqliteSha256: actualSha256,
    });

    await params.onAfterSwap?.(params.activeSqliteUri);

    return {
      target: 'sqlite',
      datasetVersion: params.manifest.dataset_version,
      filename: info.filename,
      sizeBytes: actualSize,
      sha256: actualSha256,
      destinationUri: params.activeSqliteUri,
    };
  } catch (error) {
    await Promise.all([
      fs.deleteIfExists(tmpUri).catch(() => undefined),
      cleanupSqliteSidecarFiles(fs, tmpUri),
    ]);
    throw error;
  }
}

function hasPmtilesMagicHeader(bytes: Uint8Array): boolean {
  if (bytes.length < PMTILES_MAGIC_ASCII.length) {
    return false;
  }
  for (let i = 0; i < PMTILES_MAGIC_ASCII.length; i += 1) {
    if (bytes[i] !== PMTILES_MAGIC_ASCII.charCodeAt(i)) {
      return false;
    }
  }
  return true;
}

// Opsi terpisah untuk memperbarui peta vektor jabodetabek.pmtiles (~39 MB) dengan verifikasi SHA-256 dan atomic swap.
export async function applyPmtilesUpdate(
  params: ApplyPmtilesUpdateParams,
): Promise<DatasetUpdateResult> {
  const fs = params.fs ?? (await createExpoUpdaterFileSystem());
  const info = params.manifest.pmtiles;
  const downloadUrl = resolveAssetUrl(params.source, info.filename);
  const tmpUri = `${params.activePmtilesUri}.download.tmp`;
  const documentDirUri = params.documentDirUri ?? parentDirOfUri(params.activePmtilesUri);

  await fs.deleteIfExists(tmpUri);

  try {
    await fs.downloadFile(downloadUrl, tmpUri, {
      headers: { 'User-Agent': UPDATER_USER_AGENT },
      onProgress: params.onProgress,
    });

    const actualSize = await fs.getSize(tmpUri);
    if (actualSize !== info.size_bytes) {
      throw new Error(
        `Ukuran file jabodetabek.pmtiles tidak cocok (dapat ${actualSize} byte, seharusnya ${info.size_bytes} byte).`,
      );
    }

    const actualSha256 = (await fs.sha256File(tmpUri)).toLowerCase();
    if (actualSha256 !== info.sha256.toLowerCase()) {
      throw new Error(
        'Checksum SHA-256 jabodetabek.pmtiles tidak cocok. Peta offline lama tetap dipertahankan.',
      );
    }

    if (fs.readHeaderBytes) {
      const header = await fs.readHeaderBytes(tmpUri, PMTILES_MAGIC_ASCII.length);
      if (!hasPmtilesMagicHeader(header)) {
        throw new Error(
          'Header arsip PMTiles tidak valid. Peta offline lama tetap dipertahankan.',
        );
      }
    }

    await params.onBeforeSwap?.();
    await atomicSwapFile(fs, tmpUri, params.activePmtilesUri);

    await updateMarkerAfterSwap(fs, documentDirUri, {
      pmtilesSize: actualSize,
      pmtilesVersion: info.protomaps_build,
      pmtilesSha256: actualSha256,
    });

    await params.onAfterSwap?.(params.activePmtilesUri);

    return {
      target: 'pmtiles',
      datasetVersion: params.manifest.dataset_version,
      filename: info.filename,
      sizeBytes: actualSize,
      sha256: actualSha256,
      destinationUri: params.activePmtilesUri,
    };
  } catch (error) {
    await fs.deleteIfExists(tmpUri).catch(() => undefined);
    throw error;
  }
}
