import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';
import 'formatters.dart';
import 'freshness_badge.dart';
import 'mode_filter_bar.dart';

/// Perencana rute A ke B dengan daftar opsi dan timeline perjalanan vertikal ala Google Maps
/// serta dukungan Mode Pantau GPS foreground (getar tepat satu kali 1 halte sebelum turun).
class RoutePlannerSheet extends StatefulWidget {
  const RoutePlannerSheet({
    super.key,
    required this.origin,
    required this.destination,
    required this.itineraries,
    required this.selectedItineraryId,
    required this.isSearchingRoutes,
    required this.scrollController,
    required this.onTapOrigin,
    required this.onTapDestination,
    required this.onSwapEndpoints,
    required this.onCalculateRoutes,
    required this.onSelectItinerary,
    required this.onStartTracking,
    required this.onStopTracking,
    required this.onClose,
    this.routeError,
    this.activeTripProgress,
    this.isTrackingTrip = false,
    this.initiallyShowDetail = false,
    this.onHapticAlert,
  });

  final TripEndpoint? origin;
  final TripEndpoint? destination;
  final List<Itinerary> itineraries;
  final String? selectedItineraryId;
  final bool isSearchingRoutes;
  final String? routeError;
  final ActiveTripProgress? activeTripProgress;
  final bool isTrackingTrip;
  final ScrollController scrollController;
  final VoidCallback onTapOrigin;
  final VoidCallback onTapDestination;
  final VoidCallback onSwapEndpoints;
  final VoidCallback onCalculateRoutes;
  final ValueChanged<String> onSelectItinerary;
  final ValueChanged<Itinerary> onStartTracking;
  final VoidCallback onStopTracking;
  final VoidCallback onClose;
  final bool initiallyShowDetail;
  final VoidCallback? onHapticAlert;

  @override
  State<RoutePlannerSheet> createState() => _RoutePlannerSheetState();
}

class _RoutePlannerSheetState extends State<RoutePlannerSheet> {
  final Set<int> _expandedLegIndices = <int>{};
  final Set<int> _vibratedLegIndices = <int>{};
  late bool _isShowingDetail;

  @override
  void initState() {
    super.initState();
    _isShowingDetail =
        widget.initiallyShowDetail || widget.isTrackingTrip;
    _maybeTriggerOneStopHaptic();
  }

  @override
  void didUpdateWidget(covariant RoutePlannerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.selectedItineraryId != widget.selectedItineraryId) {
      _expandedLegIndices.clear();
    }

    if (widget.isTrackingTrip && !oldWidget.isTrackingTrip) {
      _isShowingDetail = true;
    }

    if (!widget.isTrackingTrip && oldWidget.isTrackingTrip) {
      _vibratedLegIndices.clear();
    }

    if (widget.itineraries.isEmpty) {
      _isShowingDetail = false;
    }

