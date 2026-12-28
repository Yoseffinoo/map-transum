import { memo } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import { MaterialCommunityIcons } from '@expo/vector-icons';
import type { DataFreshness } from '../types/transit';
import type { ThemeTokens } from '../theme/tokens';

export interface FreshnessBadgeProps {
  readonly freshness: DataFreshness;
  readonly theme: ThemeTokens;
  readonly compact?: boolean;
}

function FreshnessBadgeComponent({ freshness, theme, compact = false }: FreshnessBadgeProps) {
  const isLive = freshness === 'live';
  const backgroundColor = isLive ? theme.colors.successSoft : theme.colors.warningSoft;
  const textColor = isLive ? theme.colors.onSuccessSoft : theme.colors.onWarningSoft;
  const iconColor = isLive ? theme.colors.success : theme.colors.warning;
  const label = isLive ? 'Live' : 'Estimasi Jadwal';
  const iconName = isLive ? 'access-point' : 'clock-outline';

  return (
    <View
      accessible
      accessibilityRole="text"
      accessibilityLabel={`Sumber data: ${label}`}
      style={[
        styles.badge,
        {
          backgroundColor,
          borderRadius: theme.radius.pill,
          paddingHorizontal: compact ? theme.spacing.sm : theme.spacing.md,
          paddingVertical: compact ? theme.spacing.xs : 6,
          gap: theme.spacing.xs,
        },
      ]}
    >
      <MaterialCommunityIcons
        name={iconName}
        size={compact ? 14 : theme.iconSize.sm}
        color={iconColor}
        importantForAccessibility="no"
      />
      <Text
        numberOfLines={1}
        style={[
          compact ? theme.typography.micro : theme.typography.caption,
          { color: textColor },
        ]}
      >
        {label}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  badge: {
    flexDirection: 'row',
    alignItems: 'center',
    alignSelf: 'flex-start',
  },
});

export const FreshnessBadge = memo(FreshnessBadgeComponent);
