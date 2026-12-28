import { memo, useCallback, useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  FlatList,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  View,
  type ListRenderItemInfo,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type {
  GeocodingResult,
  Itinerary,
  ItineraryLeg,
  LatLon,
  TripEndpoint,
} from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';
import { FreshnessBadge } from './FreshnessBadge';
import {
  formatDistance,
  formatDurationSec,
  formatGtfsClock,
  formatIdr,
  getContrastingOnColor,
  resolveValidColor,
} from './format';

const ItineraryListSeparator = memo(function ItineraryListSeparator() {
  return <View style={styles.listSeparator} />;
});

export type MapPickTarget = 'origin' | 'destination';

export interface TripPlannerSheetProps {
  readonly origin: TripEndpoint | null;
  readonly destination: TripEndpoint | null;
  readonly userLocation: LatLon | null;
  readonly itineraries: readonly Itinerary[];
  readonly selectedItineraryId: string | null;
  readonly isSearchingRoutes: boolean;
  readonly routeError: string | null;
  readonly pickingTarget: MapPickTarget | null;
  readonly theme: ThemeTokens;
  readonly onSetOrigin: (endpoint: TripEndpoint | null) => void;
  readonly onSetDestination: (endpoint: TripEndpoint | null) => void;
  readonly onSwapEndpoints: () => void;
  readonly onStartMapPick: (target: MapPickTarget) => void;
  readonly onCancelMapPick: () => void;
  readonly onSearchLocations: (query: string) => Promise<readonly GeocodingResult[]>;
  readonly onCalculateRoutes: () => void;
  readonly onSelectItinerary: (itineraryId: string) => void;
  readonly onClose: () => void;
}

interface SuggestionRowProps {
  readonly item: GeocodingResult;
  readonly theme: ThemeTokens;
  readonly onSelect: (item: GeocodingResult) => void;
}

const SuggestionRow = memo(function SuggestionRow({
  item,
  theme,
  onSelect,
}: SuggestionRowProps) {
  const isOffline = item.source === 'offline_stop';
  const handlePress = useCallback(() => {
    onSelect(item);
  }, [item, onSelect]);

  return (
    <Pressable
      onPress={handlePress}
      accessibilityRole="button"
      accessibilityLabel={`${item.name}, ${item.subtitle}, sumber ${isOffline ? 'halte offline' : 'alamat online'}`}
      android_ripple={{ color: theme.colors.surfacePressed }}
      style={({ pressed }) => [
        styles.suggestionRow,
        {
          minHeight: theme.touchTarget.minSize,
          backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surface,
          borderBottomColor: theme.colors.borderSubtle,
          paddingVertical: theme.spacing.sm,
          paddingHorizontal: theme.spacing.md,
          gap: theme.spacing.md,
        },
      ]}
    >
      <MaterialCommunityIcons
        name={isOffline ? 'bus-stop' : 'map-marker-outline'}
        size={theme.iconSize.md}
        color={isOffline ? theme.colors.primary : theme.colors.textSecondary}
        importantForAccessibility="no"
      />
      <View style={styles.flexText}>
        <Text
          numberOfLines={1}
          style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}
        >
          {item.name}
        </Text>
        <Text
          numberOfLines={1}
          style={[theme.typography.caption, { color: theme.colors.textMuted }]}
        >
          {item.subtitle}
        </Text>
      </View>
      <View
        style={[
          styles.sourceTag,
          {
            backgroundColor: isOffline ? theme.colors.primarySoft : theme.colors.surfaceMuted,
            borderRadius: theme.radius.sm,
            paddingHorizontal: theme.spacing.sm,
            paddingVertical: 2,
          },
        ]}
      >
        <Text
          style={[
            theme.typography.micro,
            { color: isOffline ? theme.colors.onPrimarySoft : theme.colors.textSecondary },
          ]}
        >
          {isOffline ? 'Offline' : 'Online'}
        </Text>
      </View>
    </Pressable>
  );
});

interface LegBreakdownProps {
  readonly leg: ItineraryLeg;
  readonly theme: ThemeTokens;
}

