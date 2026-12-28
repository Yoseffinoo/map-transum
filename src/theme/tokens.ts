import type { TextStyle } from 'react-native';
import type { TransitMode } from '../types/transit';

export type ColorSchemeMode = 'light' | 'dark';

export interface ThemeColors {
  readonly background: string;
  readonly surface: string;
  readonly surfaceElevated: string;
  readonly surfaceMuted: string;
  readonly surfacePressed: string;
  readonly textPrimary: string;
  readonly textSecondary: string;
  readonly textMuted: string;
  readonly border: string;
  readonly borderSubtle: string;
  readonly primary: string;
  readonly onPrimary: string;
  readonly primarySoft: string;
  readonly onPrimarySoft: string;
  readonly accent: string;
  readonly onAccent: string;
  readonly success: string;
  readonly onSuccess: string;
  readonly successSoft: string;
  readonly onSuccessSoft: string;
  readonly warning: string;
  readonly onWarning: string;
  readonly warningSoft: string;
  readonly onWarningSoft: string;
  readonly danger: string;
  readonly onDanger: string;
  readonly dangerSoft: string;
  readonly onDangerSoft: string;
  readonly scrim: string;
  readonly sheetHandle: string;
  readonly mapUserDot: string;
  readonly mapUserHalo: string;
  readonly mapWalkRoute: string;
}

export interface TransitModeStyle {
  readonly mode: TransitMode;
  readonly label: string;
  readonly shortLabel: string;
  readonly color: string;
  readonly onColor: string;
  readonly softBgLight: string;
  readonly softBgDark: string;
  readonly softTextLight: string;
  readonly softTextDark: string;
  readonly iconName:
    | 'bus'
    | 'bus-side'
    | 'van-utility'
    | 'train'
    | 'subway-variant'
    | 'tram'
    | 'train-variant';
}

export const LIGHT_COLORS: ThemeColors = {
  background: '#F8FAFC',
  surface: '#FFFFFF',
  surfaceElevated: '#FFFFFF',
  surfaceMuted: '#EFF4FB',
  surfacePressed: '#E2EAF6',
  textPrimary: '#0F172A',
  textSecondary: '#334155',
  textMuted: '#475569',
  border: '#CBD5E1',
  borderSubtle: '#E2E8F0',
  primary: '#2563EB',
  onPrimary: '#FFFFFF',
  primarySoft: '#DBEAFE',
  onPrimarySoft: '#1E3A8A',
  accent: '#C2410C',
  onAccent: '#FFFFFF',
  success: '#15803D',
  onSuccess: '#FFFFFF',
  successSoft: '#DCFCE7',
  onSuccessSoft: '#14532D',
  warning: '#B45309',
  onWarning: '#FFFFFF',
  warningSoft: '#FEF3C7',
  onWarningSoft: '#78350F',
  danger: '#B91C1C',
  onDanger: '#FFFFFF',
  dangerSoft: '#FEE2E2',
  onDangerSoft: '#7F1D1D',
  scrim: 'rgba(15, 23, 42, 0.56)',
  sheetHandle: '#94A3B8',
  mapUserDot: '#2563EB',
  mapUserHalo: 'rgba(37, 99, 235, 0.22)',
  mapWalkRoute: '#334155',
} as const;

export const DARK_COLORS: ThemeColors = {
  background: '#0B1120',
  surface: '#111827',
  surfaceElevated: '#1E293B',
  surfaceMuted: '#1E293B',
  surfacePressed: '#293548',
  textPrimary: '#F8FAFC',
  textSecondary: '#CBD5E1',
  textMuted: '#A3B3C6',
  border: '#334155',
  borderSubtle: '#1F2937',
  primary: '#60A5FA',
  onPrimary: '#0B1120',
  primarySoft: '#1E3A5F',
  onPrimarySoft: '#DBEAFE',
  accent: '#FB923C',
  onAccent: '#0B1120',
  success: '#4ADE80',
  onSuccess: '#052E16',
  successSoft: '#14532D',
  onSuccessSoft: '#DCFCE7',
  warning: '#FBBF24',
  onWarning: '#0B1120',
  warningSoft: '#451A03',
  onWarningSoft: '#FDE68A',
  danger: '#F87171',
  onDanger: '#0B1120',
  dangerSoft: '#450A0A',
  onDangerSoft: '#FECACA',
  scrim: 'rgba(2, 6, 23, 0.74)',
  sheetHandle: '#475569',
  mapUserDot: '#60A5FA',
  mapUserHalo: 'rgba(96, 165, 250, 0.28)',
  mapWalkRoute: '#CBD5E1',
} as const;

