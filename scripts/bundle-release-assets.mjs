#!/usr/bin/env node
// Mengunduh dan memverifikasi SHA-256 aset rilis (manifest.json, transit.sqlite,
// jabodetabek.pmtiles) dari GitHub Releases atau direktori lokal ke aset APK Android.

import { createHash } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { mkdir, readFile, rename, rm, stat } from 'node:fs/promises';
import path from 'node:path';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';

const DEFAULT_OUT_DIR = path.join('android', 'app', 'src', 'main', 'assets');
const DEFAULT_FONTS_DIR = path.join('assets', 'fonts');
const DEFAULT_TAG = 'data-latest';
const REQUEST_TIMEOUT_MS = 120_000;
const REQUIRED_FONT_STACKS = ['NotoSansRegular', 'NotoSansMedium'];
const REQUIRED_FONT_RANGES = ['0-255', '256-511', '512-767', '768-1023', '8192-8447', '8448-8703'];
const MIN_PBF_BYTES = 32;

function createSha256Transform(hash) {
  // Gunakan Transform di dalam pipeline agar backpressure tetap terjaga penuh pada file besar.
  return new Transform({
    transform(chunk, _encoding, callback) {
      hash.update(chunk);
      callback(null, chunk);
    },
  });
}

function parseArgs(argv) {
  const options = {
    repo: process.env.GITHUB_REPOSITORY ?? '',
    tag: process.env.DATA_RELEASE_TAG ?? DEFAULT_TAG,
    outDir: DEFAULT_OUT_DIR,
    fontsDir: DEFAULT_FONTS_DIR,
    localDir: '',
    token: process.env.GITHUB_TOKEN ?? '',
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const next = argv[i + 1];
    if (arg === '--repo' && next) {
      options.repo = next;
      i += 1;
    } else if (arg === '--tag' && next) {
      options.tag = next;
      i += 1;
    } else if (arg === '--out-dir' && next) {
      options.outDir = next;
      i += 1;
    } else if (arg === '--fonts-dir' && next) {
      options.fontsDir = next;
      i += 1;
    } else if (arg === '--local-dir' && next) {
      options.localDir = next;
      i += 1;
    } else if (arg === '--token' && next) {
      options.token = next;
      i += 1;
    } else if (arg === '--help' || arg === '-h') {
      console.log(
        'Penggunaan: node scripts/bundle-release-assets.mjs [--repo owner/repo] [--tag data-latest] [--out-dir android/app/src/main/assets] [--fonts-dir assets/fonts] [--local-dir dist]',
      );
      process.exit(0);
    } else {
      throw new Error(`Argumen tidak dikenal: ${arg}`);
    }
  }

  return options;
}

function buildDirectDownloadUrl(repo, tag, filename) {
  if (tag === 'latest') {
    return `https://github.com/${repo}/releases/latest/download/${filename}`;
  }
  return `https://github.com/${repo}/releases/download/${encodeURIComponent(tag)}/${filename}`;
}

async function fetchReleaseAssetMap(repo, tag, token) {
  if (!token) {
    return null;
  }
  const endpoint =
    tag === 'latest'
      ? `https://api.github.com/repos/${repo}/releases/latest`
      : `https://api.github.com/repos/${repo}/releases/tags/${encodeURIComponent(tag)}`;

  const response = await fetch(endpoint, {
    headers: {
      Accept: 'application/vnd.github+json',
      Authorization: `Bearer ${token}`,
      'User-Agent': 'TransumMap-AssetBundler/1.0',
    },
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
  });

  if (!response.ok) {
    throw new Error(
      `Gagal membaca metadata GitHub Release (${endpoint}): HTTP ${response.status}`,
    );
  }

  const release = await response.json();
  const map = new Map();
  for (const asset of release.assets ?? []) {
    if (asset && typeof asset.name === 'string' && typeof asset.url === 'string') {
      map.set(asset.name, asset.url);
    }
  }
  return map;
}

async function fetchAssetStream(repo, tag, filename, token, assetMap) {
  const apiUrl = assetMap?.get(filename);
  const url = apiUrl ?? buildDirectDownloadUrl(repo, tag, filename);
  const headers = {
    'User-Agent': 'TransumMap-AssetBundler/1.0',
  };
  if (apiUrl && token) {
    headers.Authorization = `Bearer ${token}`;
    headers.Accept = 'application/octet-stream';
  }

  const response = await fetch(url, {
    headers,
    redirect: 'follow',
    signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
  });

  if (!response.ok || !response.body) {
    throw new Error(`Gagal mengunduh aset ${filename} dari ${url}: HTTP ${response.status}`);
  }
  return response;
}