const LegBreakdownRow = memo(function LegBreakdownRow({ leg, theme }: LegBreakdownProps) {
  if (leg.kind === 'walk') {
    return (
      <View style={[styles.legDetailRow, { gap: theme.spacing.sm, paddingVertical: 6 }]}>
        <MaterialCommunityIcons
          name="walk"
          size={theme.iconSize.md}
          color={theme.colors.textSecondary}
          importantForAccessibility="no"
        />
        <View style={styles.flexText}>
          <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
            Jalan kaki ke {leg.toName}
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            {formatDistance(leg.distanceMeters)} ({formatDurationSec(leg.durationSec)})
          </Text>
        </View>
      </View>
    );
  }

  const modeStyle = theme.modes[leg.mode];
  const color = resolveValidColor(leg.routeColor, modeStyle.color);
  const badgeFg = getContrastingOnColor(color);

  return (
    <View
      style={[
        styles.transitLegCard,
        {
          borderLeftColor: color,
          backgroundColor: theme.colors.surfaceMuted,
          borderRadius: theme.radius.sm,
          padding: theme.spacing.sm,
          gap: theme.spacing.xs,
        },
      ]}
    >
      <View style={[styles.legHeaderRow, { gap: theme.spacing.sm }]}>
        <View
          style={[
            styles.legBadge,
            {
              backgroundColor: color,
              borderRadius: theme.radius.sm,
              paddingHorizontal: theme.spacing.sm,
              paddingVertical: 2,
              gap: theme.spacing.xs,
            },
          ]}
        >
          <MaterialCommunityIcons
            name={modeStyle.iconName}
            size={14}
            color={badgeFg}
            importantForAccessibility="no"
          />
          <Text style={[theme.typography.micro, { color: badgeFg }]}>
            {leg.routeShortName || modeStyle.shortLabel}
          </Text>
        </View>
        <Text
          numberOfLines={1}
          style={[theme.typography.bodyMedium, styles.flexText, { color: theme.colors.textPrimary }]}
        >
          {leg.headsign || leg.routeLongName}
        </Text>
        <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
          {formatIdr(leg.baseFareIdr)}
        </Text>
      </View>

      <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
        Naik: {leg.fromStopName} ({formatGtfsClock(leg.departureSec)} WIB)
      </Text>
      <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
        Turun: {leg.toStopName} ({formatGtfsClock(leg.arrivalSec)} WIB)
      </Text>
      <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
        {leg.stopCount} pemberhentian, durasi {formatDurationSec(leg.durationSec)}
        {leg.isFrequencyBased && leg.headwaySec
          ? `, headway tiap ${Math.max(1, Math.round(leg.headwaySec / 60))} mnt`
          : ''}
      </Text>
    </View>
  );
});

interface ItineraryCardProps {
  readonly item: Itinerary;
  readonly selected: boolean;
  readonly theme: ThemeTokens;
  readonly onSelect: (id: string) => void;
}

