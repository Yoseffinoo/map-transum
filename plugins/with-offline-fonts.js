const fs = require('node:fs/promises');
const path = require('node:path');
const { createRunOncePlugin, withDangerousMod } = require('expo/config-plugins');

const FONT_STACKS = ['NotoSansRegular', 'NotoSansMedium'];
const FONT_RANGES = ['0-255', '256-511', '512-767', '768-1023', '8192-8447', '8448-8703'];
const MIN_PBF_BYTES = 32;

async function copyFileAtomic(sourcePath, destPath) {
  const tmpPath = `${destPath}.tmp`;
  await fs.rm(tmpPath, { force: true });
  try {
    await fs.copyFile(sourcePath, tmpPath);
    await fs.rename(tmpPath, destPath);
  } catch (error) {
    await fs.rm(tmpPath, { force: true });
    throw error;
  }
}

async function copyOfflineFontsToAndroidAssets(projectRoot, androidPlatformRoot) {
  const sourceFontsDir = path.join(projectRoot, 'assets', 'fonts');
  const destFontsDir = path.join(
    androidPlatformRoot,
    'app',
    'src',
    'main',
    'assets',
    'fonts',
  );

  for (const stack of FONT_STACKS) {
    const targetStackDir = path.join(destFontsDir, stack);
    await fs.mkdir(targetStackDir, { recursive: true });

    for (const range of FONT_RANGES) {
      const filename = `${range}.pbf`;
      const sourcePath = path.join(sourceFontsDir, stack, filename);
      const destPath = path.join(targetStackDir, filename);

      const fileBuf = await fs.readFile(sourcePath);
      // Byte pertama 0x0a menandakan pesan protobuf field 1 (fontstacks) pada PBF glyph MapLibre.
      if (fileBuf.length < MIN_PBF_BYTES || fileBuf[0] !== 0x0a) {
        throw new Error(
          `Berkas font PBF offline tidak valid atau korup: ${sourcePath} (${fileBuf.length} byte).`,
        );
      }
      await copyFileAtomic(sourcePath, destPath);
    }
  }

  const licenseSource = path.join(sourceFontsDir, 'OFL-NOTE.txt');
  let hasLicense = false;
  try {
    await fs.access(licenseSource);
    hasLicense = true;
  } catch (error) {
    if (!error || error.code !== 'ENOENT') {
      throw error;
    }
  }
  if (hasLicense) {
    await copyFileAtomic(licenseSource, path.join(destFontsDir, 'OFL-NOTE.txt'));
  }
}

const withOfflineFonts = (config) => {
  return withDangerousMod(config, [
    'android',
    async (modConfig) => {
      await copyOfflineFontsToAndroidAssets(
        modConfig.modRequest.projectRoot,
        modConfig.modRequest.platformProjectRoot,
      );
      return modConfig;
    },
  ]);
};

module.exports = createRunOncePlugin(withOfflineFonts, 'with-offline-fonts', '1.0.0');