function validateManifest(manifest) {
  if (!manifest || typeof manifest !== 'object') {
    throw new Error('Isi manifest.json bukan objek JSON valid.');
  }
  if (typeof manifest.dataset_version !== 'string' || manifest.dataset_version.length === 0) {
    throw new Error('manifest.json tidak memiliki dataset_version yang valid.');
  }
  for (const key of ['sqlite', 'pmtiles']) {
    const entry = manifest[key];
    if (
      !entry ||
      typeof entry.filename !== 'string' ||
      typeof entry.sha256 !== 'string' ||
      !/^[0-9a-f]{64}$/i.test(entry.sha256) ||
      typeof entry.size_bytes !== 'number' ||
      entry.size_bytes <= 0
    ) {
      throw new Error(`Bagian ${key} pada manifest.json tidak valid atau tidak lengkap.`);
    }
  }
}

async function hashFile(filePath) {
  const hash = createHash('sha256');
  const stream = createReadStream(filePath);
  for await (const chunk of stream) {
    hash.update(chunk);
  }
  return hash.digest('hex');
}

async function copyAndVerifyLocalFile(sourcePath, destPath, expectedSize, expectedSha256) {
  const tmpPath = `${destPath}.tmp`;
  await rm(tmpPath, { force: true });

  const hash = createHash('sha256');

  try {
    await pipeline(
      createReadStream(sourcePath),
      createSha256Transform(hash),
      createWriteStream(tmpPath),
    );
    const fileInfo = await stat(tmpPath);
    const actualSha256 = hash.digest('hex');

    if (fileInfo.size !== expectedSize) {
      throw new Error(
        `Ukuran file tidak cocok untuk ${path.basename(destPath)}: dapat ${fileInfo.size}, seharusnya ${expectedSize}.`,
      );
    }
    if (actualSha256.toLowerCase() !== expectedSha256.toLowerCase()) {
      throw new Error(
        `Checksum SHA-256 tidak cocok untuk ${path.basename(destPath)}: dapat ${actualSha256}, seharusnya ${expectedSha256}.`,
      );
    }
    await rename(tmpPath, destPath);
  } catch (error) {
    await rm(tmpPath, { force: true });
    throw error;
  }
}

async function downloadAndVerifyAsset({
  repo,
  tag,
  token,
  assetMap,
  filename,
  destPath,
  expectedSize,
  expectedSha256,
}) {
  const tmpPath = `${destPath}.tmp`;
  await rm(tmpPath, { force: true });

  try {
    const response = await fetchAssetStream(repo, tag, filename, token, assetMap);
    const hash = createHash('sha256');
    const nodeStream = Readable.fromWeb(response.body);

    await pipeline(
      nodeStream,
      createSha256Transform(hash),
      createWriteStream(tmpPath),
    );
    const fileInfo = await stat(tmpPath);
    const actualSha256 = hash.digest('hex');

    if (fileInfo.size !== expectedSize) {
      throw new Error(
        `Ukuran unduhan tidak cocok untuk ${filename}: dapat ${fileInfo.size}, seharusnya ${expectedSize}.`,
      );
    }
    if (actualSha256.toLowerCase() !== expectedSha256.toLowerCase()) {
      throw new Error(
        `Checksum SHA-256 tidak cocok untuk ${filename}: dapat ${actualSha256}, seharusnya ${expectedSha256}.`,
      );
    }
    await rename(tmpPath, destPath);
  } catch (error) {
    await rm(tmpPath, { force: true });
    throw error;
  }
}

