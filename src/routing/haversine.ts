import type { ViewportBounds } from '../types/transit';

export const EARTH_RADIUS_METERS = 6_371_000;
export const WALK_ROUTE_FACTOR = 1.3;
export const DEFAULT_WALK_SPEED_MPS = 1.2;
export const MAX_TRANSFER_WALK_METERS = 500;
export const DEFAULT_TRANSFER_BUFFER_SEC = 30;
export const MIN_TRANSFER_WALK_SEC = 60;

const DEG_TO_RAD = Math.PI / 180;
const RAD_TO_DEG = 180 / Math.PI;

export interface WalkDurationOptions {
  readonly routeFactor?: number;
  readonly speedMps?: number;
  readonly transferBufferSec?: number;
  readonly minSec?: number;
}

// Menghitung jarak lingkaran besar (Haversine) dalam meter antara dua titik koordinat.
export function haversineDistanceMeters(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number,
): number {
  if (lat1 === lat2 && lon1 === lon2) {
    return 0;
  }

  const dLat = (lat2 - lat1) * DEG_TO_RAD;
  const dLon = (lon2 - lon1) * DEG_TO_RAD;
  const lat1Rad = lat1 * DEG_TO_RAD;
  const lat2Rad = lat2 * DEG_TO_RAD;

  const sinHalfLat = Math.sin(dLat * 0.5);
  const sinHalfLon = Math.sin(dLon * 0.5);
  const a =
    sinHalfLat * sinHalfLat +
    Math.cos(lat1Rad) * Math.cos(lat2Rad) * sinHalfLon * sinHalfLon;
  const clamped = a > 1 ? 1 : a < 0 ? 0 : a;
  return 2 * EARTH_RADIUS_METERS * Math.asin(Math.sqrt(clamped));
}

// Mengestimasi jarak jalan kaki nyata dengan faktor rute 1.3x terhadap garis lurus.
export function estimateWalkDistanceMeters(
  haversineMeters: number,
  routeFactor = WALK_ROUTE_FACTOR,
): number {
  if (!Number.isFinite(haversineMeters) || haversineMeters <= 0) {
    return 0;
  }
  return Math.round(haversineMeters * routeFactor);
}

// Mengestimasi durasi jalan kaki dalam detik dari jarak Haversine.
export function estimateWalkDurationSec(
  haversineMeters: number,
  options?: WalkDurationOptions,
): number {
  if (!Number.isFinite(haversineMeters) || haversineMeters <= 0) {
    return 0;
  }
  const routeFactor = options?.routeFactor ?? WALK_ROUTE_FACTOR;
  const speedMps = options?.speedMps ?? DEFAULT_WALK_SPEED_MPS;
  const bufferSec = options?.transferBufferSec ?? 0;
  const minSec = options?.minSec ?? 0;

  const walkDistM = estimateWalkDistanceMeters(haversineMeters, routeFactor);
  const rawSec = Math.ceil(walkDistM / speedMps) + bufferSec;
  return rawSec < minSec ? minSec : rawSec;
}

// Menghitung bounding box kasar sekitar titik pusat untuk memfilter query SQLite terindeks.
export function computeBoundingBox(
  latitude: number,
  longitude: number,
  radiusMeters: number,
): ViewportBounds {
  const safeRadius = Math.max(0, radiusMeters);
  const deltaLat = (safeRadius / EARTH_RADIUS_METERS) * RAD_TO_DEG;
  const cosLat = Math.max(1e-6, Math.cos(latitude * DEG_TO_RAD));
  const deltaLon = (safeRadius / (EARTH_RADIUS_METERS * cosLat)) * RAD_TO_DEG;

  return {
    south: Math.max(-90, latitude - deltaLat),
    north: Math.min(90, latitude + deltaLat),
    west: Math.max(-180, longitude - deltaLon),
    east: Math.min(180, longitude + deltaLon),
  };
}

// Menghitung arah kompas (0 sampai < 360 derajat searah jarum jam dari utara).
export function computeBearingDegrees(
  lat1: number,
  lon1: number,
  lat2: number,
  lon2: number,
): number {
  if (lat1 === lat2 && lon1 === lon2) {
    return 0;
  }

  const lat1Rad = lat1 * DEG_TO_RAD;
  const lat2Rad = lat2 * DEG_TO_RAD;
  const dLonRad = (lon2 - lon1) * DEG_TO_RAD;

  const y = Math.sin(dLonRad) * Math.cos(lat2Rad);
  const x =
    Math.cos(lat1Rad) * Math.sin(lat2Rad) -
    Math.sin(lat1Rad) * Math.cos(lat2Rad) * Math.cos(dLonRad);

  const bearing = Math.atan2(y, x) * RAD_TO_DEG;
  return (bearing + 360) % 360;
}

export function isPointInBounds(
  latitude: number,
  longitude: number,
  bounds: ViewportBounds,
): boolean {
  return (
    latitude >= bounds.south &&
    latitude <= bounds.north &&
    longitude >= bounds.west &&
    longitude <= bounds.east
  );
}
