import { memo, useMemo } from 'react';
import {
  ActivityIndicator,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import {
  ALL_TRANSIT_MODES,
  type DatasetStatus,
  type UpdateCheckResult,
} from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';
import { FreshnessBadge } from './FreshnessBadge';
import { formatBytes } from './format';

const MANDATORY_ATTRIBUTIONS: readonly string[] = [
  'Data TransJakarta: PT Transportasi Jakarta, lisensi CC BY 4.0.',
  'Data KRL, MRT, dan LRT: ModaHub by PetakPeta (modahub.petakpeta.com) dan © kontributor OpenStreetMap, ODbL 1.0.',
  'Font label peta offline: Noto Sans, lisensi SIL OFL 1.1.',
] as const;

export interface DataStatusModalProps {
  readonly visible: boolean;
  readonly status: DatasetStatus;
  readonly updateCheck: UpdateCheckResult | null;
  readonly isCheckingUpdate: boolean;
  readonly isDownloadingSqlite: boolean;
  readonly isDownloadingPmtiles: boolean;
  readonly downloadProgress: number | null;
  readonly updateMessage: string | null;
  readonly updateError: string | null;
  readonly canCheckRemoteUpdate: boolean;
  readonly theme: ThemeTokens;
  readonly onClose: () => void;
  readonly onCheckUpdate: () => void;
  readonly onDownloadSqlite: () => void;
  readonly onDownloadPmtiles: () => void;
}

function DataStatusModalComponent({
  visible,
  status,
  updateCheck,
  isCheckingUpdate,
  isDownloadingSqlite,
  isDownloadingPmtiles,
  downloadProgress,
  updateMessage,
  updateError,
  canCheckRemoteUpdate,
  theme,
  onClose,
  onCheckUpdate,
  onDownloadSqlite,
  onDownloadPmtiles,
}: DataStatusModalProps) {
  const insets = useSafeAreaInsets();
  const isBusy = isCheckingUpdate || isDownloadingSqlite || isDownloadingPmtiles;

  const attributionLines = useMemo(() => {
    const merged = new Set<string>(MANDATORY_ATTRIBUTIONS);
    for (const line of status.attributions) {
      const cleaned = line.trim();
      if (cleaned) {
        merged.add(cleaned);
      }
    }
    return Array.from(merged);
  }, [status.attributions]);

  const progressPercent =
    downloadProgress !== null ? Math.round(Math.max(0, Math.min(1, downloadProgress)) * 100) : null;

  return (
    <Modal
      visible={visible}
      transparent
      animationType="fade"
      statusBarTranslucent
      onRequestClose={onClose}
    >
      <View
        style={[
          styles.backdrop,
          {
            backgroundColor: theme.colors.scrim,
            paddingTop: insets.top + theme.spacing.lg,
            paddingBottom: insets.bottom + theme.spacing.lg,
            paddingHorizontal: theme.spacing.lg,
          },
        ]}
      >
        <View
          style={[
            styles.dialog,
            {
              backgroundColor: theme.colors.surfaceElevated,
              borderColor: theme.colors.border,
              borderRadius: theme.radius.lg,
            },
          ]}
        >
          <View
            style={[
              styles.header,
              {
                borderBottomColor: theme.colors.borderSubtle,
                paddingHorizontal: theme.spacing.lg,
                paddingVertical: theme.spacing.md,
              },
            ]}
          >
            <View style={styles.flexText}>
              <Text style={[theme.typography.heading, { color: theme.colors.textPrimary }]}>
                Status Data dan Lisensi
              </Text>
              <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                TransumMap Jabodetabek (Android Mandiri)
              </Text>
            </View>

            <Pressable
              onPress={onClose}
              accessibilityRole="button"
              accessibilityLabel="Tutup jendela status data dan lisensi"
              android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
              style={({ pressed }) => [
                styles.closeButton,
                {
                  width: theme.touchTarget.minSize,
                  height: theme.touchTarget.minSize,
                  borderRadius: theme.radius.pill,
                  backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceMuted,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="close"
                size={theme.iconSize.lg}
                color={theme.colors.textPrimary}
                importantForAccessibility="no"
              />
            </Pressable>
          </View>

          <ScrollView
            showsVerticalScrollIndicator={false}
            contentContainerStyle={[
              styles.scrollContent,
              {
                padding: theme.spacing.lg,
                gap: theme.spacing.lg,
              },
            ]}
          >
            <View
              style={[
                styles.sectionCard,
                {
                  backgroundColor: theme.colors.surface,
                  borderColor: theme.colors.borderSubtle,
                  borderRadius: theme.radius.md,
                  padding: theme.spacing.md,
                  gap: theme.spacing.sm,
                },
              ]}
            >
              <View style={styles.rowBetween}>
                <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                  Mode Sumber Data
                </Text>
                <FreshnessBadge freshness={status.freshness} theme={theme} />
              </View>
              <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
                {status.freshness === 'live'
                  ? 'Posisi armada menggunakan umpan langsung dari penyedia aktif.'
                  : 'Posisi armada dihitung secara lokal dari interpolasi jadwal GTFS dan headway resmi tanpa server.'}
              </Text>

              <View
                style={[
                  styles.divider,
                  { backgroundColor: theme.colors.borderSubtle, marginVertical: theme.spacing.xs },
                ]}
              />

              <View style={styles.rowBetween}>
                <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                  Versi jadwal (transit.sqlite)
                </Text>
                <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
                  {status.datasetVersion || 'Lokal'}
                </Text>
              </View>

              {status.builtAtUtc ? (
                <View style={styles.rowBetween}>
                  <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                    Dibangun (UTC)
                  </Text>
                  <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
                    {status.builtAtUtc}
                  </Text>
                </View>
              ) : null}

              <View style={styles.rowBetween}>
                <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                  Basemap vektor (PMTiles)
                </Text>
                <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
                  {status.pmtilesVersion || 'Bawaan APK (maxzoom 14)'}
                </Text>
              </View>

              {status.overridesApplied.length > 0 ? (
                <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                  Patch aktif: {status.overridesApplied.join(', ')}
                </Text>
              ) : null}
            </View>

            {Object.keys(status.countsByMode).length > 0 ? (
              <View
                style={[
                  styles.sectionCard,
                  {
                    backgroundColor: theme.colors.surface,
                    borderColor: theme.colors.borderSubtle,
                    borderRadius: theme.radius.md,
                    padding: theme.spacing.md,
                    gap: theme.spacing.sm,
                  },
                ]}
              >
                <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                  Cakupan 6 Moda Offline
                </Text>
                {ALL_TRANSIT_MODES.map((mode) => {
                  const summary = status.countsByMode[mode];
                  if (!summary) {
                    return null;
                  }
                  const modeStyle = theme.modes[mode];
                  return (
                    <View key={mode} style={styles.rowBetween}>
                      <View style={[styles.modeLabelRow, { gap: theme.spacing.sm }]}>
                        <View
                          style={[styles.modeDot, { backgroundColor: modeStyle.color }]}
                          importantForAccessibility="no"
                        />
                        <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
                          {modeStyle.label}
                        </Text>
                      </View>
                      <Text style={[theme.typography.metric, { color: theme.colors.textSecondary }]}>
                        {summary.routes} rute, {summary.boarding_stops} halte
                      </Text>
                    </View>
                  );
                })}
              </View>
            ) : null}

            <View
              style={[
                styles.sectionCard,
                {
                  backgroundColor: theme.colors.surface,
                  borderColor: theme.colors.borderSubtle,
                  borderRadius: theme.radius.md,
                  padding: theme.spacing.md,
                  gap: theme.spacing.md,
                },
              ]}
            >
              <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                Pembaruan Dataset Mandiri
              </Text>
              <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
                Unduhan memverifikasi checksum SHA-256 dan PRAGMA integrity_check sebelum mengganti database lokal secara atomik.
              </Text>

              <Pressable
                onPress={onCheckUpdate}
                disabled={isBusy || !canCheckRemoteUpdate}
                accessibilityRole="button"
                accessibilityState={{ disabled: isBusy || !canCheckRemoteUpdate }}
                accessibilityLabel="Periksa Pembaruan Data dari GitHub Releases"
                android_ripple={{ color: theme.colors.scrim }}
                style={({ pressed }) => [
                  styles.primaryButton,
                  {
                    minHeight: theme.touchTarget.minSize,
                    borderRadius: theme.radius.md,
                    backgroundColor:
                      isBusy || !canCheckRemoteUpdate
                        ? theme.colors.surfaceMuted
                        : theme.colors.primary,
                    opacity: isBusy || !canCheckRemoteUpdate ? 0.65 : pressed ? 0.85 : 1,
                  },
                ]}
              >
                {isCheckingUpdate ? (
                  <ActivityIndicator size="small" color={theme.colors.primary} />
                ) : (
                  <MaterialCommunityIcons
                    name="cloud-sync-outline"
                    size={theme.iconSize.md}
                    color={
                      isBusy || !canCheckRemoteUpdate
                        ? theme.colors.textMuted
                        : theme.colors.onPrimary
                    }
                    importantForAccessibility="no"
                  />
                )}
                <Text
                  style={[
                    theme.typography.title,
                    {
                      color:
                        isBusy || !canCheckRemoteUpdate
                          ? theme.colors.textMuted
                          : theme.colors.onPrimary,
                    },
                  ]}
                >
                  {isCheckingUpdate ? 'Memeriksa...' : 'Periksa Pembaruan Data'}
                </Text>
              </Pressable>

              {!canCheckRemoteUpdate ? (
                <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                  Repositori GitHub Releases belum dikonfigurasi pada build APK ini. Dataset bawaan tetap berfungsi penuh secara offline.
                </Text>
              ) : null}

              {progressPercent !== null ? (
                <View style={{ gap: theme.spacing.xs }}>
                  <View style={styles.rowBetween}>
                    <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
                      Mengunduh dan memverifikasi SHA-256...
                    </Text>
                    <Text style={[theme.typography.metric, { color: theme.colors.primary }]}>
                      {progressPercent}%
                    </Text>
                  </View>
                  <View
                    style={[
                      styles.progressTrack,
                      {
                        backgroundColor: theme.colors.surfaceMuted,
                        borderRadius: theme.radius.pill,
                      },
                    ]}
                  >
                    <View
                      style={[
                        styles.progressFill,
                        {
                          width: `${progressPercent}%`,
                          backgroundColor: theme.colors.primary,
                          borderRadius: theme.radius.pill,
                        },
                      ]}
                    />
                  </View>
                </View>
              ) : null}

              {updateMessage ? (
                <View
                  style={[
                    styles.statusBanner,
                    {
                      backgroundColor: theme.colors.successSoft,
                      borderRadius: theme.radius.sm,
                      padding: theme.spacing.sm,
                      gap: theme.spacing.sm,
                    },
                  ]}
                >
                  <MaterialCommunityIcons
                    name="check-circle-outline"
                    size={theme.iconSize.md}
                    color={theme.colors.success}
                    importantForAccessibility="no"
                  />
                  <Text
                    style={[
                      theme.typography.body,
                      styles.flexText,
                      { color: theme.colors.onSuccessSoft },
                    ]}
                  >
                    {updateMessage}
                  </Text>
                </View>
              ) : null}

              {updateError ? (
                <View
                  accessibilityRole="alert"
                  style={[
                    styles.statusBanner,
                    {
                      backgroundColor: theme.colors.dangerSoft,
                      borderRadius: theme.radius.sm,
                      padding: theme.spacing.sm,
                      gap: theme.spacing.sm,
                    },
                  ]}
                >
                  <MaterialCommunityIcons
                    name="alert-circle-outline"
                    size={theme.iconSize.md}
                    color={theme.colors.danger}
                    importantForAccessibility="no"
                  />
                  <Text
                    style={[
                      theme.typography.body,
                      styles.flexText,
                      { color: theme.colors.onDangerSoft },
                    ]}
                  >
                    {updateError} Database lokal sebelumnya tetap utuh dan dapat dipakai.
                  </Text>
                </View>
              ) : null}

              {updateCheck && updateCheck.hasUpdate ? (
                <View style={{ gap: theme.touchTarget.minGap }}>
                  <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
                    Tersedia versi {updateCheck.latestVersion} (saat ini {updateCheck.currentVersion})
                  </Text>

                  {updateCheck.sqliteNeedsUpdate ? (
                    <Pressable
                      onPress={onDownloadSqlite}
                      disabled={isBusy}
                      accessibilityRole="button"
                      accessibilityState={{ disabled: isBusy }}
                      accessibilityLabel="Unduh pembaruan jadwal transit.sqlite"
                      android_ripple={{ color: theme.colors.scrim }}
                      style={({ pressed }) => [
                        styles.primaryButton,
                        {
                          minHeight: theme.touchTarget.minSize,
                          borderRadius: theme.radius.md,
                          backgroundColor: theme.colors.accent,
                          opacity: isBusy ? 0.65 : pressed ? 0.85 : 1,
                        },
                      ]}
                    >
                      <MaterialCommunityIcons
                        name="database-arrow-down-outline"
                        size={theme.iconSize.md}
                        color={theme.colors.onAccent}
                        importantForAccessibility="no"
                      />
                      <Text style={[theme.typography.bodyMedium, { color: theme.colors.onAccent }]}>
                        Perbarui Jadwal ({formatBytes(updateCheck.manifest.sqlite.size_bytes)})
                      </Text>
                    </Pressable>
                  ) : null}

                  {updateCheck.pmtilesNeedsUpdate ? (
                    <Pressable
                      onPress={onDownloadPmtiles}
                      disabled={isBusy}
                      accessibilityRole="button"
                      accessibilityState={{ disabled: isBusy }}
                      accessibilityLabel="Unduh pembaruan basemap jabodetabek.pmtiles secara terpisah"
                      android_ripple={{ color: theme.colors.surfacePressed }}
                      style={({ pressed }) => [
                        styles.secondaryButton,
                        {
                          minHeight: theme.touchTarget.minSize,
                          borderRadius: theme.radius.md,
                          borderColor: theme.colors.border,
                          backgroundColor: pressed
                            ? theme.colors.surfacePressed
                            : theme.colors.surfaceMuted,
                          opacity: isBusy ? 0.65 : 1,
                        },
                      ]}
                    >
                      <MaterialCommunityIcons
                        name="map-outline"
                        size={theme.iconSize.md}
                        color={theme.colors.textPrimary}
                        importantForAccessibility="no"
                      />
                      <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
                        Perbarui Peta Dasar ({formatBytes(updateCheck.manifest.pmtiles.size_bytes)})
                      </Text>
                    </Pressable>
                  ) : null}
                </View>
              ) : null}
            </View>

            <View
              style={[
                styles.sectionCard,
                {
                  backgroundColor: theme.colors.surface,
                  borderColor: theme.colors.borderSubtle,
                  borderRadius: theme.radius.md,
                  padding: theme.spacing.md,
                  gap: theme.spacing.sm,
                },
              ]}
            >
              <View style={[styles.modeLabelRow, { gap: theme.spacing.sm }]}>
                <MaterialCommunityIcons
                  name="license"
                  size={theme.iconSize.md}
                  color={theme.colors.primary}
                  importantForAccessibility="no"
                />
                <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                  Atribusi dan Lisensi Data
                </Text>
              </View>
              {attributionLines.map((credit) => (
                <Text
                  key={credit}
                  style={[theme.typography.body, { color: theme.colors.textSecondary }]}
                >
                  {credit}
                </Text>
              ))}
            </View>
          </ScrollView>
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: {
    flex: 1,
    justifyContent: 'center',
  },
  dialog: {
    maxHeight: '92%',
    maxWidth: 520,
    width: '100%',
    alignSelf: 'center',
    borderWidth: 1,
    overflow: 'hidden',
    elevation: 16,
  },
  header: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    borderBottomWidth: 1,
    gap: 12,
  },
  closeButton: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  scrollContent: {
    flexGrow: 0,
  },
  sectionCard: {
    borderWidth: 1,
  },
  rowBetween: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 12,
  },
  divider: {
    height: 1,
    width: '100%',
  },
  modeLabelRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  modeDot: {
    width: 10,
    height: 10,
    borderRadius: 5,
  },
  primaryButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
  },
  secondaryButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
    borderWidth: 1,
  },
  progressTrack: {
    height: 8,
    width: '100%',
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
  },
  statusBanner: {
    flexDirection: 'row',
    alignItems: 'flex-start',
  },
  flexText: {
    flex: 1,
  },
});

export const DataStatusModal = memo(DataStatusModalComponent);