// Warna resmi 6 moda (7 nilai mode) Jabodetabek sesuai PRD dan feed GTFS resmi.
export const TRANSIT_MODE_STYLES: Readonly<Record<TransitMode, TransitModeStyle>> = {
  tj_brt: {
    mode: 'tj_brt',
    label: 'TJ BRT',
    shortLabel: 'BRT',
    color: '#00529B',
    onColor: '#FFFFFF',
    softBgLight: '#DBEAFE',
    softBgDark: '#172554',
    softTextLight: '#003F77',
    softTextDark: '#BFDBFE',
    iconName: 'bus',
  },
  tj_non_brt: {
    mode: 'tj_non_brt',
    label: 'TJ Non-BRT',
    shortLabel: 'Non-BRT',
    color: '#0369A1',
    onColor: '#FFFFFF',
    softBgLight: '#E0F2FE',
    softBgDark: '#0C4A6E',
    softTextLight: '#075985',
    softTextDark: '#BAE6FD',
    iconName: 'bus-side',
  },
  mikrotrans: {
    mode: 'mikrotrans',
    label: 'Mikrotrans',
    shortLabel: 'JakLingko',
    color: '#0F766E',
    onColor: '#FFFFFF',
    softBgLight: '#CCFBF1',
    softBgDark: '#134E4A',
    softTextLight: '#115E59',
    softTextDark: '#99F6E4',
    iconName: 'van-utility',
  },
  krl: {
    mode: 'krl',
    label: 'KRL Commuter',
    shortLabel: 'KRL',
    color: '#D71920',
    onColor: '#FFFFFF',
    softBgLight: '#FEE2E2',
    softBgDark: '#450A0A',
    softTextLight: '#991B1B',
    softTextDark: '#FECACA',
    iconName: 'train',
  },
  mrt: {
    mode: 'mrt',
    label: 'MRT Jakarta',
    shortLabel: 'MRT',
    color: '#0055A5',
    onColor: '#FFFFFF',
    softBgLight: '#DBEAFE',
    softBgDark: '#172554',
    softTextLight: '#1E3A8A',
    softTextDark: '#BFDBFE',
    iconName: 'subway-variant',
  },
  lrt_jkt: {
    mode: 'lrt_jkt',
    label: 'LRT Jakarta',
    shortLabel: 'LRT JKT',
    color: '#E50012',
    onColor: '#FFFFFF',
    softBgLight: '#FFE4E6',
    softBgDark: '#4C0519',
    softTextLight: '#9F1239',
    softTextDark: '#FECDD3',
    iconName: 'tram',
  },
  lrt_jbk: {
    mode: 'lrt_jbk',
    label: 'LRT Jabodebek',
    shortLabel: 'LRT JBK',
    color: '#0E6938',
    onColor: '#FFFFFF',
    softBgLight: '#DCFCE7',
    softBgDark: '#052E16',
    softTextLight: '#14532D',
    softTextDark: '#BBF7D0',
    iconName: 'train-variant',
  },
} as const;

export const LRT_JABODEBEK_LINE_COLORS = {
  bekasi: '#0E6938',
  cibubur: '#20409A',
} as const;

// Skala spasi 4/8dp Android.
export const SPACING = {
  xs: 4,
  sm: 8,
  md: 12,
  lg: 16,
  xl: 24,
  xxl: 32,
  xxxl: 48,
} as const;

