import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';

interface BabelCoreMinimal {
  loadPartialConfigSync(options: {
    cwd: string;
    root: string;
    filename: string;
  }): unknown;
}

const req = createRequire(import.meta.url);
const rootDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');

describe('konfigurasi Babel dan Metro untuk Expo SDK 58', () => {
  it('memuat konfigurasi Babel untuk App.tsx tanpa MODULE_NOT_FOUND', () => {
    const babel = req('@babel/core') as BabelCoreMinimal;
    expect(() =>
      babel.loadPartialConfigSync({
        cwd: rootDir,
        root: rootDir,
        filename: path.join(rootDir, 'App.tsx'),
      }),
    ).not.toThrow();
  });

  it('menyediakan preset default expo/internal/babel-preset untuk Metro', () => {
    const presetPath = req.resolve('expo/internal/babel-preset');
    expect(presetPath).toContain('babel-preset');
  });
});
