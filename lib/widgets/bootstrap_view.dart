import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';

class _BootstrapStepItem {
  const _BootstrapStepItem({
    required this.stage,
    required this.label,
  });

  final BootstrapStage stage;
  final String label;
}

const List<_BootstrapStepItem> _bootstrapSteps = <_BootstrapStepItem>[
  _BootstrapStepItem(
    stage: BootstrapStage.checking,
    label: 'Memeriksa salinan data offline',
  ),
  _BootstrapStepItem(
    stage: BootstrapStage.copyingSqlite,
    label: 'Menyiapkan jadwal 7 moda (transit.sqlite)',
  ),
  _BootstrapStepItem(
    stage: BootstrapStage.copyingPmtiles,
    label: 'Menyiapkan peta vektor Jabodetabek (PMTiles)',
  ),
  _BootstrapStepItem(
    stage: BootstrapStage.verifying,
    label: 'Memvalidasi integritas aset lokal',
  ),
];

int _stageOrder(BootstrapStage stage) => switch (stage) {
      BootstrapStage.checking => 0,
      BootstrapStage.copyingSqlite => 1,
      BootstrapStage.copyingPmtiles => 2,
      BootstrapStage.verifying => 3,
      BootstrapStage.ready => 4,
    };

/// Layar penyalinan awal aset offline (SQLite dan PMTiles) saat aplikasi pertama kali dibuka.
class BootstrapView extends StatelessWidget {
  const BootstrapView({
    super.key,
    required this.progress,
    required this.onRetry,
    this.errorMessage,
  });

  final BootstrapProgress progress;
  final String? errorMessage;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final clampedProgress = progress.progress.clamp(0.0, 1.0);
    final percent = (clampedProgress * 100).round();
    final currentOrder = _stageOrder(progress.stage);
    final hasError = errorMessage != null && errorMessage!.isNotEmpty;

    return Scaffold(
      backgroundColor: ext.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) =>
              SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: TransumSpacing.xl,
              vertical: TransumSpacing.xl,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - (TransumSpacing.xl * 2),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: ext.primarySoft,
                              borderRadius:
                                  BorderRadius.circular(TransumRadius.xl),
                            ),
                            child: Icon(
                              Icons.route,
                              size: 36,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(height: TransumSpacing.lg),
                          Text(
                            'TransumMap Jabodetabek',
                            style: theme.textTheme.headlineSmall,
                          ),
                          const SizedBox(height: TransumSpacing.sm),
                          Text(
                            'Menyiapkan peta vektor dan jadwal transportasi umum untuk pemakaian offline mandiri tanpa server.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: ext.textSecondary,
                            ),
                          ),
                          const SizedBox(height: TransumSpacing.xl),
                          Container(
                            padding: const EdgeInsets.all(TransumSpacing.lg),
                            decoration: BoxDecoration(
                              color: ext.surface,
                              borderRadius:
                                  BorderRadius.circular(TransumRadius.lg),
                              border: Border.all(color: ext.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        progress.message,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: TransumSpacing.md),
                                    Text(
                                      '$percent%',
                                      style:
                                          theme.textTheme.titleMedium?.copyWith(
                                        color: theme.colorScheme.primary,
                                        fontFeatures: const <FontFeature>[
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: TransumSpacing.md),
                                Semantics(
                                  label:
                                      'Progres persiapan aset offline $percent persen',
                                  value: '$percent%',
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(
                                      TransumRadius.pill,
                                    ),
                                    child: LinearProgressIndicator(
                                      value: clampedProgress,
                                      minHeight: 10,
                                      backgroundColor: ext.surfaceMuted,
                                      color: hasError
                                          ? ext.danger
                                          : theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: TransumSpacing.lg),
                                for (var i = 0;
                                    i < _bootstrapSteps.length;
                                    i++) ...<Widget>[
                                  if (i > 0)
                                    const SizedBox(height: TransumSpacing.md),
                                  _BootstrapStepRow(
                                    label: _bootstrapSteps[i].label,
                                    isDone: currentOrder > i,
                                    isActive: currentOrder == i && !hasError,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (hasError) ...<Widget>[
                            const SizedBox(height: TransumSpacing.lg),
                            Semantics(
                              liveRegion: true,
                              child: Container(
                                padding:
                                    const EdgeInsets.all(TransumSpacing.lg),
                                decoration: BoxDecoration(
                                  color: ext.dangerSoft,
                                  borderRadius:
                                      BorderRadius.circular(TransumRadius.md),
                                  border: Border.all(color: ext.danger),
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    Row(
                                      children: <Widget>[
                                        Icon(
                                          Icons.error_outline,
                                          size: 20,
                                          color: ext.danger,
                                        ),
                                        const SizedBox(
                                          width: TransumSpacing.sm,
                                        ),
                                        Expanded(
                                          child: Text(
                                            'Gagal menyiapkan aset offline',
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                              color: ext.onDangerSoft,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: TransumSpacing.sm),
                                    Text(
                                      errorMessage!,
                                      style:
                                          theme.textTheme.bodyMedium?.copyWith(
                                        color: ext.onDangerSoft,
                                      ),
                                    ),
                                    const SizedBox(height: TransumSpacing.md),
                                    FilledButton.icon(
                                      onPressed: onRetry,
                                      icon: const Icon(Icons.refresh),
                                      label: const Text('Coba Lagi'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: TransumSpacing.xl),
                    child: Text(
                      'Proses ini hanya berjalan sekali saat pembukaan perdana atau saat versi aset APK berubah.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ext.textMuted,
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

class _BootstrapStepRow extends StatelessWidget {
  const _BootstrapStepRow({
    required this.label,
    required this.isDone,
    required this.isActive,
  });

  final String label;
  final bool isDone;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final theme = Theme.of(context);
    final IconData icon;
    final Color iconColor;
    if (isDone) {
      icon = Icons.check_circle;
      iconColor = ext.success;
    } else if (isActive) {
      icon = Icons.hourglass_top;
      iconColor = theme.colorScheme.primary;
    } else {
      icon = Icons.radio_button_unchecked;
      iconColor = ext.textMuted;
    }

    return Row(
      children: <Widget>[
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: TransumSpacing.sm),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
              color: isDone || isActive ? ext.textPrimary : ext.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}
