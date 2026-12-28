import { memo, useCallback } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import { ALL_TRANSIT_MODES, type TransitMode } from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';

export interface ModeFilterBarProps {
  readonly activeModes: readonly TransitMode[];
  readonly onToggleMode: (mode: TransitMode) => void;
  readonly onResetAllModes?: () => void;
  readonly theme: ThemeTokens;
}

interface ModeChipProps {
  readonly mode: TransitMode;
  readonly active: boolean;
  readonly onToggle: (mode: TransitMode) => void;
  readonly theme: ThemeTokens;
}

const ModeChip = memo(function ModeChip({ mode, active, onToggle, theme }: ModeChipProps) {
  const modeStyle = theme.modes[mode];
  const handlePress = useCallback(() => {
    onToggle(mode);
  }, [mode, onToggle]);

  return (
    <Pressable
      onPress={handlePress}
      accessibilityRole="button"
      accessibilityState={{ selected: active }}
      accessibilityLabel={`Filter moda ${modeStyle.label}, ${active ? 'aktif' : 'nonaktif'}`}
      android_ripple={{ color: active ? theme.colors.scrim : theme.colors.surfacePressed }}
      style={({ pressed }) => [
        styles.chip,
        {
          minHeight: theme.touchTarget.minSize,
          minWidth: theme.touchTarget.minSize,
          borderRadius: theme.radius.pill,
          paddingHorizontal: theme.spacing.md,
          gap: theme.spacing.xs + 2,
          backgroundColor: active ? modeStyle.color : theme.colors.surfaceElevated,
          borderColor: active ? modeStyle.color : theme.colors.border,
          opacity: pressed ? 0.85 : 1,
        },
      ]}
    >
      {!active ? (
        <View
          style={[styles.modeDot, { backgroundColor: modeStyle.color }]}
          importantForAccessibility="no"
        />
      ) : null}
      <MaterialCommunityIcons
        name={modeStyle.iconName}
        size={theme.iconSize.sm}
        color={active ? modeStyle.onColor : theme.colors.textSecondary}
        importantForAccessibility="no"
      />
      <Text
        numberOfLines={1}
        style={[
          theme.typography.bodyMedium,
          { color: active ? modeStyle.onColor : theme.colors.textPrimary },
        ]}
      >
        {modeStyle.label}
      </Text>
    </Pressable>
  );
});

function ModeFilterBarComponent({
  activeModes,
  onToggleMode,
  onResetAllModes,
  theme,
}: ModeFilterBarProps) {
  const allSelected = activeModes.length === ALL_TRANSIT_MODES.length;

  return (
    <ScrollView
      horizontal
      showsHorizontalScrollIndicator={false}
      keyboardShouldPersistTaps="handled"
      contentContainerStyle={[
        styles.scrollContent,
        {
          paddingHorizontal: theme.spacing.lg,
          gap: theme.touchTarget.minGap,
        },
      ]}
    >
      {!allSelected && onResetAllModes ? (
        <Pressable
          onPress={onResetAllModes}
          accessibilityRole="button"
          accessibilityLabel="Tampilkan semua moda transportasi"
          android_ripple={{ color: theme.colors.surfacePressed }}
          style={({ pressed }) => [
            styles.chip,
            {
              minHeight: theme.touchTarget.minSize,
              minWidth: theme.touchTarget.minSize,
              borderRadius: theme.radius.pill,
              paddingHorizontal: theme.spacing.md,
              gap: theme.spacing.xs,
              backgroundColor: theme.colors.primarySoft,
              borderColor: theme.colors.primary,
              opacity: pressed ? 0.85 : 1,
            },
          ]}
        >
          <MaterialCommunityIcons
            name="layers-outline"
            size={theme.iconSize.sm}
            color={theme.colors.onPrimarySoft}
            importantForAccessibility="no"
          />
          <Text
            numberOfLines={1}
            style={[theme.typography.bodyMedium, { color: theme.colors.onPrimarySoft }]}
          >
            Semua
          </Text>
        </Pressable>
      ) : null}
      {ALL_TRANSIT_MODES.map((mode) => (
        <ModeChip
          key={mode}
          mode={mode}
          active={activeModes.includes(mode)}
          onToggle={onToggleMode}
          theme={theme}
        />
      ))}
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  scrollContent: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingVertical: 2,
  },
  chip: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
    elevation: 2,
  },
  modeDot: {
    width: 8,
    height: 8,
    borderRadius: 4,
  },
});

export const ModeFilterBar = memo(ModeFilterBarComponent);