const ItineraryCard = memo(function ItineraryCard({
  item,
  selected,
  theme,
  onSelect,
}: ItineraryCardProps) {
  const handlePress = useCallback(() => {
    onSelect(item.id);
  }, [item.id, onSelect]);

  const transferText =
    item.transferCount === 0 ? 'Langsung' : `${item.transferCount} kali transit`;

  return (
    <Pressable
      onPress={handlePress}
      accessibilityRole="button"
      accessibilityState={{ selected }}
      accessibilityLabel={`Rute ${formatDurationSec(item.totalDurationSec)}, tarif dasar ${formatIdr(item.totalFareIdr)}, ${transferText}`}
      android_ripple={{ color: theme.colors.surfacePressed }}
      style={({ pressed }) => [
        styles.itineraryCard,
        {
          borderRadius: theme.radius.md,
          borderColor: selected ? theme.colors.primary : theme.colors.border,
          borderWidth: selected ? 2 : 1,
          backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surface,
          padding: theme.spacing.md,
          gap: theme.spacing.sm,
        },
      ]}
    >
      <View style={styles.itineraryTopRow}>
        <View style={styles.flexText}>
          <Text style={[theme.typography.metricLarge, { color: theme.colors.textPrimary }]}>
            {formatDurationSec(item.totalDurationSec)}
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
            {formatGtfsClock(item.departureSec)} s/d {formatGtfsClock(item.arrivalSec)} WIB
          </Text>
        </View>

        <View style={styles.itineraryFareCol}>
          <Text style={[theme.typography.metric, { color: theme.colors.textPrimary }]}>
            {formatIdr(item.totalFareIdr)}
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            {transferText}
          </Text>
        </View>
      </View>

      <View style={[styles.legSummaryStrip, { gap: theme.spacing.xs }]}>
        {item.legs.map((leg, index) => {
          if (leg.kind === 'walk') {
            return (
              <View
                key={`walk-${index}`}
                style={[
                  styles.walkMiniPill,
                  {
                    backgroundColor: theme.colors.surfaceMuted,
                    borderRadius: theme.radius.sm,
                    paddingHorizontal: 6,
                    paddingVertical: 3,
                  },
                ]}
              >
                <MaterialCommunityIcons
                  name="walk"
                  size={14}
                  color={theme.colors.textSecondary}
                  importantForAccessibility="no"
                />
                <Text style={[theme.typography.micro, { color: theme.colors.textSecondary }]}>
                  {formatDistance(leg.distanceMeters)}
                </Text>
              </View>
            );
          }

          const modeStyle = theme.modes[leg.mode];
          const badgeBg = resolveValidColor(leg.routeColor, modeStyle.color);
          const badgeFg = getContrastingOnColor(badgeBg);
          return (
            <View
              key={`transit-${leg.tripId}-${index}`}
              style={[
                styles.legBadge,
                {
                  backgroundColor: badgeBg,
                  borderRadius: theme.radius.sm,
                  paddingHorizontal: theme.spacing.sm,
                  paddingVertical: 3,
                  gap: 4,
                },
              ]}
            >
              <MaterialCommunityIcons
                name={modeStyle.iconName}
                size={13}
                color={badgeFg}
                importantForAccessibility="no"
              />
              <Text style={[theme.typography.micro, { color: badgeFg }]}>
                {leg.routeShortName || modeStyle.shortLabel}
              </Text>
            </View>
          );
        })}
      </View>

      <View style={styles.itineraryMetaFooter}>
        <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
          Total jalan kaki {formatDistance(item.totalWalkMeters)}
        </Text>
        <FreshnessBadge freshness={item.freshness} theme={theme} compact />
      </View>

      {selected ? (
        <View
          style={[
            styles.legListContainer,
            {
              borderTopColor: theme.colors.borderSubtle,
              paddingTop: theme.spacing.sm,
              gap: theme.spacing.sm,
            },
          ]}
        >
          {item.legs.map((leg, index) => (
            <LegBreakdownRow key={`detail-${index}`} leg={leg} theme={theme} />
          ))}
        </View>
      ) : null}
    </Pressable>
  );
});

