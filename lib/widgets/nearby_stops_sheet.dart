import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';
import 'formatters.dart';
import 'freshness_badge.dart';
import 'mode_filter_bar.dart';

/// Konten halte dan stasiun terdekat atau detail keberangkatan satu halte terpilih.
/// Memakai `CustomScrollView` tunggal yang dihubungkan ke `scrollController` dari
/// `DraggableScrollableSheet` agar tidak ada nested `ListView`.
class NearbyStopsSheet extends StatelessWidget {
  const NearbyStopsSheet({
    super.key,
    required this.nearbyStops,
    required this.selectedStop,
    required this.selectedStopRoutes,
    required this.selectedStopDepartures,
    required this.selectedStopDistanceMeters,
    required this.isLoadingNearby,
    required this.isLoadingStopDetail,
    required this.locationSourceLabel,
    required this.scrollController,
    required this.onSelectStop,
    required this.onClearSelectedStop,
    required this.onUseAsOrigin,
    required this.onUseAsDestination,
    required this.onRefreshNearby,
  });

  final List<NearbyStopRecord> nearbyStops;
  final StopRecord? selectedStop;
  final List<RouteRecord> selectedStopRoutes;
  final List<StopDeparture> selectedStopDepartures;
  final double? selectedStopDistanceMeters;
  final bool isLoadingNearby;
  final bool isLoadingStopDetail;
  final String locationSourceLabel;
  final ScrollController scrollController;
  final ValueChanged<StopRecord> onSelectStop;
  final VoidCallback onClearSelectedStop;
  final ValueChanged<StopRecord> onUseAsOrigin;
  final ValueChanged<StopRecord> onUseAsDestination;
  final VoidCallback onRefreshNearby;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final stop = selectedStop;

