import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';
import 'formatters.dart';
import 'freshness_badge.dart';

const List<String> _mandatoryAttributions = <String>[
  'Peta dasar: OpenStreetMap (ODbL 1.0) dan Protomaps (BSD).',
  'Data TransJakarta dan Mikrotrans: PT Transportasi Jakarta (CC BY 4.0).',
  'Data KRL Commuter, MRT Jakarta, LRT Jakarta, dan LRT Jabodebek: ModaHub by PetakPeta (modahub.petakpeta.com).',
  'Font label peta offline: Noto Sans (SIL OFL 1.1).',
];

/// Menampilkan [SettingsSheet] sebagai modal bottom sheet yang aman terhadap tinggi layar.
Future<void> showSettingsSheet({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      builder: builder,
    );

/// Sheet pengaturan untuk toggle tema Terang/Gelap serta status dan pembaruan data offline.
class SettingsSheet extends StatelessWidget {
  const SettingsSheet({
    super.key,
    required this.isDarkMode,
    required this.onThemeChanged,
    required this.status,
    required this.isCheckingUpdate,
    required this.isDownloadingSqlite,
    required this.isDownloadingPmtiles,
    required this.canCheckRemoteUpdate,
    required this.onCheckUpdate,
    this.downloadProgress,
    this.updateMessage,
    this.updateError,
    this.onDownloadSqlite,
    this.onDownloadPmtiles,
    this.onClose,
  });

  final bool isDarkMode;
  final ValueChanged<bool> onThemeChanged;
  final DatasetUpdateStatus status;
  final bool isCheckingUpdate;
  final bool isDownloadingSqlite;
  final bool isDownloadingPmtiles;
  final double? downloadProgress;
  final String? updateMessage;
  final String? updateError;
  final bool canCheckRemoteUpdate;
  final VoidCallback onCheckUpdate;
  final VoidCallback? onDownloadSqlite;
  final VoidCallback? onDownloadPmtiles;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final isBusy =
        isCheckingUpdate || isDownloadingSqlite || isDownloadingPmtiles;

    var totalRoutes = 0;
    var totalStops = 0;
    for (final summary in status.countsByMode.values) {
      totalRoutes += summary.routes;
      totalStops += summary.boardingStops;
    }

    final attributionSet = <String>{..._mandatoryAttributions};
    for (final line in status.attributions) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        attributionSet.add(trimmed);
      }
    }

    final progressRatio = downloadProgress?.clamp(0.0, 1.0);
    final progressPercent =
        progressRatio != null ? (progressRatio * 100).round() : null;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.9,
      ),
      decoration: BoxDecoration(
        color: ext.surfaceElevated,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(TransumRadius.xl),
        ),
        border: Border(
          top: BorderSide(color: ext.border),
          left: BorderSide(color: ext.border),
          right: BorderSide(color: ext.border),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              TransumSpacing.lg,
              TransumSpacing.sm,
              TransumSpacing.sm,
              TransumSpacing.sm,
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ext.sheetHandle,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: TransumSpacing.xs),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Pengaturan',
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                    if (onClose != null)
                      IconButton(
                        onPressed: onClose,
                        tooltip: 'Tutup pengaturan',
                        icon: const Icon(Icons.close),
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
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                TransumSpacing.lg,
                TransumSpacing.lg,
                TransumSpacing.lg,
                bottomInset + TransumSpacing.xl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _SettingsSectionCard(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        isDarkMode
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        color: theme.colorScheme.primary,
                      ),
                      title: const Text('Tema Gelap'),
                      subtitle: const Text(
                        'Default terang putih bersih agar mudah dibaca di luar ruangan.',
                      ),
                      value: isDarkMode,
                      onChanged: onThemeChanged,
                    ),
                  ),
                  const SizedBox(height: TransumSpacing.lg),
                  _SettingsSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                'Status Data Offline',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                            FreshnessBadge(freshness: status.freshness),
                          ],
                        ),
                        const SizedBox(height: TransumSpacing.sm),
                        Text(
                          status.freshness == DataFreshness.live
                              ? 'Posisi armada menggunakan umpan langsung.'
                              : 'Posisi armada dihitung secara lokal dari jadwal GTFS dan headway resmi tanpa server.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: TransumSpacing.md),
                        const Divider(height: 1),
                        const SizedBox(height: TransumSpacing.md),
                        _KeyValueRow(
                          label: 'Versi dataset',
                          value: status.datasetVersion.isNotEmpty
                              ? status.datasetVersion
                              : 'Lokal',
                        ),
                        const SizedBox(height: TransumSpacing.xs),
                        _KeyValueRow(
                          label: 'Tanggal bangun',
                          value: formatBuiltDateWib(status.builtAtUtc),
                        ),
                        if (totalRoutes > 0 || totalStops > 0) ...<Widget>[
                          const SizedBox(height: TransumSpacing.xs),
                          _KeyValueRow(
                            label: 'Total jaringan',
                            value: '$totalRoutes rute, $totalStops halte',
                          ),
                        ],
                        if (status.sqliteSizeBytes != null) ...<Widget>[
                          const SizedBox(height: TransumSpacing.xs),
                          _KeyValueRow(
                            label: 'Ukuran jadwal',
                            value: formatBytes(status.sqliteSizeBytes!),
                          ),
                        ],
                        if (status.pmtilesSizeBytes != null) ...<Widget>[
                          const SizedBox(height: TransumSpacing.xs),
                          _KeyValueRow(
                            label: 'Ukuran basemap',
                            value: formatBytes(status.pmtilesSizeBytes!),
                          ),
                        ],
                        if (status.overridesApplied.isNotEmpty) ...<Widget>[
                          const SizedBox(height: TransumSpacing.sm),
                          Text(
                            'Patch aktif: ${status.overridesApplied.join(', ')}',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                        if (status.countsByMode.isNotEmpty) ...<Widget>[
                          const SizedBox(height: TransumSpacing.md),
                          const Divider(height: 1),
                          const SizedBox(height: TransumSpacing.md),
                          for (final mode in TransitMode.allModes)
                            if (status.countsByMode[mode] != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: TransumSpacing.xs,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        color: getTransitModeStyle(mode).color,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: TransumSpacing.sm),
                                    Expanded(
                                      child: Text(
                                        getTransitModeStyle(mode).label,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ),
                                    Text(
                                      formatModeSummary(
                                        status.countsByMode[mode]!,
                                      ),
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        color: ext.textSecondary,
                                        fontFeatures: const <FontFeature>[
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: TransumSpacing.lg),
                  _SettingsSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          'Pembaruan Dataset (OTA)',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: TransumSpacing.xs),
                        Text(
                          'Cek rilis terbaru data-latest dan verifikasi SHA-256 sebelum mengganti berkas lokal.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: TransumSpacing.md),
                        FilledButton.icon(
                          onPressed:
                              isBusy || !canCheckRemoteUpdate ? null : onCheckUpdate,
                          icon: isCheckingUpdate
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.cloud_sync_outlined),
                          label: Text(
                            isCheckingUpdate
                                ? 'Memeriksa...'
                                : 'Periksa Pembaruan Data',
                          ),
                        ),
                        if (!canCheckRemoteUpdate) ...<Widget>[
                          const SizedBox(height: TransumSpacing.sm),
                          Text(
                            'Repositori rilis belum dikonfigurasi pada build ini. Dataset bawaan tetap berjalan offline.',
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                        if (progressPercent != null) ...<Widget>[
                          const SizedBox(height: TransumSpacing.md),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'Mengunduh dan memverifikasi...',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              const SizedBox(width: TransumSpacing.sm),
                              Text(
                                '$progressPercent%',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: TransumSpacing.xs),
                          ClipRRect(
                            borderRadius:
                                BorderRadius.circular(TransumRadius.pill),
                            child: LinearProgressIndicator(
                              value: progressRatio,
                              minHeight: 8,
                            ),
                          ),
                        ],
                        if (updateMessage != null &&
                            updateMessage!.isNotEmpty) ...<Widget>[
                          const SizedBox(height: TransumSpacing.md),
                          Container(
                            padding: const EdgeInsets.all(TransumSpacing.sm),
                            decoration: BoxDecoration(
                              color: ext.successSoft,
                              borderRadius:
                                  BorderRadius.circular(TransumRadius.sm),
                            ),
                            child: Text(
                              updateMessage!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ext.onSuccessSoft,
                              ),
                            ),
                          ),
                        ],
                        if (updateError != null &&
                            updateError!.isNotEmpty) ...<Widget>[
                          const SizedBox(height: TransumSpacing.md),
                          Semantics(
                            liveRegion: true,
                            child: Container(
                              padding: const EdgeInsets.all(TransumSpacing.sm),
                              decoration: BoxDecoration(
                                color: ext.dangerSoft,
                                borderRadius:
                                    BorderRadius.circular(TransumRadius.sm),
                              ),
                              child: Text(
                                updateError!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: ext.onDangerSoft,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (status.hasUpdate) ...<Widget>[
                          const SizedBox(height: TransumSpacing.md),
                          Text(
                            'Tersedia versi ${status.latestVersion ?? 'baru'}',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (status.sqliteNeedsUpdate &&
                              onDownloadSqlite != null) ...<Widget>[
                            const SizedBox(height: TransumSpacing.sm),
                            FilledButton.tonalIcon(
                              onPressed: isBusy ? null : onDownloadSqlite,
                              icon: const Icon(Icons.download_outlined),
                              label: const Text('Perbarui Jadwal SQLite'),
                            ),
                          ],
                          if (status.pmtilesNeedsUpdate &&
                              onDownloadPmtiles != null) ...<Widget>[
                            const SizedBox(height: TransumSpacing.sm),
                            OutlinedButton.icon(
                              onPressed: isBusy ? null : onDownloadPmtiles,
                              icon: const Icon(Icons.map_outlined),
                              label: const Text('Perbarui Peta Dasar PMTiles'),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: TransumSpacing.lg),
                  _SettingsSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.description_outlined,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: TransumSpacing.sm),
                            Text(
                              'Atribusi dan Lisensi',
                              style: theme.textTheme.titleMedium,
                            ),
                          ],
                        ),
                        const SizedBox(height: TransumSpacing.sm),
                        for (final credit in attributionSet)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: TransumSpacing.xs,
                            ),
                            child: Text(
                              credit,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ext.textSecondary,
                              ),
                            ),
                          ),
                      ],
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

class _SettingsSectionCard extends StatelessWidget {
  const _SettingsSectionCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    return Material(
      color: ext.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(TransumRadius.md),
        side: BorderSide(color: ext.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(TransumSpacing.md),
        child: child,
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(color: ext.textMuted),
        ),
        const SizedBox(width: TransumSpacing.md),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: ext.textPrimary,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