    _maybeTriggerOneStopHaptic();
  }

  void _maybeTriggerOneStopHaptic() {
    final progress = widget.activeTripProgress;
    if (!widget.isTrackingTrip ||
        progress == null ||
        !progress.isOneStopBeforeAlight) {
      return;
    }
    if (_vibratedLegIndices.add(progress.activeLegIndex)) {
      if (widget.onHapticAlert != null) {
        widget.onHapticAlert!();
      } else {
        unawaited(HapticFeedback.heavyImpact());
      }
    }
  }

  Itinerary? _findSelectedItinerary() {
    final selectedId = widget.selectedItineraryId;
    if (selectedId == null) {
      return widget.itineraries.isNotEmpty ? widget.itineraries.first : null;
    }
    for (final item in widget.itineraries) {
      if (item.id == selectedId) {
        return item;
      }
    }
    return widget.itineraries.isNotEmpty ? widget.itineraries.first : null;
  }

  void _handleOpenDetail(Itinerary itinerary) {
    widget.onSelectItinerary(itinerary.id);
    setState(() {
      _isShowingDetail = true;
    });
  }

  void _toggleLegExpanded(int legIndex) {
    setState(() {
      if (!_expandedLegIndices.remove(legIndex)) {
        _expandedLegIndices.add(legIndex);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final selectedItinerary = _findSelectedItinerary();

    return CustomScrollView(
      controller: widget.scrollController,
      slivers: <Widget>[
        SliverToBoxAdapter(
          child: _buildHeaderAndInputs(context),
        ),
        if (widget.isSearchingRoutes)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: TransumSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (_isShowingDetail && selectedItinerary != null)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              0,
              TransumSpacing.lg,
              bottomInset + TransumSpacing.xl,
            ),
            sliver: SliverToBoxAdapter(
              child: _buildItineraryTimeline(context, selectedItinerary),
            ),
          )
        else if (widget.itineraries.isNotEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              0,
              TransumSpacing.lg,
              bottomInset + TransumSpacing.xl,
            ),
            sliver: SliverList.separated(
              itemCount: widget.itineraries.length,
              separatorBuilder: (_, _) =>
                  const SizedBox(height: TransumSpacing.sm),
              itemBuilder: (BuildContext context, int index) {
                final itinerary = widget.itineraries[index];
                final isSelected = itinerary.id == selectedItinerary?.id;
                return _ItinerarySummaryCard(
                  key: ValueKey<String>(itinerary.id),
                  itinerary: itinerary,
                  isSelected: isSelected,
                  onTap: () => _handleOpenDetail(itinerary),
                );
              },
            ),
          )
        else
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                TransumSpacing.lg,
                TransumSpacing.sm,
                TransumSpacing.lg,
                bottomInset + TransumSpacing.xl,
              ),
              child: widget.routeError != null
                  ? const SizedBox.shrink()
                  : Text(
                      'Pilih titik asal dan tujuan untuk mencari kombinasi rute terbaik lintas 7 moda Jabodetabek.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: context.transumTheme.textSecondary,
                          ),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _buildHeaderAndInputs(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final canCalculate = widget.origin != null &&
        widget.destination != null &&
        !widget.isSearchingRoutes;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        TransumSpacing.lg,
        TransumSpacing.sm,
        TransumSpacing.lg,
        TransumSpacing.md,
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
          const SizedBox(height: TransumSpacing.xs),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Perencana Rute',
                      style: theme.textTheme.titleLarge,
                    ),
                    Text(
                      'Rute multimodal Jabodetabek (Online & Offline)',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: widget.onClose,
                tooltip: 'Tutup perencana rute',
                icon: const Icon(Icons.close),
                constraints: const BoxConstraints(
                  minWidth: TransumTouchTarget.minSize,
                  minHeight: TransumTouchTarget.minSize,
                ),
              ),
            ],
          ),
          const SizedBox(height: TransumSpacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  children: <Widget>[
                    _EndpointBarButton(
                      icon: Icons.radio_button_checked,
                      iconColor: theme.colorScheme.primary,
                      text: widget.origin?.label ?? 'Pilih titik asal...',
                      isPlaceholder: widget.origin == null,
                      semanticLabel:
                          'Titik asal: ${widget.origin?.label ?? 'belum dipilih'}',
                      onTap: widget.onTapOrigin,
                    ),
                    const SizedBox(height: TransumSpacing.sm),
                    _EndpointBarButton(
                      icon: Icons.location_on,
                      iconColor: ext.accent,
                      text: widget.destination?.label ?? 'Pilih titik tujuan...',
                      isPlaceholder: widget.destination == null,
                      semanticLabel:
                          'Titik tujuan: ${widget.destination?.label ?? 'belum dipilih'}',
                      onTap: widget.onTapDestination,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: TransumSpacing.sm),
              IconButton.outlined(
                onPressed: widget.onSwapEndpoints,
                tooltip: 'Tukar titik asal dan tujuan',
                icon: const Icon(Icons.swap_vert),
                constraints: const BoxConstraints(
                  minWidth: TransumTouchTarget.minSize,
                  minHeight: TransumTouchTarget.minSize,
                ),
              ),
            ],
          ),
          const SizedBox(height: TransumSpacing.sm),
          FilledButton.icon(
            onPressed: canCalculate ? widget.onCalculateRoutes : null,
            icon: const Icon(Icons.directions),
            label: const Text('Cari Rute'),
          ),
          if (widget.routeError != null &&
              widget.routeError!.isNotEmpty) ...<Widget>[
            const SizedBox(height: TransumSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(TransumSpacing.md),
                decoration: BoxDecoration(
                  color: ext.dangerSoft,
                  borderRadius: BorderRadius.circular(TransumRadius.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(Icons.error_outline, size: 18, color: ext.danger),
                    const SizedBox(width: TransumSpacing.sm),
                    Expanded(
                      child: Text(
                        widget.routeError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ext.onDangerSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildItineraryTimeline(BuildContext context, Itinerary itinerary) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final transferLabel = itinerary.transferCount == 0
        ? 'Langsung'
        : '${itinerary.transferCount} kali transit';
    final progress = widget.activeTripProgress;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (widget.itineraries.length > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _isShowingDetail = false;
                });
              },
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('Kembali ke opsi rute'),
            ),
          ),
        Container(
          padding: const EdgeInsets.all(TransumSpacing.md),
          decoration: BoxDecoration(
            color: ext.surfaceMuted,
            borderRadius: BorderRadius.circular(TransumRadius.md),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          formatDurationSec(itinerary.totalDurationSec),
                          style: theme.textTheme.headlineSmall,
                        ),
                        Text(
                          '${formatGtfsClock(itinerary.departureSec, withZone: false)} - ${formatGtfsClock(itinerary.arrivalSec)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        formatIdr(itinerary.totalFareIdr),
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        transferLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ext.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: TransumSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: TransumSpacing.sm,
                  runSpacing: TransumSpacing.xs,
                  children: <Widget>[
                    Text(
                      'Total jalan kaki ${formatDistance(itinerary.totalWalkMeters)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
                      ),
                    ),
                    FreshnessBadge(freshness: itinerary.freshness, compact: true),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_hasExtendedWalk(itinerary)) ...<Widget>[
          const SizedBox(height: TransumSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(TransumSpacing.md),
              decoration: BoxDecoration(
                color: ext.primarySoft,
                borderRadius: BorderRadius.circular(TransumRadius.md),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.info_outline,
                    size: 18,
                    color: ext.onPrimarySoft,
                  ),
                  const SizedBox(width: TransumSpacing.sm),
                  Expanded(
                    child: Text(
                      'Akses menuju halte atau stasiun terdekat cukup jauh. Anda dapat berjalan kaki atau menggunakan ojek online.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.onPrimarySoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (widget.isTrackingTrip && progress != null) ...<Widget>[
          const SizedBox(height: TransumSpacing.sm),
          _ActiveTrackingBanner(progress: progress),
        ],
        const SizedBox(height: TransumSpacing.sm),
        if (widget.isTrackingTrip)
          OutlinedButton.icon(
            onPressed: widget.onStopTracking,
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('Hentikan Pantauan'),
          )
        else
          FilledButton.icon(
            onPressed: () => widget.onStartTracking(itinerary),
            icon: const Icon(Icons.navigation_outlined),
            label: const Text('Mulai Ikuti Perjalanan'),
          ),
        const SizedBox(height: TransumSpacing.lg),
        for (var i = 0; i < itinerary.legs.length; i++) ...<Widget>[
          _buildTimelineLeg(
            context,
            leg: itinerary.legs[i],
            legIndex: i,
            hasNextLeg: i < itinerary.legs.length - 1,
            hasNextTransitLeg: _hasLaterTransitLeg(itinerary.legs, i),
          ),
        ],
      ],
    );
  }

  bool _hasExtendedWalk(Itinerary itinerary) {
    if (itinerary.usedExtendedWalkRadius) {
      return true;
    }
    for (final leg in itinerary.legs) {
      if (leg is WalkLeg && leg.distanceMeters > 900) {
        return true;
      }
    }
    return false;
  }

  bool _hasLaterTransitLeg(List<ItineraryLeg> legs, int currentIndex) {
    for (var j = currentIndex + 1; j < legs.length; j++) {
      if (legs[j] is TransitLeg) {
        return true;
      }
    }
    return false;
  }

  Widget _buildTimelineLeg(
    BuildContext context, {
    required ItineraryLeg leg,
    required int legIndex,
    required bool hasNextLeg,
    required bool hasNextTransitLeg,
  }) =>
      switch (leg) {
        WalkLeg() => _WalkTimelineSection(
            leg: leg,
            hasNextLeg: hasNextLeg,
          ),
        TransitLeg() => _TransitTimelineSection(
            leg: leg,
            isExpanded: _expandedLegIndices.contains(legIndex),
            hasNextTransitLeg: hasNextTransitLeg,
            onToggleExpand: () => _toggleLegExpanded(legIndex),
          ),
      };
}

class _EndpointBarButton extends StatelessWidget {
  const _EndpointBarButton({
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.isPlaceholder,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String text;
  final bool isPlaceholder;
  final String semanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: ext.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TransumRadius.md),
          side: BorderSide(color: ext.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: TransumTouchTarget.minSize,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: TransumSpacing.md,
              ),
              child: Row(
                children: <Widget>[
                  Icon(icon, size: 18, color: iconColor),
                  const SizedBox(width: TransumSpacing.sm),
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: isPlaceholder ? ext.textMuted : ext.textPrimary,
                        fontWeight:
                            isPlaceholder ? FontWeight.w400 : FontWeight.w500,
                      ),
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

class _ActiveTrackingBanner extends StatelessWidget {
  const _ActiveTrackingBanner({required this.progress});

  final ActiveTripProgress progress;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);

    final Color bgColor;
    final Color fgColor;
    final IconData icon;
    final String headline;
    final String subtitle;

    if (progress.hasArrived) {
      bgColor = ext.successSoft;
      fgColor = ext.onSuccessSoft;
      icon = Icons.check_circle_outline;
      headline = 'Anda telah tiba di tujuan';
      subtitle = progress.currentStopName;
    } else if (progress.isOneStopBeforeAlight) {
      bgColor = ext.warningSoft;
      fgColor = ext.onWarningSoft;
      icon = Icons.notifications_active_outlined;
      headline =
          'Bersiap turun di pemberhentian berikutnya: ${progress.nextStopName}';
      subtitle =
          'Jarak ke titik turun ${formatDistance(progress.distanceToAlightMeters)}';
    } else {
      bgColor = ext.primarySoft;
      fgColor = ext.onPrimarySoft;
      icon = Icons.navigation_outlined;
      headline = 'Sisa ${progress.stopsRemainingInLeg} pemberhentian';
      subtitle =
          'Berikutnya: ${progress.nextStopName} (${formatDistance(progress.distanceToAlightMeters)})';
    }

    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(TransumSpacing.md),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(TransumRadius.md),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon, color: fgColor),
            const SizedBox(width: TransumSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    headline,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: fgColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(color: fgColor),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItinerarySummaryCard extends StatelessWidget {
  const _ItinerarySummaryCard({
    super.key,
    required this.itinerary,
    required this.isSelected,
    required this.onTap,
  });

  final Itinerary itinerary;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final transferText = itinerary.transferCount == 0
        ? 'Langsung'
        : '${itinerary.transferCount} kali transit';

    return Semantics(
      button: true,
      selected: isSelected,
      label:
          'Rute ${formatDurationSec(itinerary.totalDurationSec)}, tarif ${formatIdr(itinerary.totalFareIdr)}, $transferText',
      child: Material(
        color: ext.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(TransumRadius.md),
          side: BorderSide(
            color: isSelected ? theme.colorScheme.primary : ext.border,
            width: isSelected ? 2 : 1,
          ),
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            formatDurationSec(itinerary.totalDurationSec),
                            style: theme.textTheme.titleLarge,
                          ),
                          Text(
                            '${formatGtfsClock(itinerary.departureSec, withZone: false)} - ${formatGtfsClock(itinerary.arrivalSec)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Text(
                          formatIdr(itinerary.totalFareIdr),
                          style: theme.textTheme.labelMedium,
                        ),
                        Text(
                          transferText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ext.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: TransumSpacing.sm),
                Wrap(
                  spacing: TransumSpacing.xs,
                  runSpacing: TransumSpacing.xs,
                  children: <Widget>[
                    for (final leg in itinerary.legs)
                      switch (leg) {
                        WalkLeg() => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: ext.surfaceMuted,
                              borderRadius:
                                  BorderRadius.circular(TransumRadius.sm),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.directions_walk,
                                  size: 14,
                                  color: ext.textSecondary,
                                ),
                                const SizedBox(width: 2),
                                Text(
                                  formatDistance(leg.distanceMeters),
                                  style: theme.textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        TransitLeg() => _CorridorLegBadge(leg: leg),
                      },
                  ],
                ),
                const SizedBox(height: TransumSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: TransumSpacing.sm,
                    runSpacing: TransumSpacing.xs,
                    children: <Widget>[
                      Text(
                        'Jalan kaki ${formatDistance(itinerary.totalWalkMeters)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ext.textMuted,
                        ),
                      ),
                      FreshnessBadge(
                        freshness: itinerary.freshness,
                        compact: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WalkTimelineSection extends StatelessWidget {
  const _WalkTimelineSection({
    required this.leg,
    required this.hasNextLeg,
  });

  final WalkLeg leg;
  final bool hasNextLeg;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: 32,
            child: Column(
              children: <Widget>[
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: ext.surfaceMuted,
                    shape: BoxShape.circle,
                    border: Border.all(color: ext.border),
                  ),
                  child: Icon(
                    Icons.directions_walk,
                    size: 14,
                    color: ext.textSecondary,
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: CustomPaint(
                      size: const Size(4, double.infinity),
                      painter: _DashedLinePainter(
                        color: ext.sheetHandle,
                      ),
                    ),
                  ),
                ),
                if (!hasNextLeg)
                  Icon(Icons.flag, size: 18, color: ext.accent),
              ],
            ),
          ),
          const SizedBox(width: TransumSpacing.sm),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: TransumSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Jalan kaki ke ${leg.toName}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${formatDistance(leg.distanceMeters)}, ${formatDurationSec(leg.durationSec)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: ext.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransitTimelineSection extends StatelessWidget {
  const _TransitTimelineSection({
    required this.leg,
    required this.isExpanded,
    required this.hasNextTransitLeg,
    required this.onToggleExpand,
  });

  final TransitLeg leg;
  final bool isExpanded;
  final bool hasNextTransitLeg;
  final VoidCallback onToggleExpand;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final modeStyle = getTransitModeStyle(leg.mode);
    final corridorColor = resolveValidHexColor(leg.routeColor, modeStyle.color);
    final routeCode = leg.routeShortName.isNotEmpty
        ? leg.routeShortName
        : modeStyle.shortLabel;
    final headsign = leg.headsign.isNotEmpty ? leg.headsign : leg.routeLongName;
    final nextSummary = _formatNextDeparturesSummary(leg);
    final canExpandStops = leg.intermediateStops.isNotEmpty;
    final displayedCount = leg.intermediateStops.isNotEmpty
        ? leg.intermediateStops.length
        : leg.stopCount;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            width: 32,
            child: Column(
              children: <Widget>[
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: ext.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: corridorColor, width: 3.5),
                  ),
                ),
                Expanded(
                  child: Container(
                    width: 6,
                    color: corridorColor,
                  ),
                ),
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: corridorColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: ext.surface, width: 2.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: TransumSpacing.sm),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: TransumSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          leg.fromStopName,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(width: TransumSpacing.sm),
                      Text(
                        formatGtfsClock(leg.departureSec, withZone: false),
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: TransumSpacing.xs),
                  Wrap(
                    spacing: TransumSpacing.xs,
                    runSpacing: TransumSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      _CorridorLegBadge(leg: leg),
                      Text(
                        'Naik $routeCode ke $headsign',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: TransumSpacing.xs),
                  Text(
                    nextSummary,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                  if (leg.baseFareIdr > 0) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      'Tarif dasar ${formatIdr(leg.baseFareIdr)}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                  const SizedBox(height: TransumSpacing.sm),
                  if (canExpandStops)
                    InkWell(
                      onTap: onToggleExpand,
                      borderRadius: BorderRadius.circular(TransumRadius.sm),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: TransumTouchTarget.minSize,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: TransumSpacing.xs,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                isExpanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 20,
                                color: ext.textSecondary,
                              ),
                              const SizedBox(width: TransumSpacing.xs),
                              Flexible(
                                child: Text(
                                  'Lihat $displayedCount pemberhentian (${formatDurationSec(leg.durationSec)})',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: ext.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: TransumSpacing.xs,
                      ),
                      child: Text(
                        '$displayedCount pemberhentian (${formatDurationSec(leg.durationSec)})',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ext.textMuted,
                        ),
                      ),
                    ),
                  AnimatedSize(
                    duration: TransumMotion.transition,
                    alignment: Alignment.topLeft,
                    child: isExpanded && canExpandStops
                        ? Padding(
                            padding: const EdgeInsets.only(
                              top: TransumSpacing.xs,
                              bottom: TransumSpacing.sm,
                            ),
                            child: Column(
                              children: <Widget>[
                                for (final stop in leg.intermediateStops)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 5,
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: corridorColor,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(
                                          width: TransumSpacing.sm,
                                        ),
                                        Expanded(
                                          child: Text(
                                            stop.stopName,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color: ext.textPrimary,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(
                                          width: TransumSpacing.sm,
                                        ),
                                        Text(
                                          formatGtfsClock(
                                            stop.arrivalSec,
                                            withZone: false,
                                          ),
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            fontFeatures: const <FontFeature>[
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: TransumSpacing.xs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          'Turun di ${leg.toStopName}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: TransumSpacing.sm),
                      Text(
                        formatGtfsClock(leg.arrivalSec),
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (hasNextTransitLeg)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        'Lanjut transit ke segmen berikutnya',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: ext.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatNextDeparturesSummary(TransitLeg leg) {
  final upcoming = leg.nextDepartures.take(3).toList(growable: false);
  if (upcoming.isNotEmpty) {
    final first = upcoming.first;
    final countdown = first.countdownSec <= 30
        ? 'Berangkat sekarang'
        : 'Berangkat ${formatCountdownSec(first.countdownSec)} lagi';
    final times = upcoming
        .map((UpcomingDeparture dep) => formatGtfsClock(dep.departureSec, withZone: false))
        .join(', ');
    final headwayInfo =
        first.isFrequencyBased && first.headwaySec != null
            ? ' (${formatHeadwaySec(first.headwaySec!)})'
            : '';
    return '$countdown, $times WIB$headwayInfo';
  }

  final fallback = 'Berangkat ${formatGtfsClock(leg.departureSec)}';
  if (leg.isFrequencyBased && leg.headwaySec != null) {
    return '$fallback (${formatHeadwaySec(leg.headwaySec!)})';
  }
  return fallback;
}

class _CorridorLegBadge extends StatelessWidget {
  const _CorridorLegBadge({required this.leg});

  final TransitLeg leg;

  @override
  Widget build(BuildContext context) {
    final style = getTransitModeStyle(leg.mode);
    final bgColor = resolveValidHexColor(leg.routeColor, style.color);
    final fgColor = contrastingOnColor(bgColor);
    final code = leg.routeShortName.isNotEmpty
        ? leg.routeShortName
        : style.shortLabel;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: TransumSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(TransumRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(transitModeIcon(leg.mode), size: 13, color: fgColor),
          const SizedBox(width: 4),
          Text(
            code,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final centerX = size.width / 2;
    const dashHeight = 4.0;
    const dashSpace = 4.0;
    var y = 0.0;
    while (y < size.height) {
      final endY = (y + dashHeight).clamp(0.0, size.height);
      canvas.drawLine(Offset(centerX, y), Offset(centerX, endY), paint);
      y += dashHeight + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}