async function main() {
  const options = parseArgs(process.argv.slice(2));
  const outDir = path.resolve(options.outDir);
  await mkdir(outDir, { recursive: true });

  let manifestText;
  let assetMap = null;

  if (options.localDir) {
    const localManifestPath = path.resolve(options.localDir, 'manifest.json');
    manifestText = await readFile(localManifestPath, 'utf8');
  } else {
    if (!options.repo) {
      throw new Error(
        'Parameter --repo atau env GITHUB_REPOSITORY wajib diisi jika tidak memakai --local-dir.',
      );
    }
    assetMap = await fetchReleaseAssetMap(options.repo, options.tag, options.token);
    const manifestResponse = await fetchAssetStream(
      options.repo,
      options.tag,
      'manifest.json',
      options.token,
      assetMap,
    );
    manifestText = await manifestResponse.text();
  }

  const manifest = JSON.parse(manifestText);
  validateManifest(manifest);

  const targets = [
    {
      label: 'sqlite',
      filename: manifest.sqlite.filename,
      size: manifest.sqlite.size_bytes,
      sha256: manifest.sqlite.sha256,
    },
    {
      label: 'pmtiles',
      filename: manifest.pmtiles.filename,
      size: manifest.pmtiles.size_bytes,
      sha256: manifest.pmtiles.sha256,
    },
  ];

  for (const target of targets) {
    const destPath = path.join(outDir, target.filename);
    // Lewati unduhan ulang jika file tujuan sudah ada dengan ukuran dan SHA-256 persis sama.
    try {
      const existingStat = await stat(destPath);
      if (existingStat.size === target.size) {
        const existingHash = await hashFile(destPath);
        if (existingHash.toLowerCase() === target.sha256.toLowerCase()) {
          console.log(`Aset ${target.filename} sudah terverifikasi, melewati unduhan.`);
          continue;
        }
      }
    } catch {
      // File belum ada, lanjutkan proses salin atau unduh.
    }

    if (options.localDir) {
      const sourcePath = path.resolve(options.localDir, target.filename);
      await copyAndVerifyLocalFile(sourcePath, destPath, target.size, target.sha256);
    } else {
      await downloadAndVerifyAsset({
        repo: options.repo,
        tag: options.tag,
        token: options.token,
        assetMap,
        filename: target.filename,
        destPath,
        expectedSize: target.size,
        expectedSha256: target.sha256,
      });
    }
    console.log(
      `Aset ${target.filename} terverifikasi (${target.size} byte, sha256=${target.sha256.slice(0, 12)}...).`,
    );
  }

  // Simpan manifest.json ke aset APK agar aplikasi dapat membaca asset_version saat first-launch.
  const manifestDest = path.join(outDir, 'manifest.json');
  const manifestTmp = `${manifestDest}.tmp`;
  await pipeline(Readable.from([manifestText]), createWriteStream(manifestTmp));
  await rename(manifestTmp, manifestDest);

  await bundleOfflineFonts(path.resolve(options.fontsDir), path.join(outDir, 'fonts'));

  console.log(
    `Bundel aset selesai untuk versi ${manifest.dataset_version} di ${outDir}.`,
  );
}

async function bundleOfflineFonts(sourceFontsDir, destFontsDir) {
  let fileCount = 0;
  let totalBytes = 0;

  for (const stack of REQUIRED_FONT_STACKS) {
    const destStackDir = path.join(destFontsDir, stack);
    await mkdir(destStackDir, { recursive: true });

    for (const range of REQUIRED_FONT_RANGES) {
      const filename = `${range}.pbf`;
      const sourcePath = path.join(sourceFontsDir, stack, filename);
      const destPath = path.join(destStackDir, filename);

      const sourceBytes = await readFile(sourcePath);
      if (sourceBytes.length < MIN_PBF_BYTES || sourceBytes[0] !== 0x0a) {
        throw new Error(
          `Berkas font PBF offline tidak valid: ${sourcePath} (${sourceBytes.length} byte).`,
        );
      }

      const expectedSha256 = createHash('sha256').update(sourceBytes).digest('hex');
      let alreadySynced = false;
      try {
        const existingStat = await stat(destPath);
        if (existingStat.size === sourceBytes.length) {
          const existingHash = await hashFile(destPath);
          if (existingHash === expectedSha256) {
            alreadySynced = true;
          }
        }
      } catch {
        // Berkas tujuan belum ada.
      }

      if (!alreadySynced) {
        await copyAndVerifyLocalFile(sourcePath, destPath, sourceBytes.length, expectedSha256);
      }

      fileCount += 1;
      totalBytes += sourceBytes.length;
    }
  }

  const licenseSource = path.join(sourceFontsDir, 'OFL-NOTE.txt');
  let licenseStat = null;
  try {
    licenseStat = await stat(licenseSource);
  } catch (error) {
    if (!error || error.code !== 'ENOENT') {
      throw error;
    }
  }
  if (licenseStat) {
    const licenseSha = await hashFile(licenseSource);
    await copyAndVerifyLocalFile(
      licenseSource,
      path.join(destFontsDir, 'OFL-NOTE.txt'),
      licenseStat.size,
      licenseSha,
    );
  }

  console.log(
    `Font PBF offline terverifikasi: ${fileCount} berkas (${totalBytes} byte) di ${destFontsDir}.`,
  );
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : String(error));
  process.exit(1);
});