    return CustomScrollView(
      controller: scrollController,
      slivers: stop != null
          ? _buildStopDetailSlivers(context, stop, bottomInset)
          : _buildNearbyListSlivers(context, bottomInset),
    );
  }

  List<Widget> _buildNearbyListSlivers(
    BuildContext context,
    double bottomInset,
  ) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            TransumSpacing.lg,
            TransumSpacing.sm,
            TransumSpacing.sm,
            TransumSpacing.md,
          ),
          child: Column(
            children: <Widget>[
              const _SheetHandle(),
              const SizedBox(height: TransumSpacing.sm),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Halte dan Stasiun Terdekat',
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          locationSourceLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ext.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onRefreshNearby,
                    tooltip: 'Muat ulang daftar halte terdekat',
                    icon: const Icon(Icons.refresh),
                    constraints: const BoxConstraints(
                      minWidth: TransumTouchTarget.minSize,
                      minHeight: TransumTouchTarget.minSize,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ];

    if (isLoadingNearby) {
      slivers.add(
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: TransumSpacing.xl),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      );
    } else if (nearbyStops.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              TransumSpacing.md,
              TransumSpacing.lg,
              TransumSpacing.xl,
            ),
            child: Text(
              'Belum ada halte atau stasiun untuk moda aktif di sekitar area ini. Geser peta atau aktifkan moda lainnya.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: ext.textSecondary,
              ),
            ),
          ),
        ),
      );
    } else {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            TransumSpacing.lg,
            0,
            TransumSpacing.lg,
            bottomInset + TransumSpacing.xl,
          ),
          sliver: SliverList.separated(
            itemCount: nearbyStops.length,
            separatorBuilder: (_, _) =>
                const SizedBox(height: TransumSpacing.sm),
            itemBuilder: (BuildContext context, int index) {
              final item = nearbyStops[index];
              return _NearbyStopCard(
                key: ValueKey<int>(item.stop.id),
                record: item,
                onTap: () => onSelectStop(item.stop),
              );
            },
          ),
        ),
      );
    }

    return slivers;
  }

  List<Widget> _buildStopDetailSlivers(
    BuildContext context,
    StopRecord stop,
    double bottomInset,
  ) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final modeStyle = getTransitModeStyle(stop.primaryMode);
    final grouped = _groupDepartures(selectedStopDepartures);

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            TransumSpacing.sm,
            TransumSpacing.sm,
            TransumSpacing.lg,
            TransumSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Center(child: _SheetHandle()),
              const SizedBox(height: TransumSpacing.sm),
              Row(
                children: <Widget>[
                  IconButton(
                    onPressed: onClearSelectedStop,
                    tooltip: 'Kembali ke daftar halte terdekat',
                    icon: const Icon(Icons.arrow_back),
                    constraints: const BoxConstraints(
                      minWidth: TransumTouchTarget.minSize,
                      minHeight: TransumTouchTarget.minSize,
                    ),
                  ),
                  const SizedBox(width: TransumSpacing.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          stop.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                modeStyle.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            if (selectedStopDistanceMeters != null) ...<Widget>[
                              const SizedBox(width: TransumSpacing.sm),
                              Text(
                                formatDistance(selectedStopDistanceMeters!),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: ext.textMuted,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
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
              if (stop.isPassThroughOnly) ...<Widget>[
                const SizedBox(height: TransumSpacing.md),
                Padding(
                  padding: const EdgeInsets.only(left: TransumSpacing.sm),
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.all(TransumSpacing.md),
                      decoration: BoxDecoration(
                        color: ext.warningSoft,
                        borderRadius: BorderRadius.circular(TransumRadius.md),
                        border: Border.all(color: ext.warning),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Icon(
                            Icons.info_outline,
                            size: 20,
                            color: ext.warning,
                          ),
                          const SizedBox(width: TransumSpacing.sm),
                          Expanded(
                            child: Text(
                              'Halte atau stasiun ini hanya dilintasi dan tidak melayani naik maupun turun penumpang.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ext.onWarningSoft,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: TransumSpacing.md),
              Padding(
                padding: const EdgeInsets.only(left: TransumSpacing.sm),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: stop.isPassThroughOnly
                            ? null
                            : () => onUseAsOrigin(stop),
                        icon: const Icon(Icons.my_location, size: 18),
                        label: const Text('Jadikan Asal'),
                      ),
                    ),
                    const SizedBox(width: TransumSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: stop.isPassThroughOnly
                            ? null
                            : () => onUseAsDestination(stop),
                        icon: const Icon(Icons.flag_outlined, size: 18),
                        label: const Text('Jadikan Tujuan'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: TransumSpacing.lg),
              Padding(
                padding: const EdgeInsets.only(left: TransumSpacing.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        stop.isPassThroughOnly
                            ? 'Rute yang Melintas'
                            : 'Keberangkatan Berikutnya',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (!stop.isPassThroughOnly)
                      FreshnessBadge(
                        freshness: selectedStopDepartures.isNotEmpty
                            ? selectedStopDepartures.first.dataFreshness
                            : DataFreshness.scheduleEstimate,
                        compact: true,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ];

    if (isLoadingStopDetail) {
      slivers.add(
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: TransumSpacing.xl),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      );
    } else if (stop.isPassThroughOnly) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              0,
              TransumSpacing.lg,
              bottomInset + TransumSpacing.xl,
            ),
            child: _RoutesWrap(routes: selectedStopRoutes),
          ),
        ),
      );
    } else if (grouped.isEmpty) {
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              0,
              TransumSpacing.lg,
              bottomInset + TransumSpacing.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Tidak ada jadwal keberangkatan dalam 2 jam ke depan.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: ext.textSecondary,
                  ),
                ),
                if (selectedStopRoutes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: TransumSpacing.md),
                  _RoutesWrap(routes: selectedStopRoutes),
                ],
              ],
            ),
          ),
        ),
      );
    } else {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            TransumSpacing.lg,
            0,
            TransumSpacing.lg,
            bottomInset + TransumSpacing.xl,
          ),
          sliver: SliverList.separated(
            itemCount: grouped.length,
            separatorBuilder: (_, _) =>
                const Divider(height: 1),
            itemBuilder: (BuildContext context, int index) {
              final group = grouped[index];
              return _DepartureGroupRow(
                key: ValueKey<String>(group.key),
                group: group,
              );
            },
          ),
        ),
      );
    }

    return slivers;
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    return Container(
      width: 40,
      height: 4,
      decoration: BoxDecoration(
        color: ext.sheetHandle,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class _NearbyStopCard extends StatelessWidget {
  const _NearbyStopCard({
    super.key,
    required this.record,
    required this.onTap,
  });

  final NearbyStopRecord record;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final stop = record.stop;
    final modeStyle = getTransitModeStyle(stop.primaryMode);
    final nextDep = record.nextDepartures.isNotEmpty
        ? record.nextDepartures.first
        : null;
    final visibleRoutes = record.routes.take(4).toList(growable: false);
    final extraRoutes = record.routes.length - visibleRoutes.length;

    return Semantics(
      button: true,
      label:
          '${stop.name}, ${modeStyle.label}, jarak ${formatDistance(record.distanceMeters)}${stop.isPassThroughOnly ? ', hanya melintas' : ''}',
      child: Material(
        color: ext.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TransumRadius.md),
          side: BorderSide(color: ext.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(TransumSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: modeStyle.color,
                        borderRadius: BorderRadius.circular(TransumRadius.sm),
                      ),
                      child: Icon(
                        transitModeIcon(stop.primaryMode),
                        size: 20,
                        color: modeStyle.onColor,
                      ),
                    ),
                    const SizedBox(width: TransumSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            stop.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  modeStyle.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: ext.textMuted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: TransumSpacing.sm),
                              Text(
                                formatDistance(record.distanceMeters),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: ext.textSecondary,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, color: ext.textMuted),
                  ],
                ),
                if (stop.isPassThroughOnly) ...<Widget>[
                  const SizedBox(height: TransumSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: TransumSpacing.sm,
                      vertical: TransumSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: ext.warningSoft,
                      borderRadius: BorderRadius.circular(TransumRadius.sm),
                    ),
                    child: Text(
                      'Hanya melintas (tidak melayani naik atau turun)',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: ext.onWarningSoft,
                      ),
                    ),
                  ),
                ],
                if (visibleRoutes.isNotEmpty) ...<Widget>[
                  const SizedBox(height: TransumSpacing.sm),
                  Wrap(
                    spacing: TransumSpacing.xs,
                    runSpacing: TransumSpacing.xs,
                    children: <Widget>[
                      for (final route in visibleRoutes)
                        _RouteCodeBadge(
                          code: route.shortName.isNotEmpty
                              ? route.shortName
                              : getTransitModeStyle(route.mode).shortLabel,
                          color: resolveValidHexColor(
                            route.color,
                            getTransitModeStyle(route.mode).color,
                          ),
                        ),
                      if (extraRoutes > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: TransumSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: ext.surfaceMuted,
                            borderRadius:
                                BorderRadius.circular(TransumRadius.sm),
                          ),
                          child: Text(
                            '+$extraRoutes',
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ),
                ],
                if (!stop.isPassThroughOnly) ...<Widget>[
                  const SizedBox(height: TransumSpacing.sm),
                  if (nextDep != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: TransumSpacing.sm,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: ext.surfaceMuted,
                        borderRadius: BorderRadius.circular(TransumRadius.sm),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${nextDep.routeShortName.isNotEmpty ? nextDep.routeShortName : getTransitModeStyle(nextDep.mode).shortLabel} ke ${nextDep.headsign}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          const SizedBox(width: TransumSpacing.sm),
                          Text(
                            formatCountdownSec(nextDep.countdownSec),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.primary,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: TransumSpacing.sm),
                          Text(
                            formatIdr(nextDep.baseFareIdr),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: ext.textMuted,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Text(
                      'Tidak ada jadwal keberangkatan dalam waktu dekat',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupedDeparture {
  const _GroupedDeparture({
    required this.key,
    required this.primary,
    required this.upcomingTimes,
  });

  final String key;
  final StopDeparture primary;
  final List<StopDeparture> upcomingTimes;
}

List<_GroupedDeparture> _groupDepartures(List<StopDeparture> departures) {
  final map = <String, List<StopDeparture>>{};
  for (final dep in departures) {
    final key = '${dep.routeId}|${dep.headsign}';
    map.putIfAbsent(key, () => <StopDeparture>[]).add(dep);
  }
  final groups = <_GroupedDeparture>[];
  for (final entry in map.entries) {
    final list = entry.value
      ..sort(
        (StopDeparture a, StopDeparture b) =>
            a.countdownSec.compareTo(b.countdownSec),
      );
    groups.add(
      _GroupedDeparture(
        key: entry.key,
        primary: list.first,
        upcomingTimes: list.take(3).toList(growable: false),
      ),
    );
  }
  groups.sort(
    (_GroupedDeparture a, _GroupedDeparture b) =>
        a.primary.countdownSec.compareTo(b.primary.countdownSec),
  );
  return groups;
}

class _DepartureGroupRow extends StatelessWidget {
  const _DepartureGroupRow({
    super.key,
    required this.group,
  });

  final _GroupedDeparture group;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final dep = group.primary;
    final modeStyle = getTransitModeStyle(dep.mode);
    final badgeColor = resolveValidHexColor(dep.routeColor, modeStyle.color);
    final restriction = dep.pickupType == 1 && dep.dropOffType == 1
        ? 'Hanya melintas'
        : dep.pickupType == 1
            ? 'Hanya turun'
            : dep.dropOffType == 1
                ? 'Hanya naik'
                : null;
    final clockSummary = group.upcomingTimes
        .map((StopDeparture item) => formatGtfsClock(item.departureSec, withZone: false))
        .join(', ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: TransumSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 52),
            child: _RouteCodeBadge(
              code: dep.routeShortName.isNotEmpty
                  ? dep.routeShortName
                  : modeStyle.shortLabel,
              color: badgeColor,
              centerText: true,
            ),
          ),
          const SizedBox(width: TransumSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  dep.headsign.isNotEmpty ? dep.headsign : dep.routeLongName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: TransumSpacing.sm,
                  runSpacing: 2,
                  children: <Widget>[
                    Text(
                      '$clockSummary WIB',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    Text(
                      formatIdr(dep.baseFareIdr),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (dep.isFrequencyBased && dep.headwaySec != null)
                      Text(
                        formatHeadwaySec(dep.headwaySec!),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ext.textMuted,
                        ),
                      ),
                  ],
                ),
                if (restriction != null) ...<Widget>[
                  const SizedBox(height: TransumSpacing.xs),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ext.warningSoft,
                      borderRadius: BorderRadius.circular(TransumRadius.sm),
                    ),
                    child: Text(
                      restriction,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: ext.onWarningSoft,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: TransumSpacing.sm),
          Text(
            formatCountdownSec(dep.countdownSec),
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontFeatures: const <FontFeature>[
                FontFeature.tabularFigures(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RoutesWrap extends StatelessWidget {
  const _RoutesWrap({required this.routes});

  final List<RouteRecord> routes;

  @override
  Widget build(BuildContext context) {
    if (routes.isEmpty) {
      return Text(
        'Armada melintas langsung di titik ini tanpa pemberhentian naik atau turun.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.transumTheme.textSecondary,
            ),
      );
    }
    return Wrap(
      spacing: TransumSpacing.xs,
      runSpacing: TransumSpacing.xs,
      children: <Widget>[
        for (final route in routes)
          _RouteCodeBadge(
            code:
                '${route.shortName.isNotEmpty ? route.shortName : getTransitModeStyle(route.mode).shortLabel} (${formatIdr(route.baseFareIdr)})',
            color: resolveValidHexColor(
              route.color,
              getTransitModeStyle(route.mode).color,
            ),
          ),
      ],
    );
  }
}

class _RouteCodeBadge extends StatelessWidget {
  const _RouteCodeBadge({
    required this.code,
    required this.color,
    this.centerText = false,
  });

  final String code;
  final Color color;
  final bool centerText;

  @override
  Widget build(BuildContext context) {
    final fgColor = contrastingOnColor(color);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TransumSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(TransumRadius.sm),
      ),
      child: Text(
        code,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: centerText ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fgColor,
        ),
      ),
    );
  }
}
