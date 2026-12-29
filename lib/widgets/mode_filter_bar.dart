import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';

/// Mengembalikan ikon vektor Material yang sesuai untuk setiap moda transportasi.
IconData transitModeIcon(TransitMode mode) => switch (mode) {
      TransitMode.tjBrt => Icons.directions_bus,
      TransitMode.tjNonBrt => Icons.directions_bus_outlined,
      TransitMode.mikrotrans => Icons.airport_shuttle,
      TransitMode.krl => Icons.train,
      TransitMode.mrt => Icons.subway,
      TransitMode.lrtJkt => Icons.tram,
      TransitMode.lrtJbk => Icons.tram,
    };

/// Label ringkas chip filter moda sesuai konsensus tampilan peta utama.
String transitModeChipLabel(TransitMode mode) => switch (mode) {
      TransitMode.tjBrt => 'TJ BRT',
      TransitMode.tjNonBrt => 'TJ Non-BRT',
      TransitMode.mikrotrans => 'Mikrotrans',
      TransitMode.krl => 'KRL',
      TransitMode.mrt => 'MRT',
      TransitMode.lrtJkt => 'LRT JKT',
      TransitMode.lrtJbk => 'LRT JBK',
    };

/// Baris chip filter horizontal untuk menyaring 7 moda transportasi Jabodetabek.
class ModeFilterBar extends StatelessWidget {
  const ModeFilterBar({
    super.key,
    required this.activeModes,
    required this.onToggleMode,
    this.onResetAllModes,
  });

  final List<TransitMode> activeModes;
  final ValueChanged<TransitMode> onToggleMode;
  final VoidCallback? onResetAllModes;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final allSelected = activeModes.length == TransitMode.allModes.length;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(
        horizontal: TransumSpacing.lg,
        vertical: 2,
      ),
      child: Row(
        children: <Widget>[
          if (!allSelected && onResetAllModes != null) ...<Widget>[
            _ModeActionChip(
              label: 'Semua',
              icon: Icons.layers_outlined,
              backgroundColor: ext.primarySoft,
              foregroundColor: ext.onPrimarySoft,
              borderColor: Theme.of(context).colorScheme.primary,
              onTap: onResetAllModes!,
            ),
            const SizedBox(width: TransumTouchTarget.minGap),
          ],
          for (var i = 0; i < TransitMode.allModes.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: TransumTouchTarget.minGap),
            _ModeFilterChip(
              mode: TransitMode.allModes[i],
              isActive: activeModes.contains(TransitMode.allModes[i]),
              onTap: () => onToggleMode(TransitMode.allModes[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeFilterChip extends StatelessWidget {
  const _ModeFilterChip({
    required this.mode,
    required this.isActive,
    required this.onTap,
  });

  final TransitMode mode;
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final style = getTransitModeStyle(mode);
    final chipLabel = transitModeChipLabel(mode);
    final bgColor = isActive ? style.color : ext.surfaceElevated;
    final fgColor = isActive ? style.onColor : ext.textPrimary;
    final iconColor = isActive ? style.onColor : ext.textSecondary;
    final borderColor = isActive ? style.color : ext.border;

    return Semantics(
      button: true,
      selected: isActive,
      label: 'Filter moda ${style.label}, ${isActive ? 'aktif' : 'nonaktif'}',
      child: Material(
        color: bgColor,
        elevation: isActive ? 2 : 1,
        shadowColor: Colors.black.withValues(alpha: 0.14),
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TransumTouchTarget.minSize,
              minWidth: TransumTouchTarget.minSize,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TransumSpacing.md,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (!isActive) ...<Widget>[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: style.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Icon(transitModeIcon(mode), size: 17, color: iconColor),
                  const SizedBox(width: 6),
                  Text(
                    chipLabel,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fgColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeActionChip extends StatelessWidget {
  const _ModeActionChip({
    required this.label,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.borderColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Tampilkan semua moda transportasi',
        child: Material(
          color: backgroundColor,
          elevation: 1,
          shadowColor: Colors.black.withValues(alpha: 0.14),
          shape: StadiumBorder(side: BorderSide(color: borderColor)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: TransumTouchTarget.minSize,
                minWidth: TransumTouchTarget.minSize,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: TransumSpacing.md,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: 17, color: foregroundColor),
                    const SizedBox(width: TransumSpacing.xs),
                    Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: foregroundColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
