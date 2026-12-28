import { memo, useCallback, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  Pressable,
  StyleSheet,
  Text,
  View,
  type ListRenderItemInfo,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type {
  DepartureEstimate,
  NearbyStopRecord,
  RouteRecord,
  StopRecord,
} from '../types/transit';
import { MAP_ZOOM, type ThemeTokens } from '../theme/tokens';
import { FreshnessBadge } from './FreshnessBadge';
import {
  formatDistance,
  formatEtaMinutes,
  formatGtfsClock,
  formatIdr,
  getContrastingOnColor,
  resolveValidColor,
} from './format';

const NearbyListSeparator = memo(function NearbyListSeparator() {
  return <View style={styles.listSeparator} />;
});

export interface NearbyStopsSheetProps {
  readonly nearbyStops: readonly NearbyStopRecord[];
  readonly selectedStop: StopRecord | null;
  readonly selectedStopRoutes: readonly RouteRecord[];
  readonly selectedStopDepartures: readonly DepartureEstimate[];
  readonly selectedStopDistanceMeters: number | null;
  readonly isLoadingNearby: boolean;
  readonly isLoadingStopDetail: boolean;
  readonly locationSourceLabel: string;
  readonly activeZoom: number;
  readonly theme: ThemeTokens;
  readonly onSelectStop: (stop: StopRecord) => void;
  readonly onClearSelectedStop: () => void;
  readonly onUseAsOrigin: (stop: StopRecord) => void;
  readonly onUseAsDestination: (stop: StopRecord) => void;
  readonly onRefreshNearby: () => void;
}

interface NearbyStopItemProps {
  readonly item: NearbyStopRecord;
  readonly theme: ThemeTokens;
  readonly onSelect: (stop: StopRecord) => void;
}

const NearbyStopRow = memo(function NearbyStopRow({
  item,
  theme,
  onSelect,
}: NearbyStopItemProps) {
  const modeStyle = theme.modes[item.primaryMode];
  const nextDep = item.nextDepartures[0];
  const visibleRoutes = item.routes.slice(0, 4);
  const extraRouteCount = Math.max(0, item.routes.length - visibleRoutes.length);

  const handlePress = useCallback(() => {
    onSelect(item);
  }, [item, onSelect]);

  return (
    <Pressable
      onPress={handlePress}
      accessibilityRole="button"
      accessibilityLabel={`Halte ${item.name}, ${modeStyle.label}, jarak ${formatDistance(item.distanceMeters)}${item.isPassThroughOnly ? ', hanya melintas' : ''}`}
      android_ripple={{ color: theme.colors.surfacePressed }}
      style={({ pressed }) => [
        styles.stopCard,
        {
          minHeight: theme.touchTarget.minSize,
          backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surface,
          borderColor: theme.colors.borderSubtle,
          borderRadius: theme.radius.md,
          padding: theme.spacing.md,
          gap: theme.spacing.sm,
        },
      ]}
    >
      <View style={[styles.stopHeaderRow, { gap: theme.spacing.sm }]}>
        <View
          style={[
            styles.modeIconBox,
            {
              backgroundColor: modeStyle.color,
              borderRadius: theme.radius.sm,
            },
          ]}
          importantForAccessibility="no"
        >
          <MaterialCommunityIcons
            name={modeStyle.iconName}
            size={theme.iconSize.md}
            color={modeStyle.onColor}
          />
        </View>

        <View style={styles.stopTitleBlock}>
          <Text
            numberOfLines={1}
            style={[theme.typography.title, { color: theme.colors.textPrimary }]}
          >
            {item.name}
          </Text>
          <View style={[styles.metaRow, { gap: theme.spacing.sm }]}>
            <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
              {modeStyle.label}
            </Text>
            <Text style={[theme.typography.metric, { color: theme.colors.textSecondary }]}>
              {formatDistance(item.distanceMeters)}
            </Text>
          </View>
        </View>

        <MaterialCommunityIcons
          name="chevron-right"
          size={theme.iconSize.md}
          color={theme.colors.textMuted}
          importantForAccessibility="no"
        />
      </View>

      {item.isPassThroughOnly ? (
        <View
          style={[
            styles.passThroughBadge,
            {
              backgroundColor: theme.colors.warningSoft,
              borderRadius: theme.radius.sm,
              paddingHorizontal: theme.spacing.sm,
              paddingVertical: theme.spacing.xs,
              gap: theme.spacing.xs,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="alert-circle-outline"
            size={14}
            color={theme.colors.warning}
            importantForAccessibility="no"
          />
          <Text style={[theme.typography.micro, { color: theme.colors.onWarningSoft }]}>
            Hanya melintas (tidak melayani naik atau turun)
          </Text>
        </View>
      ) : null}

      {visibleRoutes.length > 0 ? (
        <View style={[styles.routeChipRow, { gap: theme.spacing.xs }]}>
          {visibleRoutes.map((route) => {
            const rStyle = theme.modes[route.mode];
            const chipBg = resolveValidColor(route.color, rStyle.color);
            const chipFg = getContrastingOnColor(chipBg);
            return (
              <View
                key={route.id}
                style={[
                  styles.routeMiniChip,
                  {
                    backgroundColor: chipBg,
                    borderRadius: theme.radius.sm,
                    paddingHorizontal: theme.spacing.sm,
                    paddingVertical: 2,
                  },
                ]}
              >
                <Text
                  numberOfLines={1}
                  style={[theme.typography.micro, { color: chipFg }]}
                >
                  {route.shortName || rStyle.shortLabel}
                </Text>
              </View>
            );
          })}
          {extraRouteCount > 0 ? (
            <View
              style={[
                styles.routeMiniChip,
                {
                  backgroundColor: theme.colors.surfaceMuted,
                  borderRadius: theme.radius.sm,
                  paddingHorizontal: theme.spacing.sm,
                  paddingVertical: 2,
                },
              ]}
            >
              <Text style={[theme.typography.micro, { color: theme.colors.textSecondary }]}>
                +{extraRouteCount}
              </Text>
            </View>
          ) : null}
        </View>
      ) : null}

      {item.isPassThroughOnly ? null : nextDep ? (
        <View
          style={[
            styles.nextDepStrip,
            {
              backgroundColor: theme.colors.surfaceMuted,
              borderRadius: theme.radius.sm,
              paddingHorizontal: theme.spacing.sm,
              paddingVertical: 6,
              gap: theme.spacing.sm,
            },
          ]}
        >
          <Text
            numberOfLines={1}
            style={[theme.typography.caption, styles.flexText, { color: theme.colors.textSecondary }]}
          >
            {nextDep.routeShortName || theme.modes[nextDep.mode].shortLabel} ke {nextDep.headsign}
          </Text>
          <Text style={[theme.typography.metric, { color: theme.colors.primary }]}>
            {formatEtaMinutes(nextDep.etaMinutes)}
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            {formatIdr(nextDep.baseFareIdr)}
          </Text>
        </View>
      ) : (
        <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
          Tidak ada jadwal keberangkatan dalam waktu dekat
        </Text>
      )}
    </Pressable>
  );
});

interface DepartureRowProps {
  readonly item: DepartureEstimate;
  readonly theme: ThemeTokens;
}

const DepartureRow = memo(function DepartureRow({ item, theme }: DepartureRowProps) {
  const modeStyle = theme.modes[item.mode];
  const badgeColor = resolveValidColor(item.routeColor, modeStyle.color);
  const badgeTextColor = getContrastingOnColor(badgeColor);
  const restrictionLabel =
    item.pickupType === 1 && item.dropOffType === 1
      ? 'Hanya melintas'
      : item.pickupType === 1
        ? 'Hanya turun'
        : item.dropOffType === 1
          ? 'Hanya naik'
          : null;

  return (
    <View
      style={[
        styles.departureRow,
        {
          borderBottomColor: theme.colors.borderSubtle,
          paddingVertical: theme.spacing.md,
          gap: theme.spacing.md,
        },
      ]}
    >
      <View
        style={[
          styles.depRouteBadge,
          {
            backgroundColor: badgeColor,
            borderRadius: theme.radius.sm,
            paddingHorizontal: theme.spacing.sm,
            paddingVertical: theme.spacing.xs,
          },
        ]}
      >
        <Text numberOfLines={1} style={[theme.typography.caption, { color: badgeTextColor }]}>
          {item.routeShortName || modeStyle.shortLabel}
        </Text>
      </View>

      <View style={styles.stopTitleBlock}>
        <Text
          numberOfLines={1}
          style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}
        >
          {item.headsign || item.routeLongName}
        </Text>
        <View style={[styles.metaRow, { gap: theme.spacing.sm, marginTop: 2 }]}>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            {formatGtfsClock(item.departureSec)} WIB
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
            {formatIdr(item.baseFareIdr)}
          </Text>
          {item.isFrequencyBased && item.headwaySec ? (
            <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
              Tiap {Math.max(1, Math.round(item.headwaySec / 60))} mnt
            </Text>
          ) : null}
        </View>
        {restrictionLabel ? (
          <View
            style={[
              styles.inlineRestriction,
              {
                backgroundColor: theme.colors.warningSoft,
                borderRadius: theme.radius.sm,
                paddingHorizontal: 6,
                paddingVertical: 2,
                marginTop: theme.spacing.xs,
              },
            ]}
          >
            <Text style={[theme.typography.micro, { color: theme.colors.onWarningSoft }]}>
              {restrictionLabel}
            </Text>
          </View>
        ) : null}
      </View>

      <View style={styles.etaColumn}>
        <Text style={[theme.typography.metric, { color: theme.colors.primary }]}>
          {formatEtaMinutes(item.etaMinutes)}
        </Text>
      </View>
    </View>
  );
});

function NearbyStopsSheetComponent({
  nearbyStops,
  selectedStop,
  selectedStopRoutes,
  selectedStopDepartures,
  selectedStopDistanceMeters,
  isLoadingNearby,
  isLoadingStopDetail,
  locationSourceLabel,
  activeZoom,
  theme,
  onSelectStop,
  onClearSelectedStop,
  onUseAsOrigin,
  onUseAsDestination,
  onRefreshNearby,
}: NearbyStopsSheetProps) {
  const insets = useSafeAreaInsets();
  const [expanded, setExpanded] = useState(false);

  const toggleExpanded = useCallback(() => {
    setExpanded((prev) => !prev);
  }, []);

  const handleSetOrigin = useCallback(() => {
    if (selectedStop && !selectedStop.isPassThroughOnly) {
      onUseAsOrigin(selectedStop);
    }
  }, [onUseAsOrigin, selectedStop]);

  const handleSetDestination = useCallback(() => {
    if (selectedStop && !selectedStop.isPassThroughOnly) {
      onUseAsDestination(selectedStop);
    }
  }, [onUseAsDestination, selectedStop]);

  const renderNearbyItem = useCallback(
    ({ item }: ListRenderItemInfo<NearbyStopRecord>) => (
      <NearbyStopRow item={item} theme={theme} onSelect={onSelectStop} />
    ),
    [onSelectStop, theme],
  );

  const renderDepartureItem = useCallback(
    ({ item }: ListRenderItemInfo<DepartureEstimate>) => (
      <DepartureRow item={item} theme={theme} />
    ),
    [theme],
  );

  const nearbyKeyExtractor = useCallback((item: NearbyStopRecord) => String(item.id), []);
  const departureKeyExtractor = useCallback(
    (item: DepartureEstimate, index: number) => `${item.tripId}-${item.departureSec}-${index}`,
    [],
  );

  const sheetMaxHeight = selectedStop ? (expanded ? 470 : 340) : expanded ? 440 : 240;

  return (
    <View
      style={[
        styles.sheet,
        {
          maxHeight: sheetMaxHeight + insets.bottom,
          backgroundColor: theme.colors.surface,
          borderColor: theme.colors.border,
          borderTopLeftRadius: theme.radius.xl,
          borderTopRightRadius: theme.radius.xl,
          paddingBottom: Math.max(insets.bottom, theme.spacing.sm),
        },
      ]}
    >
      <View
        style={[
          styles.headerContainer,
          {
            paddingHorizontal: theme.spacing.lg,
          },
        ]}
      >
        <View
          style={[styles.handlePill, { backgroundColor: theme.colors.sheetHandle }]}
          importantForAccessibility="no"
        />

        {selectedStop ? (
          <View style={[styles.sheetHeaderRow, { gap: theme.touchTarget.minGap }]}>
            <Pressable
              onPress={onClearSelectedStop}
              accessibilityRole="button"
              accessibilityLabel="Kembali ke daftar halte terdekat"
              android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
              style={({ pressed }) => [
                styles.iconAction,
                {
                  width: theme.touchTarget.minSize,
                  height: theme.touchTarget.minSize,
                  borderRadius: theme.radius.pill,
                  backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceMuted,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="arrow-left"
                size={theme.iconSize.lg}
                color={theme.colors.textPrimary}
                importantForAccessibility="no"
              />
            </Pressable>

            <Pressable
              onPress={toggleExpanded}
              accessibilityRole="button"
              accessibilityLabel={
                expanded
                  ? `Ciutkan panel detail ${selectedStop.name}`
                  : `Perluas panel detail ${selectedStop.name}`
              }
              accessibilityState={{ expanded }}
              android_ripple={{ color: theme.colors.surfacePressed }}
              style={({ pressed }) => [
                styles.headerToggleButton,
                {
                  minHeight: theme.touchTarget.minSize,
                  borderRadius: theme.radius.md,
                  backgroundColor: pressed ? theme.colors.surfacePressed : 'transparent',
                  gap: theme.spacing.sm,
                },
              ]}
            >
              <View style={styles.stopTitleBlock}>
                <Text
                  numberOfLines={1}
                  style={[theme.typography.heading, { color: theme.colors.textPrimary }]}
                >
                  {selectedStop.name}
                </Text>
                <View style={[styles.metaRow, { gap: theme.spacing.sm }]}>
                  <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
                    {theme.modes[selectedStop.primaryMode].label}
                  </Text>
                  {selectedStopDistanceMeters !== null ? (
                    <Text style={[theme.typography.metric, { color: theme.colors.textMuted }]}>
                      {formatDistance(selectedStopDistanceMeters)}
                    </Text>
                  ) : null}
                </View>
              </View>

              <MaterialCommunityIcons
                name={expanded ? 'chevron-down' : 'chevron-up'}
                size={theme.iconSize.lg}
                color={theme.colors.textSecondary}
                importantForAccessibility="no"
              />
            </Pressable>
          </View>
        ) : (
          <View style={[styles.sheetHeaderRow, { gap: theme.touchTarget.minGap }]}>
            <Pressable
              onPress={toggleExpanded}
              accessibilityRole="button"
              accessibilityLabel={
                expanded
                  ? 'Ciutkan panel halte dan stasiun terdekat'
                  : 'Perluas panel halte dan stasiun terdekat'
              }
              accessibilityState={{ expanded }}
              android_ripple={{ color: theme.colors.surfacePressed }}
              style={({ pressed }) => [
                styles.headerToggleButton,
                {
                  minHeight: theme.touchTarget.minSize,
                  borderRadius: theme.radius.md,
                  backgroundColor: pressed ? theme.colors.surfacePressed : 'transparent',
                  gap: theme.spacing.sm,
                },
              ]}
            >
              <View style={styles.stopTitleBlock}>
                <Text style={[theme.typography.heading, { color: theme.colors.textPrimary }]}>
                  Halte dan Stasiun Terdekat
                </Text>
                <Text
                  numberOfLines={1}
                  style={[theme.typography.caption, { color: theme.colors.textMuted }]}
                >
                  {locationSourceLabel}
                </Text>
              </View>

              <MaterialCommunityIcons
                name={expanded ? 'chevron-down' : 'chevron-up'}
                size={theme.iconSize.lg}
                color={theme.colors.textSecondary}
                importantForAccessibility="no"
              />
            </Pressable>

            <Pressable
              onPress={onRefreshNearby}
              accessibilityRole="button"
              accessibilityLabel="Muat ulang daftar halte terdekat"
              android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
              style={({ pressed }) => [
                styles.iconAction,
                {
                  width: theme.touchTarget.minSize,
                  height: theme.touchTarget.minSize,
                  borderRadius: theme.radius.pill,
                  backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceMuted,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="refresh"
                size={theme.iconSize.md}
                color={theme.colors.textPrimary}
                importantForAccessibility="no"
              />
            </Pressable>
          </View>
        )}
      </View>

      {selectedStop ? (
        <View style={[styles.detailBody, { paddingHorizontal: theme.spacing.lg }]}>
          {selectedStop.isPassThroughOnly ? (
            <View
              accessibilityRole="alert"
              style={[
                styles.passThroughAlert,
                {
                  backgroundColor: theme.colors.warningSoft,
                  borderColor: theme.colors.warning,
                  borderRadius: theme.radius.md,
                  padding: theme.spacing.md,
                  marginBottom: theme.spacing.sm,
                  gap: theme.spacing.sm,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="alert-circle-outline"
                size={theme.iconSize.md}
                color={theme.colors.warning}
                importantForAccessibility="no"
              />
              <View style={styles.flexText}>
                <Text style={[theme.typography.bodyMedium, { color: theme.colors.onWarningSoft }]}>
                  Hanya melintas
                </Text>
                <Text style={[theme.typography.caption, { color: theme.colors.onWarningSoft }]}>
                  Halte atau stasiun ini tidak melayani naik maupun turun penumpang pada seluruh jadwal aktif dan tidak disarankan sebagai halte naik.
                </Text>
              </View>
            </View>
          ) : null}

          <View style={[styles.endpointActionRow, { gap: theme.touchTarget.minGap, marginBottom: theme.spacing.md }]}>
            <Pressable
              onPress={handleSetOrigin}
              disabled={selectedStop.isPassThroughOnly}
              accessibilityRole="button"
              accessibilityState={{ disabled: selectedStop.isPassThroughOnly }}
              accessibilityLabel={
                selectedStop.isPassThroughOnly
                  ? 'Tidak dapat dijadikan titik asal karena hanya melintas'
                  : `Jadikan ${selectedStop.name} sebagai titik asal`
              }
              android_ripple={{ color: theme.colors.scrim }}
              style={({ pressed }) => [
                styles.endpointButton,
                {
                  minHeight: theme.touchTarget.minSize,
                  borderRadius: theme.radius.md,
                  backgroundColor: selectedStop.isPassThroughOnly
                    ? theme.colors.surfaceMuted
                    : theme.colors.primary,
                  opacity: selectedStop.isPassThroughOnly ? 0.6 : pressed ? 0.85 : 1,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="map-marker-radius-outline"
                size={theme.iconSize.md}
                color={
                  selectedStop.isPassThroughOnly
                    ? theme.colors.textMuted
                    : theme.colors.onPrimary
                }
                importantForAccessibility="no"
              />
              <Text
                numberOfLines={1}
                style={[
                  theme.typography.bodyMedium,
                  {
                    color: selectedStop.isPassThroughOnly
                      ? theme.colors.textMuted
                      : theme.colors.onPrimary,
                  },
                ]}
              >
                Jadikan Asal
              </Text>
            </Pressable>

            <Pressable
              onPress={handleSetDestination}
              disabled={selectedStop.isPassThroughOnly}
              accessibilityRole="button"
              accessibilityState={{ disabled: selectedStop.isPassThroughOnly }}
              accessibilityLabel={
                selectedStop.isPassThroughOnly
                  ? 'Tidak dapat dijadikan titik tujuan karena hanya melintas'
                  : `Jadikan ${selectedStop.name} sebagai titik tujuan`
              }
              android_ripple={{ color: theme.colors.surfacePressed }}
              style={({ pressed }) => [
                styles.endpointButton,
                {
                  minHeight: theme.touchTarget.minSize,
                  borderRadius: theme.radius.md,
                  borderWidth: 1,
                  borderColor: selectedStop.isPassThroughOnly
                    ? theme.colors.borderSubtle
                    : theme.colors.border,
                  backgroundColor: selectedStop.isPassThroughOnly
                    ? theme.colors.surfaceMuted
                    : pressed
                      ? theme.colors.surfacePressed
                      : theme.colors.surfaceElevated,
                  opacity: selectedStop.isPassThroughOnly ? 0.6 : 1,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="flag-checkered"
                size={theme.iconSize.md}
                color={
                  selectedStop.isPassThroughOnly
                    ? theme.colors.textMuted
                    : theme.colors.textPrimary
                }
                importantForAccessibility="no"
              />
              <Text
                numberOfLines={1}
                style={[
                  theme.typography.bodyMedium,
                  {
                    color: selectedStop.isPassThroughOnly
                      ? theme.colors.textMuted
                      : theme.colors.textPrimary,
                  },
                ]}
              >
                Jadikan Tujuan
              </Text>
            </Pressable>
          </View>

          {selectedStop.isPassThroughOnly ? (
            <View style={[styles.emptyBlock, { paddingVertical: theme.spacing.sm, gap: theme.spacing.sm }]}>
              <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                Rute yang Melintas
              </Text>
              {isLoadingStopDetail ? (
                <View style={[styles.centerState, { paddingVertical: theme.spacing.md }]}>
                  <ActivityIndicator size="small" color={theme.colors.primary} />
                </View>
              ) : selectedStopRoutes.length > 0 ? (
                <View style={[styles.routeChipRow, { gap: theme.spacing.xs }]}>
                  {selectedStopRoutes.map((route) => {
                    const rStyle = theme.modes[route.mode];
                    const routeBg = resolveValidColor(route.color, rStyle.color);
                    const routeFg = getContrastingOnColor(routeBg);
                    return (
                      <View
                        key={route.id}
                        style={[
                          styles.routeMiniChip,
                          {
                            backgroundColor: routeBg,
                            borderRadius: theme.radius.sm,
                            paddingHorizontal: theme.spacing.sm,
                            paddingVertical: 4,
                          },
                        ]}
                      >
                        <Text style={[theme.typography.micro, { color: routeFg }]}>
                          {route.shortName || rStyle.shortLabel} ({formatIdr(route.baseFareIdr)})
                        </Text>
                      </View>
                    );
                  })}
                </View>
              ) : (
                <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
                  Armada melintas langsung di titik ini tanpa pemberhentian naik atau turun penumpang.
                </Text>
              )}
            </View>
          ) : (
            <>
              <View style={[styles.sectionHeaderRow, { marginBottom: theme.spacing.xs }]}>
                <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
                  Keberangkatan Berikutnya
                </Text>
                <FreshnessBadge
                  freshness={selectedStopDepartures[0]?.freshness ?? 'schedule_estimate'}
                  theme={theme}
                  compact
                />
              </View>

              {isLoadingStopDetail ? (
                <View style={[styles.centerState, { paddingVertical: theme.spacing.xl }]}>
                  <ActivityIndicator size="small" color={theme.colors.primary} />
                </View>
              ) : selectedStopDepartures.length > 0 ? (
                <FlatList
                  data={selectedStopDepartures}
                  renderItem={renderDepartureItem}
                  keyExtractor={departureKeyExtractor}
                  showsVerticalScrollIndicator={false}
                  style={styles.listFlex}
                  contentContainerStyle={{ paddingBottom: theme.spacing.md }}
                />
              ) : (
                <View
                  style={[styles.emptyBlock, { paddingVertical: theme.spacing.md, gap: theme.spacing.sm }]}
                >
                  <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
                    Tidak ada jadwal keberangkatan aktif dalam 90 menit ke depan.
                  </Text>
                  {selectedStopRoutes.length > 0 ? (
                    <View style={[styles.routeChipRow, { gap: theme.spacing.xs }]}>
                      {selectedStopRoutes.map((route) => {
                        const rStyle = theme.modes[route.mode];
                        const routeBg = resolveValidColor(route.color, rStyle.color);
                        const routeFg = getContrastingOnColor(routeBg);
                        return (
                          <View
                            key={route.id}
                            style={[
                              styles.routeMiniChip,
                              {
                                backgroundColor: routeBg,
                                borderRadius: theme.radius.sm,
                                paddingHorizontal: theme.spacing.sm,
                                paddingVertical: 4,
                              },
                            ]}
                          >
                            <Text style={[theme.typography.micro, { color: routeFg }]}>
                              {route.shortName || rStyle.shortLabel} ({formatIdr(route.baseFareIdr)})
                            </Text>
                          </View>
                        );
                      })}
                    </View>
                  ) : null}
                </View>
              )}
            </>
          )}
        </View>
      ) : (
        <View style={[styles.detailBody, { paddingHorizontal: theme.spacing.lg }]}>
          {activeZoom < MAP_ZOOM.minorRoutesAndStopsMin ? (
            <View
              style={[
                styles.zoomHint,
                {
                  backgroundColor: theme.colors.surfaceMuted,
                  borderRadius: theme.radius.sm,
                  paddingHorizontal: theme.spacing.sm,
                  paddingVertical: 6,
                  marginBottom: theme.spacing.sm,
                  gap: theme.spacing.xs,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="magnify-plus-outline"
                size={theme.iconSize.sm}
                color={theme.colors.textSecondary}
                importantForAccessibility="no"
              />
              <Text
                numberOfLines={2}
                style={[
                  theme.typography.caption,
                  styles.flexText,
                  { color: theme.colors.textSecondary },
                ]}
              >
                Perbesar peta (zoom 14+) untuk menampilkan rute dan halte Mikrotrans serta Non-BRT.
              </Text>
            </View>
          ) : null}

          {isLoadingNearby ? (
            <View style={[styles.centerState, { paddingVertical: theme.spacing.xl, gap: theme.spacing.sm }]}>
              <ActivityIndicator size="small" color={theme.colors.primary} />
              <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
                Mencari halte dan stasiun terdekat...
              </Text>
            </View>
          ) : nearbyStops.length === 0 ? (
            <View style={[styles.centerState, { paddingVertical: theme.spacing.lg, gap: theme.spacing.xs }]}>
              <MaterialCommunityIcons
                name="map-marker-off-outline"
                size={theme.iconSize.lg}
                color={theme.colors.textMuted}
                importantForAccessibility="no"
              />
              <Text style={[theme.typography.body, { color: theme.colors.textSecondary }]}>
                Belum ada halte aktif di sekitar area ini untuk moda yang dipilih.
              </Text>
            </View>
          ) : (
            <FlatList
              data={nearbyStops}
              renderItem={renderNearbyItem}
              keyExtractor={nearbyKeyExtractor}
              showsVerticalScrollIndicator={false}
              style={styles.listFlex}
              ItemSeparatorComponent={NearbyListSeparator}
              contentContainerStyle={{ paddingBottom: theme.spacing.md }}
            />
          )}
        </View>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  sheet: {
    borderTopWidth: 1,
    borderLeftWidth: 1,
    borderRightWidth: 1,
    elevation: 10,
    overflow: 'hidden',
  },
  headerContainer: {
    paddingTop: 8,
    paddingBottom: 10,
  },
  headerToggleButton: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 4,
  },
  handlePill: {
    width: 40,
    height: 4,
    borderRadius: 2,
    alignSelf: 'center',
    marginBottom: 8,
  },
  sheetHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  iconAction: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  detailBody: {
    flexShrink: 1,
  },
  listFlex: {
    flexGrow: 0,
  },
  stopCard: {
    borderWidth: 1,
  },
  stopHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  modeIconBox: {
    width: 36,
    height: 36,
    alignItems: 'center',
    justifyContent: 'center',
  },
  stopTitleBlock: {
    flex: 1,
    minWidth: 0,
  },
  metaRow: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
  },
  passThroughBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    alignSelf: 'flex-start',
  },
  passThroughAlert: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    borderWidth: 1,
  },
  routeChipRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    alignItems: 'center',
  },
  routeMiniChip: {
    alignSelf: 'flex-start',
  },
  nextDepStrip: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  flexText: {
    flex: 1,
  },
  endpointActionRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  endpointButton: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    paddingHorizontal: 12,
  },
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  departureRow: {
    flexDirection: 'row',
    alignItems: 'center',
    borderBottomWidth: 1,
  },
  depRouteBadge: {
    minWidth: 52,
    alignItems: 'center',
    justifyContent: 'center',
  },
  inlineRestriction: {
    alignSelf: 'flex-start',
  },
  etaColumn: {
    alignItems: 'flex-end',
    justifyContent: 'center',
  },
  zoomHint: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  centerState: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  emptyBlock: {
    width: '100%',
  },
  listSeparator: {
    height: 8,
  },
});

export const NearbyStopsSheet = memo(NearbyStopsSheetComponent);
