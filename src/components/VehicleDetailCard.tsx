import { memo, useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type { VehicleEstimate } from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';
import type { SelectedVehicleChannel } from '../map/TransitMapView';
import { FreshnessBadge } from './FreshnessBadge';
import {
  formatCompassDirection,
  formatIdr,
  formatWibTime,
  getContrastingOnColor,
  resolveValidColor,
} from './format';

export interface VehicleDetailCardProps {
  readonly vehicle: VehicleEstimate;
  readonly vehicleChannel?: SelectedVehicleChannel;
  readonly theme: ThemeTokens;
  readonly onClose: () => void;
  readonly onFocusVehicle?: (vehicle: VehicleEstimate) => void;
}

function VehicleDetailCardComponent({
  vehicle,
  vehicleChannel,
  theme,
  onClose,
  onFocusVehicle,
}: VehicleDetailCardProps) {
  const insets = useSafeAreaInsets();
  const [liveVehicle, setLiveVehicle] = useState<VehicleEstimate>(vehicle);

  useEffect(() => {
    setLiveVehicle(vehicle);
  }, [vehicle]);

  useEffect(() => {
    if (!vehicleChannel) {
      return;
    }
    return vehicleChannel.subscribe(vehicle.id, (updated) => {
      setLiveVehicle(updated);
    });
  }, [vehicle.id, vehicleChannel]);

  const modeStyle = theme.modes[liveVehicle.mode];
  const badgeColor = resolveValidColor(liveVehicle.routeColor, modeStyle.color);
  const badgeTextColor = getContrastingOnColor(badgeColor);
  const normalizedBearing = Math.round(((liveVehicle.bearing % 360) + 360) % 360);
  const routeCode = liveVehicle.routeShortName?.trim() || modeStyle.shortLabel;
  const routeTitle = liveVehicle.routeLongName?.trim() || modeStyle.label;
  const headsignText = liveVehicle.headsign.trim() || 'Tujuan akhir rute';

  const handleFocus = useCallback(() => {
    onFocusVehicle?.(liveVehicle);
  }, [liveVehicle, onFocusVehicle]);

  return (
    <View
      style={[
        styles.container,
        {
          backgroundColor: theme.colors.surface,
          borderColor: theme.colors.border,
          borderTopLeftRadius: theme.radius.xl,
          borderTopRightRadius: theme.radius.xl,
          paddingTop: theme.spacing.md,
          paddingHorizontal: theme.spacing.lg,
          paddingBottom: Math.max(insets.bottom, theme.spacing.lg) + theme.spacing.sm,
        },
      ]}
    >
      <View
        style={[styles.handle, { backgroundColor: theme.colors.sheetHandle }]}
        importantForAccessibility="no"
      />

      <View style={[styles.headerRow, { gap: theme.spacing.md }]}>
        <View style={styles.headerInfo}>
          <View style={[styles.badgeRow, { gap: theme.spacing.sm }]}>
            <View
              style={[
                styles.routeBadge,
                {
                  backgroundColor: badgeColor,
                  borderRadius: theme.radius.sm,
                  paddingHorizontal: theme.spacing.sm,
                  paddingVertical: theme.spacing.xs,
                  gap: theme.spacing.xs,
                },
              ]}
            >
              <MaterialCommunityIcons
                name={modeStyle.iconName}
                size={theme.iconSize.sm}
                color={badgeTextColor}
                importantForAccessibility="no"
              />
              <Text
                numberOfLines={1}
                style={[theme.typography.caption, { color: badgeTextColor }]}
              >
                {routeCode}
              </Text>
            </View>
            <FreshnessBadge freshness={liveVehicle.freshness} theme={theme} compact />
          </View>

          <Text
            numberOfLines={2}
            style={[
              theme.typography.heading,
              { color: theme.colors.textPrimary, marginTop: theme.spacing.sm },
            ]}
          >
            {routeTitle}
          </Text>

          <View style={[styles.headsignRow, { gap: theme.spacing.xs, marginTop: theme.spacing.xs }]}>
            <MaterialCommunityIcons
              name="arrow-right-circle-outline"
              size={theme.iconSize.sm}
              color={theme.colors.textSecondary}
              importantForAccessibility="no"
            />
            <Text
              numberOfLines={1}
              style={[
                theme.typography.bodyMedium,
                styles.flexText,
                { color: theme.colors.textSecondary },
              ]}
            >
              Arah {headsignText}
            </Text>
          </View>
        </View>

        <Pressable
          onPress={onClose}
          accessibilityRole="button"
          accessibilityLabel="Tutup detail kendaraan"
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

      <View
        style={[
          styles.metricsGrid,
          {
            backgroundColor: theme.colors.surfaceMuted,
            borderRadius: theme.radius.md,
            padding: theme.spacing.md,
            marginTop: theme.spacing.md,
            gap: theme.spacing.sm,
          },
        ]}
      >
        <View style={styles.metricItem}>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            Tarif dasar
          </Text>
          <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
            {formatIdr(liveVehicle.baseFareIdr)}
          </Text>
        </View>

        <View
          style={[styles.metricDivider, { backgroundColor: theme.colors.border }]}
          importantForAccessibility="no"
        />

        <View style={styles.metricItem}>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            Arah gerak
          </Text>
          <Text
            numberOfLines={1}
            style={[theme.typography.metric, { color: theme.colors.textPrimary }]}
          >
            {formatCompassDirection(liveVehicle.bearing)} ({normalizedBearing} deg)
          </Text>
        </View>

        <View
          style={[styles.metricDivider, { backgroundColor: theme.colors.border }]}
          importantForAccessibility="no"
        />

        <View style={styles.metricItem}>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            Pembaruan
          </Text>
          <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
            {formatWibTime(liveVehicle.updatedAtMs)}
          </Text>
        </View>
      </View>

      {liveVehicle.freshness === 'schedule_estimate' ? (
        <View
          style={[
            styles.noteBox,
            {
              backgroundColor: theme.colors.warningSoft,
              borderRadius: theme.radius.md,
              padding: theme.spacing.md,
              marginTop: theme.spacing.md,
              gap: theme.spacing.sm,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="information-outline"
            size={theme.iconSize.md}
            color={theme.colors.warning}
            importantForAccessibility="no"
          />
          <Text
            style={[
              theme.typography.caption,
              styles.flexText,
              { color: theme.colors.onWarningSoft },
            ]}
          >
            Posisi armada merupakan estimasi berdasarkan interpolasi jadwal dan headway resmi, bukan pelacakan GPS armada langsung.
          </Text>
        </View>
      ) : null}

      {onFocusVehicle ? (
        <Pressable
          onPress={handleFocus}
          accessibilityRole="button"
          accessibilityLabel={`Pusatkan peta ke armada ${routeTitle}`}
          android_ripple={{ color: theme.colors.scrim }}
          style={({ pressed }) => [
            styles.actionButton,
            {
              minHeight: theme.touchTarget.minSize,
              borderRadius: theme.radius.md,
              backgroundColor: theme.colors.primary,
              marginTop: theme.spacing.md,
              opacity: pressed ? 0.85 : 1,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="crosshairs-gps"
            size={theme.iconSize.md}
            color={theme.colors.onPrimary}
            importantForAccessibility="no"
          />
          <Text style={[theme.typography.title, { color: theme.colors.onPrimary }]}>
            Pusatkan ke Armada
          </Text>
        </Pressable>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    borderTopWidth: 1,
    borderLeftWidth: 1,
    borderRightWidth: 1,
    elevation: 10,
  },
  handle: {
    width: 40,
    height: 4,
    borderRadius: 2,
    alignSelf: 'center',
    marginBottom: 12,
  },
  headerRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    justifyContent: 'space-between',
  },
  headerInfo: {
    flex: 1,
  },
  badgeRow: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
  },
  routeBadge: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  headsignRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  flexText: {
    flex: 1,
  },
  closeButton: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  metricsGrid: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  metricItem: {
    flex: 1,
    gap: 2,
  },
  metricDivider: {
    width: 1,
    height: 30,
  },
  noteBox: {
    flexDirection: 'row',
    alignItems: 'flex-start',
  },
  actionButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
  },
});

export const VehicleDetailCard = memo(VehicleDetailCardComponent);