export const RADIUS = {
  sm: 8,
  md: 12,
  lg: 16,
  xl: 24,
  pill: 9999,
} as const;

export const TOUCH_TARGET = {
  minSize: 48,
  minGap: 8,
  hitSlop: { top: 8, bottom: 8, left: 8, right: 8 },
} as const;

export const ICON_SIZE = {
  sm: 16,
  md: 20,
  lg: 24,
} as const;

export const MOTION = {
  pressMs: 120,
  transitionMs: 180,
  sheetMs: 240,
  vehicleTickMs: 1500,
} as const;

export const MAP_ZOOM = {
  initial: 12,
  min: 9,
  max: 18,
  majorStopsMin: 12,
  minorRoutesAndStopsMin: 14,
  offlineTileMax: 14,
} as const;

export const JABODETABEK_DEFAULT_CENTER = {
  latitude: -6.1754,
  longitude: 106.8272,
} as const;

export const JABODETABEK_BBOX = {
  west: 106.2,
  south: -6.66,
  east: 107.23,
  north: -5.98,
} as const;

export const TYPOGRAPHY: Readonly<Record<string, TextStyle>> = {
  display: {
    fontSize: 24,
    lineHeight: 30,
    fontWeight: '700',
  },
  heading: {
    fontSize: 18,
    lineHeight: 24,
    fontWeight: '700',
  },
  title: {
    fontSize: 16,
    lineHeight: 22,
    fontWeight: '600',
  },
  body: {
    fontSize: 14,
    lineHeight: 20,
    fontWeight: '400',
  },
  bodyMedium: {
    fontSize: 14,
    lineHeight: 20,
    fontWeight: '500',
  },
  caption: {
    fontSize: 12,
    lineHeight: 16,
    fontWeight: '500',
  },
  micro: {
    fontSize: 11,
    lineHeight: 14,
    fontWeight: '600',
  },
  metric: {
    fontSize: 14,
    lineHeight: 20,
    fontWeight: '700',
    fontVariant: ['tabular-nums'],
  },
  metricLarge: {
    fontSize: 20,
    lineHeight: 26,
    fontWeight: '700',
    fontVariant: ['tabular-nums'],
  },
} as const;

export interface ThemeTokens {
  readonly scheme: ColorSchemeMode;
  readonly isDark: boolean;
  readonly colors: ThemeColors;
  readonly modes: Readonly<Record<TransitMode, TransitModeStyle>>;
  readonly spacing: typeof SPACING;
  readonly radius: typeof RADIUS;
  readonly touchTarget: typeof TOUCH_TARGET;
  readonly iconSize: typeof ICON_SIZE;
  readonly motion: typeof MOTION;
  readonly typography: typeof TYPOGRAPHY;
}

export const LIGHT_THEME: ThemeTokens = {
  scheme: 'light',
  isDark: false,
  colors: LIGHT_COLORS,
  modes: TRANSIT_MODE_STYLES,
  spacing: SPACING,
  radius: RADIUS,
  touchTarget: TOUCH_TARGET,
  iconSize: ICON_SIZE,
  motion: MOTION,
  typography: TYPOGRAPHY,
};

export const DARK_THEME: ThemeTokens = {
  scheme: 'dark',
  isDark: true,
  colors: DARK_COLORS,
  modes: TRANSIT_MODE_STYLES,
  spacing: SPACING,
  radius: RADIUS,
  touchTarget: TOUCH_TARGET,
  iconSize: ICON_SIZE,
  motion: MOTION,
  typography: TYPOGRAPHY,
};

export function getThemeTokens(scheme: ColorSchemeMode | null | undefined): ThemeTokens {
  return scheme === 'dark' ? DARK_THEME : LIGHT_THEME;
}

export function getTransitModeStyle(mode: TransitMode): TransitModeStyle {
  return TRANSIT_MODE_STYLES[mode];
}
