import 'package:flutter/material.dart';

import '../models/transit_models.dart';
import '../theme/app_theme.dart';
import '../theme/mode_tokens.dart';

/// Lencana status kesegaran sumber data armada (`Live` atau `Estimasi Jadwal`).
class FreshnessBadge extends StatelessWidget {
  const FreshnessBadge({
    super.key,
    required this.freshness,
    this.compact = false,
  });

  final DataFreshness freshness;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ext = context.transumTheme;
    final isLive = freshness == DataFreshness.live;
    final bgColor = isLive ? ext.successSoft : ext.warningSoft;
    final textColor = isLive ? ext.onSuccessSoft : ext.onWarningSoft;
    final iconColor = isLive ? ext.success : ext.warning;
    final iconData = isLive ? Icons.sensors : Icons.schedule;
    final label = freshness.label;

    return Semantics(
      label: 'Sumber data: $label',
      readOnly: true,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? TransumSpacing.sm : TransumSpacing.md,
          vertical: compact ? TransumSpacing.xs : 6,
        ),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(TransumRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              iconData,
              size: compact ? 14 : 16,
              color: iconColor,
            ),
            const SizedBox(width: TransumSpacing.xs),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 11 : 12,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
