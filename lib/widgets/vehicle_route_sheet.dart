import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';
import 'formatters.dart';
import 'freshness_badge.dart';
import 'mode_filter_bar.dart';

/// Sheet detail armada terpilih beserta daftar seluruh pemberhentian ke depan.
class VehicleRouteSheet extends StatelessWidget {
  const VehicleRouteSheet({
    super.key,
    required this.vehicle,
    required this.detail,
    required this.isLoading,
    required this.scrollController,
    required this.onClose,
    required this.onFocusVehicle,
    required this.onSelectUpcomingStop,
  });

  final VehicleEstimate vehicle;
  final VehicleRouteDetail? detail;
  final bool isLoading;
  final ScrollController scrollController;
  final VoidCallback onClose;
  final VoidCallback onFocusVehicle;
  final ValueChanged<UpcomingStop> onSelectUpcomingStop;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final activeVehicle = detail?.vehicle ?? vehicle;
    final modeStyle = getTransitModeStyle(activeVehicle.mode);
    final corridorColor = resolveValidHexColor(
      activeVehicle.routeColor,
      modeStyle.color,
    );
    final onCorridor = contrastingOnColor(corridorColor);
    final routeCode = activeVehicle.routeShortName.trim().isNotEmpty
        ? activeVehicle.routeShortName.trim()
        : modeStyle.shortLabel;
    final routeTitle = activeVehicle.routeLongName?.trim().isNotEmpty == true
        ? activeVehicle.routeLongName!.trim()
        : modeStyle.label;
    final headsign = activeVehicle.headsign.trim().isNotEmpty
        ? activeVehicle.headsign.trim()
        : 'Tujuan akhir rute';
    final upcomingStops = detail?.upcomingStops ?? const <UpcomingStop>[];
    final headwaySec = detail?.headwaySec;
    final hasHeadway = headwaySec != null && headwaySec > 0;
    final middleLabel = hasHeadway ? 'Jeda armada' : 'Arah gerak';
    final middleValue = headwaySec != null && headwaySec > 0
        ? 'Setiap ${(headwaySec / 60).round().clamp(1, 180)} mnt'
        : formatCompassDirection(activeVehicle.bearing);
    final referenceMs = activeVehicle.updatedAtMs > 0
        ? activeVehicle.updatedAtMs
        : DateTime.now().millisecondsSinceEpoch;
    final nowSecOfDay = epochMsToWibSecondsOfDay(referenceMs);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return CustomScrollView(
      controller: scrollController,
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              TransumSpacing.sm,
              TransumSpacing.sm,
              TransumSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ext.sheetHandle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: TransumSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: TransumSpacing.sm,
                            runSpacing: TransumSpacing.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: TransumSpacing.sm,
                                  vertical: TransumSpacing.xs,
                                ),
                                decoration: BoxDecoration(
                                  color: corridorColor,
                                  borderRadius:
                                      BorderRadius.circular(TransumRadius.sm),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      activeVehicle.isRail
                                          ? transitModeIcon(activeVehicle.mode)
                                          : Icons.directions_bus,
                                      size: 16,
                                      color: onCorridor,
                                    ),
                                    const SizedBox(width: TransumSpacing.xs),
                                    Text(
                                      routeCode,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: onCorridor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              FreshnessBadge(
                                freshness: activeVehicle.dataFreshness,
                                compact: true,
                              ),
                            ],
                          ),
                          const SizedBox(height: TransumSpacing.sm),
                          Text(
                            routeTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Arah $headsign',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: ext.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: onClose,
                      tooltip: 'Tutup detail armada',
                      icon: const Icon(Icons.close),
                      constraints: const BoxConstraints(
                        minWidth: TransumTouchTarget.minSize,
                        minHeight: TransumTouchTarget.minSize,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: TransumSpacing.sm),
                Padding(
                  padding: const EdgeInsets.only(right: TransumSpacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: TransumSpacing.md,
                          vertical: TransumSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: ext.surfaceMuted,
                          borderRadius: BorderRadius.circular(TransumRadius.md),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: _VehicleMetricItem(
                                label: 'Tarif dasar',
                                value: formatIdr(activeVehicle.baseFareIdr),
                              ),
                            ),
                            Container(
                              width: 1,
                              height: 30,
                              color: ext.border,
                            ),
                            const SizedBox(width: TransumSpacing.sm),
                            Expanded(
                              child: _VehicleMetricItem(
                                label: middleLabel,
                                value: middleValue,
                              ),
                            ),
                            Container(
                              width: 1,
                              height: 30,
                              color: ext.border,
                            ),
                            const SizedBox(width: TransumSpacing.sm),
                            Expanded(
                              child: _VehicleMetricItem(
                                label: 'Pembaruan',
                                value: formatWibTime(activeVehicle.updatedAtMs),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (activeVehicle.dataFreshness ==
                          DataFreshness.scheduleEstimate) ...<Widget>[
                        const SizedBox(height: TransumSpacing.sm),
                        Container(
                          padding: const EdgeInsets.all(TransumSpacing.sm),
                          decoration: BoxDecoration(
                            color: ext.warningSoft,
                            borderRadius:
                                BorderRadius.circular(TransumRadius.sm),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.info_outline,
                                size: 16,
                                color: ext.warning,
                              ),
                              const SizedBox(width: TransumSpacing.xs),
                              Expanded(
                                child: Text(
                                  'Posisi armada dihitung dari estimasi jadwal dan headway resmi, bukan GPS langsung operator.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: ext.onWarningSoft,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: TransumSpacing.sm),
                      FilledButton.icon(
                        onPressed: onFocusVehicle,
                        icon: const Icon(Icons.my_location, size: 18),
                        label: const Text('Pusatkan ke Armada'),
                      ),
                      const SizedBox(height: TransumSpacing.md),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              'Pemberhentian ke Depan',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (upcomingStops.isNotEmpty) ...<Widget>[
                            const SizedBox(width: TransumSpacing.sm),
                            Text(
                              '${upcomingStops.length} pemberhentian',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ext.textMuted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isLoading)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: TransumSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (upcomingStops.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                TransumSpacing.lg,
                0,
                TransumSpacing.lg,
                bottomInset + TransumSpacing.xxl,
              ),
              child: Text(
                activeVehicle.nextStopName != null
                    ? 'Pemberhentian berikutnya: ${activeVehicle.nextStopName}. Daftar lengkap belum tersedia untuk perjalanan ini.'
                    : 'Daftar pemberhentian ke depan belum tersedia untuk perjalanan ini.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: ext.textSecondary,
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              0,
              TransumSpacing.lg,
              bottomInset + TransumSpacing.xxl,
            ),
            sliver: SliverList.builder(
              itemCount: upcomingStops.length,
              itemBuilder: (BuildContext context, int index) {
                final stop = upcomingStops[index];
                final isFirst = index == 0;
                final isLast = index == upcomingStops.length - 1;
                return _UpcomingStopTimelineRow(
                  key: ValueKey<String>('${stop.stopId}-${stop.stopSequence}'),
                  stop: stop,
                  corridorColor: corridorColor,
                  isFirst: isFirst,
                  isLast: isLast,
                  nowSecOfDay: nowSecOfDay,
                  onTap: () => onSelectUpcomingStop(stop),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _VehicleMetricItem extends StatelessWidget {
  const _VehicleMetricItem({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: ext.textMuted),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _UpcomingStopTimelineRow extends StatelessWidget {
  const _UpcomingStopTimelineRow({
    super.key,
    required this.stop,
    required this.corridorColor,
    required this.isFirst,
    required this.isLast,
    required this.nowSecOfDay,
    required this.onTap,
  });

  final UpcomingStop stop;
  final Color corridorColor;
  final bool isFirst;
  final bool isLast;
  final int nowSecOfDay;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final clock = formatGtfsClock(stop.arrivalSec, withZone: false);
    var etaSec = stop.arrivalSec - nowSecOfDay;
    if (etaSec < -43200) {
      etaSec += 86400;
    }
    final etaLabel = etaSec <= 30 ? 'Tiba' : '+${(etaSec / 60).ceil()} mnt';

    return Semantics(
      button: true,
      label:
          '${stop.stopName}, estimasi tiba $clock WIB ($etaLabel)${stop.isPassThroughOnly ? ', hanya melintas' : ''}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(TransumRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: TransumTouchTarget.minSize,
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                SizedBox(
                  width: 28,
                  child: Column(
                    children: <Widget>[
                      Expanded(
                        child: Container(
                          width: 4,
                          color: isFirst
                              ? Colors.transparent
                              : corridorColor,
                        ),
                      ),
                      Container(
                        width: isFirst || isLast ? 14 : 10,
                        height: isFirst || isLast ? 14 : 10,
                        decoration: BoxDecoration(
                          color: isFirst || isLast
                              ? corridorColor
                              : ext.surface,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: corridorColor,
                            width: isFirst || isLast ? 2 : 2.5,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: 4,
                          color: isLast ? Colors.transparent : corridorColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: TransumSpacing.sm),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: TransumSpacing.sm,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          stop.stopName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: isFirst || isLast
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: stop.isPassThroughOnly
                                ? ext.textMuted
                                : ext.textPrimary,
                          ),
                        ),
                        if (stop.isPassThroughOnly)
                          Text(
                            'Hanya melintas',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: ext.warning,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: TransumSpacing.sm),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          etaLabel,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: isFirst
                                ? theme.colorScheme.primary
                                : ext.textPrimary,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        Text(
                          clock,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: ext.textMuted,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: ext.textMuted,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