function TripPlannerSheetComponent({
  origin,
  destination,
  userLocation,
  itineraries,
  selectedItineraryId,
  isSearchingRoutes,
  routeError,
  pickingTarget,
  theme,
  onSetOrigin,
  onSetDestination,
  onSwapEndpoints,
  onStartMapPick,
  onCancelMapPick,
  onSearchLocations,
  onCalculateRoutes,
  onSelectItinerary,
  onClose,
}: TripPlannerSheetProps) {
  const insets = useSafeAreaInsets();
  const [activeField, setActiveField] = useState<MapPickTarget | null>(null);
  const [queryText, setQueryText] = useState('');
  const [suggestions, setSuggestions] = useState<readonly GeocodingResult[]>([]);
  const [isLoadingSuggestions, setIsLoadingSuggestions] = useState(false);
  const searchRequestRef = useRef(0);

  useEffect(() => {
    if (!activeField) {
      return;
    }
    const trimmed = queryText.trim();
    if (trimmed.length < 2) {
      setSuggestions([]);
      setIsLoadingSuggestions(false);
      return;
    }

    const requestId = ++searchRequestRef.current;
    setIsLoadingSuggestions(true);
    const timer = setTimeout(() => {
      onSearchLocations(trimmed)
        .then((results) => {
          if (searchRequestRef.current === requestId) {
            setSuggestions(results);
          }
        })
        .catch(() => {
          if (searchRequestRef.current === requestId) {
            setSuggestions([]);
          }
        })
        .finally(() => {
          if (searchRequestRef.current === requestId) {
            setIsLoadingSuggestions(false);
          }
        });
    }, 260);

    return () => {
      clearTimeout(timer);
    };
  }, [activeField, onSearchLocations, queryText]);

  const openFieldEditor = useCallback(
    (field: MapPickTarget) => {
      setActiveField(field);
      const current = field === 'origin' ? origin : destination;
      setQueryText(current ? current.label : '');
      setSuggestions([]);
    },
    [destination, origin],
  );

  const handleUseMyLocation = useCallback(() => {
    if (!userLocation) {
      return;
    }
    const target = activeField ?? 'origin';
    const endpoint: TripEndpoint = {
      label: 'Lokasi Saya',
      latitude: userLocation.latitude,
      longitude: userLocation.longitude,
    };
    if (target === 'origin') {
      onSetOrigin(endpoint);
    } else {
      onSetDestination(endpoint);
    }
    setActiveField(null);
    setSuggestions([]);
  }, [activeField, onSetDestination, onSetOrigin, userLocation]);

  const handlePickFromMap = useCallback(() => {
    const target = activeField ?? (origin ? 'destination' : 'origin');
    setActiveField(null);
    setSuggestions([]);
    onStartMapPick(target);
  }, [activeField, onStartMapPick, origin]);

  const handleSelectSuggestion = useCallback(
    (item: GeocodingResult) => {
      const endpoint: TripEndpoint = {
        label: item.name,
        latitude: item.latitude,
        longitude: item.longitude,
        stopId: item.stopId,
      };
      if (activeField === 'destination') {
        onSetDestination(endpoint);
      } else {
        onSetOrigin(endpoint);
      }
      setActiveField(null);
      setQueryText('');
      setSuggestions([]);
    },
    [activeField, onSetDestination, onSetOrigin],
  );

  const renderSuggestion = useCallback(
    ({ item }: ListRenderItemInfo<GeocodingResult>) => (
      <SuggestionRow item={item} theme={theme} onSelect={handleSelectSuggestion} />
    ),
    [handleSelectSuggestion, theme],
  );

  const renderItinerary = useCallback(
    ({ item }: ListRenderItemInfo<Itinerary>) => (
      <ItineraryCard
        item={item}
        selected={item.id === selectedItineraryId}
        theme={theme}
        onSelect={onSelectItinerary}
      />
    ),
    [onSelectItinerary, selectedItineraryId, theme],
  );

  const suggestionKeyExtractor = useCallback((item: GeocodingResult) => item.id, []);
  const itineraryKeyExtractor = useCallback((item: Itinerary) => item.id, []);

  // Saat mode pilih titik di peta aktif, tampilkan banner ringkas agar peta tetap terbuka penuh.
  if (pickingTarget !== null) {
    return (
      <View
        style={[
          styles.pickBanner,
          {
            backgroundColor: theme.colors.surfaceElevated,
            borderColor: theme.colors.primary,
            borderTopLeftRadius: theme.radius.xl,
            borderTopRightRadius: theme.radius.xl,
            paddingTop: theme.spacing.lg,
            paddingHorizontal: theme.spacing.lg,
            paddingBottom: Math.max(insets.bottom, theme.spacing.lg),
            gap: theme.spacing.md,
          },
        ]}
      >
        <View style={[styles.pickBannerRow, { gap: theme.spacing.md }]}>
          <MaterialCommunityIcons
            name="map-marker-plus-outline"
            size={theme.iconSize.lg}
            color={theme.colors.primary}
            importantForAccessibility="no"
          />
          <View style={styles.flexText}>
            <Text style={[theme.typography.title, { color: theme.colors.textPrimary }]}>
              Ketuk peta untuk memilih titik {pickingTarget === 'origin' ? 'asal' : 'tujuan'}
            </Text>
            <Text style={[theme.typography.caption, { color: theme.colors.textSecondary }]}>
              Anda dapat mengetuk lokasi bebas di peta atau langsung mengetuk halte/stasiun.
            </Text>
          </View>
        </View>

        <Pressable
          onPress={onCancelMapPick}
          accessibilityRole="button"
          accessibilityLabel="Batalkan pilih titik di peta"
          android_ripple={{ color: theme.colors.surfacePressed }}
          style={({ pressed }) => [
            styles.secondaryButton,
            {
              minHeight: theme.touchTarget.minSize,
              borderRadius: theme.radius.md,
              borderColor: theme.colors.border,
              backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceMuted,
            },
          ]}
        >
          <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
            Batal
          </Text>
        </Pressable>
      </View>
    );
  }

  const canCalculate = Boolean(origin && destination) && !isSearchingRoutes;

  return (
    <KeyboardAvoidingView
      behavior={Platform.OS === 'android' ? undefined : 'padding'}
      style={[
        styles.sheet,
        {
          backgroundColor: theme.colors.surface,
          borderColor: theme.colors.border,
          borderTopLeftRadius: theme.radius.xl,
          borderTopRightRadius: theme.radius.xl,
          paddingTop: theme.spacing.md,
          paddingHorizontal: theme.spacing.lg,
          paddingBottom: Math.max(insets.bottom, theme.spacing.md),
        },
      ]}
    >
      <View
        style={[styles.handle, { backgroundColor: theme.colors.sheetHandle }]}
        importantForAccessibility="no"
      />

      <View style={[styles.headerRow, { marginBottom: theme.spacing.md }]}>
        <View style={styles.flexText}>
          <Text style={[theme.typography.heading, { color: theme.colors.textPrimary }]}>
            Perencana Rute A ke B
          </Text>
          <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
            Routing multimodal offline lintas 6 moda Jabodetabek
          </Text>
        </View>

        <Pressable
          onPress={onClose}
          accessibilityRole="button"
          accessibilityLabel="Tutup perencana rute"
          android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
          style={({ pressed }) => [
            styles.iconButton,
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

      <View style={[styles.inputsContainer, { gap: theme.spacing.sm }]}>
        <View style={[styles.inputsColumn, { gap: theme.spacing.sm }]}>
          <Pressable
            onPress={() => openFieldEditor('origin')}
            accessibilityRole="button"
            accessibilityLabel={`Titik asal: ${origin ? origin.label : 'belum dipilih'}`}
            android_ripple={{ color: theme.colors.surfacePressed }}
            style={({ pressed }) => [
              styles.fieldButton,
              {
                minHeight: theme.touchTarget.minSize,
                borderRadius: theme.radius.md,
                borderColor:
                  activeField === 'origin' ? theme.colors.primary : theme.colors.border,
                backgroundColor: pressed
                  ? theme.colors.surfacePressed
                  : theme.colors.surfaceMuted,
                paddingHorizontal: theme.spacing.md,
                gap: theme.spacing.sm,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="circle-slice-8"
              size={theme.iconSize.sm}
              color={theme.colors.primary}
              importantForAccessibility="no"
            />
            <Text
              numberOfLines={1}
              style={[
                theme.typography.bodyMedium,
                styles.flexText,
                { color: origin ? theme.colors.textPrimary : theme.colors.textMuted },
              ]}
            >
              {origin ? origin.label : 'Pilih titik asal...'}
            </Text>
          </Pressable>

          <Pressable
            onPress={() => openFieldEditor('destination')}
            accessibilityRole="button"
            accessibilityLabel={`Titik tujuan: ${destination ? destination.label : 'belum dipilih'}`}
            android_ripple={{ color: theme.colors.surfacePressed }}
            style={({ pressed }) => [
              styles.fieldButton,
              {
                minHeight: theme.touchTarget.minSize,
                borderRadius: theme.radius.md,
                borderColor:
                  activeField === 'destination' ? theme.colors.primary : theme.colors.border,
                backgroundColor: pressed
                  ? theme.colors.surfacePressed
                  : theme.colors.surfaceMuted,
                paddingHorizontal: theme.spacing.md,
                gap: theme.spacing.sm,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="map-marker"
              size={theme.iconSize.sm}
              color={theme.colors.accent}
              importantForAccessibility="no"
            />
            <Text
              numberOfLines={1}
              style={[
                theme.typography.bodyMedium,
                styles.flexText,
                { color: destination ? theme.colors.textPrimary : theme.colors.textMuted },
              ]}
            >
              {destination ? destination.label : 'Pilih titik tujuan...'}
            </Text>
          </Pressable>
        </View>

        <Pressable
          onPress={onSwapEndpoints}
          accessibilityRole="button"
          accessibilityLabel="Tukar titik asal dan tujuan"
          android_ripple={{ color: theme.colors.surfacePressed, borderless: true }}
          style={({ pressed }) => [
            styles.swapButton,
            {
              width: theme.touchTarget.minSize,
              height: theme.touchTarget.minSize,
              borderRadius: theme.radius.md,
              borderColor: theme.colors.border,
              backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceElevated,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="swap-vertical"
            size={theme.iconSize.lg}
            color={theme.colors.textPrimary}
            importantForAccessibility="no"
          />
        </Pressable>
      </View>

      {activeField ? (
        <View style={[styles.searchEditor, { marginTop: theme.spacing.sm, gap: theme.spacing.sm }]}>
          <View
            style={[
              styles.searchInputRow,
              {
                minHeight: theme.touchTarget.minSize,
                borderRadius: theme.radius.md,
                borderColor: theme.colors.primary,
                backgroundColor: theme.colors.surfaceElevated,
                paddingLeft: theme.spacing.md,
                paddingRight: theme.spacing.xs,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="magnify"
              size={theme.iconSize.md}
              color={theme.colors.textSecondary}
              importantForAccessibility="no"
            />
            <TextInput
              value={queryText}
              onChangeText={setQueryText}
              autoFocus
              returnKeyType="search"
              placeholder={
                activeField === 'origin'
                  ? 'Ketik nama halte, stasiun, atau alamat asal'
                  : 'Ketik nama halte, stasiun, atau alamat tujuan'
              }
              placeholderTextColor={theme.colors.textMuted}
              accessibilityLabel={
                activeField === 'origin' ? 'Kolom pencarian titik asal' : 'Kolom pencarian titik tujuan'
              }
              style={[
                theme.typography.body,
                styles.textInput,
                { color: theme.colors.textPrimary, marginLeft: theme.spacing.sm },
              ]}
            />
            <Pressable
              onPress={() => {
                setQueryText('');
                setSuggestions([]);
              }}
              accessibilityRole="button"
              accessibilityLabel="Bersihkan kata kunci pencarian"
              style={[
                styles.iconButton,
                { width: theme.touchTarget.minSize, height: theme.touchTarget.minSize },
              ]}
            >
              <MaterialCommunityIcons
                name="close-circle-outline"
                size={theme.iconSize.md}
                color={theme.colors.textMuted}
                importantForAccessibility="no"
              />
            </Pressable>
          </View>

          <View style={[styles.quickActionsRow, { gap: theme.touchTarget.minGap }]}>
            {userLocation ? (
              <Pressable
                onPress={handleUseMyLocation}
                accessibilityRole="button"
                accessibilityLabel="Gunakan lokasi GPS saat ini"
                android_ripple={{ color: theme.colors.surfacePressed }}
                style={({ pressed }) => [
                  styles.quickChip,
                  {
                    minHeight: theme.touchTarget.minSize,
                    borderRadius: theme.radius.pill,
                    borderColor: theme.colors.border,
                    backgroundColor: pressed
                      ? theme.colors.surfacePressed
                      : theme.colors.surfaceMuted,
                    paddingHorizontal: theme.spacing.md,
                    gap: theme.spacing.xs,
                  },
                ]}
              >
                <MaterialCommunityIcons
                  name="crosshairs-gps"
                  size={theme.iconSize.sm}
                  color={theme.colors.primary}
                  importantForAccessibility="no"
                />
                <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
                  Lokasi Saya
                </Text>
              </Pressable>
            ) : null}

            <Pressable
              onPress={handlePickFromMap}
              accessibilityRole="button"
              accessibilityLabel="Pilih titik langsung di peta"
              android_ripple={{ color: theme.colors.surfacePressed }}
              style={({ pressed }) => [
                styles.quickChip,
                {
                  minHeight: theme.touchTarget.minSize,
                  borderRadius: theme.radius.pill,
                  borderColor: theme.colors.border,
                  backgroundColor: pressed
                    ? theme.colors.surfacePressed
                    : theme.colors.surfaceMuted,
                  paddingHorizontal: theme.spacing.md,
                  gap: theme.spacing.xs,
                },
              ]}
            >
              <MaterialCommunityIcons
                name="map-marker-plus-outline"
                size={theme.iconSize.sm}
                color={theme.colors.primary}
                importantForAccessibility="no"
              />
              <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
                Pilih di Peta
              </Text>
            </Pressable>
          </View>

          {isLoadingSuggestions ? (
            <View style={[styles.centerBlock, { paddingVertical: theme.spacing.md }]}>
              <ActivityIndicator size="small" color={theme.colors.primary} />
            </View>
          ) : suggestions.length > 0 ? (
            <FlatList
              data={suggestions}
              renderItem={renderSuggestion}
              keyExtractor={suggestionKeyExtractor}
              keyboardShouldPersistTaps="handled"
              style={[
                styles.suggestionsList,
                {
                  borderColor: theme.colors.border,
                  borderRadius: theme.radius.md,
                },
              ]}
            />
          ) : queryText.trim().length >= 2 ? (
            <Text style={[theme.typography.caption, { color: theme.colors.textMuted }]}>
              Tidak ditemukan halte lokal atau alamat yang cocok. Coba ketik nama stasiun atau gunakan Pilih di Peta.
            </Text>
          ) : null}
        </View>
      ) : (
        <View style={[styles.actionBar, { marginTop: theme.spacing.md, gap: theme.touchTarget.minGap }]}>
          <Pressable
            onPress={handlePickFromMap}
            accessibilityRole="button"
            accessibilityLabel="Pilih titik asal atau tujuan di peta"
            android_ripple={{ color: theme.colors.surfacePressed }}
            style={({ pressed }) => [
              styles.secondaryButton,
              {
                minHeight: theme.touchTarget.minSize,
                borderRadius: theme.radius.md,
                borderColor: theme.colors.border,
                backgroundColor: pressed ? theme.colors.surfacePressed : theme.colors.surfaceMuted,
                paddingHorizontal: theme.spacing.md,
              },
            ]}
          >
            <MaterialCommunityIcons
              name="map-marker-plus-outline"
              size={theme.iconSize.md}
              color={theme.colors.textPrimary}
              importantForAccessibility="no"
            />
            <Text style={[theme.typography.bodyMedium, { color: theme.colors.textPrimary }]}>
              Pin Peta
            </Text>
          </Pressable>

          <Pressable
            onPress={onCalculateRoutes}
            disabled={!canCalculate}
            accessibilityRole="button"
            accessibilityState={{ disabled: !canCalculate }}
            accessibilityLabel="Cari rute perjalanan multimodal"
            android_ripple={{ color: theme.colors.scrim }}
            style={({ pressed }) => [
              styles.primaryButton,
              {
                minHeight: theme.touchTarget.minSize,
                borderRadius: theme.radius.md,
                backgroundColor: canCalculate ? theme.colors.primary : theme.colors.surfaceMuted,
                opacity: !canCalculate ? 0.65 : pressed ? 0.85 : 1,
              },
            ]}
          >
            {isSearchingRoutes ? (
              <ActivityIndicator size="small" color={theme.colors.onPrimary} />
            ) : (
              <MaterialCommunityIcons
                name="routes"
                size={theme.iconSize.md}
                color={canCalculate ? theme.colors.onPrimary : theme.colors.textMuted}
                importantForAccessibility="no"
              />
            )}
            <Text
              style={[
                theme.typography.title,
                { color: canCalculate ? theme.colors.onPrimary : theme.colors.textMuted },
              ]}
            >
              {isSearchingRoutes ? 'Menghitung...' : 'Cari Rute'}
            </Text>
          </Pressable>
        </View>
      )}

      {routeError ? (
        <View
          accessibilityRole="alert"
          style={[
            styles.errorBanner,
            {
              backgroundColor: theme.colors.dangerSoft,
              borderRadius: theme.radius.md,
              padding: theme.spacing.md,
              marginTop: theme.spacing.md,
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
          <Text style={[theme.typography.body, styles.flexText, { color: theme.colors.onDangerSoft }]}>
            {routeError}
          </Text>
        </View>
      ) : null}

      {!activeField && itineraries.length > 0 ? (
        <View style={[styles.resultsContainer, { marginTop: theme.spacing.md }]}>
          <Text
            style={[
              theme.typography.caption,
              { color: theme.colors.textMuted, marginBottom: theme.spacing.sm },
            ]}
          >
            Ditemukan {itineraries.length} opsi rute. Estimasi tarif memakai tarif dasar per moda.
          </Text>
          <FlatList
            data={itineraries}
            renderItem={renderItinerary}
            keyExtractor={itineraryKeyExtractor}
            showsVerticalScrollIndicator={false}
            style={styles.itinerariesList}
            ItemSeparatorComponent={ItineraryListSeparator}
            contentContainerStyle={{ paddingBottom: theme.spacing.sm }}
          />
        </View>
      ) : null}
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  sheet: {
    borderTopWidth: 1,
    borderLeftWidth: 1,
    borderRightWidth: 1,
    elevation: 12,
    maxHeight: '78%',
  },
  pickBanner: {
    borderTopWidth: 2,
    borderLeftWidth: 1,
    borderRightWidth: 1,
    elevation: 12,
  },
  pickBannerRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
  },
  handle: {
    width: 40,
    height: 4,
    borderRadius: 2,
    alignSelf: 'center',
    marginBottom: 10,
  },
  headerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 12,
  },
  iconButton: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  inputsContainer: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  inputsColumn: {
    flex: 1,
  },
  fieldButton: {
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
  },
  swapButton: {
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
  },
  searchEditor: {
    width: '100%',
  },
  searchInputRow: {
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1.5,
  },
  textInput: {
    flex: 1,
    paddingVertical: 10,
  },
  quickActionsRow: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    alignItems: 'center',
  },
  quickChip: {
    flexDirection: 'row',
    alignItems: 'center',
    borderWidth: 1,
  },
  suggestionsList: {
    maxHeight: 200,
    borderWidth: 1,
  },
  suggestionRow: {
    flexDirection: 'row',
    alignItems: 'center',
    borderBottomWidth: 1,
  },
  sourceTag: {
    alignSelf: 'center',
  },
  actionBar: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  secondaryButton: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    borderWidth: 1,
  },
  primaryButton: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 8,
    paddingHorizontal: 16,
  },
  errorBanner: {
    flexDirection: 'row',
    alignItems: 'flex-start',
  },
  resultsContainer: {
    flexShrink: 1,
  },
  itinerariesList: {
    maxHeight: 280,
  },
  itineraryCard: {
    width: '100%',
  },
  itineraryTopRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    justifyContent: 'space-between',
    gap: 12,
  },
  itineraryFareCol: {
    alignItems: 'flex-end',
  },
  legSummaryStrip: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    alignItems: 'center',
  },
  walkMiniPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
  },
  legBadge: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  itineraryMetaFooter: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  legListContainer: {
    borderTopWidth: 1,
  },
  legDetailRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  transitLegCard: {
    borderLeftWidth: 4,
  },
  legHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  centerBlock: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  flexText: {
    flex: 1,
  },
  listSeparator: {
    height: 8,
  },
});

export const TripPlannerSheet = memo(TripPlannerSheetComponent);
