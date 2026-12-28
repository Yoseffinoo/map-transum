import { memo } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type { BootstrapProgress } from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';

export interface BootstrapScreenProps {
  readonly progress: BootstrapProgress;
  readonly errorMessage: string | null;
  readonly onRetry: () => void;
  readonly theme: ThemeTokens;
}

interface StageStep {
  readonly id: BootstrapProgress['stage'];
  readonly label: string;
}

const BOOTSTRAP_STEPS: readonly StageStep[] = [
  { id: 'checking', label: 'Memeriksa salinan data offline' },
  { id: 'copying_sqlite', label: 'Menyiapkan jadwal 6 moda (transit.sqlite)' },
  { id: 'copying_pmtiles', label: 'Menyiapkan peta vektor Jabodetabek (PMTiles)' },
  { id: 'verifying', label: 'Memvalidasi integritas aset lokal' },
] as const;

const STAGE_ORDER: Readonly<Record<BootstrapProgress['stage'], number>> = {
  checking: 0,
  copying_sqlite: 1,
  copying_pmtiles: 2,
  verifying: 3,
  ready: 4,
};

function BootstrapScreenComponent({
  progress,
  errorMessage,
  onRetry,
  theme,
}: BootstrapScreenProps) {
  const insets = useSafeAreaInsets();
  const clampedProgress = Math.max(0, Math.min(1, progress.progress));
  const percent = Math.round(clampedProgress * 100);
  const currentOrder = STAGE_ORDER[progress.stage];

  return (
    <View
      style={[
        styles.container,
        {
          backgroundColor: theme.colors.background,
          paddingTop: insets.top + theme.spacing.xxl,
          paddingBottom: insets.bottom + theme.spacing.xl,
          paddingHorizontal: theme.spacing.xl,
        },
      ]}
    >
      <View style={styles.content}>
        <View
          style={[
            styles.brandBadge,
            {
              backgroundColor: theme.colors.primarySoft,
              borderRadius: theme.radius.xl,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="map-marker-path"
            size={36}
            color={theme.colors.primary}
            importantForAccessibility="no"
          />
        </View>

        <Text style={[theme.typography.display, styles.title, { color: theme.colors.textPrimary }]}>
          TransumMap Jabodetabek
        </Text>
        <Text
          style={[
            theme.typography.body,
            styles.subtitle,
            { color: theme.colors.textSecondary, marginTop: theme.spacing.sm },
          ]}
        >
          Menyiapkan peta vektor dan jadwal 6 moda untuk pemakaian offline mandiri tanpa server.
        </Text>

        <View
          style={[
            styles.card,
            {
              backgroundColor: theme.colors.surface,
              borderColor: theme.colors.border,
              borderRadius: theme.radius.lg,
              padding: theme.spacing.lg,
              marginTop: theme.spacing.xl,
            },
          ]}
        >
          <View style={styles.progressHeader}>
            <Text
              style={[
                theme.typography.bodyMedium,
                styles.progressMessage,
                { color: theme.colors.textPrimary },
              ]}
            >
              {progress.message}
            </Text>
            <Text style={[theme.typography.metric, { color: theme.colors.primary }]}>
              {percent}%
            </Text>
          </View>

          <View
            accessible
            accessibilityRole="progressbar"
            accessibilityValue={{ min: 0, max: 100, now: percent }}
            style={[
              styles.progressTrack,
              {
                backgroundColor: theme.colors.surfaceMuted,
                borderRadius: theme.radius.pill,
                marginTop: theme.spacing.md,
              },
            ]}
          >
            <View
              style={[
                styles.progressFill,
                {
                  width: `${percent}%`,
                  backgroundColor: errorMessage ? theme.colors.danger : theme.colors.primary,
                  borderRadius: theme.radius.pill,
                },
              ]}
            />
          </View>

          <View style={[styles.stepList, { marginTop: theme.spacing.lg, gap: theme.spacing.md }]}>
            {BOOTSTRAP_STEPS.map((step, index) => {
              const isDone = currentOrder > index;
              const isActive = currentOrder === index && !errorMessage;
              const iconName = isDone
                ? 'check-circle'
                : isActive
                  ? 'progress-clock'
                  : 'circle-outline';
              const iconColor = isDone
                ? theme.colors.success
                : isActive
                  ? theme.colors.primary
                  : theme.colors.textMuted;

              return (
                <View key={step.id} style={[styles.stepRow, { gap: theme.spacing.sm }]}>
                  <MaterialCommunityIcons
                    name={iconName}
                    size={theme.iconSize.md}
                    color={iconColor}
                    importantForAccessibility="no"
                  />
                  <Text
                    style={[
                      isActive ? theme.typography.bodyMedium : theme.typography.body,
                      styles.stepLabel,
                      {
                        color:
                          isDone || isActive
                            ? theme.colors.textPrimary
                            : theme.colors.textMuted,
                      },
                    ]}
                  >
                    {step.label}
                  </Text>
                </View>
              );
            })}
          </View>
        </View>

        {errorMessage ? (
          <View
            accessibilityRole="alert"
            style={[
              styles.errorCard,
              {
                backgroundColor: theme.colors.dangerSoft,
                borderColor: theme.colors.danger,
                borderRadius: theme.radius.md,
                padding: theme.spacing.lg,
                marginTop: theme.spacing.lg,
                gap: theme.spacing.md,
              },
            ]}
          >
            <View style={[styles.errorHeader, { gap: theme.spacing.sm }]}>
              <MaterialCommunityIcons
                name="alert-circle-outline"
                size={theme.iconSize.md}
                color={theme.colors.danger}
                importantForAccessibility="no"
              />
              <Text
                style={[
                  theme.typography.title,
                  styles.errorTitle,
                  { color: theme.colors.onDangerSoft },
                ]}
              >
                Gagal menyiapkan aset offline
              </Text>
            </View>
            <Text style={[theme.typography.body, { color: theme.colors.onDangerSoft }]}>
              {errorMessage}
            </Text>
            <Pressable
              onPress={onRetry}
              accessibilityRole="button"
              accessibilityLabel="Coba ulangi inisialisasi aset offline"
              android_ripple={{ color: theme.colors.scrim }}
              style={({ pressed }) => [
                styles.retryButton,
                {
                  minHeight: theme.touchTarget.minSize,
                  backgroundColor: theme.colors.primary,
                  borderRadius: theme.radius.md,
                  opacity: pressed ? 0.85 : 1,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="refresh"
                size={theme.iconSize.md}
                color={theme.colors.onPrimary}
                importantForAccessibility="no"
              />
              <Text style={[theme.typography.title, { color: theme.colors.onPrimary }]}>
                Coba Lagi
              </Text>
            </Pressable>
          </View>
        ) : null}
      </View>

      <Text
        style={[
          theme.typography.caption,
          styles.footerNote,
          { color: theme.colors.textMuted },
        ]}
      >
        Proses ini hanya berjalan sekali saat pembukaan perdana atau saat versi aset APK berubah.
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    justifyContent: 'space-between',
  },
  content: {
    width: '100%',
    maxWidth: 460,
    alignSelf: 'center',
  },
  brandBadge: {
    width: 68,
    height: 68,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 16,
  },
  title: {
    textAlign: 'left',
  },
  subtitle: {
    textAlign: 'left',
  },
  card: {
    borderWidth: 1,
  },
  progressHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 12,
  },
  progressMessage: {
    flex: 1,
  },
  progressTrack: {
    height: 10,
    width: '100%',
    overflow: 'hidden',
  },
  progressFill: {
    height: '100%',
  },
  stepList: {
    width: '100%',
  },
  stepRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  stepLabel: {
    flex: 1,
  },
  errorCard: {
    borderWidth: 1,
  },
  errorHeader: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  errorTitle: {
    flex: 1,
  },
  retryButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
  },
  footerNote: {
    textAlign: 'center',
    maxWidth: 460,
    alignSelf: 'center',
  },
});

export const BootstrapScreen = memo(BootstrapScreenComponent);
