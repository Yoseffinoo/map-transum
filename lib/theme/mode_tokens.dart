import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/transit_models.dart';

class TransitModeStyle {
  const TransitModeStyle({
    required this.mode,
    required this.label,
    required this.shortLabel,
    required this.color,
    required this.onColor,
    required this.softBgLight,
    required this.softBgDark,
    required this.softTextLight,
    required this.softTextDark,
    required this.isRail,
  });

  final TransitMode mode;
  final String label;
  final String shortLabel;
  final Color color;
  final Color onColor;
  final Color softBgLight;
  final Color softBgDark;
  final Color softTextLight;
  final Color softTextDark;
  final bool isRail;

  String get hexColor => colorToHex(color);
}

const Map<TransitMode, TransitModeStyle> transitModeStyles =
    <TransitMode, TransitModeStyle>{
  TransitMode.tjBrt: TransitModeStyle(
    mode: TransitMode.tjBrt,
    label: 'TJ BRT',
    shortLabel: 'BRT',
    color: Color(0xFF00529B),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFDBEAFE),
    softBgDark: Color(0xFF172554),
    softTextLight: Color(0xFF003F77),
    softTextDark: Color(0xFFBFDBFE),
    isRail: false,
  ),
  TransitMode.tjNonBrt: TransitModeStyle(
    mode: TransitMode.tjNonBrt,
    label: 'TJ Non-BRT',
    shortLabel: 'Non-BRT',
    color: Color(0xFF0369A1),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFE0F2FE),
    softBgDark: Color(0xFF0C4A6E),
    softTextLight: Color(0xFF075985),
    softTextDark: Color(0xFFBAE6FD),
    isRail: false,
  ),
  TransitMode.mikrotrans: TransitModeStyle(
    mode: TransitMode.mikrotrans,
    label: 'Mikrotrans',
    shortLabel: 'JakLingko',
    color: Color(0xFF0F766E),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFCCFBF1),
    softBgDark: Color(0xFF134E4A),
    softTextLight: Color(0xFF115E59),
    softTextDark: Color(0xFF99F6E4),
    isRail: false,
  ),
  TransitMode.krl: TransitModeStyle(
    mode: TransitMode.krl,
    label: 'KRL Commuter',
    shortLabel: 'KRL',
    color: Color(0xFFD71920),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFFEE2E2),
    softBgDark: Color(0xFF450A0A),
    softTextLight: Color(0xFF991B1B),
    softTextDark: Color(0xFFFECACA),
    isRail: true,
  ),
  TransitMode.mrt: TransitModeStyle(
    mode: TransitMode.mrt,
    label: 'MRT Jakarta',
    shortLabel: 'MRT',
    color: Color(0xFF0055A5),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFDBEAFE),
    softBgDark: Color(0xFF172554),
    softTextLight: Color(0xFF1E3A8A),
    softTextDark: Color(0xFFBFDBFE),
    isRail: true,
  ),
  TransitMode.lrtJkt: TransitModeStyle(
    mode: TransitMode.lrtJkt,
    label: 'LRT Jakarta',
    shortLabel: 'LRT JKT',
    color: Color(0xFFC80010),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFFFE4E6),
    softBgDark: Color(0xFF4C0519),
    softTextLight: Color(0xFF9F1239),
    softTextDark: Color(0xFFFECDD3),
    isRail: true,
  ),
  TransitMode.lrtJbk: TransitModeStyle(
    mode: TransitMode.lrtJbk,
    label: 'LRT Jabodebek',
    shortLabel: 'LRT JBK',
    color: Color(0xFF0E6938),
    onColor: Color(0xFFFFFFFF),
    softBgLight: Color(0xFFDCFCE7),
    softBgDark: Color(0xFF052E16),
    softTextLight: Color(0xFF14532D),
    softTextDark: Color(0xFFBBF7D0),
    isRail: true,
  ),
};

const Color lrtJabodebekBekasiColor = Color(0xFF0E6938);
const Color lrtJabodebekCibuburColor = Color(0xFF20409A);

TransitModeStyle getTransitModeStyle(TransitMode mode) =>
    transitModeStyles[mode] ?? transitModeStyles[TransitMode.tjBrt]!;

// Skala spasi 4/8dp Android.
abstract final class TransumSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

abstract final class TransumRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double pill = 9999;
}

abstract final class TransumTouchTarget {
  static const double minSize = 48;
  static const double minGap = 8;
}

abstract final class TransumMotion {
  static const Duration press = Duration(milliseconds: 120);
  static const Duration transition = Duration(milliseconds: 180);
  static const Duration sheet = Duration(milliseconds: 240);
  static const Duration vehicleTick = Duration(milliseconds: 1500);
}

abstract final class TransumMapZoom {
  static const double initial = 12;
  static const double min = 9;
  static const double max = 18;
  static const double majorStopsMin = 12;
  static const double vehicleIconMin = 13;
  static const double minorRoutesAndStopsMin = 14;
  static const double offlineTileMax = 14;
}

const LatLon jabodetabekDefaultCenter = LatLon(
  latitude: -6.1754,
  longitude: 106.8272,
);

const ViewportBounds jabodetabekBbox = ViewportBounds(
  west: 106.20,
  south: -6.66,
  east: 107.23,
  north: -5.98,
);

final RegExp _hexRgbPattern = RegExp(r'^#?([0-9a-fA-F]{6})$');
final RegExp _hexArgbPattern = RegExp(r'^#?([0-9a-fA-F]{8})$');

/// Mengubah string warna hex (`#RRGGBB`, `RRGGBB`, atau `#AARRGGBB`) menjadi [Color].
/// Mengembalikan [fallback] bila input kosong atau formatnya rusak.
Color resolveValidHexColor(String? raw, Color fallback) {
  if (raw == null) return fallback;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return fallback;

  final rgbMatch = _hexRgbPattern.firstMatch(trimmed);
  if (rgbMatch != null) {
    final hex = rgbMatch.group(1)!;
    final parsed = int.tryParse('FF$hex', radix: 16);
    if (parsed != null) return Color(parsed);
  }

  final argbMatch = _hexArgbPattern.firstMatch(trimmed);
  if (argbMatch != null) {
    final hex = argbMatch.group(1)!;
    final parsed = int.tryParse(hex, radix: 16);
    if (parsed != null) return Color(parsed);
  }

  return fallback;
}

/// Menghitung rasio kontras WCAG 2.1 antara dua warna (rentang 1.0 sampai 21.0).
double contrastRatio(Color first, Color second) {
  final l1 = first.computeLuminance();
  final l2 = second.computeLuminance();
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

/// Memilih warna teks terang (`#FFFFFF`) atau gelap (`#0F172A`) yang memberi kontras tertinggi.
Color contrastingOnColor(Color background) {
  const lightText = Color(0xFFFFFFFF);
  const darkText = Color(0xFF0F172A);
  return contrastRatio(background, lightText) >=
          contrastRatio(background, darkText)
      ? lightText
      : darkText;
}

/// Mengonversi [Color] ke string hex `#RRGGBB` huruf kapital.
String colorToHex(Color color) {
  final rgb = color.toARGB32() & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
