// Utilitas format tampilan angka, waktu WIB, jarak, dan validasi warna untuk komponen UI.
import { LIGHT_COLORS } from '../theme/tokens';

const HEX_COLOR_PATTERN = /^#[0-9A-Fa-f]{6}$/;

export function resolveValidColor(candidate: string | undefined, fallback: string): string {
  if (!candidate) {
    return fallback;
  }
  const normalized = candidate.startsWith('#') ? candidate : `#${candidate}`;
  return HEX_COLOR_PATTERN.test(normalized) ? normalized : fallback;
}

function srgbChannelToLinear(channel255: number): number {
  const s = channel255 / 255;
  return s <= 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
}

// Memilih warna teks terang/gelap yang memenuhi kontras WCAG >= 4.5:1 di atas warna rute GTFS apa pun.
export function getContrastingOnColor(hexBg: string): string {
  if (!HEX_COLOR_PATTERN.test(hexBg)) {
    return LIGHT_COLORS.onPrimary;
  }
  const r = parseInt(hexBg.slice(1, 3), 16);
  const g = parseInt(hexBg.slice(3, 5), 16);
  const b = parseInt(hexBg.slice(5, 7), 16);
  const lum =
    0.2126 * srgbChannelToLinear(r) +
    0.7152 * srgbChannelToLinear(g) +
    0.0722 * srgbChannelToLinear(b);
  const contrastWithWhite = (1 + 0.05) / (lum + 0.05);
  return contrastWithWhite >= 4.5 ? LIGHT_COLORS.onPrimary : LIGHT_COLORS.textPrimary;
}

export function formatIdr(amount: number): string {
  if (!Number.isFinite(amount) || amount <= 0) {
    return 'Gratis';
  }
  const rounded = Math.round(amount);
  const digits = String(rounded);
  const grouped = digits.replace(/\B(?=(\d{3})+(?!\d))/g, '.');
  return `Rp ${grouped}`;
}

export function formatDistance(meters: number): string {
  if (!Number.isFinite(meters) || meters < 0) {
    return '0 m';
  }
  if (meters < 50) {
    return '< 50 m';
  }
  if (meters < 1000) {
    return `${Math.round(meters)} m`;
  }
  const km = (meters / 1000).toFixed(1).replace('.', ',');
  return `${km} km`;
}

export function formatDurationSec(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) {
    return '< 1 mnt';
  }
  const totalMinutes = Math.max(1, Math.round(seconds / 60));
  if (totalMinutes < 60) {
    return `${totalMinutes} mnt`;
  }
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  if (minutes === 0) {
    return `${hours} jam`;
  }
  return `${hours} jam ${minutes} mnt`;
}

export function formatEtaMinutes(etaMinutes: number): string {
  if (!Number.isFinite(etaMinutes) || etaMinutes <= 0) {
    return 'Tiba sekarang';
  }
  if (etaMinutes < 60) {
    return `${Math.round(etaMinutes)} mnt`;
  }
  const hours = Math.floor(etaMinutes / 60);
  const minutes = Math.round(etaMinutes % 60);
  return minutes === 0 ? `${hours} jam` : `${hours}j ${minutes}m`;
}

export function formatGtfsClock(secondsSinceMidnight: number): string {
  const safeSec = Number.isFinite(secondsSinceMidnight) ? Math.max(0, Math.floor(secondsSinceMidnight)) : 0;
  const normalized = safeSec % 86400;
  const hours = Math.floor(normalized / 3600);
  const minutes = Math.floor((normalized % 3600) / 60);
  const hh = String(hours).padStart(2, '0');
  const mm = String(minutes).padStart(2, '0');
  return `${hh}:${mm}`;
}

export function formatWibTime(epochMs: number): string {
  // Hitung waktu Asia/Jakarta (UTC+7 tetap tanpa DST) secara deterministik di Hermes/Node.
  const jakartaMs = epochMs + 7 * 3600 * 1000;
  const date = new Date(jakartaMs);
  const hh = String(date.getUTCHours()).padStart(2, '0');
  const mm = String(date.getUTCMinutes()).padStart(2, '0');
  const ss = String(date.getUTCSeconds()).padStart(2, '0');
  return `${hh}:${mm}:${ss} WIB`;
}

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) {
    return '0 B';
  }
  const mb = bytes / (1024 * 1024);
  if (mb >= 1) {
    return `${mb.toFixed(1).replace('.', ',')} MB`;
  }
  const kb = bytes / 1024;
  return `${Math.round(kb)} KB`;
}

const COMPASS_LABELS = [
  'Utara',
  'Timur Laut',
  'Timur',
  'Tenggara',
  'Selatan',
  'Barat Daya',
  'Barat',
  'Barat Laut',
] as const;

export function formatCompassDirection(bearingDeg: number): string {
  const normalized = ((bearingDeg % 360) + 360) % 360;
  const index = Math.round(normalized / 45) % 8;
  return COMPASS_LABELS[index] ?? 'Utara';
}
